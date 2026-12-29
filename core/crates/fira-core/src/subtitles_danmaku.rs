// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 字幕在线搜索、AI 双语字幕翻译、弹幕拉取、NFO 侧车写回与片头片尾跳过（`FiraCore` 装配层）。
//!
//! 将 Wave 1 产出的 `fira-enrich`、`fira-scanner` 与 `fira-library` 能力统一接入 `FiraCore`：
//! - `ENR-05`: OpenSubtitles 64 位头尾哈希（经 `Vfs::read_range` 零整文件读取）+ 搜索与一键下载（支持侧车写回）；
//! - `ENR-06`: AI 双语字幕翻译（优先命中 SQLite `subtitle_translation_cache`，未命中则围绕当前播放时间优先流式翻译并落库）；
//! - `ENR-07`: 本地/VFS 同目录 `.xml`/`.json` 弹幕优先，回落弹弹play 前 16 MiB MD5 匹配与关联弹幕拉取；
//! - `ENR-03`: 显式按需 Kodi/Jellyfin/TMM `.nfo` 侧车原子写回（默认不覆盖已有 `.nfo`）；
//! - `ENR-08`: 章节智能识别、Jellyfin/Emby `MediaSegments` 同步、手动标记与同季兄弟集传播。

use crate::FiraCore;
use bytes::Bytes;
use fira_enrich::{
    compute_dandanplay_file_hash, compute_opensubtitles_hash, compute_translation_cache_key,
    decode_subtitle_bytes, opensubtitles_hash_ranges, parse_danmaku_auto,
    subtitle_search::{
        compute_shooter_hash, compute_thunder_cid, sanitize_query_text, shooter_hash_ranges,
        thunder_cid_ranges, ShooterSubtitleClient, SubtitleCatClient, ThunderSubtitleClient,
    },
    AssBilingualOptions, BilingualMode, DandanplayClient, DandanplayCredentials, DanmakuComment,
    DanmakuMatchQuery, DanmakuProvider, DownloadedSubtitle, OpenSubtitlesClient, SubtitleDocument,
    SubtitleFormat, SubtitleProvider, SubtitleSearchHub, SubtitleSearchQuery, SubtitleSearchResult,
    SubtitleTranslator, SubtitleTranslatorConfig, TranslationCacheKey,
    DANDANPLAY_HASH_WINDOW_BYTES,
};
use fira_library::{
    IntroSegmentInput, IntroSegmentKind, IntroSegmentRecord, SOURCE_CHAPTER, SOURCE_MANUAL,
};
use fira_media_probe::trickplay::{
    parse_trickplay_vtt, read_bif_index_vfs, read_bif_jpeg_at_vfs, BifIndex, TrickplaySheet,
    TrickplaySpriteCue,
};
use fira_scanner::intro_detect::detect_intro_segments;
use fira_scanner::nfo_writer::{
    nfo_filename_for_video, render_nfo, write_nfo_atomic, write_nfo_vfs, NfoDocument,
    NfoWriteOutcome, TVSHOW_NFO_FILENAME,
};
use fira_types::{
    ChapterMark, ErrorCode, FiraError, MediaItemId, MediaKind, Result, SourceId, SourceKind,
};
use fira_vfs::{Vfs, VfsPath};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// OpenSubtitles API Key 在系统钥匙串中的引用键名。
pub const CRED_OPENSUBTITLES_API_KEY: &str = "enrich.opensubtitles_api_key";

/// 弹弹play 开放平台 AppId 在系统钥匙串中的引用键名。
pub const CRED_DANDANPLAY_APP_ID: &str = "enrich.dandanplay_app_id";

/// 弹弹play 开放平台 AppSecret 在系统钥匙串中的引用键名。
pub const CRED_DANDANPLAY_APP_SECRET: &str = "enrich.dandanplay_app_secret";

/// AI 双语字幕翻译 API Key 在系统钥匙串中的引用键名。
pub const CRED_AI_TRANSLATOR_API_KEY: &str = "enrich.ai_translator_api_key";

/// 本地/远端侧车弹幕允许读取的最大字节数（16 MiB）。
const MAX_SIDECAR_DANMAKU_BYTES: u64 = 16 * 1024 * 1024;

/// 计算弹弹play 16 MiB 前缀 MD5 时的 VFS 单次分片大小（1 MiB）。
const VFS_HASH_CHUNK_BYTES: u64 = 1024 * 1024;

/// 内部 RPC 命令键：将下载或本地生成的字幕保存至影片同目录（兼容 `item_id == 0` 的远端直链、未入库本地文件与 BDMV 原盘）并生成确定性本地缓存。
pub const CMD_SUBTITLE_SAVE_SIDECAR: &str = "__fira_cmd__:subtitle:save_sidecar";

/// 内部 RPC 结果读取前缀：字幕侧车保存结果（读取即弹出）。
pub const CMD_RESULT_SUBTITLE_PREFIX: &str = "__fira_cmd_result__:subtitle:";

/// 内部 RPC 只读查询前缀：直连/媒体服务器/未入库条目的进度条缩略图预览帧（支持 Jellyfin 10.9+ `tiles.m3u8`、`<stem>.trickplay/`、`.bif` 与 `.vtt`）。
pub const QUERY_TRICKPLAY_DIRECT_PREFIX: &str = "__fira_query__:trickplay:direct:";

/// 缓存的已加载 Trickplay 句柄（避免高频拖拽进度条时每帧重查 SQLite）。
#[derive(Clone)]
pub(crate) enum CachedTrickplayHandle {
    /// 文件系统 VFS 句柄（本地 / SMB / WebDAV / NFS / SFTP / OpenList）。
    Vfs(Arc<dyn Vfs>),
    /// 媒体服务器直连 Trickplay（Jellyfin 10.9+ / Emby）。
    MediaServer {
        source_id: SourceId,
        remote_id: String,
    },
}

/// 缓存的直连 Trickplay 解析结果（支持 BIF / VFS 雪碧图 / Jellyfin 10.9+ 雪碧图网格）。
pub(crate) enum DirectTrickplayData {
    /// 文件系统 `.bif` 索引与已复用 VFS 句柄。
    Bif {
        vfs: Arc<dyn Vfs>,
        path: String,
        index: BifIndex,
    },
    /// 文件系统 `.vtt` 或 `<stem>.trickplay/` 目录雪碧图与已复用 VFS 句柄。
    VfsSprite {
        vfs: Arc<dyn Vfs>,
        path: String,
        sheet: TrickplaySheet,
        interval_ms: u64,
    },
    /// Jellyfin 10.9+ / Emby 服务端 Trickplay 瓦片网格。
    Jellyfin {
        token: String,
        insecure_tls: bool,
        cell_width: u32,
        cell_height: u32,
        cols: u32,
        rows: u32,
        interval_ms: u64,
        thumbnail_count: u32,
        tile_urls: Vec<String>,
    },
}

/// `__fira_query__:trickplay:direct:<json>` 入参。
#[derive(Debug, Clone, Deserialize)]
struct DirectTrickplayQuery {
    source_id: i64,
    remote_id: String,
    #[serde(default)]
    position_ms: u64,
}

/// `__fira_query__:trickplay:direct:<json>` 响应超集（同时兼容 Rust [`TrickplayFrame`] 与 Flutter `TrickplayPreviewFrame`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DirectTrickplayFrame {
    /// 来源类型：`"bif"` 或 `"sprite"`。
    pub kind: String,
    /// 该预览帧对应的实际时间戳（毫秒）。
    pub timestamp_ms: u64,
    /// 雪碧图模式下的可访问代理图片 URL（BIF 模式下为 `None`）。
    pub image_url: Option<String>,
    /// BIF 模式下的 Base64 JPEG 字节（雪碧图模式下为 `None`）。
    pub image_base64: Option<String>,
    /// 雪碧图裁剪起点 X（像素）。
    pub x: u32,
    /// 雪碧图裁剪起点 Y（像素）。
    pub y: u32,
    /// 雪碧图裁剪宽度（像素，兼容 `TrickplayFrame.w`）。
    pub w: u32,
    /// 雪碧图裁剪高度（像素，兼容 `TrickplayFrame.h`）。
    pub h: u32,
    /// 雪碧图裁剪宽度（像素，兼容 Flutter `width`）。
    pub width: u32,
    /// 雪碧图裁剪高度（像素，兼容 Flutter `height`）。
    pub height: u32,
    /// 帧序号（从 0 开始）。
    pub index: u32,
    /// 帧采样间隔（毫秒）。
    pub interval_ms: u64,
    /// 可选附加 HTTP 请求头（默认空数组，代理 URL 已在服务端注入凭据）。
    pub http_headers: Vec<(String, String)>,
}

/// 显式字幕侧车持久化请求（同时支持 `item_id > 0` 与未入库 `item_id == 0` 远端/本地/BDMV 目标）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct SaveSubtitleSidecarRequest {
    /// 可选 RPC 请求 ID（用于通过 `__fira_cmd_result__:subtitle:<req_id>` 读回 JSON 响应）。
    #[serde(default)]
    pub req_id: Option<String>,
    /// 已入库媒体条目 ID（`> 0` 时自动解析关联媒体源与路径，并立即写入 SQLite `media_stream`）。
    #[serde(default)]
    pub item_id: Option<i64>,
    /// 可选条目 UID（支持 `"remote:<source_id>:<rel_path>"` 免查库解析）。
    #[serde(default)]
    pub item_uid: Option<String>,
    /// 目标媒体源 ID（用于 `item_id == 0` 的远端文件浏览器直播 / 未入库文件）。
    #[serde(default, alias = "source_id")]
    pub save_next_to_source_id: Option<i64>,
    /// 目标视频源内相对路径（用于 `item_id == 0` 的远端文件浏览器直播 / BDMV）。
    #[serde(default, alias = "rel_path")]
    pub save_next_to_rel_path: Option<String>,
    /// 未入库本机视频文件或 BDMV 原盘绝对路径（`item_id == 0` 时直接写入视频同目录或 BDMV 光盘根目录）。
    #[serde(default)]
    pub local_video_path: Option<String>,
    /// 字幕语言标签（如 `zh-cn` / `zh-Hans` / `en`）。
    #[serde(default)]
    pub language: String,
    /// 字幕格式扩展名（如 `srt` / `ass` / `ssa` / `vtt`）。
    #[serde(default)]
    pub format: String,
    /// 字幕 UTF-8 文本内容（与 `content_base64` / `source_file_path` 三选一）。
    #[serde(default)]
    pub content_utf8: Option<String>,
    /// 字幕原始字节的 Base64 编码（用于保留 GBK/UTF-16 等原始字节交由核心统一转码）。
    #[serde(default)]
    pub content_base64: Option<String>,
    /// 已落盘的临时字幕文件路径（若未内联正文，则由核心安全读取并转码持久化）。
    #[serde(default)]
    pub source_file_path: Option<String>,
}

/// 字幕侧车保存结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SaveSubtitleSidecarOutcome {
    /// 可立即交给播放器挂载的本机绝对路径（本地源写侧车成功时为侧车路径，否则为确定性本机缓存路径）。
    pub saved_path: String,
    /// 写入影片目录成功时的侧车路径（本地绝对路径或 VFS 相对路径）；只读源或写失败时为 `None`。
    pub sidecar_path: Option<String>,
    /// 确定性本机字幕缓存路径（`data_dir/subtitles/<deterministic_key>.<lang>.<ext>`）。
    pub cache_path: String,
    /// 是否已立即注册/更新至 SQLite `media_stream`（`is_external = 1`）。
    pub registered_in_db: bool,
}

/// 在线字幕下载结果（含可选侧车保存路径）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OnlineSubtitleDownloadResult {
    /// 下载得到的原始字幕数据与元信息。
    pub subtitle: DownloadedSubtitle,
    /// 若请求了本地或侧车保存，返回落盘后的绝对路径或 VFS 相对路径。
    pub saved_path: Option<String>,
}

/// AI 双语字幕翻译请求参数。
#[derive(Debug, Clone)]
pub struct BilingualTranslationRequest {
    /// 源字幕全文（支持 SRT / WebVTT / ASS / SSA）。
    pub source_content: String,
    /// 可选字幕格式提示（为空时自动探测）。
    pub format_hint: Option<SubtitleFormat>,
    /// 当前播放器进度（毫秒），用于围绕播放位置优先调度翻译批次。
    pub focus_time_ms: u64,
    /// 双语排版输出模式。
    pub mode: BilingualMode,
    /// ASS 双语副样式标签选项。
    pub ass_options: AssBilingualOptions,
    /// OpenAI 兼容 / Ollama / HY-MT 翻译器配置（若 `api_key` 为空将自动回退读取钥匙串）。
    pub translator_config: SubtitleTranslatorConfig,
}

/// AI 双语字幕翻译返回结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BilingualTranslationOutcome {
    /// 翻译并按指定模式排版后的完整字幕全文。
    pub content: String,
    /// 识别或指定的字幕格式。
    pub format: SubtitleFormat,
    /// 对应 `subtitle_translation_cache` 的确定性缓存键。
    pub cache_key: TranslationCacheKey,
    /// 是否直接命中本地 SQLite 翻译缓存（`true` 表示零 LLM 网络调用）。
    pub from_cache: bool,
}

/// 弹幕拉取结果（本地侧车或在线弹弹play）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DanmakuFetchResult {
    /// 按出现时间升序排列的弹幕列表。
    pub comments: Vec<DanmakuComment>,
    /// 弹幕来源标识（如 `"sidecar_xml"`、`"sidecar_json"`、`"dandanplay"`、`"none"`）。
    pub source: String,
    /// 在线匹配命中的剧集 ID（本地侧车为 `None`）。
    pub matched_episode_id: Option<u64>,
    /// 建议弹幕时间偏移（秒）。
    pub shift_sec: f64,
}

/// NFO 侧车写回结果报告。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NfoWriteReport {
    /// 目标 `.nfo` 文件路径（本机绝对路径或远端 VFS 相对路径）。
    pub path: String,
    /// 写回结果（已写入或因已存在跳过）。
    pub outcome: NfoWriteOutcome,
}

/// 进度条缩略图预览单帧结果（`.bif` 直读 JPEG 字节，或 WebVTT 雪碧图裁剪坐标）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrickplayFrame {
    /// 来源类型：`"bif"` 或 `"sprite"`。
    pub kind: String,
    /// 该预览帧对应的实际时间戳（毫秒）。
    pub timestamp_ms: u64,
    /// BIF 模式下的单帧 JPEG 原始字节（雪碧图模式下为 `None`）。
    pub jpeg_bytes: Option<Vec<u8>>,
    /// 雪碧图模式下的可访问图片 URL（BIF 模式下为 `None`）。
    pub image_url: Option<String>,
    /// 雪碧图裁剪起点 X（像素）。
    pub x: u32,
    /// 雪碧图裁剪起点 Y（像素）。
    pub y: u32,
    /// 雪碧图裁剪宽度（像素）。
    pub w: u32,
    /// 雪碧图裁剪高度（像素）。
    pub h: u32,
}

/// 进度条缩略图预览侧车加载结果（PRD `PLY-09`：BIF 二进制索引或 WebVTT 雪碧图）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LoadedTrickplay {
    /// Roku / Jellyfin 标准 `.bif` 二进制索引（仅加载 64B 头与索引表，按需 Range 读取单帧 JPEG）。
    Bif {
        /// `.bif` 文件在源内的相对路径。
        path: String,
        /// 已解析的 BIF 帧索引表。
        index: BifIndex,
    },
    /// WebVTT / Jellyfin Trickplay 雪碧图时间表（`.vtt`）。
    WebVtt {
        /// `.vtt` 文件在源内的相对路径。
        path: String,
        /// 已解析的雪碧图裁剪条目表。
        sheet: TrickplaySheet,
    },
}

/// WebVTT Trickplay 侧车允许读取的最大字节数（4 MiB）。
const MAX_TRICKPLAY_VTT_BYTES: u64 = 4 * 1024 * 1024;

impl FiraCore {
    /// 写入或清除 OpenSubtitles API Key（持久化到系统钥匙串）。
    pub fn set_opensubtitles_api_key(&self, api_key: Option<&str>) -> Result<()> {
        self.set_credential_optional(CRED_OPENSUBTITLES_API_KEY, api_key)
    }

    /// 写入或清除弹弹play 开放平台凭据（持久化到系统钥匙串）。
    pub fn set_dandanplay_credentials(
        &self,
        app_id: Option<&str>,
        app_secret: Option<&str>,
    ) -> Result<()> {
        self.set_credential_optional(CRED_DANDANPLAY_APP_ID, app_id)?;
        self.set_credential_optional(CRED_DANDANPLAY_APP_SECRET, app_secret)
    }

    /// 写入或清除 AI 字幕翻译 API Key（持久化到系统钥匙串）。
    pub fn set_ai_translator_api_key(&self, api_key: Option<&str>) -> Result<()> {
        self.set_credential_optional(CRED_AI_TRANSLATOR_API_KEY, api_key)
    }

    fn set_credential_optional(&self, key: &str, value: Option<&str>) -> Result<()> {
        let store = self
            .credentials
            .as_ref()
            .ok_or_else(|| FiraError::invalid("credential store unavailable"))?;
        match value.map(str::trim).filter(|v| !v.is_empty()) {
            Some(secret) => store.set(key, secret),
            None => store.delete(key),
        }
    }

    fn read_credential(&self, key: &str) -> Option<String> {
        self.credentials
            .as_ref()
            .and_then(|s| s.get(key))
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty())
    }

    fn build_opensubtitles_client(&self) -> Result<OpenSubtitlesClient> {
        OpenSubtitlesClient::new(self.read_credential(CRED_OPENSUBTITLES_API_KEY))
    }

    /// 装配内置多源在线字幕聚合器：
    /// - `subtitlecat`（移植自 `aoxzh/jellyfin-plugin-hansub`，免 API Key）
    /// - `thunder`（迅雷字幕库，CID 哈希 + 关键词双模，免 API Key）
    /// - `shooter`（射手/SVPlayer 4 点 MD5 哈希匹配，免 API Key）
    /// - `opensubtitles`（仅当用户配置了 OpenSubtitles API Key 时启用，避免无密钥触发 HTTP 403）
    pub fn build_subtitle_hub(&self) -> Result<SubtitleSearchHub> {
        let mut hub = SubtitleSearchHub::new();
        if let Ok(subcat) = SubtitleCatClient::new() {
            hub.register(Arc::new(subcat));
        }
        if let Ok(thunder) = ThunderSubtitleClient::new() {
            hub.register(Arc::new(thunder));
        }
        if let Ok(shooter) = ShooterSubtitleClient::new() {
            hub.register(Arc::new(shooter));
        }
        if let Ok(os) = self.build_opensubtitles_client() {
            hub.register(Arc::new(os));
        }
        Ok(hub)
    }

    fn build_dandanplay_client(&self) -> Result<DandanplayClient> {
        let creds = match (
            self.read_credential(CRED_DANDANPLAY_APP_ID),
            self.read_credential(CRED_DANDANPLAY_APP_SECRET),
        ) {
            (Some(id), Some(secret)) => DandanplayCredentials::new(id, secret),
            _ => None,
        };
        DandanplayClient::new(creds)
    }

    /// 通过 `Vfs::read_range` 仅读取少量头尾/采样分片计算指定条目的多提供方文件哈希
    /// （OpenSubtitles 64 位哈希、迅雷 SHA-1 CID、射手 4 点 MD5），零整文件读取。
    pub async fn compute_item_subtitle_hashes(
        &self,
        item_id: MediaItemId,
    ) -> Result<(Option<String>, Option<String>, Option<String>)> {
        let detail = self.library.get_media_detail(item_id).await?;
        let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref())
        else {
            return Ok((None, None, None));
        };
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Ok((None, None, None));
        }

        let vfs = self.vfs_for_source(&source.config)?;
        let Some(vpath) = VfsPath::parse(rel_path) else {
            return Ok((None, None, None));
        };
        let file_size = if detail.file_size > 0 {
            detail.file_size
        } else {
            vfs.stat(&vpath).await.map(|m| m.size).unwrap_or(0)
        };
        if file_size == 0 {
            return Ok((None, None, None));
        }

        // 1. OpenSubtitles 64 位头尾哈希
        let os_hash = if let Ok(((head_off, head_len), (tail_off, tail_len))) =
            opensubtitles_hash_ranges(file_size)
        {
            match (
                vfs.read_range(&vpath, head_off..(head_off + head_len))
                    .await,
                vfs.read_range(&vpath, tail_off..(tail_off + tail_len))
                    .await,
            ) {
                (Ok(head), Ok(tail)) => compute_opensubtitles_hash(file_size, &head, &tail).ok(),
                _ => None,
            }
        } else {
            None
        };

        // 2. 迅雷 40 位 SHA-1 CID 哈希（最多 3×20 KiB）
        let thunder_cid = if let Ok(ranges) = thunder_cid_ranges(file_size) {
            let mut chunks = Vec::with_capacity(ranges.len());
            let mut ok = true;
            for (off, len) in ranges {
                match vfs.read_range(&vpath, off..(off + len)).await {
                    Ok(bytes) => chunks.push(bytes),
                    Err(_) => {
                        ok = false;
                        break;
                    }
                }
            }
            if ok {
                let slices: Vec<&[u8]> = chunks.iter().map(|b| b.as_ref()).collect();
                compute_thunder_cid(&slices).ok()
            } else {
                None
            }
        } else {
            None
        };

        // 3. 射手（SVPlayer）4 点 4 KiB MD5 哈希
        let shooter_hash = if let Ok(ranges) = shooter_hash_ranges(file_size) {
            let mut chunks = Vec::with_capacity(4);
            let mut ok = true;
            for (off, len) in ranges {
                match vfs.read_range(&vpath, off..(off + len)).await {
                    Ok(bytes) => chunks.push(bytes),
                    Err(_) => {
                        ok = false;
                        break;
                    }
                }
            }
            if ok && chunks.len() == 4 {
                let arr: [&[u8]; 4] = [
                    chunks[0].as_ref(),
                    chunks[1].as_ref(),
                    chunks[2].as_ref(),
                    chunks[3].as_ref(),
                ];
                Some(compute_shooter_hash(&arr))
            } else {
                None
            }
        } else {
            None
        };

        Ok((os_hash, thunder_cid, shooter_hash))
    }

    /// 通过 `Vfs::read_range` 仅读取头尾各 64 KiB 计算指定条目的 OpenSubtitles 64 位哈希（零整文件读取）。
    pub async fn compute_item_opensubtitles_hash(
        &self,
        item_id: MediaItemId,
    ) -> Result<Option<String>> {
        let (os_hash, _, _) = self.compute_item_subtitle_hashes(item_id).await?;
        Ok(os_hash)
    }

    async fn enrich_subtitle_query_from_item(
        &self,
        item_id: MediaItemId,
        query: &mut SubtitleSearchQuery,
    ) {
        if let Ok(detail) = self.library.get_media_detail(item_id).await {
            // 若为剧集单集，优先查父级剧集获取标准剧名与原名（避免把单集标题如 "Pilot" 当剧名）
            if detail.summary.kind == MediaKind::Episode {
                if let Some(parent_id) = detail.summary.parent_id {
                    if let Ok(parent) = self.library.get_media_detail(parent_id).await {
                        let series_detail = if parent.summary.kind == MediaKind::Season {
                            if let Some(grand_id) = parent.summary.parent_id {
                                self.library
                                    .get_media_detail(grand_id)
                                    .await
                                    .unwrap_or(parent)
                            } else {
                                parent
                            }
                        } else {
                            parent
                        };
                        if query.title.is_none() {
                            query.title = Some(series_detail.summary.title.clone());
                        }
                        if query.original_title.is_none() {
                            query.original_title = series_detail.summary.original_title.clone();
                        }
                        if query.year.is_none() {
                            query.year = series_detail.summary.year;
                        }
                    }
                }
            }

            if query.title.is_none() {
                query.title = Some(detail.summary.title.clone());
            }
            if query.original_title.is_none() {
                query.original_title = detail.summary.original_title.clone();
            }
            if query.year.is_none() {
                query.year = detail.summary.year;
            }
            if query.season.is_none() {
                query.season = detail.summary.season_no;
            }
            if query.episode.is_none() {
                query.episode = detail.summary.episode_no;
            }
            if query.file_size.is_none() && detail.file_size > 0 {
                query.file_size = Some(detail.file_size);
            }
            if query.file_name.is_none() {
                if let Some(rel) = detail.file_path.as_deref() {
                    let clean = sanitize_query_text(rel);
                    if !clean.is_empty() {
                        query.file_name = Some(clean);
                    }
                }
            }
            extract_uid_into_subtitle_query(&detail.summary.uid.0, query);
        }

        if query.file_hash.is_none() || query.thunder_cid.is_none() || query.shooter_hash.is_none()
        {
            if let Ok((os_hash, thunder_cid, shooter_hash)) =
                self.compute_item_subtitle_hashes(item_id).await
            {
                if query.file_hash.is_none() {
                    query.file_hash = os_hash;
                }
                if query.thunder_cid.is_none() {
                    query.thunder_cid = thunder_cid;
                }
                if query.shooter_hash.is_none() {
                    query.shooter_hash = shooter_hash;
                }
            }
        }
    }

    /// 在线搜索字幕（聚合 SubtitleCat / 迅雷 / 射手与可选 OpenSubtitles，单源故障自动隔离不返回 403）。
    pub async fn search_online_subtitles(
        &self,
        item_id: Option<MediaItemId>,
        query: SubtitleSearchQuery,
    ) -> Result<Vec<SubtitleSearchResult>> {
        let hub = self.build_subtitle_hub()?;
        self.search_online_subtitles_with_hub(item_id, query, &hub)
            .await
    }

    /// 使用指定 [`SubtitleSearchHub`] 检索在线字幕（便于代理端点与多源单测注入），并聚合已启用的 Subtitle 插件结果。
    pub async fn search_online_subtitles_with_hub(
        &self,
        item_id: Option<MediaItemId>,
        mut query: SubtitleSearchQuery,
        hub: &SubtitleSearchHub,
    ) -> Result<Vec<SubtitleSearchResult>> {
        if let Some(id) = item_id {
            self.enrich_subtitle_query_from_item(id, &mut query).await;
        }
        let hub_res = hub.search_all_resilient(&query).await;
        let plugin_hits = self.invoke_subtitle_plugins_search(&query).await;
        match hub_res {
            Ok(mut results) => {
                results.extend(plugin_hits);
                Ok(results)
            }
            Err(err) => {
                if plugin_hits.is_empty() {
                    Err(err)
                } else {
                    Ok(plugin_hits)
                }
            }
        }
    }

    /// 使用指定 [`OpenSubtitlesClient`] 检索在线字幕（便于代理端点与离线单测注入）。
    pub async fn search_online_subtitles_with_client(
        &self,
        item_id: Option<MediaItemId>,
        mut query: SubtitleSearchQuery,
        client: &OpenSubtitlesClient,
    ) -> Result<Vec<SubtitleSearchResult>> {
        if let Some(id) = item_id {
            self.enrich_subtitle_query_from_item(id, &mut query).await;
        }
        client.search(&query).await
    }

    /// 下载指定候选字幕（按 `result.provider` 自动路由至 SubtitleCat / 迅雷 / 射手 / OpenSubtitles）；
    /// 当 `save_next_to_item` 为 `Some(item_id)` 时优先保存到视频同目录侧车（只读源自动回落本地字幕缓存目录）。
    pub async fn download_online_subtitle(
        &self,
        result: &SubtitleSearchResult,
        save_next_to_item: Option<MediaItemId>,
    ) -> Result<OnlineSubtitleDownloadResult> {
        let hub = self.build_subtitle_hub()?;
        self.download_online_subtitle_with_hub(result, save_next_to_item, &hub)
            .await
    }

    /// 使用指定 [`SubtitleSearchHub`] 下载字幕并执行可选侧车保存（自动路由 `plugin:<id>` 插件源）。
    pub async fn download_online_subtitle_with_hub(
        &self,
        result: &SubtitleSearchResult,
        save_next_to_item: Option<MediaItemId>,
        hub: &SubtitleSearchHub,
    ) -> Result<OnlineSubtitleDownloadResult> {
        let subtitle = if result.provider.starts_with("plugin:") {
            self.invoke_subtitle_plugin_download(result).await?
        } else {
            hub.download(result).await?
        };
        let saved_path = if let Some(item_id) = save_next_to_item {
            Some(
                self.save_subtitle_sidecar_or_cache(item_id, &result.language, &subtitle)
                    .await?,
            )
        } else {
            None
        };
        Ok(OnlineSubtitleDownloadResult {
            subtitle,
            saved_path,
        })
    }

    /// 使用指定 [`OpenSubtitlesClient`] 下载字幕并执行可选侧车保存。
    pub async fn download_online_subtitle_with_client(
        &self,
        result: &SubtitleSearchResult,
        save_next_to_item: Option<MediaItemId>,
        client: &OpenSubtitlesClient,
    ) -> Result<OnlineSubtitleDownloadResult> {
        let subtitle = client.download(result).await?;
        let saved_path = if let Some(item_id) = save_next_to_item {
            Some(
                self.save_subtitle_sidecar_or_cache(item_id, &result.language, &subtitle)
                    .await?,
            )
        } else {
            None
        };
        Ok(OnlineSubtitleDownloadResult {
            subtitle,
            saved_path,
        })
    }

    async fn save_subtitle_sidecar_or_cache(
        &self,
        item_id: MediaItemId,
        lang: &str,
        subtitle: &DownloadedSubtitle,
    ) -> Result<String> {
        let ext = if subtitle.format.trim().is_empty() {
            "srt"
        } else {
            subtitle.format.trim()
        };
        let outcome = self
            .persist_subtitle_bytes(
                (item_id.0 > 0).then_some(item_id),
                None,
                None,
                None,
                None,
                lang,
                ext,
                &subtitle.content,
            )
            .await?;
        Ok(outcome.saved_path)
    }

    /// 将字幕持久化到影片同目录（或 BDMV 光盘根目录）与确定性本地缓存，支持 `item_id > 0` 与未入库 `item_id == 0` 目标。
    pub async fn save_subtitle_sidecar_for_target(
        &self,
        req: SaveSubtitleSidecarRequest,
    ) -> Result<SaveSubtitleSidecarOutcome> {
        let raw_bytes = if let Some(ref text) = req.content_utf8 {
            text.as_bytes().to_vec()
        } else if let Some(ref b64) = req.content_base64 {
            decode_base64_standard(b64)
                .ok_or_else(|| FiraError::invalid("invalid base64 subtitle payload"))?
        } else if let Some(ref src_path) = req.source_file_path {
            let path = Path::new(src_path.trim());
            let ext_ok = path
                .extension()
                .and_then(|e| e.to_str())
                .map(str::to_ascii_lowercase)
                .is_some_and(|e| {
                    fira_scanner::SUBTITLE_EXTENSIONS.contains(&e.as_str())
                        || matches!(e.as_str(), "lrc" | "smi" | "sami" | "txt")
                });
            if !ext_ok {
                return Err(FiraError::invalid(
                    "source_file_path must point to a supported subtitle file",
                ));
            }
            let meta = std::fs::metadata(path)?;
            if !meta.is_file() || meta.len() > MAX_SIDECAR_DANMAKU_BYTES {
                return Err(FiraError::invalid(
                    "source subtitle file is missing or exceeds 16 MiB limit",
                ));
            }
            std::fs::read(path)?
        } else {
            return Err(FiraError::invalid(
                "subtitle save request requires content_utf8, content_base64, or source_file_path",
            ));
        };

        let ext = sanitize_subtitle_ext(req.format.trim(), req.source_file_path.as_deref());
        let item_id = req.item_id.filter(|&id| id > 0).map(MediaItemId);
        let source_id = req
            .save_next_to_source_id
            .filter(|&id| id > 0)
            .map(fira_types::SourceId);
        let rel_path = req
            .save_next_to_rel_path
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let local_video_path = req
            .local_video_path
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());

        self.persist_subtitle_bytes(
            item_id,
            req.item_uid.as_deref(),
            source_id,
            rel_path,
            local_video_path,
            &req.language,
            &ext,
            &raw_bytes,
        )
        .await
    }

    pub(crate) async fn handle_subtitle_cmd(&self, key: &str, value: &str) -> Result<()> {
        match key {
            CMD_SUBTITLE_SAVE_SIDECAR => {
                let req: SaveSubtitleSidecarRequest = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid subtitle:save_sidecar json: {e}"))
                })?;
                let req_id = req.req_id.clone();
                let outcome = self.save_subtitle_sidecar_for_target(req).await?;
                let payload = serde_json::to_string(&outcome).map_err(|e| {
                    FiraError::internal(format!("encode subtitle save outcome: {e}"))
                })?;
                self.store_rpc_result(req_id.as_deref(), payload);
                Ok(())
            }
            _ => Err(FiraError::invalid(format!("unknown subtitle cmd: {key}"))),
        }
    }

    #[allow(clippy::too_many_arguments)]
    async fn persist_subtitle_bytes(
        &self,
        item_id: Option<MediaItemId>,
        item_uid: Option<&str>,
        explicit_source_id: Option<fira_types::SourceId>,
        explicit_rel_path: Option<&str>,
        local_video_path: Option<&str>,
        lang: &str,
        ext: &str,
        raw_content: &[u8],
    ) -> Result<SaveSubtitleSidecarOutcome> {
        let lang_suffix = sanitize_lang_suffix(lang);
        let clean_ext = sanitize_subtitle_ext(ext, None);
        let normalized_bytes = normalize_subtitle_bytes_for_disk(raw_content, &clean_ext);

        let mut target_source_id = explicit_source_id;
        let mut target_rel_path = explicit_rel_path.map(str::to_string);

        // 若调用方传入 `item_uid = "remote:<source_id>:<rel_path>"`，自动解出源与相对路径。
        if target_source_id.is_none() || target_rel_path.is_none() {
            if let Some(uid) = item_uid {
                if let Some((parsed_sid, parsed_rel)) = parse_remote_item_uid(uid) {
                    if target_source_id.is_none() {
                        target_source_id = Some(parsed_sid);
                    }
                    if target_rel_path.is_none() {
                        target_rel_path = Some(parsed_rel);
                    }
                }
            }
        }

        // 若有 `item_id > 0` 且尚未显式指定源/路径，从资料库解析其主文件位置。
        if let Some(id) = item_id {
            if target_source_id.is_none() || target_rel_path.is_none() {
                if let Ok(detail) = self.library.get_media_detail(id).await {
                    if target_source_id.is_none() {
                        target_source_id = detail.source_id;
                    }
                    if target_rel_path.is_none() {
                        target_rel_path = detail.file_path;
                    }
                }
            }
        }

        let cache_key = build_deterministic_subtitle_cache_key(
            item_id,
            item_uid,
            target_source_id,
            target_rel_path.as_deref(),
            local_video_path,
        );
        let sub_dir = self.data_dir.join("subtitles");
        std::fs::create_dir_all(&sub_dir)?;
        let cache_file_name = if lang_suffix.is_empty() {
            format!("{cache_key}.{clean_ext}")
        } else {
            format!("{cache_key}.{lang_suffix}.{clean_ext}")
        };
        let cache_target = sub_dir.join(&cache_file_name);
        let cache_path_str = cache_target.to_string_lossy().to_string();

        let mut sidecar_path: Option<String> = None;
        let mut local_sidecar_written: Option<String> = None;
        let mut registered_in_db = false;

        // 1. 尝试写入媒体源所属目录（本地源或可写远端 VFS）
        if let (Some(source_id), Some(rel_path)) = (target_source_id, target_rel_path.as_deref()) {
            let sidecar_rel = build_sidecar_rel_path(rel_path, &lang_suffix, &clean_ext);
            let validated_vpaths = VfsPath::parse(rel_path)
                .filter(|p| !p.is_root())
                .zip(VfsPath::parse(&sidecar_rel).filter(|p| !p.is_root()));
            if let Some((_, validated_sidecar_vpath)) = validated_vpaths {
                if let Ok(source) = self.library.get_source(source_id).await {
                    let safe_sidecar_rel = validated_sidecar_vpath.as_str().to_string();
                    let sidecar_file_name = safe_sidecar_rel
                        .rsplit('/')
                        .next()
                        .unwrap_or(&safe_sidecar_rel)
                        .to_string();
                    let stream_lang = (!lang_suffix.is_empty()).then(|| lang_suffix.clone());

                    if source.config.kind == SourceKind::Local {
                        if let Some(base) = source.config.addresses.first() {
                            let target =
                                PathBuf::from(crate::join_local_path(base, &safe_sidecar_rel));
                            if let Some(parent) = target.parent() {
                                if let Err(err) = std::fs::create_dir_all(parent) {
                                    tracing::warn!(
                                        target: "fira_core::subtitles",
                                        path = %target.display(),
                                        error = %err,
                                        "failed to create parent directory for local subtitle sidecar"
                                    );
                                }
                            }
                            match std::fs::write(&target, &normalized_bytes) {
                                Ok(()) => {
                                    let abs = target.to_string_lossy().to_string();
                                    sidecar_path = Some(abs.clone());
                                    local_sidecar_written = Some(abs);
                                    if let Some(id) = item_id {
                                        match self
                                            .library
                                            .upsert_external_subtitle_stream(
                                                id,
                                                source_id,
                                                rel_path,
                                                &safe_sidecar_rel,
                                                &clean_ext,
                                                stream_lang.clone(),
                                                Some(sidecar_file_name.clone()),
                                            )
                                            .await
                                        {
                                            Ok(_) => registered_in_db = true,
                                            Err(err) => {
                                                tracing::warn!(
                                                    target: "fira_core::subtitles",
                                                    item_id = id.0,
                                                    path = %safe_sidecar_rel,
                                                    error = %err,
                                                    "failed to register saved local sidecar subtitle in media_stream"
                                                );
                                            }
                                        }
                                    }
                                }
                                Err(err) => {
                                    tracing::warn!(
                                        target: "fira_core::subtitles",
                                        path = %target.display(),
                                        error = %err,
                                        "failed to write local subtitle sidecar; falling back to local cache"
                                    );
                                }
                            }
                        }
                    } else if source.config.kind.is_filesystem() {
                        match self.vfs_for_source(&source.config) {
                            Ok(vfs) => {
                                if vfs.capabilities().writable {
                                    match vfs
                                        .write_atomic(
                                            &validated_sidecar_vpath,
                                            Bytes::copy_from_slice(&normalized_bytes),
                                        )
                                        .await
                                    {
                                        Ok(()) => {
                                            sidecar_path = Some(safe_sidecar_rel.clone());
                                            if let Some(id) = item_id {
                                                match self
                                                    .library
                                                    .upsert_external_subtitle_stream(
                                                        id,
                                                        source_id,
                                                        rel_path,
                                                        &safe_sidecar_rel,
                                                        &clean_ext,
                                                        stream_lang,
                                                        Some(sidecar_file_name),
                                                    )
                                                    .await
                                                {
                                                    Ok(_) => registered_in_db = true,
                                                    Err(err) => {
                                                        tracing::warn!(
                                                            target: "fira_core::subtitles",
                                                            item_id = id.0,
                                                            path = %safe_sidecar_rel,
                                                            error = %err,
                                                            "failed to register remote VFS sidecar subtitle in media_stream"
                                                        );
                                                    }
                                                }
                                            }
                                        }
                                        Err(err) => {
                                            tracing::warn!(
                                                target: "fira_core::subtitles",
                                                source_id = source_id.0,
                                                path = %safe_sidecar_rel,
                                                error = %fira_vfs::redact_url_credentials(&err.to_string()),
                                                "failed to persist subtitle sidecar to remote VFS; using deterministic local cache"
                                            );
                                        }
                                    }
                                } else {
                                    tracing::debug!(
                                        target: "fira_core::subtitles",
                                        source_id = source_id.0,
                                        kind = ?source.config.kind,
                                        path = %safe_sidecar_rel,
                                        "source VFS is read-only; persisting subtitle to deterministic local cache"
                                    );
                                }
                            }
                            Err(err) => {
                                tracing::warn!(
                                    target: "fira_core::subtitles",
                                    source_id = source_id.0,
                                    error = %fira_vfs::redact_url_credentials(&err.to_string()),
                                    "failed to open VFS for subtitle sidecar save; using local cache"
                                );
                            }
                        }
                    }
                }
            } else {
                tracing::warn!(
                    target: "fira_core::subtitles",
                    source_id = source_id.0,
                    rel_path = %rel_path,
                    "rejected unsafe or traversal subtitle sidecar path; falling back to deterministic local cache"
                );
            }
        } else if let Some(local_vid) = local_video_path {
            // 未入库本机文件或 BDMV 光盘目录：直接将侧车字幕写入影片同目录或 BDMV 根目录
            if let Some(target) =
                build_local_sidecar_path(Path::new(local_vid), &lang_suffix, &clean_ext)
            {
                if let Some(parent) = target.parent() {
                    let _ = std::fs::create_dir_all(parent);
                }
                match std::fs::write(&target, &normalized_bytes) {
                    Ok(()) => {
                        let abs = target.to_string_lossy().to_string();
                        sidecar_path = Some(abs.clone());
                        local_sidecar_written = Some(abs);
                    }
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_core::subtitles",
                            path = %target.display(),
                            error = %err,
                            "failed to write sidecar next to unindexed local video; falling back to local cache"
                        );
                    }
                }
            }
        }

        // 2. 始终同步维护确定性本机应用字幕缓存（服务只读源、远端 VFS 即时挂载及跨重开兜底）
        std::fs::write(&cache_target, &normalized_bytes)?;

        let saved_path = local_sidecar_written.unwrap_or_else(|| cache_path_str.clone());
        Ok(SaveSubtitleSidecarOutcome {
            saved_path,
            sidecar_path,
            cache_path: cache_path_str,
            registered_in_db,
        })
    }

    /// 从任意文件系统源读取外挂字幕文件并自动解码非 UTF-8 编码（UTF-16LE/BE BOM、GB18030/GBK、Shift-JIS 等）。
    pub async fn read_subtitle_text_from_vfs(
        &self,
        source_id: fira_types::SourceId,
        rel_path: &str,
    ) -> Result<String> {
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "subtitle VFS read requires a filesystem source",
            ));
        }
        let vpath = VfsPath::parse(rel_path)
            .ok_or_else(|| FiraError::invalid("invalid subtitle relative path"))?;
        let vfs = self.vfs_for_source(&source.config)?;
        let meta = vfs.stat(&vpath).await?;
        if meta.kind != fira_vfs::EntryKind::File {
            return Err(FiraError::not_found("subtitle path is not a file"));
        }
        if meta.size > MAX_SIDECAR_DANMAKU_BYTES {
            return Err(FiraError::invalid("subtitle file exceeds 16 MiB limit"));
        }
        let bytes = vfs.read_range(&vpath, 0..meta.size).await?;
        Ok(decode_subtitle_bytes(&bytes))
    }

    /// AI 双语字幕翻译（优先查询 SQLite `subtitle_translation_cache`，未命中则围绕当前播放时间优先分批翻译并永久缓存）。
    pub async fn translate_subtitle_bilingual(
        &self,
        request: BilingualTranslationRequest,
    ) -> Result<BilingualTranslationOutcome> {
        let mut cfg = request.translator_config;
        if cfg
            .api_key
            .as_deref()
            .map(str::trim)
            .unwrap_or("")
            .is_empty()
        {
            cfg.api_key = self.read_credential(CRED_AI_TRANSLATOR_API_KEY);
        }

        let format = request
            .format_hint
            .unwrap_or_else(|| SubtitleFormat::detect(&request.source_content, None));
        let translator = SubtitleTranslator::new(cfg)?;
        let provider_id = translator.provider_cache_id();
        let cache_key = compute_translation_cache_key(
            &request.source_content,
            &translator.config().target_lang,
            &provider_id,
            request.mode,
        );

        if let Some(hit) = self
            .library
            .get_cached_subtitle_translation(
                &cache_key.source_hash,
                &cache_key.target_lang,
                Some(&cache_key.provider),
            )
            .await?
        {
            return Ok(BilingualTranslationOutcome {
                content: hit.content,
                format,
                cache_key,
                from_cache: true,
            });
        }

        let doc = SubtitleDocument::parse(&request.source_content, Some(format))?;
        let rendered = translator
            .translate_document(
                &doc,
                request.focus_time_ms,
                request.mode,
                &request.ass_options,
            )
            .await?;

        self.library
            .put_cached_subtitle_translation(
                &cache_key.source_hash,
                &cache_key.target_lang,
                &cache_key.provider,
                &rendered,
            )
            .await?;

        Ok(BilingualTranslationOutcome {
            content: rendered,
            format,
            cache_key,
            from_cache: false,
        })
    }

    /// 为指定影片拉取弹幕：优先加载视频同目录侧车 `.xml`/`.json`，未命中且 `allow_online == true`
    /// 时经 `Vfs::read_range` 计算前 16 MiB MD5 并调用弹弹play 匹配拉取。
    pub async fn fetch_danmaku_for_item(
        &self,
        item_id: MediaItemId,
        allow_online: bool,
    ) -> Result<DanmakuFetchResult> {
        let client = self.build_dandanplay_client()?;
        self.fetch_danmaku_for_item_with_client(item_id, allow_online, &client)
            .await
    }

    /// 使用指定 [`DandanplayClient`] 拉取弹幕（便于离线单测与代理端点注入）。
    pub async fn fetch_danmaku_for_item_with_client(
        &self,
        item_id: MediaItemId,
        allow_online: bool,
        client: &DandanplayClient,
    ) -> Result<DanmakuFetchResult> {
        let detail = self.library.get_media_detail(item_id).await?;

        // 1. 优先检查本地 / VFS 视频同目录同名 `.xml` / `.json` 侧车弹幕
        if let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref()) {
            if let Ok(source) = self.library.get_source(source_id).await {
                if source.config.kind.is_filesystem() {
                    if let Some((ext, raw)) = self
                        .try_read_sidecar_danmaku(&source.config, rel_path)
                        .await
                    {
                        if let Ok(comments) = parse_danmaku_auto(&raw, Some(ext)) {
                            if !comments.is_empty() {
                                return Ok(DanmakuFetchResult {
                                    comments,
                                    source: format!("sidecar_{ext}"),
                                    matched_episode_id: None,
                                    shift_sec: 0.0,
                                });
                            }
                        }
                    }
                }
            }
        }

        if !allow_online {
            return Ok(DanmakuFetchResult {
                comments: Vec::new(),
                source: "none".to_string(),
                matched_episode_id: None,
                shift_sec: 0.0,
            });
        }

        let file_name = detail
            .file_path
            .as_deref()
            .and_then(|p| p.rsplit(['/', '\\']).next())
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&detail.summary.title)
            .to_string();

        if !client.is_enabled() {
            if let Some(plugin_res) = self
                .invoke_danmaku_plugins(
                    &detail.summary.title,
                    &file_name,
                    detail.summary.episode_no,
                    None,
                )
                .await
            {
                return Ok(plugin_res);
            }
            return Ok(DanmakuFetchResult {
                comments: Vec::new(),
                source: "none".to_string(),
                matched_episode_id: None,
                shift_sec: 0.0,
            });
        }

        // 2. 在线弹弹play：通过 Vfs::read_range 计算前 16 MiB MD5 哈希（不下载整片）
        let file_hash = self
            .compute_item_dandanplay_hash(&detail)
            .await
            .ok()
            .flatten();

        let match_query = DanmakuMatchQuery {
            file_name: file_name.clone(),
            file_hash: file_hash.clone(),
            file_size: (detail.file_size > 0).then_some(detail.file_size),
            video_duration_sec: (detail.summary.duration_ms > 0)
                .then_some(detail.summary.duration_ms / 1000),
            match_mode: None,
        };

        let mut matches = client.match_episode(&match_query).await.unwrap_or_default();
        if matches.is_empty() {
            let ep_hint = detail.summary.episode_no.map(|n| n.to_string());
            matches = client
                .search_episodes(&detail.summary.title, ep_hint.as_deref())
                .await
                .unwrap_or_default();
        }

        let Some(best) = matches.into_iter().next() else {
            if let Some(plugin_res) = self
                .invoke_danmaku_plugins(
                    &detail.summary.title,
                    &file_name,
                    detail.summary.episode_no,
                    file_hash.as_deref(),
                )
                .await
            {
                return Ok(plugin_res);
            }
            return Ok(DanmakuFetchResult {
                comments: Vec::new(),
                source: "none".to_string(),
                matched_episode_id: None,
                shift_sec: 0.0,
            });
        };

        let comments = client.fetch_comments(best.episode_id, true).await?;
        Ok(DanmakuFetchResult {
            comments,
            source: client.provider_id().to_string(),
            matched_episode_id: Some(best.episode_id),
            shift_sec: best.shift_sec,
        })
    }

    async fn try_read_sidecar_danmaku(
        &self,
        config: &fira_types::SourceConfig,
        rel_path: &str,
    ) -> Option<(&'static str, String)> {
        let stem_rel = strip_extension_rel(rel_path);
        for ext in ["xml", "json"] {
            let candidate_rel = format!("{stem_rel}.{ext}");
            if config.kind == SourceKind::Local {
                if let Some(base) = config.addresses.first() {
                    let full = PathBuf::from(crate::join_local_path(base, &candidate_rel));
                    if let Ok(meta) = std::fs::metadata(&full) {
                        if meta.is_file()
                            && meta.len() > 0
                            && meta.len() <= MAX_SIDECAR_DANMAKU_BYTES
                        {
                            if let Ok(bytes) = std::fs::read(&full) {
                                return Some((ext, decode_subtitle_bytes(&bytes)));
                            }
                        }
                    }
                }
            } else if let (Ok(vfs), Some(vpath)) =
                (self.vfs_for_source(config), VfsPath::parse(&candidate_rel))
            {
                if let Ok(meta) = vfs.stat(&vpath).await {
                    if meta.kind == fira_vfs::EntryKind::File
                        && meta.size > 0
                        && meta.size <= MAX_SIDECAR_DANMAKU_BYTES
                    {
                        if let Ok(bytes) = vfs.read_range(&vpath, 0..meta.size).await {
                            let raw = decode_subtitle_bytes(&bytes);
                            return Some((ext, raw));
                        }
                    }
                }
            }
        }
        None
    }

    async fn compute_item_dandanplay_hash(
        &self,
        detail: &fira_library::MediaItemDetail,
    ) -> Result<Option<String>> {
        let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref())
        else {
            return Ok(None);
        };
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Ok(None);
        }
        let vfs = self.vfs_for_source(&source.config)?;
        let Some(vpath) = VfsPath::parse(rel_path) else {
            return Ok(None);
        };
        let file_size = if detail.file_size > 0 {
            detail.file_size
        } else {
            vfs.stat(&vpath).await.map(|m| m.size).unwrap_or(0)
        };
        if file_size == 0 {
            return Ok(None);
        }

        let target_len = file_size.min(DANDANPLAY_HASH_WINDOW_BYTES as u64);
        let mut buf = Vec::with_capacity(target_len as usize);
        let mut offset = 0u64;
        while offset < target_len {
            let end = (offset + VFS_HASH_CHUNK_BYTES).min(target_len);
            let chunk = vfs.read_range(&vpath, offset..end).await?;
            if chunk.is_empty() {
                break;
            }
            buf.extend_from_slice(&chunk);
            offset = offset.saturating_add(chunk.len() as u64);
        }
        if buf.is_empty() {
            return Ok(None);
        }
        Ok(Some(compute_dandanplay_file_hash(&buf)))
    }

    /// 显式写回标准 Kodi / Jellyfin / TinyMediaManager `.nfo` 侧车文件（`overwrite == false` 时绝不覆写已有 `.nfo`）。
    ///
    /// 自动回填数据库中的外部 ID、类型、演职员与海报信息，并针对以下目录结构精准定位目标路径：
    /// - 剧集位于 `Show/Season 01/S01E01.mkv` 等分季目录时，`tvshow.nfo` 写回至剧集根目录 `Show/tvshow.nfo`；
    /// - 蓝光 BDMV 目录条目（`Disc/BDMV/index.bdmv`）写回至光盘根目录 `Disc/movie.nfo`。
    pub async fn write_nfo_for_item(
        &self,
        item_id: MediaItemId,
        overwrite: bool,
    ) -> Result<NfoWriteReport> {
        let detail = self.library.get_media_detail(item_id).await?;
        let mut doc = build_nfo_document(&detail.summary);
        if let Ok((tmdb_id, imdb_id, bangumi_id)) =
            self.library.get_item_external_ids(item_id).await
        {
            if doc.tmdb_id.is_none() {
                doc.tmdb_id = tmdb_id;
            }
            if doc.imdb_id.is_none() {
                doc.imdb_id = imdb_id;
            }
            if doc.bangumi_id.is_none() {
                doc.bangumi_id = bangumi_id;
            }
        }
        if let Ok(genres) = self.library.list_item_genres(item_id).await {
            doc.genres = genres;
        }
        if let Ok(credits) = self.library.list_item_credits(item_id).await {
            for credit in credits {
                match credit.role {
                    fira_library::CreditRole::Director => doc.directors.push(credit.name),
                    fira_library::CreditRole::Writer => doc.writers.push(credit.name),
                    fira_library::CreditRole::Studio => doc.studios.push(credit.name),
                    fira_library::CreditRole::Actor => doc.actors.push(fira_scanner::NfoActor {
                        name: credit.name,
                        role: credit.character_name,
                        order: Some(credit.position),
                        thumb: credit.profile_image_path,
                    }),
                    fira_library::CreditRole::Producer | fira_library::CreditRole::Crew => {}
                }
            }
        }
        let xml = render_nfo(&doc)?;

        // 剧集主条目自身可能未直接挂 file_path，优先从第一集推导剧集目录
        let (source_id, rel_path, is_series_dir) =
            if let (Some(sid), Some(rp)) = (detail.source_id, detail.file_path.clone()) {
                (sid, rp, detail.summary.kind == MediaKind::Series)
            } else if detail.summary.kind == MediaKind::Series {
                let first_ep = detail.episodes.first().ok_or_else(|| {
                    FiraError::not_found("series has no episode to locate NFO folder")
                })?;
                let ep_detail = self.library.get_media_detail(first_ep.id).await?;
                let sid = ep_detail
                    .source_id
                    .ok_or_else(|| FiraError::not_found("series episode has no linked source"))?;
                let rp = ep_detail
                    .file_path
                    .ok_or_else(|| FiraError::not_found("series episode has no file path"))?;
                (sid, rp, true)
            } else {
                return Err(FiraError::not_found(
                    "media item has no linked source file for NFO writeback",
                ));
            };

        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "NFO sidecar writeback is only supported on filesystem sources",
            ));
        }

        let target_rel = resolve_nfo_target_rel_path(&rel_path, is_series_dir);

        if source.config.kind == SourceKind::Local {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full = PathBuf::from(crate::join_local_path(base, &target_rel));
            let outcome = write_nfo_atomic(&full, &xml, overwrite)?;
            return Ok(NfoWriteReport {
                path: full.to_string_lossy().to_string(),
                outcome,
            });
        }

        let vfs = self.vfs_for_source(&source.config)?;
        let vpath = VfsPath::parse(&target_rel)
            .ok_or_else(|| FiraError::invalid("invalid target NFO VFS path"))?;
        let outcome = write_nfo_vfs(vfs.as_ref(), &vpath, &xml, overwrite).await?;
        Ok(NfoWriteReport {
            path: target_rel,
            outcome,
        })
    }

    /// 读取指定条目的有效跳过区间（按 PRD 优先级 `manual > chapter > jellyfin/emby > season_propagated` 解析）。
    pub async fn get_intro_segments_for_item(
        &self,
        item_id: MediaItemId,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let detail = self.library.get_media_detail(item_id).await?;
        self.library
            .resolve_effective_intro_segments(&detail.summary.uid.0)
            .await
    }

    /// 从视频内封章节列表智能识别 OP/ED/前情提要/下集预告并持久化到 `intro_segment` 表。
    pub async fn detect_and_store_chapter_intros(
        &self,
        item_id: MediaItemId,
        chapters: &[ChapterMark],
        total_duration_ms: Option<u64>,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let detail = self.library.get_media_detail(item_id).await?;
        let duration = total_duration_ms.unwrap_or(detail.summary.duration_ms);
        let detected = detect_intro_segments(chapters, duration);

        let mut stored = Vec::with_capacity(detected.len());
        for seg in detected {
            let rec = self
                .library
                .upsert_intro_segment(IntroSegmentInput {
                    item_stable_id: detail.summary.uid.0.clone(),
                    kind: seg.kind,
                    start_ms: seg.start_ms,
                    end_ms: seg.end_ms,
                    source: SOURCE_CHAPTER.to_string(),
                    confidence: seg.confidence,
                })
                .await?;
            stored.push(rec);
        }
        Ok(stored)
    }

    /// 手动标记单条跳过区间（`source = "manual"`，最高优先级）。
    pub async fn save_manual_intro_segment(
        &self,
        item_id: MediaItemId,
        kind: IntroSegmentKind,
        start_ms: u64,
        end_ms: u64,
    ) -> Result<IntroSegmentRecord> {
        let detail = self.library.get_media_detail(item_id).await?;
        self.library
            .upsert_intro_segment(IntroSegmentInput {
                item_stable_id: detail.summary.uid.0,
                kind,
                start_ms,
                end_ms,
                source: SOURCE_MANUAL.to_string(),
                confidence: 1.0,
            })
            .await
    }

    /// 将当前单集手动标记的 OP/ED 保存并传播应用到同剧集同季的所有兄弟单集。
    pub async fn apply_season_intro_segment(
        &self,
        item_id: MediaItemId,
        kind: IntroSegmentKind,
        start_ms: u64,
        end_ms: u64,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let detail = self.library.get_media_detail(item_id).await?;
        self.library
            .apply_season_intro_segments(&detail.summary.uid.0, kind, start_ms, end_ms)
            .await
    }

    /// 若条目来自 Jellyfin / Emby 媒体服务器，拉取远端 `MediaSegments` 并持久化到本机 `intro_segment` 表。
    pub async fn sync_server_intro_segments(
        &self,
        item_id: MediaItemId,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let detail = self.library.get_media_detail(item_id).await?;
        let (Some(source_id), Some(remote_item_id)) =
            (detail.source_id, detail.file_path.as_deref())
        else {
            return Ok(Vec::new());
        };
        let source = self.library.get_source(source_id).await?;
        if !matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            return Ok(Vec::new());
        }
        let base_url = crate::media_server::server_base_url_for_network(
            &source.config,
            self.is_network_away(),
        )?;
        let token = self
            .resolve_password(&source.config, None)
            .filter(|t| !t.trim().is_empty())
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing media server credential"))?;

        let segments = crate::media_server::jellyfin_fetch_media_segments_with_tls(
            source.config.kind,
            &base_url,
            &token,
            remote_item_id,
            source.config.allow_insecure_tls(),
        )
        .await?;

        let mut stored = Vec::with_capacity(segments.len());
        for seg in segments {
            let rec = self
                .library
                .upsert_intro_segment(IntroSegmentInput {
                    item_stable_id: detail.summary.uid.0.clone(),
                    kind: seg.kind,
                    start_ms: seg.start_ms,
                    end_ms: seg.end_ms,
                    source: seg.source,
                    confidence: seg.confidence,
                })
                .await?;
            stored.push(rec);
        }
        Ok(stored)
    }

    /// 懒加载章节 OP/ED 识别：若该条目尚未有任何 `intro_segment` 记录且来自文件系统源，
    /// 仅按 Range 探测容器头部章节并在识别出 OP/ED/前情提要/下集预告时写入数据库。
    pub async fn ensure_chapter_intros_detected(
        &self,
        item_id: MediaItemId,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let detail = self.library.get_media_detail(item_id).await?;
        let existing = self
            .library
            .resolve_effective_intro_segments(&detail.summary.uid.0)
            .await
            .unwrap_or_default();
        if !existing.is_empty() {
            return Ok(existing);
        }
        let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref())
        else {
            return Ok(Vec::new());
        };
        if crate::is_strm_path(rel_path)
            || rel_path.to_ascii_lowercase().ends_with(".iso")
            || crate::bluray::is_bdmv_descriptor_path(rel_path)
        {
            return Ok(Vec::new());
        }
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Ok(Vec::new());
        }
        let vfs = self.vfs_for_source(&source.config)?;
        let Some(vpath) = VfsPath::parse(rel_path) else {
            return Ok(Vec::new());
        };
        let size_hint = (detail.file_size > 0).then_some(detail.file_size);
        let probe = match tokio::time::timeout(
            std::time::Duration::from_secs(6),
            fira_media_probe::probe_vfs(vfs.as_ref(), &vpath, size_hint),
        )
        .await
        {
            Ok(Ok(info)) => info,
            _ => return Ok(Vec::new()),
        };
        if probe.chapters.is_empty() {
            return Ok(Vec::new());
        }
        let total_dur = if probe.duration_ms > 0 {
            Some(probe.duration_ms)
        } else if detail.summary.duration_ms > 0 {
            Some(detail.summary.duration_ms)
        } else {
            None
        };
        self.detect_and_store_chapter_intros(item_id, &probe.chapters, total_dur)
            .await
    }

    /// 播放解析时非阻塞后台触发章节 OP/ED 懒识别（仅在 `intro_segment` 为空时执行，绝不阻塞起播）。
    pub(crate) fn spawn_lazy_chapter_intro_detection(&self, item_id: MediaItemId) {
        let core = self.clone();
        tokio::spawn(async move {
            let _ = core.ensure_chapter_intros_detected(item_id).await;
        });
    }

    /// 检查并加载视频同目录的进度条缩略图预览侧车（`.bif` 优先，其次 `.trickplay.vtt` / `.vtt` 与 `<stem>.trickplay/` 目录，PRD `PLY-09`）。
    ///
    /// - 对于 `.bif` 文件仅经 `Vfs::read_range` 读取 64 字节头部 + 索引表，绝不下载整片缩略图载荷；
    /// - 未找到侧车或文件不属于文件系统源时返回 `Ok(None)`。
    pub async fn load_trickplay_for_item(
        &self,
        item_id: MediaItemId,
    ) -> Result<Option<LoadedTrickplay>> {
        let (loaded, _handle) = self.load_trickplay_for_item_with_handle(item_id).await?;
        Ok(loaded)
    }

    async fn load_trickplay_for_item_with_handle(
        &self,
        item_id: MediaItemId,
    ) -> Result<(Option<LoadedTrickplay>, Option<CachedTrickplayHandle>)> {
        let detail = self.library.get_media_detail(item_id).await?;
        let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref())
        else {
            return Ok((None, None));
        };
        let source = self.library.get_source(source_id).await?;
        if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            return Ok((
                None,
                Some(CachedTrickplayHandle::MediaServer {
                    source_id,
                    remote_id: rel_path.to_string(),
                }),
            ));
        }
        if !source.config.kind.is_filesystem() {
            return Ok((None, None));
        }

        let vfs = self.vfs_for_source(&source.config)?;
        let loaded = load_vfs_trickplay_for_rel_path(vfs.as_ref(), rel_path).await?;
        let handle = loaded
            .as_ref()
            .map(|_| CachedTrickplayHandle::Vfs(vfs.clone()));
        Ok((loaded, handle))
    }

    /// 配合 [`Self::load_trickplay_for_item`] 按需通过 `Vfs::read_range` 读取 `.bif` 中指定时间点的单帧 JPEG 字节。
    pub async fn read_trickplay_bif_frame(
        &self,
        item_id: MediaItemId,
        bif_rel_path: &str,
        index: &BifIndex,
        timestamp_ms: u64,
    ) -> Result<Option<Vec<u8>>> {
        let vpath = VfsPath::parse(bif_rel_path)
            .ok_or_else(|| FiraError::invalid("invalid trickplay BIF relative path"))?;
        // 优先复用内存缓存中的 VFS 句柄，彻底消除拖拽进度条时的逐帧 SQLite 查询。
        let cached_vfs =
            self.trickplay_vfs_cache
                .read()
                .ok()
                .and_then(|map| match map.get(&item_id) {
                    Some(CachedTrickplayHandle::Vfs(v)) => Some(v.clone()),
                    _ => None,
                });
        let vfs = match cached_vfs {
            Some(v) => v,
            None => {
                let detail = self.library.get_media_detail(item_id).await?;
                let Some(source_id) = detail.source_id else {
                    return Ok(None);
                };
                let source = self.library.get_source(source_id).await?;
                if !source.config.kind.is_filesystem() {
                    return Ok(None);
                }
                let v = self.vfs_for_source(&source.config)?;
                if let Ok(mut map) = self.trickplay_vfs_cache.write() {
                    if map.len() >= 64 {
                        map.clear();
                    }
                    map.insert(item_id, CachedTrickplayHandle::Vfs(v.clone()));
                }
                v
            }
        };
        let frame = read_bif_jpeg_at_vfs(vfs.as_ref(), &vpath, index, timestamp_ms).await?;
        Ok(frame.map(|b| b.to_vec()))
    }

    /// 获取指定影片在播放进度 `position_ms` 处的进度条悬停预览帧（内存缓存 `.bif` 索引/VFS 句柄、`<stem>.trickplay/` 与 Jellyfin 10.9+ 雪碧图）。
    ///
    /// - 命中 `.bif` 时直接复用内存缓存的 VFS 句柄经 `Vfs::read_range` 读取单帧 JPEG 字节（零逐帧 SQLite 查询）；
    /// - 命中 `.trickplay.vtt` / `.vtt` / `<stem>.trickplay/` 时通过独立图片令牌池签发雪碧图 `image_url` 及裁剪坐标 `(x, y, w, h)`；
    /// - 命中已入库 Jellyfin / Emby 源条目时自动查询 Jellyfin 10.9+ Trickplay 并代理瓦片图片；
    /// - 无可用预览时记忆负缓存并返回 `Ok(None)`，避免高频悬停重复探测 NAS 或媒体服务器。
    pub async fn get_trickplay_frame_for_item(
        &self,
        item_id: MediaItemId,
        position_ms: u64,
    ) -> Result<Option<TrickplayFrame>> {
        // 先检查是否已缓存为媒体服务器（Jellyfin/Emby）条目。
        let cached_handle = self
            .trickplay_vfs_cache
            .read()
            .ok()
            .and_then(|map| map.get(&item_id).cloned());
        if let Some(CachedTrickplayHandle::MediaServer {
            source_id,
            remote_id,
        }) = cached_handle.as_ref()
        {
            return self
                .get_direct_trickplay_frame_as_legacy(*source_id, remote_id, position_ms)
                .await;
        }

        let cached = self
            .trickplay_cache
            .read()
            .ok()
            .and_then(|map| map.get(&item_id).cloned());

        let (loaded, handle) = match cached {
            Some(entry) => (entry, cached_handle),
            None => {
                let (fetched, fetched_handle) =
                    self.load_trickplay_for_item_with_handle(item_id).await?;
                let fetched_arc = fetched.map(Arc::new);
                if let Some(h) = fetched_handle.clone() {
                    if let Ok(mut map) = self.trickplay_vfs_cache.write() {
                        if map.len() >= 64 {
                            map.clear();
                        }
                        map.insert(item_id, h);
                    }
                }
                if matches!(
                    fetched_handle,
                    Some(CachedTrickplayHandle::MediaServer { .. })
                ) {
                    if let Some(CachedTrickplayHandle::MediaServer {
                        source_id,
                        remote_id,
                    }) = fetched_handle
                    {
                        return self
                            .get_direct_trickplay_frame_as_legacy(
                                source_id,
                                &remote_id,
                                position_ms,
                            )
                            .await;
                    }
                }
                if let Ok(mut map) = self.trickplay_cache.write() {
                    if map.len() >= 64 {
                        map.clear();
                    }
                    map.insert(item_id, fetched_arc.clone());
                }
                (fetched_arc, fetched_handle)
            }
        };

        let Some(loaded) = loaded else {
            return Ok(None);
        };

        match loaded.as_ref() {
            LoadedTrickplay::Bif { path, index } => {
                let Some(entry) = index.lookup_frame_at(position_ms) else {
                    return Ok(None);
                };
                let bytes_opt = match handle {
                    Some(CachedTrickplayHandle::Vfs(vfs)) => {
                        let vpath = VfsPath::parse(path).ok_or_else(|| {
                            FiraError::invalid("invalid trickplay BIF relative path")
                        })?;
                        read_bif_jpeg_at_vfs(vfs.as_ref(), &vpath, index, position_ms)
                            .await?
                            .map(|b| b.to_vec())
                    }
                    _ => {
                        self.read_trickplay_bif_frame(item_id, path, index, position_ms)
                            .await?
                    }
                };
                let Some(bytes) = bytes_opt else {
                    return Ok(None);
                };
                Ok(Some(TrickplayFrame {
                    kind: "bif".to_string(),
                    timestamp_ms: entry.timestamp_ms,
                    jpeg_bytes: Some(bytes),
                    image_url: None,
                    x: 0,
                    y: 0,
                    w: 0,
                    h: 0,
                }))
            }
            LoadedTrickplay::WebVtt { path, sheet } => {
                let Some(cue) = sheet.lookup_sprite_at(position_ms) else {
                    return Ok(None);
                };
                let image_url = if cue.image_path.starts_with("http://")
                    || cue.image_path.starts_with("https://")
                {
                    cue.image_path.clone()
                } else {
                    let cache_key = (item_id, cue.image_path.clone());
                    let existing_url = self
                        .trickplay_sprite_urls
                        .read()
                        .ok()
                        .and_then(|m| m.get(&cache_key).cloned())
                        .filter(|u| self.proxy.is_token_live(u));
                    if let Some(url) = existing_url {
                        url
                    } else {
                        let vfs = match handle {
                            Some(CachedTrickplayHandle::Vfs(v)) => v,
                            _ => {
                                let detail = self.library.get_media_detail(item_id).await?;
                                let Some(source_id) = detail.source_id else {
                                    return Ok(None);
                                };
                                let source = self.library.get_source(source_id).await?;
                                self.vfs_for_source(&source.config)?
                            }
                        };
                        let rel = parent_dir_join_rel(path, &cue.image_path);
                        let vpath = VfsPath::parse(&rel)
                            .ok_or_else(|| FiraError::invalid("invalid trickplay sprite path"))?;
                        let url = self.proxy.register_vfs_image(vfs, vpath).await?;
                        if let Ok(mut map) = self.trickplay_sprite_urls.write() {
                            if map.len() >= 128 {
                                map.clear();
                            }
                            map.insert(cache_key, url.clone());
                        }
                        url
                    }
                };
                Ok(Some(TrickplayFrame {
                    kind: "sprite".to_string(),
                    timestamp_ms: cue.start_ms,
                    jpeg_bytes: None,
                    image_url: Some(image_url),
                    x: cue.x,
                    y: cue.y,
                    w: cue.width,
                    h: cue.height,
                }))
            }
        }
    }

    async fn get_direct_trickplay_frame_as_legacy(
        &self,
        source_id: SourceId,
        remote_id: &str,
        position_ms: u64,
    ) -> Result<Option<TrickplayFrame>> {
        let Some(frame) = self
            .get_direct_trickplay_frame(source_id, remote_id, position_ms)
            .await?
        else {
            return Ok(None);
        };
        let jpeg_bytes = frame
            .image_base64
            .as_deref()
            .and_then(decode_base64_standard);
        Ok(Some(TrickplayFrame {
            kind: frame.kind,
            timestamp_ms: frame.timestamp_ms,
            jpeg_bytes,
            image_url: frame.image_url,
            x: frame.x,
            y: frame.y,
            w: frame.w,
            h: frame.h,
        }))
    }

    /// 经 `get_setting` 分发 `__fira_query__:trickplay:direct:<json>`。
    pub(crate) async fn try_handle_trickplay_direct_query(
        &self,
        key: &str,
    ) -> Result<Option<String>> {
        let Some(raw_json) = key.strip_prefix(QUERY_TRICKPLAY_DIRECT_PREFIX) else {
            return Ok(None);
        };
        let req: DirectTrickplayQuery = serde_json::from_str(raw_json.trim())
            .map_err(|e| FiraError::invalid(format!("invalid trickplay:direct query json: {e}")))?;
        if req.source_id <= 0 || req.remote_id.trim().is_empty() {
            return Ok(Some("null".to_string()));
        }
        let frame = self
            .get_direct_trickplay_frame(
                SourceId(req.source_id),
                req.remote_id.trim(),
                req.position_ms,
            )
            .await?;
        match frame {
            Some(f) => {
                let encoded = serde_json::to_string(&f)
                    .map_err(|e| FiraError::internal(format!("encode direct trickplay: {e}")))?;
                Ok(Some(encoded))
            }
            None => Ok(Some("null".to_string())),
        }
    }

    /// 为直连媒体服务器条目（Jellyfin 10.9+ / Emby）或未入库文件系统文件获取进度条预览帧。
    pub async fn get_direct_trickplay_frame(
        &self,
        source_id: SourceId,
        remote_id: &str,
        position_ms: u64,
    ) -> Result<Option<DirectTrickplayFrame>> {
        let cache_key = (source_id, remote_id.to_string());
        let cached = self
            .direct_trickplay_cache
            .read()
            .ok()
            .and_then(|map| map.get(&cache_key).cloned());

        let loaded = match cached {
            Some(entry) => entry,
            None => {
                let fetched = self
                    .load_direct_trickplay(source_id, remote_id)
                    .await?
                    .map(Arc::new);
                if let Ok(mut map) = self.direct_trickplay_cache.write() {
                    if map.len() >= 64 {
                        map.clear();
                    }
                    map.insert(cache_key.clone(), fetched.clone());
                }
                fetched
            }
        };

        let Some(data) = loaded else {
            return Ok(None);
        };

        match data.as_ref() {
            DirectTrickplayData::Bif { vfs, path, index } => {
                let Some(entry) = index.lookup_frame_at(position_ms) else {
                    return Ok(None);
                };
                let vpath = VfsPath::parse(path)
                    .ok_or_else(|| FiraError::invalid("invalid trickplay BIF relative path"))?;
                let Some(bytes) =
                    read_bif_jpeg_at_vfs(vfs.as_ref(), &vpath, index, position_ms).await?
                else {
                    return Ok(None);
                };
                let interval_ms = u64::from(index.header.timestamp_multiplier_ms.max(1));
                let frame_idx = (entry.timestamp_ms / interval_ms) as u32;
                Ok(Some(DirectTrickplayFrame {
                    kind: "bif".to_string(),
                    timestamp_ms: entry.timestamp_ms,
                    image_url: None,
                    image_base64: Some(encode_base64_standard(&bytes)),
                    x: 0,
                    y: 0,
                    w: 0,
                    h: 0,
                    width: 0,
                    height: 0,
                    index: frame_idx,
                    interval_ms,
                    http_headers: Vec::new(),
                }))
            }
            DirectTrickplayData::VfsSprite {
                vfs,
                path,
                sheet,
                interval_ms,
            } => {
                let Some(cue) = sheet.lookup_sprite_at(position_ms) else {
                    return Ok(None);
                };
                let image_url = if cue.image_path.starts_with("http://")
                    || cue.image_path.starts_with("https://")
                {
                    cue.image_path.clone()
                } else {
                    let rel = parent_dir_join_rel(path, &cue.image_path);
                    let tile_key = format!("vfs:{}:{rel}", source_id.0);
                    let existing = self
                        .direct_trickplay_tile_urls
                        .read()
                        .ok()
                        .and_then(|m| m.get(&tile_key).cloned())
                        .filter(|u| self.proxy.is_token_live(u));
                    if let Some(url) = existing {
                        url
                    } else {
                        let vpath = VfsPath::parse(&rel)
                            .ok_or_else(|| FiraError::invalid("invalid trickplay sprite path"))?;
                        let url = self.proxy.register_vfs_image(vfs.clone(), vpath).await?;
                        if let Ok(mut map) = self.direct_trickplay_tile_urls.write() {
                            if map.len() >= 256 {
                                map.clear();
                            }
                            map.insert(tile_key, url.clone());
                        }
                        url
                    }
                };
                let idx = cue.start_ms.checked_div(*interval_ms).unwrap_or(0) as u32;
                Ok(Some(DirectTrickplayFrame {
                    kind: "sprite".to_string(),
                    timestamp_ms: cue.start_ms,
                    image_url: Some(image_url),
                    image_base64: None,
                    x: cue.x,
                    y: cue.y,
                    w: cue.width,
                    h: cue.height,
                    width: cue.width,
                    height: cue.height,
                    index: idx,
                    interval_ms: *interval_ms,
                    http_headers: Vec::new(),
                }))
            }
            DirectTrickplayData::Jellyfin {
                token,
                insecure_tls,
                cell_width,
                cell_height,
                cols,
                rows,
                interval_ms,
                thumbnail_count,
                tile_urls,
            } => {
                let eff_interval = (*interval_ms).max(1);
                let per_tile = cols.saturating_mul(*rows).max(1);
                let raw_index = (position_ms / eff_interval) as u32;
                let max_index = if *thumbnail_count > 0 {
                    thumbnail_count.saturating_sub(1)
                } else {
                    (tile_urls.len() as u32)
                        .saturating_mul(per_tile)
                        .saturating_sub(1)
                };
                let frame_index = raw_index.min(max_index);
                let tile_idx = (frame_index / per_tile) as usize;
                let Some(upstream_tile_url) = tile_urls.get(tile_idx) else {
                    return Ok(None);
                };
                let in_tile = frame_index % per_tile;
                let col = in_tile % (*cols).max(1);
                let row = in_tile / (*cols).max(1);
                let x = col.saturating_mul(*cell_width);
                let y = row.saturating_mul(*cell_height);
                let tile_key = format!("jf:{}:{remote_id}:{tile_idx}", source_id.0);
                let proxied_url = {
                    let existing = self
                        .direct_trickplay_tile_urls
                        .read()
                        .ok()
                        .and_then(|m| m.get(&tile_key).cloned())
                        .filter(|u| self.proxy.is_token_live(u));
                    if let Some(u) = existing {
                        u
                    } else {
                        let headers = vec![
                            ("X-Emby-Token".to_string(), token.clone()),
                            ("X-MediaBrowser-Token".to_string(), token.clone()),
                        ];
                        let u = self
                            .proxy
                            .register_upstream_image_with_tls(
                                upstream_tile_url.clone(),
                                headers,
                                Some(format!("trickplay_{tile_idx}.jpg")),
                                *insecure_tls,
                            )
                            .await?;
                        if let Ok(mut map) = self.direct_trickplay_tile_urls.write() {
                            if map.len() >= 256 {
                                map.clear();
                            }
                            map.insert(tile_key, u.clone());
                        }
                        u
                    }
                };
                Ok(Some(DirectTrickplayFrame {
                    kind: "sprite".to_string(),
                    timestamp_ms: u64::from(frame_index).saturating_mul(eff_interval),
                    image_url: Some(proxied_url),
                    image_base64: None,
                    x,
                    y,
                    w: *cell_width,
                    h: *cell_height,
                    width: *cell_width,
                    height: *cell_height,
                    index: frame_index,
                    interval_ms: eff_interval,
                    http_headers: Vec::new(),
                }))
            }
        }
    }

    async fn load_direct_trickplay(
        &self,
        source_id: SourceId,
        remote_id: &str,
    ) -> Result<Option<DirectTrickplayData>> {
        let source = match self.library.get_source(source_id).await {
            Ok(s) => s,
            Err(_) => return Ok(None),
        };
        if source.config.kind.is_filesystem() {
            let vfs = self.vfs_for_source(&source.config)?;
            let Some(loaded) = load_vfs_trickplay_for_rel_path(vfs.as_ref(), remote_id).await?
            else {
                return Ok(None);
            };
            return Ok(Some(match loaded {
                LoadedTrickplay::Bif { path, index } => {
                    DirectTrickplayData::Bif { vfs, path, index }
                }
                LoadedTrickplay::WebVtt { path, sheet } => {
                    let interval_ms = infer_sheet_interval_ms(&sheet);
                    DirectTrickplayData::VfsSprite {
                        vfs,
                        path,
                        sheet,
                        interval_ms,
                    }
                }
            }));
        }
        if !matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            return Ok(None);
        }
        let base_url = crate::media_server::server_base_url_for_network(
            &source.config,
            self.is_network_away(),
        )?;
        let Some(token) = self
            .resolve_password(&source.config, None)
            .filter(|t| !t.trim().is_empty())
        else {
            return Ok(None);
        };
        let insecure_tls = source.config.allow_insecure_tls();
        load_jellyfin_trickplay_data(&base_url, &token, remote_id, insecure_tls).await
    }
}

async fn load_vfs_trickplay_for_rel_path(
    vfs: &dyn Vfs,
    rel_path: &str,
) -> Result<Option<LoadedTrickplay>> {
    let stem_rel = strip_extension_rel(rel_path);

    // 1. 优先尝试同目录 `<stem>.bif`（仅读头 + 索引）
    let bif_rel = format!("{stem_rel}.bif");
    if let Some(vpath) = VfsPath::parse(&bif_rel) {
        if let Ok(meta) = vfs.stat(&vpath).await {
            if meta.kind == fira_vfs::EntryKind::File && meta.size >= 64 {
                let index = read_bif_index_vfs(vfs, &vpath).await?;
                return Ok(Some(LoadedTrickplay::Bif {
                    path: bif_rel,
                    index,
                }));
            }
        }
    }

    // 2. 回退尝试 `<stem>.trickplay.vtt` 或 `<stem>.vtt`（仅保留含 `#xywh=` 雪碧图坐标的清单）
    for suffix in ["trickplay.vtt", "vtt"] {
        let vtt_rel = format!("{stem_rel}.{suffix}");
        if let Some(sheet) = try_read_vtt_trickplay(vfs, &vtt_rel).await {
            return Ok(Some(LoadedTrickplay::WebVtt {
                path: vtt_rel,
                sheet,
            }));
        }
    }

    // 3. 回退尝试 `<stem>.trickplay/` 目录（支持 `.bif`、`.vtt` 及 Jellyfin `<width> - <cols>x<rows>/*.jpg` 瓦片目录）
    let folder_rel = format!("{stem_rel}.trickplay");
    if let Some(folder_vpath) = VfsPath::parse(&folder_rel) {
        if let Ok(meta) = vfs.stat(&folder_vpath).await {
            if meta.kind == fira_vfs::EntryKind::Dir {
                if let Some(loaded) = load_trickplay_folder_vfs(vfs, &folder_rel).await? {
                    return Ok(Some(loaded));
                }
            }
        }
    }

    Ok(None)
}

async fn try_read_vtt_trickplay(vfs: &dyn Vfs, vtt_rel: &str) -> Option<TrickplaySheet> {
    let vpath = VfsPath::parse(vtt_rel)?;
    let meta = vfs.stat(&vpath).await.ok()?;
    if meta.kind != fira_vfs::EntryKind::File
        || meta.size == 0
        || meta.size > MAX_TRICKPLAY_VTT_BYTES
    {
        return None;
    }
    let bytes = vfs.read_range(&vpath, 0..meta.size).await.ok()?;
    let text = decode_subtitle_bytes(&bytes);
    let sheet = parse_trickplay_vtt(&text).ok()?;
    (!sheet.cues.is_empty()).then_some(sheet)
}

async fn load_trickplay_folder_vfs(
    vfs: &dyn Vfs,
    folder_rel: &str,
) -> Result<Option<LoadedTrickplay>> {
    let Some(folder_vpath) = VfsPath::parse(folder_rel) else {
        return Ok(None);
    };
    let entries = match vfs.list_dir(&folder_vpath).await {
        Ok(list) => list,
        Err(_) => return Ok(None),
    };

    // 3a. `<stem>.trickplay/*.bif`
    for e in &entries {
        let Some(name) = e.path.file_name() else {
            continue;
        };
        if e.meta.kind == fira_vfs::EntryKind::File
            && e.meta.size >= 64
            && name.to_ascii_lowercase().ends_with(".bif")
        {
            let rel = format!("{folder_rel}/{name}");
            if let Some(vpath) = VfsPath::parse(&rel) {
                if let Ok(index) = read_bif_index_vfs(vfs, &vpath).await {
                    return Ok(Some(LoadedTrickplay::Bif { path: rel, index }));
                }
            }
        }
    }

    // 3b. `<stem>.trickplay/*.vtt`
    for e in &entries {
        let Some(name) = e.path.file_name() else {
            continue;
        };
        if e.meta.kind == fira_vfs::EntryKind::File && name.to_ascii_lowercase().ends_with(".vtt") {
            let rel = format!("{folder_rel}/{name}");
            if let Some(sheet) = try_read_vtt_trickplay(vfs, &rel).await {
                return Ok(Some(LoadedTrickplay::WebVtt { path: rel, sheet }));
            }
        }
    }

    // 3c. `<stem>.trickplay/<width> - <cols>x<rows>/*.jpg`（Jellyfin 10.9+ 本地落盘目录结构）
    let mut candidates: Vec<(String, u32, u32, u32)> = Vec::new();
    for e in &entries {
        let Some(name) = e.path.file_name() else {
            continue;
        };
        if e.meta.kind == fira_vfs::EntryKind::Dir {
            if let Some((width, cols, rows)) = parse_trickplay_folder_spec(name) {
                candidates.push((name.to_string(), width, cols, rows));
            }
        }
    }
    candidates.sort_by_key(|(_, width, _, _)| width.abs_diff(320));

    for (dir_name, width, cols, rows) in candidates {
        let sub_rel = format!("{folder_rel}/{dir_name}");
        let Some(sub_vpath) = VfsPath::parse(&sub_rel) else {
            continue;
        };
        let Ok(sub_entries) = vfs.list_dir(&sub_vpath).await else {
            continue;
        };
        let mut tile_files: Vec<(u64, String, u64)> = sub_entries
            .into_iter()
            .filter_map(|e| {
                let name = e.path.file_name()?.to_string();
                if e.meta.kind != fira_vfs::EntryKind::File || !is_trickplay_tile_image(&name) {
                    return None;
                }
                let stem_num = Path::new(&name)
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .and_then(|s| s.parse::<u64>().ok())
                    .unwrap_or(u64::MAX);
                Some((stem_num, name, e.meta.size))
            })
            .collect();
        tile_files.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        if tile_files.is_empty() {
            continue;
        }

        // 读取首张瓦片头部以推导精确单元格尺寸（若无法解析则按 16:9 回退）。
        let (cell_w, cell_h) = {
            let first_rel = format!("{sub_rel}/{}", tile_files[0].1);
            let probed = if let Some(fp) = VfsPath::parse(&first_rel) {
                let head_len = tile_files[0].2.min(65_536);
                if head_len >= 16 {
                    vfs.read_range(&fp, 0..head_len)
                        .await
                        .ok()
                        .and_then(|b| parse_image_dimensions(&b))
                } else {
                    None
                }
            } else {
                None
            };
            match probed {
                Some((img_w, img_h)) if img_w >= cols && img_h >= rows => {
                    ((img_w / cols).max(1), (img_h / rows).max(1))
                }
                _ => (width, (width.saturating_mul(9) / 16).max(1)),
            }
        };

        const DEFAULT_INTERVAL_MS: u64 = 10_000;
        let mut cues = Vec::new();
        let mut frame_idx = 0u64;
        for (_, file_name, _) in tile_files {
            for r in 0..rows {
                for c in 0..cols {
                    let start_ms = frame_idx.saturating_mul(DEFAULT_INTERVAL_MS);
                    let end_ms = start_ms.saturating_add(DEFAULT_INTERVAL_MS);
                    cues.push(TrickplaySpriteCue {
                        start_ms,
                        end_ms,
                        image_path: file_name.clone(),
                        x: c.saturating_mul(cell_w),
                        y: r.saturating_mul(cell_h),
                        width: cell_w,
                        height: cell_h,
                    });
                    frame_idx += 1;
                }
            }
        }
        if !cues.is_empty() {
            return Ok(Some(LoadedTrickplay::WebVtt {
                path: format!("{sub_rel}/tiles.vtt"),
                sheet: TrickplaySheet { cues },
            }));
        }
    }

    Ok(None)
}

/// 解析 Jellyfin `<stem>.trickplay/` 子目录命名规范（例如 `"320 - 10x10"` -> `(320, 10, 10)`）。
fn parse_trickplay_folder_spec(name: &str) -> Option<(u32, u32, u32)> {
    let (left, right) = name.split_once('-')?;
    let width = left
        .trim()
        .split(['x', 'X'])
        .next()?
        .trim()
        .parse::<u32>()
        .ok()
        .filter(|&w| (32..=3840).contains(&w))?;
    let (c_str, r_str) = right.trim().split_once(['x', 'X'])?;
    let cols = c_str
        .trim()
        .parse::<u32>()
        .ok()
        .filter(|&v| (1..=64).contains(&v))?;
    let rows = r_str
        .trim()
        .parse::<u32>()
        .ok()
        .filter(|&v| (1..=64).contains(&v))?;
    Some((width, cols, rows))
}

fn is_trickplay_tile_image(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    lower.ends_with(".jpg")
        || lower.ends_with(".jpeg")
        || lower.ends_with(".webp")
        || lower.ends_with(".png")
}

fn parse_image_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    // PNG: 8-byte signature + IHDR chunk (width @ 16..20, height @ 20..24)
    if bytes.len() >= 24 && &bytes[0..8] == b"\x89PNG\r\n\x1a\n" {
        let w = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
        let h = u32::from_be_bytes([bytes[20], bytes[21], bytes[22], bytes[23]]);
        if w > 0 && h > 0 {
            return Some((w, h));
        }
    }
    // JPEG: scan SOF0/SOF1/SOF2 markers (0xFF 0xC0..=0xC2)
    if bytes.len() >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8 {
        let mut i = 2usize;
        while i + 9 <= bytes.len() {
            if bytes[i] != 0xFF {
                i += 1;
                continue;
            }
            while i < bytes.len() && bytes[i] == 0xFF {
                i += 1;
            }
            if i >= bytes.len() {
                break;
            }
            let marker = bytes[i];
            i += 1;
            if marker == 0xD9 || marker == 0xDA {
                break;
            }
            if i + 2 > bytes.len() {
                break;
            }
            let seg_len = u16::from_be_bytes([bytes[i], bytes[i + 1]]) as usize;
            if seg_len < 2 || i + seg_len > bytes.len() {
                break;
            }
            if matches!(marker, 0xC0..=0xC2) && seg_len >= 7 {
                let h = u32::from(u16::from_be_bytes([bytes[i + 3], bytes[i + 4]]));
                let w = u32::from(u16::from_be_bytes([bytes[i + 5], bytes[i + 6]]));
                if w > 0 && h > 0 {
                    return Some((w, h));
                }
            }
            i += seg_len;
        }
    }
    None
}

fn infer_sheet_interval_ms(sheet: &TrickplaySheet) -> u64 {
    if let Some(first) = sheet.cues.first() {
        let span = first.end_ms.saturating_sub(first.start_ms);
        if span > 0 {
            return span;
        }
    }
    if sheet.cues.len() >= 2 {
        let delta = sheet.cues[1]
            .start_ms
            .saturating_sub(sheet.cues[0].start_ms);
        if delta > 0 {
            return delta;
        }
    }
    10_000
}

#[derive(Debug, Deserialize)]
struct JellyfinTrickplayInfoJson {
    #[serde(rename = "Width", default)]
    width: u32,
    #[serde(rename = "Height", default)]
    height: u32,
    #[serde(rename = "TileWidth", default)]
    tile_width: u32,
    #[serde(rename = "TileHeight", default)]
    tile_height: u32,
    #[serde(rename = "ThumbnailCount", default)]
    thumbnail_count: u32,
    #[serde(rename = "Interval", default)]
    interval: u64,
}

async fn load_jellyfin_trickplay_data(
    base_url: &str,
    token: &str,
    remote_id: &str,
    insecure_tls: bool,
) -> Result<Option<DirectTrickplayData>> {
    let mut builder = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(10))
        .connect_timeout(std::time::Duration::from_secs(5));
    if insecure_tls {
        builder = builder.danger_accept_invalid_certs(true);
    }
    let client = builder
        .build()
        .map_err(|e| FiraError::internal(format!("trickplay http client: {e}")))?;

    let base = base_url.trim().trim_end_matches('/');
    let mut meta_candidate: Option<(Option<String>, u32, JellyfinTrickplayInfoJson)> = None;

    // 1. 先尝试 `GET /Items?Ids={id}&Fields=Trickplay` 获取官方 Trickplay 元数据（含可用宽度与参数）
    let items_url = format!("{base}/Items?Ids={remote_id}&Fields=Trickplay");
    if let Ok(resp) = client
        .get(&items_url)
        .header("X-Emby-Token", token)
        .header("X-MediaBrowser-Token", token)
        .send()
        .await
    {
        if resp.status().is_success() {
            if let Ok(json) = resp.json::<serde_json::Value>().await {
                if let Some(trickplay_obj) = json
                    .get("Items")
                    .and_then(|v| v.as_array())
                    .and_then(|arr| arr.first())
                    .and_then(|item| item.get("Trickplay"))
                    .and_then(|t| t.as_object())
                {
                    let mut best: Option<(Option<String>, u32, JellyfinTrickplayInfoJson)> = None;
                    for (msid, widths_val) in trickplay_obj {
                        let Some(widths_map) = widths_val.as_object() else {
                            continue;
                        };
                        for (w_key, info_val) in widths_map {
                            let Ok(info) = serde_json::from_value::<JellyfinTrickplayInfoJson>(
                                info_val.clone(),
                            ) else {
                                continue;
                            };
                            let w = if info.width > 0 {
                                info.width
                            } else {
                                w_key.parse::<u32>().unwrap_or(0)
                            };
                            if w == 0 {
                                continue;
                            }
                            let better = match &best {
                                None => true,
                                Some((_, prev_w, _)) => w.abs_diff(320) < prev_w.abs_diff(320),
                            };
                            if better {
                                best = Some((Some(msid.clone()), w, info));
                            }
                        }
                    }
                    meta_candidate = best;
                }
            }
        }
    }

    // 2. 尝试拉取 Jellyfin 10.9+ `GET /Videos/{id}/Trickplay/{w}/tiles.m3u8`
    let probe_widths: Vec<u32> = if let Some((_, w, _)) = &meta_candidate {
        vec![*w]
    } else {
        vec![320, 480, 240]
    };

    for width in probe_widths {
        let m3u8_url = match &meta_candidate {
            Some((Some(msid), _, _)) if !msid.is_empty() => {
                format!(
                    "{base}/Videos/{remote_id}/Trickplay/{width}/tiles.m3u8?mediaSourceId={msid}"
                )
            }
            _ => format!("{base}/Videos/{remote_id}/Trickplay/{width}/tiles.m3u8"),
        };
        if let Ok(resp) = client
            .get(&m3u8_url)
            .header("X-Emby-Token", token)
            .header("X-MediaBrowser-Token", token)
            .send()
            .await
        {
            if resp.status().is_success() {
                if let Ok(text) = resp.text().await {
                    if let Some(parsed) = parse_jellyfin_trickplay_m3u8(&text, &m3u8_url, width) {
                        let (mut cw, mut ch, mut cols, mut rows, mut interval_ms, mut thumb_count) = (
                            parsed.cell_width,
                            parsed.cell_height,
                            parsed.cols,
                            parsed.rows,
                            parsed.interval_ms,
                            parsed.thumbnail_count,
                        );
                        if let Some((_, _, ref info)) = meta_candidate {
                            if info.width > 0 {
                                cw = info.width;
                            }
                            if info.height > 0 {
                                ch = info.height;
                            }
                            if info.tile_width > 0 {
                                cols = info.tile_width;
                            }
                            if info.tile_height > 0 {
                                rows = info.tile_height;
                            }
                            if info.interval > 0 {
                                interval_ms = info.interval;
                            }
                            if info.thumbnail_count > 0 {
                                thumb_count = info.thumbnail_count;
                            }
                        }
                        return Ok(Some(DirectTrickplayData::Jellyfin {
                            token: token.to_string(),
                            insecure_tls,
                            cell_width: cw,
                            cell_height: ch,
                            cols,
                            rows,
                            interval_ms,
                            thumbnail_count: thumb_count,
                            tile_urls: parsed.tile_urls,
                        }));
                    }
                }
            }
        }
    }

    // 3. 若 `Fields=Trickplay` 已提供完整网格信息但服务端未暴露 `tiles.m3u8`，按标准 `/Videos/{id}/Trickplay/{w}/{idx}.jpg` 合成瓦片清单
    if let Some((msid_opt, width, info)) = meta_candidate {
        let cols = info.tile_width.max(1);
        let rows = info.tile_height.max(1);
        let cell_width = info.width.max(width).max(1);
        let cell_height = if info.height > 0 {
            info.height
        } else {
            (cell_width.saturating_mul(9) / 16).max(1)
        };
        let interval_ms = if info.interval > 0 {
            info.interval
        } else {
            10_000
        };
        let per_tile = cols.saturating_mul(rows).max(1);
        let thumb_count = info.thumbnail_count;
        if thumb_count > 0 {
            let tile_count = thumb_count.div_ceil(per_tile).min(512);
            let mut tile_urls = Vec::with_capacity(tile_count as usize);
            for idx in 0..tile_count {
                let u = match msid_opt.as_deref() {
                    Some(msid) if !msid.is_empty() => format!(
                        "{base}/Videos/{remote_id}/Trickplay/{width}/{idx}.jpg?mediaSourceId={msid}"
                    ),
                    _ => format!("{base}/Videos/{remote_id}/Trickplay/{width}/{idx}.jpg"),
                };
                tile_urls.push(u);
            }
            return Ok(Some(DirectTrickplayData::Jellyfin {
                token: token.to_string(),
                insecure_tls,
                cell_width,
                cell_height,
                cols,
                rows,
                interval_ms,
                thumbnail_count: thumb_count,
                tile_urls,
            }));
        }
    }

    Ok(None)
}

struct ParsedJellyfinM3u8 {
    cell_width: u32,
    cell_height: u32,
    cols: u32,
    rows: u32,
    interval_ms: u64,
    thumbnail_count: u32,
    tile_urls: Vec<String>,
}

fn parse_jellyfin_trickplay_m3u8(
    text: &str,
    playlist_url: &str,
    fallback_width: u32,
) -> Option<ParsedJellyfinM3u8> {
    let base = reqwest::Url::parse(playlist_url).ok()?;
    let mut cell_width = fallback_width.max(1);
    let mut cell_height = (cell_width.saturating_mul(9) / 16).max(1);
    let mut cols = 10u32;
    let mut rows = 10u32;
    let mut interval_ms = 10_000u64;
    let mut tile_urls = Vec::new();

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(rest) = line.strip_prefix("#EXT-X-TILES:") {
            for attr in rest.split(',') {
                let Some((k, v)) = attr.split_once('=') else {
                    continue;
                };
                let k = k.trim();
                let v = v.trim();
                if k.eq_ignore_ascii_case("RESOLUTION") {
                    if let Some((ws, hs)) = v.split_once(['x', 'X']) {
                        if let (Ok(w), Ok(h)) = (ws.parse::<u32>(), hs.parse::<u32>()) {
                            if w > 0 && h > 0 {
                                cell_width = w;
                                cell_height = h;
                            }
                        }
                    }
                } else if k.eq_ignore_ascii_case("LAYOUT") {
                    if let Some((cs, rs)) = v.split_once(['x', 'X']) {
                        if let (Ok(c), Ok(r)) = (cs.parse::<u32>(), rs.parse::<u32>()) {
                            if c > 0 && r > 0 {
                                cols = c;
                                rows = r;
                            }
                        }
                    }
                } else if k.eq_ignore_ascii_case("DURATION") {
                    if let Ok(secs) = v.parse::<f64>() {
                        if secs.is_finite() && secs > 0.0 {
                            interval_ms = (secs * 1000.0).round() as u64;
                        }
                    }
                }
            }
            continue;
        }
        if line.starts_with('#') {
            continue;
        }
        if let Ok(resolved) = base.join(line) {
            if matches!(resolved.scheme(), "http" | "https") {
                tile_urls.push(resolved.to_string());
            }
        }
    }

    if tile_urls.is_empty() {
        return None;
    }
    let per_tile = cols.saturating_mul(rows).max(1);
    let thumbnail_count = (tile_urls.len() as u32).saturating_mul(per_tile);
    Some(ParsedJellyfinM3u8 {
        cell_width,
        cell_height,
        cols,
        rows,
        interval_ms: interval_ms.max(1),
        thumbnail_count,
        tile_urls,
    })
}

fn encode_base64_standard(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b0 = chunk[0];
        let b1 = if chunk.len() > 1 { chunk[1] } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] } else { 0 };
        out.push(TABLE[(b0 >> 2) as usize] as char);
        out.push(TABLE[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[(((b1 & 0x0f) << 2) | (b2 >> 6)) as usize] as char);
        } else {
            out.push('=');
        }
        if chunk.len() > 2 {
            out.push(TABLE[(b2 & 0x3f) as usize] as char);
        } else {
            out.push('=');
        }
    }
    out
}

fn build_nfo_document(summary: &fira_types::MediaItemSummary) -> NfoDocument {
    let mut doc = match summary.kind {
        MediaKind::Series => NfoDocument::tvshow(&summary.title),
        MediaKind::Season => NfoDocument::season(summary.season_no.unwrap_or(1), &summary.title),
        MediaKind::Episode => NfoDocument::episode(
            summary.season_no.unwrap_or(1),
            summary.episode_no.unwrap_or(1),
            &summary.title,
        ),
        MediaKind::Movie | MediaKind::Other => NfoDocument::movie(&summary.title),
    };
    doc.original_title = summary.original_title.clone();
    doc.plot = summary.overview.clone();
    doc.year = summary.year;
    doc.rating = summary.rating;
    if summary.duration_ms >= 60_000 {
        doc.runtime_minutes = Some((summary.duration_ms / 60_000) as u32);
    }

    let uid = summary.uid.0.as_str();
    if let Some(rest) = uid.strip_prefix("tmdb:") {
        let parts: Vec<&str> = rest.split(':').collect();
        if parts.len() >= 2 {
            if let Ok(id) = parts[1].parse::<i64>() {
                doc.tmdb_id = Some(id);
            }
        }
    } else if let Some(rest) = uid.strip_prefix("imdb:") {
        if !rest.trim().is_empty() {
            doc.imdb_id = Some(rest.trim().to_string());
        }
    } else if let Some(rest) = uid.strip_prefix("bangumi:") {
        if let Ok(id) = rest.trim().parse::<i64>() {
            doc.bangumi_id = Some(id);
        }
    }

    doc
}

fn extract_uid_into_subtitle_query(uid: &str, query: &mut SubtitleSearchQuery) {
    if query.tmdb_id.is_none() {
        if let Some(rest) = uid.strip_prefix("tmdb:") {
            let parts: Vec<&str> = rest.split(':').collect();
            if parts.len() >= 2 {
                if let Ok(id) = parts[1].parse::<u64>() {
                    query.tmdb_id = Some(id);
                }
            }
        }
    }
    if query.imdb_id.is_none() {
        if let Some(rest) = uid.strip_prefix("imdb:") {
            if !rest.trim().is_empty() {
                query.imdb_id = Some(rest.trim().to_string());
            }
        }
    }
}

fn strip_extension_rel(rel_path: &str) -> String {
    let normalized = rel_path.replace('\\', "/");
    match normalized.rsplit_once('/') {
        Some((dir, file)) => {
            let stem = Path::new(file)
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or(file);
            format!("{dir}/{stem}")
        }
        None => Path::new(&normalized)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or(&normalized)
            .to_string(),
    }
}

fn resolve_nfo_target_rel_path(rel_path: &str, is_series_dir: bool) -> String {
    let normalized = rel_path.trim().replace('\\', "/");
    let parts: Vec<&str> = normalized.split('/').filter(|s| !s.is_empty()).collect();

    if is_series_dir {
        // `Show/Season 01/S01E01.mkv` -> `Show/tvshow.nfo`
        let dir_parts = if parts.len() > 1 {
            &parts[..parts.len() - 1]
        } else {
            &[][..]
        };
        let show_parts = if dir_parts
            .last()
            .is_some_and(|dir_name| fira_scanner::is_season_dir_name(dir_name))
        {
            &dir_parts[..dir_parts.len() - 1]
        } else {
            dir_parts
        };
        if show_parts.is_empty() {
            return TVSHOW_NFO_FILENAME.to_string();
        }
        return format!("{}/{TVSHOW_NFO_FILENAME}", show_parts.join("/"));
    }

    // `Movies/Dune/BDMV/index.bdmv` -> `Movies/Dune/movie.nfo`
    if let Some(bdmv_idx) = parts.iter().position(|p| p.eq_ignore_ascii_case("BDMV")) {
        let disc_root = &parts[..bdmv_idx];
        if disc_root.is_empty() {
            return fira_scanner::MOVIE_NFO_FILENAME.to_string();
        }
        return format!(
            "{}/{}",
            disc_root.join("/"),
            fira_scanner::MOVIE_NFO_FILENAME
        );
    }

    let file_name = parts.last().copied().unwrap_or(normalized.as_str());
    let nfo_name = nfo_filename_for_video(file_name);
    parent_dir_join_rel(&normalized, &nfo_name)
}

fn parent_dir_join_rel(rel_path: &str, file_name: &str) -> String {
    let normalized = rel_path.replace('\\', "/");
    match normalized.rsplit_once('/') {
        Some((dir, _)) if !dir.is_empty() => format!("{dir}/{file_name}"),
        _ => file_name.to_string(),
    }
}

pub(crate) fn build_sidecar_rel_path(video_rel_path: &str, lang_suffix: &str, ext: &str) -> String {
    let normalized = video_rel_path.trim().replace('\\', "/");
    let parts: Vec<&str> = normalized.split('/').filter(|s| !s.is_empty()).collect();

    // BDMV / VIDEO_TS 原盘目录：写入光盘根目录 `<disc_root>/<disc_name>.<lang>.<ext>`，
    // 绝不写入 `BDMV/` 或 `BDMV/PLAYLIST/` 内部，确保重开播放时侧车扫描立即可见。
    if let Some(disc_idx) = parts
        .iter()
        .position(|p| p.eq_ignore_ascii_case("BDMV") || p.eq_ignore_ascii_case("VIDEO_TS"))
    {
        let disc_root = &parts[..disc_idx];
        let disc_name = disc_root.last().copied().unwrap_or("disc");
        let file_name = if lang_suffix.is_empty() {
            format!("{disc_name}.{ext}")
        } else {
            format!("{disc_name}.{lang_suffix}.{ext}")
        };
        return if disc_root.is_empty() {
            file_name
        } else {
            format!("{}/{file_name}", disc_root.join("/"))
        };
    }

    let stem = strip_extension_rel(&normalized);
    if lang_suffix.is_empty() {
        format!("{stem}.{ext}")
    } else {
        format!("{stem}.{lang_suffix}.{ext}")
    }
}

fn build_local_sidecar_path(
    local_video_path: &Path,
    lang_suffix: &str,
    ext: &str,
) -> Option<PathBuf> {
    let raw = local_video_path.to_string_lossy();
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }

    // 检查是否位于 BDMV / VIDEO_TS 目录内
    let mut cursor: Option<&Path> = Some(local_video_path);
    let mut disc_root: Option<&Path> = None;
    while let Some(p) = cursor {
        if let Some(name) = p.file_name().and_then(|n| n.to_str()) {
            if name.eq_ignore_ascii_case("BDMV") || name.eq_ignore_ascii_case("VIDEO_TS") {
                disc_root = p.parent();
                break;
            }
        }
        cursor = p.parent();
    }
    if let Some(root) = disc_root {
        let disc_name = root
            .file_name()
            .and_then(|n| n.to_str())
            .filter(|s| !s.trim().is_empty())
            .unwrap_or("disc");
        let file_name = if lang_suffix.is_empty() {
            format!("{disc_name}.{ext}")
        } else {
            format!("{disc_name}.{lang_suffix}.{ext}")
        };
        return Some(root.join(file_name));
    }

    let parent = local_video_path.parent()?;
    let stem = local_video_path
        .file_stem()
        .and_then(|s| s.to_str())
        .filter(|s| !s.trim().is_empty())?;
    let file_name = if lang_suffix.is_empty() {
        format!("{stem}.{ext}")
    } else {
        format!("{stem}.{lang_suffix}.{ext}")
    };
    Some(parent.join(file_name))
}

fn normalize_subtitle_bytes_for_disk(raw_content: &[u8], ext: &str) -> Vec<u8> {
    // 图像字幕（.sup/.sub）按原样落盘，不做文本解码
    if ext.eq_ignore_ascii_case("sup")
        || (ext.eq_ignore_ascii_case("sub") && raw_content.starts_with(&[0x00, 0x00, 0x01, 0xBA]))
    {
        return raw_content.to_vec();
    }
    let decoded_utf8 = decode_subtitle_bytes(raw_content);
    let normalized_utf8 = if ext.eq_ignore_ascii_case("ass") || ext.eq_ignore_ascii_case("ssa") {
        sanitize_ass_missing_play_res(&decoded_utf8)
    } else {
        decoded_utf8
    };
    normalized_utf8.into_bytes()
}

fn sanitize_subtitle_ext(ext: &str, fallback_path: Option<&str>) -> String {
    let raw = if !ext.trim().is_empty() {
        ext.trim()
    } else {
        fallback_path
            .and_then(|p| Path::new(p).extension().and_then(|e| e.to_str()))
            .unwrap_or("srt")
    };
    let cleaned: String = raw
        .trim()
        .trim_start_matches('.')
        .to_ascii_lowercase()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .collect();
    if cleaned.is_empty() || cleaned.len() > 6 {
        "srt".to_string()
    } else {
        cleaned
    }
}

fn parse_remote_item_uid(uid: &str) -> Option<(fira_types::SourceId, String)> {
    let rest = uid.trim().strip_prefix("remote:")?;
    let (sid_str, rel) = rest.split_once(':')?;
    let sid = sid_str.trim().parse::<i64>().ok().filter(|&id| id > 0)?;
    let rel_clean = rel.trim();
    if rel_clean.is_empty() {
        return None;
    }
    Some((fira_types::SourceId(sid), rel_clean.to_string()))
}

fn fnv1a_64_sub(s: &str) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in s.as_bytes() {
        hash ^= u64::from(*b);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    hash
}

fn build_deterministic_subtitle_cache_key(
    item_id: Option<MediaItemId>,
    item_uid: Option<&str>,
    source_id: Option<fira_types::SourceId>,
    rel_path: Option<&str>,
    local_video_path: Option<&str>,
) -> String {
    if let Some(id) = item_id {
        if id.0 > 0 {
            return format!("item_{}", id.0);
        }
    }
    let key_src = if let (Some(sid), Some(rel)) = (source_id, rel_path) {
        format!("remote:{}:{}", sid.0, rel.trim().replace('\\', "/"))
    } else if let Some(local) = local_video_path {
        format!("local:{}", local.trim().replace('\\', "/"))
    } else if let Some(uid) = item_uid.map(str::trim).filter(|s| !s.is_empty()) {
        format!("uid:{uid}")
    } else {
        "unknown".to_string()
    };
    format!("sub_{:016x}", fnv1a_64_sub(&key_src))
}

fn decode_base64_standard(input: &str) -> Option<Vec<u8>> {
    let cleaned: Vec<u8> = input.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    if cleaned.len() % 4 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity((cleaned.len() / 4) * 3);
    let val = |b: u8| -> Option<u8> {
        match b {
            b'A'..=b'Z' => Some(b - b'A'),
            b'a'..=b'z' => Some(b - b'a' + 26),
            b'0'..=b'9' => Some(b - b'0' + 52),
            b'+' | b'-' => Some(62),
            b'/' | b'_' => Some(63),
            _ => None,
        }
    };
    for chunk in cleaned.chunks_exact(4) {
        let a = val(chunk[0])?;
        let b = val(chunk[1])?;
        out.push((a << 2) | (b >> 4));
        if chunk[2] != b'=' {
            let c = val(chunk[2])?;
            out.push((b << 4) | (c >> 2));
            if chunk[3] != b'=' {
                let d = val(chunk[3])?;
                out.push((c << 6) | d);
            }
        }
    }
    Some(out)
}

fn sanitize_lang_suffix(lang: &str) -> String {
    let cleaned: String = lang
        .trim()
        .to_ascii_lowercase()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .collect();
    if cleaned.is_empty() || cleaned == "und" {
        String::new()
    } else {
        cleaned
    }
}

/// 为缺失 `PlayResY` 却使用大字号（>=24）的 ASS/SSA 字幕注入合理画布分辨率，
/// 防止 `libass` 回落到 384×288 默认画布导致字幕占满整屏。
fn sanitize_ass_missing_play_res(content: &str) -> String {
    let mut script_info_line_idx = None;
    let mut has_play_res_x = false;
    let mut has_play_res_y = false;
    let mut max_font_size: f32 = 0.0;

    let lines: Vec<&str> = content.split('\n').collect();
    for (idx, raw_line) in lines.iter().enumerate() {
        let trimmed = raw_line
            .trim_end_matches('\r')
            .trim_start_matches('\u{FEFF}')
            .trim();
        if script_info_line_idx.is_none() && trimmed.eq_ignore_ascii_case("[Script Info]") {
            script_info_line_idx = Some(idx);
        }
        if let Some((key, val)) = trimmed.split_once(':') {
            let k = key.trim();
            let v = val.trim();
            if k.eq_ignore_ascii_case("PlayResY") && v.parse::<u32>().unwrap_or(0) > 0 {
                has_play_res_y = true;
            } else if k.eq_ignore_ascii_case("PlayResX") && v.parse::<u32>().unwrap_or(0) > 0 {
                has_play_res_x = true;
            } else if k.eq_ignore_ascii_case("Style") {
                if let Some(size_str) = v.split(',').nth(2) {
                    if let Ok(sz) = size_str.trim().parse::<f32>() {
                        if sz > max_font_size {
                            max_font_size = sz;
                        }
                    }
                }
            }
        }
    }

    let Some(header_idx) = script_info_line_idx else {
        return content.to_string();
    };
    if has_play_res_y || max_font_size < 24.0 {
        return content.to_string();
    }

    let (res_x, res_y) = if max_font_size >= 44.0 {
        (1920, 1080)
    } else {
        (1280, 720)
    };
    let cr = if content.contains("\r\n") { "\r" } else { "" };
    let mut out = Vec::with_capacity(lines.len() + 2);
    for (idx, line) in lines.iter().enumerate() {
        out.push((*line).to_string());
        if idx == header_idx {
            if !has_play_res_x {
                out.push(format!("PlayResX: {res_x}{cr}"));
            }
            out.push(format!("PlayResY: {res_y}{cr}"));
        }
    }
    out.join("\n")
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use axum::extract::{Path as AxumPath, Query, State};
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use fira_enrich::{
        compute_opensubtitles_hash, DandanplayClient, OpenSubtitlesClient,
        OPENSUBTITLES_HASH_CHUNK_SIZE,
    };
    use fira_scanner::nfo::parse_nfo;
    use fira_types::SourceConfig;
    use std::collections::{BTreeMap, HashMap};
    use std::sync::atomic::{AtomicU32, Ordering};
    use std::time::Duration;

    fn temp_test_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_sub_danmaku_{tag}_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[tokio::test]
    async fn subtitles_hash_search_download_and_sidecar_save_work_end_to_end() {
        let dir = temp_test_dir("os");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        // 创建一个 140 KiB 的模拟视频文件，计算预期 OpenSubtitles 哈希
        let video_bytes = vec![0x2Au8; OPENSUBTITLES_HASH_CHUNK_SIZE * 2 + 8192];
        let expected_hash = compute_opensubtitles_hash(
            video_bytes.len() as u64,
            &video_bytes[..OPENSUBTITLES_HASH_CHUNK_SIZE],
            &video_bytes[video_bytes.len() - OPENSUBTITLES_HASH_CHUNK_SIZE..],
        )
        .unwrap();
        let video_path = media_dir.join("Arrival.2016.mkv");
        std::fs::write(&video_path, &video_bytes).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let item_id = items[0].id;

        let computed = core
            .compute_item_opensubtitles_hash(item_id)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(computed, expected_hash);

        let base_holder = Arc::new(tokio::sync::Mutex::new(String::new()));
        let expected_hash_clone = expected_hash.clone();
        let app = Router::new()
            .route(
                "/api/v1/subtitles",
                get({
                    let h = expected_hash_clone;
                    move |Query(params): Query<HashMap<String, String>>| {
                        let expected = h.clone();
                        async move {
                            assert_eq!(
                                params.get("moviehash").map(String::as_str),
                                Some(expected.as_str())
                            );
                            Json(serde_json::json!({
                                "data": [{
                                    "id": "sub-99",
                                    "attributes": {
                                        "language": "zh-cn",
                                        "download_count": 42,
                                        "ratings": 9.2,
                                        "moviehash_match": true,
                                        "files": [{ "file_id": 777, "file_name": "arrival.zh-cn.srt" }]
                                    }
                                }]
                            }))
                        }
                    }
                }),
            )
            .route(
                "/api/v1/download",
                post(
                    |State(base): State<Arc<tokio::sync::Mutex<String>>>,
                     Json(_body): Json<serde_json::Value>| async move {
                        let b = base.lock().await.clone();
                        Json(serde_json::json!({
                            "link": format!("{b}/dl/777.srt"),
                            "file_name": "arrival.zh-cn.srt",
                            "remaining": 10
                        }))
                    },
                ),
            )
            .route(
                "/dl/777.srt",
                get(|| async { "1\n00:00:01,000 --> 00:00:03,000\n降临\n" }),
            )
            .with_state(base_holder.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        *base_holder.lock().await = format!("http://{addr}");
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let client = OpenSubtitlesClient::with_endpoint(
            format!("http://{addr}/api/v1"),
            None,
            reqwest::Client::new(),
        )
        .unwrap()
        .with_min_interval(Duration::ZERO);

        let results = core
            .search_online_subtitles_with_client(
                Some(item_id),
                SubtitleSearchQuery::new().with_languages(["zh-cn"]),
                &client,
            )
            .await
            .unwrap();
        assert_eq!(results.len(), 1);
        assert!(results[0].moviehash_match);

        let dl = core
            .download_online_subtitle_with_client(&results[0], Some(item_id), &client)
            .await
            .unwrap();
        let saved = dl.saved_path.expect("saved sidecar path");
        assert!(Path::new(&saved).is_file());
        assert!(saved.ends_with("Arrival.2016.zh-cn.srt"));
        assert!(std::fs::read_to_string(&saved).unwrap().contains("降临"));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn multi_provider_hub_isolates_403_and_saves_hansub_sidecar() {
        let dir = temp_test_dir("hansub_hub");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let video_bytes = vec![0x3Bu8; OPENSUBTITLES_HASH_CHUNK_SIZE * 2 + 16_384];
        let video_path = media_dir.join("Dune.2021.2160p.WEB-DL.mkv");
        std::fs::write(&video_path, &video_bytes).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let item_id = items[0].id;

        let (os_hash, thunder_cid, shooter_hash) =
            core.compute_item_subtitle_hashes(item_id).await.unwrap();
        assert_eq!(os_hash.as_deref().map(str::len), Some(16));
        assert_eq!(thunder_cid.as_deref().map(str::len), Some(40));
        assert_eq!(
            shooter_hash.as_deref().map(|s| s.split(';').count()),
            Some(4)
        );

        let base_holder = Arc::new(tokio::sync::Mutex::new(String::new()));
        let expected_cid = thunder_cid.unwrap();
        let app = Router::new()
            .route(
                "/os/subtitles",
                get(|| async {
                    (
                        axum::http::StatusCode::FORBIDDEN,
                        Json(serde_json::json!({"message": "You cannot consume this service"})),
                    )
                }),
            )
            .route(
                "/index.php",
                get(|| async {
                    r#"<html><body><table class="sub-table">
                        <tr><td><a href="subs/100/Dune.2021.html">Dune.2021</a></td></tr>
                    </table></body></html>"#
                }),
            )
            .route(
                "/subs/100/Dune.2021.html",
                get(|| async {
                    r#"<html><body>
                        <a id="download_zh-CN" href="/subs/100/Dune.2021-zh-CN.srt">Download</a>
                    </body></html>"#
                }),
            )
            .route(
                "/subs/100/Dune.2021-zh-CN.srt",
                get(|| async { "1\n00:00:01,000 --> 00:00:03,000\n沙丘 HanSub\n" }),
            )
            .route(
                "/thunder/subtitle",
                get({
                    let cid_exp = expected_cid.clone();
                    move |State(base): State<Arc<tokio::sync::Mutex<String>>>,
                          Query(params): Query<HashMap<String, String>>| {
                        let cid_exp = cid_exp.clone();
                        async move {
                            let b = base.lock().await.clone();
                            let is_cid = params.get("cid").map(String::as_str)
                                == Some(cid_exp.as_str());
                            Json(serde_json::json!({
                                "code": 0,
                                "data": [{
                                    "gcid": "TH1",
                                    "url": format!("{b}/dl/dune.ass"),
                                    "ext": "ass",
                                    "name": "Dune.2021.chs.ass",
                                    "simple_name": "简体[ASS]沙丘",
                                    "languages": ["简体"],
                                    "score": 90.0,
                                    "fingerprintf_score": if is_cid { 100.0 } else { 0.0 }
                                }]
                            }))
                        }
                    }
                }),
            )
            .route(
                "/dl/dune.ass",
                get(|| async {
                    "[Script Info]\nTitle: Dune\n[Events]\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,迅雷哈希命中\n"
                }),
            )
            .with_state(base_holder.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        *base_holder.lock().await = format!("http://{addr}");
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let mut hub = SubtitleSearchHub::new();
        hub.register(Arc::new(
            OpenSubtitlesClient::with_endpoint(
                format!("http://{addr}/os"),
                Some("revoked-key".into()),
                reqwest::Client::new(),
            )
            .unwrap()
            .with_min_interval(Duration::ZERO),
        ));
        hub.register(Arc::new(
            SubtitleCatClient::with_endpoint(format!("http://{addr}"), reqwest::Client::new())
                .unwrap(),
        ));
        hub.register(Arc::new(
            ThunderSubtitleClient::with_endpoint(
                format!("http://{addr}/thunder/subtitle"),
                reqwest::Client::new(),
            )
            .unwrap(),
        ));

        let results = core
            .search_online_subtitles_with_hub(
                Some(item_id),
                SubtitleSearchQuery::new().with_languages(["zh-cn"]),
                &hub,
            )
            .await
            .unwrap();
        assert_eq!(results.len(), 2);
        // Thunder CID 精确哈希命中排第一，SubtitleCat 紧随其后，OpenSubtitles 403 被隔离
        assert_eq!(results[0].provider, "thunder");
        assert!(results[0].moviehash_match);
        assert_eq!(results[1].provider, "subtitlecat");

        let dl_subcat = core
            .download_online_subtitle_with_hub(&results[1], Some(item_id), &hub)
            .await
            .unwrap();
        let saved = dl_subcat.saved_path.expect("saved sidecar");
        assert!(Path::new(&saved).is_file());
        assert!(std::fs::read_to_string(&saved)
            .unwrap()
            .contains("沙丘 HanSub"));

        // 当全部提供方均返回 403 时，才向调用方返回明确聚合错误
        let mut failing_hub = SubtitleSearchHub::new();
        failing_hub.register(Arc::new(
            OpenSubtitlesClient::with_endpoint(
                format!("http://{addr}/os"),
                Some("revoked-key".into()),
                reqwest::Client::new(),
            )
            .unwrap()
            .with_min_interval(Duration::ZERO),
        ));
        let err = core
            .search_online_subtitles_with_hub(
                Some(item_id),
                SubtitleSearchQuery::new().with_languages(["zh-cn"]),
                &failing_hub,
            )
            .await
            .unwrap_err();
        assert!(err.to_string().contains("403"));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bilingual_translation_uses_sqlite_cache_on_second_call() {
        let dir = temp_test_dir("translate");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let llm_calls = Arc::new(AtomicU32::new(0));

        let app =
            Router::new()
                .route(
                    "/v1/chat/completions",
                    post(
                        |State(calls): State<Arc<AtomicU32>>,
                         Json(body): Json<serde_json::Value>| async move {
                            calls.fetch_add(1, Ordering::SeqCst);
                            let content = body["messages"][1]["content"]
                                .as_str()
                                .unwrap_or("")
                                .lines()
                                .filter_map(|l| l.split_once('|'))
                                .map(|(n, txt)| format!("{n}|译:{txt}"))
                                .collect::<Vec<_>>()
                                .join("\n");
                            Json(serde_json::json!({
                                "choices": [{ "message": { "content": content } }]
                            }))
                        },
                    ),
                )
                .with_state(llm_calls.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let srt = "1\n00:00:01,000 --> 00:00:03,000\nHello there\n\n2\n00:00:04,000 --> 00:00:06,000\nGeneral Kenobi\n";
        let make_req = || BilingualTranslationRequest {
            source_content: srt.to_string(),
            format_hint: None,
            focus_time_ms: 4_500,
            mode: BilingualMode::BilingualTranslatedTop,
            ass_options: AssBilingualOptions::default(),
            translator_config: SubtitleTranslatorConfig::new(
                format!("http://{addr}/v1"),
                "hy-mt1.5-1.8b",
                "zh-CN",
            )
            .with_batching(10, 2),
        };

        let first = core.translate_subtitle_bilingual(make_req()).await.unwrap();
        assert!(!first.from_cache);
        assert!(first.content.contains("译:Hello there\nHello there"));
        assert_eq!(llm_calls.load(Ordering::SeqCst), 1);

        // 第二次调用应直接命中 SQLite 缓存，不触发 LLM HTTP 请求
        let second = core.translate_subtitle_bilingual(make_req()).await.unwrap();
        assert!(second.from_cache);
        assert_eq!(second.content, first.content);
        assert_eq!(llm_calls.load(Ordering::SeqCst), 1);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn danmaku_prefers_sidecar_and_falls_back_to_dandanplay_16mb_md5() {
        let dir = temp_test_dir("danmaku");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let video1 = media_dir.join("LocalEp.mp4");
        std::fs::write(&video1, b"local-ep-bytes").unwrap();
        std::fs::write(
            media_dir.join("LocalEp.xml"),
            r#"<i><d p="1.5,1,25,16777215,0,0,0,0">Local sidecar hit</d></i>"#,
        )
        .unwrap();

        let video2 = media_dir.join("OnlineEp.mp4");
        let video2_bytes = b"online-ep-payload-for-md5";
        std::fs::write(&video2, video2_bytes).unwrap();
        let expected_md5 = compute_dandanplay_file_hash(video2_bytes);

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Anime".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let local_item = items
            .iter()
            .find(|i| i.title.contains("LocalEp"))
            .unwrap()
            .id;
        let online_item = items
            .iter()
            .find(|i| i.title.contains("OnlineEp"))
            .unwrap()
            .id;

        let expected_md5_clone = expected_md5.clone();
        let app = Router::new()
            .route(
                "/api/v2/match",
                post(move |Json(body): Json<serde_json::Value>| {
                    let md5 = expected_md5_clone.clone();
                    async move {
                        assert_eq!(body["fileHash"], md5);
                        assert_eq!(body["fileName"], "OnlineEp.mp4");
                        Json(serde_json::json!({
                            "isMatched": true,
                            "matches": [{
                                "episodeId": 4242,
                                "animeTitle": "OnlineEp",
                                "episodeTitle": "Ep 1",
                                "shift": 0.0
                            }]
                        }))
                    }
                }),
            )
            .route(
                "/api/v2/comment/{ep_id}",
                get(|AxumPath(ep_id): AxumPath<u64>| async move {
                    assert_eq!(ep_id, 4242);
                    Json(serde_json::json!({
                        "count": 1,
                        "comments": [{ "p": "10.0,1,16777215,u1", "m": "Dandanplay online hit" }]
                    }))
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        let client = DandanplayClient::with_endpoint(
            format!("http://{addr}/api/v2"),
            None,
            reqwest::Client::new(),
        )
        .unwrap()
        .with_min_interval(Duration::ZERO);

        // 1. 有侧车时直接命中本地 XML，不触发在线查询
        let local_res = core
            .fetch_danmaku_for_item_with_client(local_item, true, &client)
            .await
            .unwrap();
        assert_eq!(local_res.source, "sidecar_xml");
        assert_eq!(local_res.comments.len(), 1);
        assert_eq!(local_res.comments[0].text, "Local sidecar hit");

        // 2. 无侧车时通过 VFS MD5 命中弹弹play 在线弹幕
        let online_res = core
            .fetch_danmaku_for_item_with_client(online_item, true, &client)
            .await
            .unwrap();
        assert_eq!(online_res.source, "dandanplay");
        assert_eq!(online_res.matched_episode_id, Some(4242));
        assert_eq!(online_res.comments[0].text, "Dandanplay online hit");

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn nfo_writeback_and_intro_segment_lifecycle_work() {
        let dir = temp_test_dir("nfo_intro");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Frieren.S01E01.mkv"), b"ep1").unwrap();
        std::fs::write(media_dir.join("Frieren.S01E02.mkv"), b"ep2").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Shows".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let series_list = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap();
        let series_detail = core
            .library()
            .get_media_detail(series_list[0].id)
            .await
            .unwrap();
        assert_eq!(series_detail.episodes.len(), 2);
        let ep1 = series_detail.episodes[0].id;
        let ep2 = series_detail.episodes[1].id;

        // NFO 写回：首次写入，第二次 overwrite=false 安全跳过
        let first_write = core.write_nfo_for_item(ep1, false).await.unwrap();
        assert_eq!(first_write.outcome, NfoWriteOutcome::Written);
        let xml = std::fs::read_to_string(&first_write.path).unwrap();
        let parsed = parse_nfo(&xml).unwrap();
        assert!(parsed.title.is_some());

        let second_write = core.write_nfo_for_item(ep1, false).await.unwrap();
        assert_eq!(second_write.outcome, NfoWriteOutcome::SkippedExisting);

        // 章节 OP/ED 智能识别与存储
        let chapters = vec![
            ChapterMark {
                title: "OP".to_string(),
                start_ms: 90_000,
                end_ms: Some(180_000),
            },
            ChapterMark {
                title: "Main".to_string(),
                start_ms: 180_000,
                end_ms: Some(1_320_000),
            },
            ChapterMark {
                title: "Ending".to_string(),
                start_ms: 1_320_000,
                end_ms: Some(1_410_000),
            },
        ];
        let detected = core
            .detect_and_store_chapter_intros(ep1, &chapters, Some(1_440_000))
            .await
            .unwrap();
        assert_eq!(detected.len(), 2);

        // 手动标记并传播至整季兄弟集，manual 覆盖 ep1 的 chapter
        let propagated = core
            .apply_season_intro_segment(ep1, IntroSegmentKind::Intro, 85_000, 175_000)
            .await
            .unwrap();
        assert_eq!(propagated.len(), 2);

        let ep1_effective = core.get_intro_segments_for_item(ep1).await.unwrap();
        let ep1_intro = ep1_effective
            .iter()
            .find(|s| s.kind == IntroSegmentKind::Intro)
            .unwrap();
        assert_eq!(ep1_intro.source, SOURCE_MANUAL);
        assert_eq!(ep1_intro.start_ms, 85_000);

        let ep2_effective = core.get_intro_segments_for_item(ep2).await.unwrap();
        assert_eq!(ep2_effective.len(), 1);
        assert_eq!(ep2_effective[0].start_ms, 85_000);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn wave3a_credits_genres_versions_plugins_dlna_and_trickplay_work() {
        use crate::{
            parse_bangumi_subject_genres_and_credits, parse_tmdb_detail_genres_and_credits,
            DistributionChannel, LibraryFilter, LibraryKindFilter,
        };
        use axum::http::header;
        use fira_media_probe::trickplay::BIF_MAGIC;

        let dir = temp_test_dir("wave3a");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Dune.2021.mkv"), b"dune-4k").unwrap();
        std::fs::write(media_dir.join("BifMovie.2024.mkv"), b"bif-movie").unwrap();

        // 1. 写入 WebVTT Trickplay 侧车（Dune.2021.trickplay.vtt）
        std::fs::write(
            media_dir.join("Dune.2021.trickplay.vtt"),
            "WEBVTT\n\n00:00:00.000 --> 00:00:10.000\ntiles_0.jpg#xywh=0,0,320,180\n\n00:00:10.000 --> 00:00:20.000\ntiles_0.jpg#xywh=320,0,320,180\n",
        )
        .unwrap();

        // 2. 写入合成标准 BIF 侧车（BifMovie.2024.bif，2 帧 JPEG）
        let frame0 = b"\xFF\xD8FRAME0\xFF\xD9";
        let frame1 = b"\xFF\xD8FRAME1\xFF\xD9";
        let mut bif = Vec::new();
        bif.extend_from_slice(&BIF_MAGIC);
        bif.extend_from_slice(&0u32.to_le_bytes()); // version
        bif.extend_from_slice(&2u32.to_le_bytes()); // image_count
        bif.extend_from_slice(&10_000u32.to_le_bytes()); // multiplier = 10s
        bif.resize(64, 0);
        let data_start = 64u32 + (2 + 1) * 8;
        let off0 = data_start;
        let off1 = off0 + frame0.len() as u32;
        let end_off = off1 + frame1.len() as u32;
        bif.extend_from_slice(&0u32.to_le_bytes());
        bif.extend_from_slice(&off0.to_le_bytes());
        bif.extend_from_slice(&1u32.to_le_bytes());
        bif.extend_from_slice(&off1.to_le_bytes());
        bif.extend_from_slice(&u32::MAX.to_le_bytes());
        bif.extend_from_slice(&end_off.to_le_bytes());
        bif.extend_from_slice(frame0);
        bif.extend_from_slice(frame1);
        std::fs::write(media_dir.join("BifMovie.2024.bif"), &bif).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local4K".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let dune_id = items.iter().find(|i| i.title.contains("Dune")).unwrap().id;
        let bif_id = items
            .iter()
            .find(|i| i.title.contains("BifMovie"))
            .unwrap()
            .id;

        // 3. 验证 TMDB & Bangumi genres/credits 解析与 FiraCore 委托查询
        let (tmdb_genres, tmdb_credits) = parse_tmdb_detail_genres_and_credits(
            &serde_json::json!({
                "genres": [{ "id": 878, "name": "Sci-Fi" }, { "id": 12, "name": "Adventure" }],
                "credits": {
                    "cast": [{ "id": 1190668, "name": "Timothee Chalamet", "character": "Paul Atreides", "order": 0 }],
                    "crew": [{ "id": 137427, "name": "Denis Villeneuve", "job": "Director" }]
                }
            }),
        );
        core.apply_enriched_genres_and_credits(dune_id, tmdb_genres, tmdb_credits)
            .await
            .unwrap();

        let (bgm_genres, bgm_credits) = parse_bangumi_subject_genres_and_credits(
            &serde_json::json!({ "type": 2, "tags": [{ "name": "奇幻" }] }),
            &[serde_json::json!({ "name": "斋藤圭一郎", "relation": "导演" })],
        );
        core.apply_enriched_genres_and_credits(bif_id, bgm_genres, bgm_credits)
            .await
            .unwrap();

        let dune_credits = core.list_item_credits(dune_id).await.unwrap();
        assert_eq!(dune_credits.len(), 2);
        let director_id = core
            .find_person_by_name("Denis Villeneuve")
            .await
            .unwrap()
            .expect("director person_id");
        let person = core.get_person_detail(director_id).await.unwrap();
        assert_eq!(person.credits.len(), 1);
        assert_eq!(person.credits[0].item.id, dune_id);

        let genres = core.list_genres().await.unwrap();
        assert!(genres.iter().any(|g| g.name == "Sci-Fi"));
        let anime_only = core
            .list_items_filtered(LibraryFilter {
                kind: LibraryKindFilter::Anime,
                ..Default::default()
            })
            .await
            .unwrap();
        assert_eq!(anime_only.len(), 1);
        assert_eq!(anime_only[0].id, bif_id);

        let versions = core.list_item_versions(dune_id).await.unwrap();
        assert_eq!(versions.len(), 1);
        let best = core
            .select_best_version(dune_id, true)
            .await
            .unwrap()
            .unwrap();
        assert!(best.is_local);

        // 4. 验证 Trickplay WebVTT 与 BIF 按需读取单帧
        match core
            .load_trickplay_for_item(dune_id)
            .await
            .unwrap()
            .unwrap()
        {
            LoadedTrickplay::WebVtt { sheet, .. } => {
                let cue = sheet.lookup_sprite_at(15_000).unwrap();
                assert_eq!(cue.x, 320);
            }
            other => panic!("expected WebVtt trickplay, got {other:?}"),
        }
        match core.load_trickplay_for_item(bif_id).await.unwrap().unwrap() {
            LoadedTrickplay::Bif { path, index } => {
                let jpeg = core
                    .read_trickplay_bif_frame(bif_id, &path, &index, 12_000)
                    .await
                    .unwrap()
                    .unwrap();
                assert_eq!(jpeg, frame1);
            }
            other => panic!("expected Bif trickplay, got {other:?}"),
        }

        // 5. 验证插件商店渠道过滤与内置合规公版规则
        let rule_json = core.builtin_public_domain_rule_json();
        assert!(rule_json.contains("archive.org"));
        let installed = core.plugin_import_rule(rule_json).unwrap();
        assert_eq!(installed.len(), 1);
        assert_eq!(
            core.list_plugins_for_channel(DistributionChannel::OpenSource)
                .len(),
            1
        );
        assert!(core
            .list_plugins_for_channel(DistributionChannel::AppStore)
            .is_empty());

        // 6. 验证 DLNA MediaServer 设备解析与容器浏览
        let dlna_app = Router::new()
            .route(
                "/desc.xml",
                get(|| async {
                    (
                        [(header::CONTENT_TYPE, "text/xml")],
                        r#"<?xml version="1.0"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <friendlyName>Fira Test NAS</friendlyName>
    <UDN>uuid:fira-test-dlna-1</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
        <controlURL>/ctl/ContentDir</controlURL>
      </service>
    </serviceList>
  </device>
</root>"#,
                    )
                }),
            )
            .route(
                "/ctl/ContentDir",
                post(|| async {
                    (
                        [(header::CONTENT_TYPE, "text/xml")],
                        r#"<?xml version="1.0"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
  <s:Body>
    <u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
      <Result>&lt;DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/"&gt;&lt;item id="101" parentID="0"&gt;&lt;dc:title&gt;Big Buck Bunny&lt;/dc:title&gt;&lt;res protocolInfo="http-get:*:video/mp4:*" resolution="1920x1080"&gt;http://127.0.0.1/bunny.mp4&lt;/res&gt;&lt;/item&gt;&lt;/DIDL-Lite&gt;</Result>
      <NumberReturned>1</NumberReturned>
      <TotalMatches>1</TotalMatches>
    </u:BrowseResponse>
  </s:Body>
</s:Envelope>"#,
                    )
                }),
            );
        let dlna_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let dlna_addr = dlna_listener.local_addr().unwrap();
        let dlna_server = tokio::spawn(async move {
            let _ = axum::serve(dlna_listener, dlna_app).await;
        });

        let desc = core
            .inspect_dlna_media_server(&format!("http://{dlna_addr}/desc.xml"))
            .await
            .unwrap();
        assert_eq!(desc.friendly_name, "Fira Test NAS");
        let page = core
            .browse_dlna_media_server(&desc.content_directory_control_url, "0", 0, 20)
            .await
            .unwrap();
        assert_eq!(page.items.len(), 1);
        assert_eq!(page.items[0].title, "Big Buck Bunny");
        assert_eq!(page.items[0].resolution, Some((1920, 1080)));

        dlna_server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn trickplay_frame_lookup_serves_cached_bif_jpeg_and_vtt_sprite_proxy_url() {
        let dir = temp_test_dir("trickplay_frame");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        // 1. 构建含 2 帧 JPEG 的合法 BIF 文件
        let frame0 = b"\xFF\xD8\xFF\xE0FRAME0\xFF\xD9";
        let frame1 = b"\xFF\xD8\xFF\xE0FRAME1_SECOND\xFF\xD9";
        let mut bif = Vec::new();
        bif.extend_from_slice(&fira_media_probe::trickplay::BIF_MAGIC);
        bif.extend_from_slice(&0u32.to_le_bytes()); // version
        bif.extend_from_slice(&2u32.to_le_bytes()); // image_count
        bif.extend_from_slice(&10000u32.to_le_bytes()); // 10s multiplier
        bif.resize(64, 0);
        let data_start: u32 = 64 + 3 * 8;
        let off1 = data_start + frame0.len() as u32;
        let off_end = off1 + frame1.len() as u32;
        bif.extend_from_slice(&0u32.to_le_bytes());
        bif.extend_from_slice(&data_start.to_le_bytes());
        bif.extend_from_slice(&1u32.to_le_bytes());
        bif.extend_from_slice(&off1.to_le_bytes());
        bif.extend_from_slice(&u32::MAX.to_le_bytes());
        bif.extend_from_slice(&off_end.to_le_bytes());
        bif.extend_from_slice(frame0);
        bif.extend_from_slice(frame1);

        std::fs::write(media_dir.join("Alpha (2024).mkv"), b"dummy-mkv-a").unwrap();
        std::fs::write(media_dir.join("Alpha (2024).bif"), &bif).unwrap();

        // 2. 构建 WebVTT 雪碧图与 JPG 文件
        std::fs::write(media_dir.join("Beta (2024).mkv"), b"dummy-mkv-b").unwrap();
        std::fs::write(
            media_dir.join("Beta (2024).trickplay.vtt"),
            "WEBVTT\n\n00:00:00.000 --> 00:00:10.000\ntiles_0.jpg#xywh=0,0,320,180\n\n00:00:10.000 --> 00:00:20.000\ntiles_0.jpg#xywh=320,0,320,180\n",
        )
        .unwrap();
        std::fs::write(
            media_dir.join("tiles_0.jpg"),
            b"\xFF\xD8\xFF\xE0SPRITE\xFF\xD9",
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Trickplay".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let items = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let alpha_id = items.iter().find(|m| m.title.contains("Alpha")).unwrap().id;
        let beta_id = items.iter().find(|m| m.title.contains("Beta")).unwrap().id;

        // BIF lookup at 12_000 ms -> frame 1 (10_000 ms)
        let bif_frame = core
            .get_trickplay_frame_for_item(alpha_id, 12_000)
            .await
            .unwrap()
            .expect("bif frame");
        assert_eq!(bif_frame.kind, "bif");
        assert_eq!(bif_frame.timestamp_ms, 10_000);
        assert_eq!(bif_frame.jpeg_bytes.as_deref(), Some(frame1.as_slice()));
        assert!(bif_frame.image_url.is_none());

        // Second lookup hits in-memory cache cleanly
        let bif_frame0 = core
            .get_trickplay_frame_for_item(alpha_id, 2_500)
            .await
            .unwrap()
            .expect("bif frame 0");
        assert_eq!(bif_frame0.timestamp_ms, 0);
        assert_eq!(bif_frame0.jpeg_bytes.as_deref(), Some(frame0.as_slice()));

        // WebVTT sprite lookup at 15_000 ms -> second tile + proxy URL serving image/jpeg
        let sprite_frame = core
            .get_trickplay_frame_for_item(beta_id, 15_000)
            .await
            .unwrap()
            .expect("sprite frame");
        assert_eq!(sprite_frame.kind, "sprite");
        assert_eq!(sprite_frame.timestamp_ms, 10_000);
        assert_eq!(
            (
                sprite_frame.x,
                sprite_frame.y,
                sprite_frame.w,
                sprite_frame.h
            ),
            (320, 0, 320, 180)
        );
        let url = sprite_frame.image_url.expect("sprite url");
        assert!(url.starts_with("http://127.0.0.1:"));

        let resp = reqwest::get(&url).await.unwrap();
        assert_eq!(resp.status(), reqwest::StatusCode::OK);
        assert_eq!(
            resp.headers()
                .get(reqwest::header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("image/jpeg")
        );
        assert_eq!(
            resp.bytes().await.unwrap().as_ref(),
            b"\xFF\xD8\xFF\xE0SPRITE\xFF\xD9"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn read_subtitle_text_from_vfs_decodes_utf16le_and_gbk_subtitles() {
        let dir = temp_test_dir("non_utf8_sub");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let zh_srt = "1\r\n00:00:01,000 --> 00:00:03,000\r\n星际穿越中文测试\r\n";
        // UTF-16LE BOM 字幕
        let mut utf16 = vec![0xFF, 0xFE];
        for u in zh_srt.encode_utf16() {
            utf16.extend_from_slice(&u.to_le_bytes());
        }
        std::fs::write(media_dir.join("utf16.srt"), &utf16).unwrap();

        // GBK/GB18030 中文字节（“你好世界” = C4 E3 BA C3 CA C0 BD E7）
        let mut gbk = b"1\r\n00:00:01,000 --> 00:00:03,000\r\n".to_vec();
        gbk.extend_from_slice(&[0xC4, 0xE3, 0xBA, 0xC3, 0xCA, 0xC0, 0xBD, 0xE7]);
        gbk.extend_from_slice(b"\r\n");
        std::fs::write(media_dir.join("gbk.srt"), &gbk).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Subs".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let decoded_utf16 = core
            .read_subtitle_text_from_vfs(sid, "utf16.srt")
            .await
            .unwrap();
        assert_eq!(decoded_utf16, zh_srt);

        let decoded_gbk = core
            .read_subtitle_text_from_vfs(sid, "gbk.srt")
            .await
            .unwrap();
        assert!(decoded_gbk.contains("你好世界"));
        let doc = SubtitleDocument::parse(&decoded_gbk, Some(SubtitleFormat::Srt)).unwrap();
        assert_eq!(doc.extract_translatable_cues()[0].text, "你好世界");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bdmv_scan_enriches_poster_health_report_and_nfo_writeback_paths() {
        let dir = temp_test_dir("bdmv_nfo_health");
        let media_dir = dir.join("media");

        // 1. Blu-ray BDMV folder with native bdmt_zho.xml title & thumbnail (no root poster.jpg)
        let disc_root = media_dir.join("Dune (2021) 2160p HDR10");
        let bdmv_dir = disc_root.join("BDMV");
        std::fs::create_dir_all(bdmv_dir.join("META").join("DL")).unwrap();
        std::fs::create_dir_all(bdmv_dir.join("STREAM")).unwrap();
        std::fs::write(bdmv_dir.join("index.bdmv"), b"INDX0300").unwrap();
        std::fs::write(bdmv_dir.join("STREAM").join("00001.m2ts"), vec![1u8; 8192]).unwrap();
        std::fs::write(
            bdmv_dir.join("META").join("DL").join("bdmt_zho.xml"),
            r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>沙丘 4K</di:name></di:title><di:description><di:thumbnail href="dune_cover.jpg" size="640x360"/></di:description></di:discinfo></disclib>"#,
        )
        .unwrap();
        std::fs::write(
            bdmv_dir.join("META").join("DL").join("dune_cover.jpg"),
            b"\xFF\xD8\xFF\xE0DUNE\xFF\xD9",
        )
        .unwrap();

        // 2. Series inside Season 01 subdir -> tvshow.nfo must land in Show root, not Season 01
        let season_dir = media_dir.join("Frieren").join("Season 01");
        std::fs::create_dir_all(&season_dir).unwrap();
        std::fs::write(season_dir.join("S01E01.mkv"), b"ep1").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "LocalLib".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        assert_eq!(movies.len(), 1);
        let dune = &movies[0];
        assert_eq!(dune.title, "沙丘");
        assert_eq!(dune.year, Some(2021));
        assert!(dune
            .poster_path
            .as_deref()
            .is_some_and(|p| p.ends_with("dune_cover.jpg")));

        // Add genres & credits to verify rich NFO writeback
        core.upsert_item_genres(dune.id, vec!["科幻".into(), "冒险".into()])
            .await
            .unwrap();
        core.upsert_item_credits(
            dune.id,
            vec![
                fira_library::CreditInput {
                    name: "Denis Villeneuve".into(),
                    original_name: None,
                    tmdb_id: None,
                    biography: None,
                    profile_image_path: None,
                    role: fira_library::CreditRole::Director,
                    character_name: None,
                    position: 0,
                },
                fira_library::CreditInput {
                    name: "Timothee Chalamet".into(),
                    original_name: None,
                    tmdb_id: None,
                    biography: None,
                    profile_image_path: None,
                    role: fira_library::CreditRole::Actor,
                    character_name: Some("Paul Atreides".into()),
                    position: 1,
                },
            ],
        )
        .await
        .unwrap();

        let bdmv_nfo = core.write_nfo_for_item(dune.id, false).await.unwrap();
        assert_eq!(bdmv_nfo.outcome, fira_scanner::NfoWriteOutcome::Written);
        assert!(disc_root.join("movie.nfo").is_file());
        assert!(!bdmv_dir.join("index.nfo").exists());
        let written_xml = std::fs::read_to_string(disc_root.join("movie.nfo")).unwrap();
        let reparsed = fira_scanner::parse_nfo(&written_xml).expect("valid written movie.nfo");
        assert_eq!(reparsed.title.as_deref(), Some("沙丘"));
        assert!(reparsed.genres.contains(&"科幻".to_string()));
        assert!(reparsed.directors.contains(&"Denis Villeneuve".to_string()));
        assert!(reparsed.actors.contains(&"Timothee Chalamet".to_string()));

        // Series NFO lands in Frieren/tvshow.nfo (NOT Frieren/Season 01/tvshow.nfo)
        let series_list = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap();
        assert_eq!(series_list.len(), 1);
        let series_nfo = core
            .write_nfo_for_item(series_list[0].id, false)
            .await
            .unwrap();
        assert_eq!(series_nfo.outcome, fira_scanner::NfoWriteOutcome::Written);
        assert!(media_dir.join("Frieren").join("tvshow.nfo").is_file());
        assert!(!season_dir.join("tvshow.nfo").exists());

        // Library health report detects optical disc and confirms Dune has poster (not missing)
        let report = core.health_report(50).await.unwrap();
        assert_eq!(report.summary.optical_disc_count, 1);
        assert_eq!(report.optical_discs.len(), 1);
        assert!(report.missing_posters.iter().all(|m| m.item_id != dune.id));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn resolve_playback_skips_missing_local_copy_and_supports_explicit_file_selection() {
        let dir = temp_test_dir("multi_version_playback");
        let disk_a = dir.join("disk_a");
        let disk_b = dir.join("disk_b");
        std::fs::create_dir_all(&disk_a).unwrap();
        std::fs::create_dir_all(&disk_b).unwrap();

        let file_a = disk_a.join("Inception (2010) 2160p HDR10.mkv");
        let file_b = disk_b.join("Inception (2010) 1080p.mkv");
        std::fs::write(&file_a, vec![0u8; 4096]).unwrap();
        std::fs::write(&file_b, vec![0u8; 2048]).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid_a = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "USB 4K".into(),
                addresses: vec![disk_a.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let sid_b = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Internal SSD".into(),
                addresses: vec![disk_b.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid_a, false).await.unwrap();
        core.scan_source(sid_b, false).await.unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        assert_eq!(movies.len(), 1);
        let item_id = movies[0].id;
        let versions = core.list_item_versions(item_id).await.unwrap();
        assert_eq!(versions.len(), 2);

        // Both available -> resolves higher quality 4K version on disk_a
        let target_4k = core.resolve_playback(item_id).await.unwrap();
        assert!(target_4k.uri.contains("2160p"));

        // Explicit version selection via resolve_playback_for_file -> 1080p version on disk_b
        let v_1080 = versions
            .iter()
            .find(|v| v.source_id == sid_b)
            .expect("1080p version");
        let target_explicit = core
            .resolve_playback_for_file(item_id, v_1080.file_id)
            .await
            .unwrap();
        assert!(target_explicit.uri.contains("1080p"));

        // Remove disk_a file (simulating unplugged external drive) -> auto falls back to disk_b!
        std::fs::remove_file(&file_a).unwrap();
        let target_fallback = core.resolve_playback(item_id).await.unwrap();
        assert!(target_fallback.uri.contains("1080p"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn sanitize_ass_missing_play_res_guards_oversized_default_canvas() {
        let missing =
            "[Script Info]\nTitle: Broken\n[V4+ Styles]\nStyle: Default,Arial,54,&H00FFFFFF\n";
        let fixed = sanitize_ass_missing_play_res(missing);
        assert!(fixed.contains("PlayResX: 1920"));
        assert!(fixed.contains("PlayResY: 1080"));

        let already_valid =
            "[Script Info]\nPlayResX: 1280\nPlayResY: 720\n[V4+ Styles]\nStyle: Default,Arial,48,&H00FFFFFF\n";
        assert_eq!(sanitize_ass_missing_play_res(already_valid), already_valid);
    }

    #[test]
    fn build_sidecar_rel_path_targets_disc_root_for_bdmv_and_video_ts() {
        assert_eq!(
            build_sidecar_rel_path("Movies/Dune/BDMV/index.bdmv", "zh-cn", "srt"),
            "Movies/Dune/Dune.zh-cn.srt"
        );
        assert_eq!(
            build_sidecar_rel_path("Movies/Dune/BDMV/PLAYLIST/00800.mpls", "en", "ass"),
            "Movies/Dune/Dune.en.ass"
        );
        assert_eq!(
            build_sidecar_rel_path("BDMV/index.bdmv", "zh-hans", "srt"),
            "disc.zh-hans.srt"
        );
        assert_eq!(
            build_sidecar_rel_path("Movies/Arrival.2016.mkv", "zh-cn", "srt"),
            "Movies/Arrival.2016.zh-cn.srt"
        );
    }

    #[tokio::test]
    async fn subtitle_sidecar_save_registers_media_stream_and_live_discovers_for_movie_bdmv_and_unindexed(
    ) {
        let dir = temp_test_dir("sidecar_live_discovery");
        let media_dir = dir.join("media");
        let movie_dir = media_dir.join("Interstellar");
        let bdmv_dir = media_dir.join("DuneDisc").join("BDMV");
        std::fs::create_dir_all(&movie_dir).unwrap();
        std::fs::create_dir_all(bdmv_dir.join("PLAYLIST")).unwrap();
        std::fs::create_dir_all(bdmv_dir.join("STREAM")).unwrap();

        let movie_path = movie_dir.join("Interstellar (2014).mkv");
        std::fs::write(&movie_path, b"fake-mkv-data").unwrap();
        std::fs::write(bdmv_dir.join("index.bdmv"), b"INDX0200").unwrap();
        std::fs::write(bdmv_dir.join("STREAM").join("00001.m2ts"), vec![0u8; 2048]).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let movie = items
            .iter()
            .find(|i| i.title.contains("Interstellar"))
            .expect("indexed movie");

        // 1. Save downloaded subtitle for indexed movie via __fira_cmd__:subtitle:save_sidecar
        let cmd_json = serde_json::json!({
            "req_id": "sub_1",
            "item_id": movie.id.0,
            "language": "zh-cn",
            "format": "srt",
            "content_utf8": "1\n00:00:01,000 --> 00:00:03,000\n你好星际穿越\n"
        })
        .to_string();
        core.set_setting(CMD_SUBTITLE_SAVE_SIDECAR.to_string(), cmd_json)
            .await
            .unwrap();
        let raw_resp = core
            .get_setting(format!("{CMD_RESULT_SUBTITLE_PREFIX}sub_1"))
            .await
            .unwrap()
            .expect("rpc result");
        let outcome: SaveSubtitleSidecarOutcome = serde_json::from_str(&raw_resp).unwrap();
        assert!(outcome.registered_in_db);
        assert!(Path::new(&outcome.cache_path).is_file());
        let expected_sidecar = movie_dir.join("Interstellar (2014).zh-cn.srt");
        assert!(expected_sidecar.is_file());
        assert_eq!(
            outcome.sidecar_path.as_deref(),
            Some(expected_sidecar.to_string_lossy().as_ref())
        );

        // Media Detail immediately sees the new external subtitle in SQLite media_stream without rescan!
        let detail = core.library().get_media_detail(movie.id).await.unwrap();
        assert!(detail.streams.iter().any(|s| {
            s.is_external
                && s.external_path
                    .as_deref()
                    .is_some_and(|p| p.ends_with("Interstellar (2014).zh-cn.srt"))
        }));

        // Drop a second manual sidecar into the folder WITHOUT rescanning -> live discovery picks up BOTH deduplicated!
        let manual_ass = movie_dir.join("Interstellar (2014).en.ass");
        std::fs::write(&manual_ass, "[Script Info]\nTitle: EN\n").unwrap();
        let playback = core.resolve_playback(movie.id).await.unwrap();
        assert_eq!(playback.external_subtitles.len(), 2);
        assert!(playback
            .external_subtitles
            .iter()
            .any(|s| s.uri.ends_with("Interstellar (2014).zh-cn.srt")));
        assert!(playback
            .external_subtitles
            .iter()
            .any(|s| s.uri.ends_with("Interstellar (2014).en.ass")));

        // 2. Unindexed remote/local playback (item_id == 0): BDMV saves into disc root folder (NOT inside BDMV/)
        let bdmv_cmd = serde_json::json!({
            "req_id": "sub_bdmv",
            "item_id": 0,
            "save_next_to_source_id": sid.0,
            "save_next_to_rel_path": "DuneDisc/BDMV/index.bdmv",
            "language": "zh-hans",
            "format": "srt",
            "content_utf8": "1\n00:00:01,000 --> 00:00:02,000\n沙丘蓝光字幕\n"
        })
        .to_string();
        core.set_setting(CMD_SUBTITLE_SAVE_SIDECAR.to_string(), bdmv_cmd)
            .await
            .unwrap();
        let bdmv_resp = core
            .get_setting(format!("{CMD_RESULT_SUBTITLE_PREFIX}sub_bdmv"))
            .await
            .unwrap()
            .expect("bdmv rpc result");
        let bdmv_outcome: SaveSubtitleSidecarOutcome = serde_json::from_str(&bdmv_resp).unwrap();
        let expected_bdmv_sub = media_dir.join("DuneDisc").join("DuneDisc.zh-hans.srt");
        assert!(expected_bdmv_sub.is_file());
        assert!(!bdmv_dir.join("index.zh-hans.srt").exists());
        assert!(Path::new(&bdmv_outcome.cache_path).is_file());

        // Reopen unindexed file via resolve_remote_file_playback -> live sidecar discovery finds saved sidecars!
        let direct_movie = core
            .resolve_remote_file_playback(sid, "Interstellar/Interstellar (2014).mkv")
            .await
            .unwrap();
        assert_eq!(direct_movie.item_id, MediaItemId(0));
        assert_eq!(direct_movie.external_subtitles.len(), 2);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn local_sidecar_save_and_live_discovery_reject_path_traversal() {
        let dir = temp_test_dir("sidecar_traversal_guard");
        let outside_dir = dir.join("outside");
        let source_root = outside_dir.join("nested").join("media");
        std::fs::create_dir_all(&source_root).unwrap();
        // Put a decoy subtitle outside the source root to prove live discovery never reads it
        std::fs::write(
            outside_dir.join("escape.zh-cn.srt"),
            "1\n00:00:01,000 --> 00:00:02,000\nsecret\n",
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let source_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "LocalGuard".into(),
            addresses: vec![source_root.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        let sid = core.add_source(source_cfg.clone()).await.unwrap();

        // 1. Traversal via save_next_to_rel_path must NOT write outside source_root
        let cmd_json = serde_json::json!({
            "req_id": "trav_1",
            "item_id": 0,
            "save_next_to_source_id": sid.0,
            "save_next_to_rel_path": "../../escape.mkv",
            "language": "en",
            "format": "srt",
            "content_utf8": "1\n00:00:01,000 --> 00:00:02,000\nblocked\n"
        })
        .to_string();
        core.set_setting(CMD_SUBTITLE_SAVE_SIDECAR.to_string(), cmd_json)
            .await
            .unwrap();
        let raw_resp = core
            .get_setting(format!("{CMD_RESULT_SUBTITLE_PREFIX}trav_1"))
            .await
            .unwrap()
            .expect("traversal rpc result");
        let outcome: SaveSubtitleSidecarOutcome = serde_json::from_str(&raw_resp).unwrap();
        assert!(outcome.sidecar_path.is_none());
        assert!(!outside_dir.join("escape.en.srt").exists());
        assert!(Path::new(&outcome.cache_path).is_file());
        assert_eq!(outcome.saved_path, outcome.cache_path);

        // 2. Traversal via item_uid="remote:<sid>:../../escape.mkv" is also blocked
        let uid_outcome = core
            .save_subtitle_sidecar_for_target(SaveSubtitleSidecarRequest {
                item_uid: Some(format!("remote:{}:../../escape.mkv", sid.0)),
                language: "ja".to_string(),
                format: "srt".to_string(),
                content_utf8: Some("1\n00:00:01,000 --> 00:00:02,000\nblocked\n".to_string()),
                ..Default::default()
            })
            .await
            .unwrap();
        assert!(uid_outcome.sidecar_path.is_none());
        assert!(!outside_dir.join("escape.ja.srt").exists());
        assert!(Path::new(&uid_outcome.cache_path).is_file());

        // 3. discover_live_sidecar_subtitles rejects ".." paths on Local sources
        let empty = std::collections::HashSet::new();
        let leaked = core
            .discover_live_sidecar_subtitles(&source_cfg, None, "../../escape.mkv", &empty)
            .await;
        assert!(leaked.is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn trickplay_direct_jellyfin_m3u8_local_folder_and_bif_vfs_cache_work() {
        let dir = temp_test_dir("trickplay_v056");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        // 1. Local `<stem>.trickplay/320 - 2x2/0.jpg` folder (with a tiny valid 640x360 PNG header)
        std::fs::write(media_dir.join("FolderMovie.2024.mkv"), b"video").unwrap();
        let tp_dir = media_dir
            .join("FolderMovie.2024.trickplay")
            .join("320 - 2x2");
        std::fs::create_dir_all(&tp_dir).unwrap();
        let mut png_640x360 = vec![0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1A, b'\n'];
        png_640x360.extend_from_slice(&13u32.to_be_bytes());
        png_640x360.extend_from_slice(b"IHDR");
        png_640x360.extend_from_slice(&640u32.to_be_bytes());
        png_640x360.extend_from_slice(&360u32.to_be_bytes());
        png_640x360.extend_from_slice(&[8, 2, 0, 0, 0, 0, 0, 0, 0]);
        std::fs::write(tp_dir.join("0.png"), &png_640x360).unwrap();

        // 2. Local `.bif` file to verify in-memory VFS handle cache (zero SQLite per scrub)
        std::fs::write(media_dir.join("BifMovie.2024.mkv"), b"video").unwrap();
        let bif_bytes = fira_media_probe::encode_bif(
            10_000,
            &[
                (0, b"\xFF\xD8FRAME0\xFF\xD9"),
                (1, b"\xFF\xD8FRAME1\xFF\xD9"),
            ],
        )
        .unwrap();
        std::fs::write(media_dir.join("BifMovie.2024.bif"), &bif_bytes).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let local_sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "LocalTP".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(local_sid, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let folder_item = items.iter().find(|m| m.title.contains("Folder")).unwrap();
        let bif_item = items.iter().find(|m| m.title.contains("Bif")).unwrap();

        // `<stem>.trickplay/320 - 2x2/` produces cell (320, 180) at index 3 (row 1, col 1 -> x=320, y=180)
        let f3 = core
            .get_trickplay_frame_for_item(folder_item.id, 30_000)
            .await
            .unwrap()
            .expect("folder trickplay frame");
        assert_eq!(f3.kind, "sprite");
        assert_eq!((f3.x, f3.y, f3.w, f3.h), (320, 180, 320, 180));
        assert!(f3.image_url.as_deref().unwrap().contains("/img/"));

        // BIF caches VFS handle in `trickplay_vfs_cache` so subsequent scrubs work purely in memory
        let b0 = core
            .get_trickplay_frame_for_item(bif_item.id, 0)
            .await
            .unwrap()
            .expect("bif frame 0");
        assert_eq!(
            b0.jpeg_bytes.as_deref(),
            Some(&b"\xFF\xD8FRAME0\xFF\xD9"[..])
        );
        assert!(core
            .trickplay_vfs_cache
            .read()
            .unwrap()
            .contains_key(&bif_item.id));
        let b1 = core
            .get_trickplay_frame_for_item(bif_item.id, 10_000)
            .await
            .unwrap()
            .expect("bif frame 1");
        assert_eq!(
            b1.jpeg_bytes.as_deref(),
            Some(&b"\xFF\xD8FRAME1\xFF\xD9"[..])
        );

        // 3. Mock Jellyfin 10.9+ server exposing `/Videos/{id}/Trickplay/320/tiles.m3u8` + `0.jpg`
        let app = Router::new()
            .route(
                "/Videos/item-jf-1/Trickplay/320/tiles.m3u8",
                get(|| async {
                    "#EXTM3U\n#EXT-X-TILES:RESOLUTION=320x180,LAYOUT=5x5,DURATION=10.000\n#EXTINF:250.0,\n0.jpg\n#EXT-X-ENDLIST\n"
                }),
            )
            .route(
                "/Videos/item-jf-1/Trickplay/320/0.jpg",
                get(|headers: axum::http::HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some("jf-secret-tok")
                    );
                    Bytes::from_static(b"\xFF\xD8JF_TILE_0\xFF\xD9")
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let mut opts = BTreeMap::new();
        opts.insert("api_key".to_string(), "jf-secret-tok".to_string());
        // Store token via credential store or options? Use a core with memory credential store.
        #[derive(Default)]
        struct MemStore(std::sync::Mutex<HashMap<String, String>>);
        impl crate::CredentialStore for MemStore {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().unwrap().get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                self.0.lock().unwrap().insert(key.into(), secret.into());
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                self.0.lock().unwrap().remove(key);
                Ok(())
            }
        }
        use crate::CredentialStore;
        let creds = Arc::new(MemStore::default());
        creds.set("jf_tok_1", "jf-secret-tok").unwrap();
        let jf_core = FiraCore::open(dir.join("jf_data"), Some(creds))
            .await
            .unwrap();
        let jf_sid = jf_core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "JF".into(),
                addresses: vec![format!("http://{addr}")],
                root_path: String::new(),
                credential_ref: Some("jf_tok_1".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let query_key = format!(
            "{QUERY_TRICKPLAY_DIRECT_PREFIX}{}",
            serde_json::json!({
                "source_id": jf_sid.0,
                "remote_id": "item-jf-1",
                "position_ms": 60_000
            })
        );
        let raw = jf_core
            .get_setting(query_key)
            .await
            .unwrap()
            .expect("trickplay direct json");
        let parsed: DirectTrickplayFrame = serde_json::from_str(&raw).unwrap();
        assert_eq!(parsed.kind, "sprite");
        assert_eq!(parsed.index, 6);
        assert_eq!(parsed.interval_ms, 10_000);
        // Layout 5x5 -> index 6 is row 1, col 1 -> x=320, y=180
        assert_eq!(
            (parsed.x, parsed.y, parsed.w, parsed.h),
            (320, 180, 320, 180)
        );
        assert_eq!((parsed.width, parsed.height), (320, 180));
        let tile_url = parsed.image_url.expect("proxied tile url");
        assert!(tile_url.contains("/img/"));
        assert!(!tile_url.contains("jf-secret-tok"));
        let fetched = reqwest::get(&tile_url)
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(fetched.as_ref(), b"\xFF\xD8JF_TILE_0\xFF\xD9");

        // Unavailable remote_id returns "null"
        let missing_key = format!(
            "{QUERY_TRICKPLAY_DIRECT_PREFIX}{}",
            serde_json::json!({
                "source_id": jf_sid.0,
                "remote_id": "item-missing",
                "position_ms": 0
            })
        );
        assert_eq!(
            jf_core.get_setting(missing_key).await.unwrap().as_deref(),
            Some("null")
        );

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn lazy_chapter_intro_detection_respects_existing_segments() {
        let dir = temp_test_dir("lazy_intro");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Anime.S01E01.mkv"), b"not-ebml").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let items = core
            .library()
            .list_media(Some(MediaKind::Episode), 10, 0)
            .await
            .unwrap();
        let ep_id = items[0].id;

        // Empty chapters -> ensure_chapter_intros_detected returns empty without failing.
        assert!(core
            .ensure_chapter_intros_detected(ep_id)
            .await
            .unwrap()
            .is_empty());

        // Store chapter-detected OP/ED -> subsequent ensure_chapter_intros_detected returns existing immediately.
        let stored = core
            .detect_and_store_chapter_intros(
                ep_id,
                &[
                    ChapterMark {
                        title: "OP".into(),
                        start_ms: 0,
                        end_ms: Some(90_000),
                    },
                    ChapterMark {
                        title: "Main".into(),
                        start_ms: 90_000,
                        end_ms: Some(1_320_000),
                    },
                    ChapterMark {
                        title: "ED".into(),
                        start_ms: 1_320_000,
                        end_ms: Some(1_410_000),
                    },
                ],
                Some(1_440_000),
            )
            .await
            .unwrap();
        assert_eq!(stored.len(), 2);
        let ensured = core.ensure_chapter_intros_detected(ep_id).await.unwrap();
        assert_eq!(ensured.len(), 2);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
