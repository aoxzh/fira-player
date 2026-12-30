// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player 影视扫描器：目录遍历、视频与外挂字幕/NFO/侧车海报匹配。

pub mod bdmv;
pub mod extras;
pub mod filename;
pub mod intro_detect;
pub mod nfo;
pub mod nfo_writer;
pub mod nsfw_parser;
pub mod shared_index;
pub mod smart_parser;
pub mod strm;

pub use bdmv::{
    build_bdmv_disc_menu, detect_bluray_iso_signature, inspect_bdmv_disc,
    is_generic_bdmv_disc_title, parse_bdmt_xml, parse_index_bdmv, parse_movie_object_bdmv,
    parse_mpls, rank_bdmv_thumbnails, resolve_bdmv_thumbnail_path, resolve_mobj_playlists,
    select_main_feature_playlist, select_main_feature_playlist_with_min_duration, ticks_to_ms,
    BdmvAudioStream, BdmvChapter, BdmvDiscMenu, BdmvDiscMetadata, BdmvIndex, BdmvIndexEntry,
    BdmvMovieObject, BdmvObjectType, BdmvPlayItem, BdmvPlaybackType, BdmvPlaylist,
    BdmvSubtitleStream, BdmvThumbnail, BdmvTitleEntry, BdmvVideoStream, HdmvPlayCommand,
    HdmvPlayOpcode, BDMV_CLOCK_HZ, MIN_MAIN_FEATURE_DURATION_MS, MPLS_HEADER_SIZE,
};
pub use extras::{
    classify_extra_dir_name, detect_jellyfin_extra, is_extra_dir_name, DetectedExtra,
};
pub use intro_detect::{
    classify_chapter_title, detect_intro_segments, detect_intro_segments_from_tuples,
    normalize_media_segments, propagate_season_segment, IntroSegment, IntroSegmentKind,
    MediaSegmentPayload, MediaSegmentsResponse, PropagatedIntroSegment, SeasonEpisodeSpec,
    SOURCE_CHAPTER, SOURCE_EMBY, SOURCE_JELLYFIN, SOURCE_MANUAL, SOURCE_SEASON_PROPAGATED,
};
pub use nfo::{parse_nfo, NfoKind, ParsedNfo, ParsedNfoActor};
pub use nfo_writer::{
    escape_xml_attr, escape_xml_text, nfo_filename_for_video, render_episode_nfo, render_movie_nfo,
    render_nfo, render_season_nfo, render_tvshow_nfo, write_nfo_atomic, write_nfo_vfs, NfoActor,
    NfoArtwork, NfoDocument, NfoRating, NfoWriteOutcome, MOVIE_NFO_FILENAME, SEASON_NFO_FILENAME,
    TVSHOW_NFO_FILENAME, XML_DECLARATION,
};
pub use nsfw_parser::{
    parse_mhti_anime_filename, parse_nsfw_filename, parse_nsfw_filename_if_enabled,
    parse_peach_filename, parse_peach_release_code, ParsedNsfwFilename,
};
pub use smart_parser::{
    analyze_dir_siblings, parse_disc_dir_smart, parse_path_smart, DirSeriesHint, EmbeddedIds,
    FolderContext,
};
pub use strm::{parse_strm, parse_strm_bytes, ParsedStrm};

use crate::filename::{parse_video_filename, ParsedFilename};
use crate::shared_index::ShardEntry;
use fira_types::{
    ErrorCode, FiraError, HdrFormat, MediaStreamInfo, Result, StreamKind, VideoProbeInfo,
};
use fira_vfs::{EntryKind, Vfs, VfsPath};
use futures_util::stream::{self, StreamExt};
use std::collections::HashMap;
use std::future::Future;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

/// 支持的视频与光盘镜像文件扩展名（小写）。
pub const VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "m2ts", "flv", "wmv", "rmvb", "mpg", "mpeg",
    "strm", "iso",
];

/// 支持的外挂字幕文件扩展名（小写）。
pub const SUBTITLE_EXTENSIONS: &[&str] = &["ass", "ssa", "srt", "vtt", "sup", "sub", "idx"];

/// 扫描得到的单条视频文件及同目录关联资源。
#[derive(Debug, Clone)]
pub struct ScannedVideo {
    /// 源内相对路径。
    pub path: VfsPath,
    /// 文件大小（字节）。
    pub size: u64,
    /// 修改时间（Unix 毫秒）。
    pub mtime_ms: i64,
    /// 文件名智能解析结果。
    pub parsed: ParsedFilename,
    /// 本地 `.nfo` 优先解析结果（如有）。
    pub nfo: Option<ParsedNfo>,
    /// 所属剧集根目录的 `tvshow.nfo`（如有）。
    pub series_nfo: Option<ParsedNfo>,
    /// 所属分季目录的 `season.nfo`（如有）。
    pub season_nfo: Option<ParsedNfo>,
    /// 轻量容器探测结果（极速扫描模式可为 `None`）。
    pub probe: Option<VideoProbeInfo>,
    /// 匹配到的外挂字幕列表。
    pub external_subtitles: Vec<MediaStreamInfo>,
    /// 同目录海报路径（如有）。
    pub sidecar_poster: Option<VfsPath>,
    /// 同目录横幅剧照路径（如有）。
    pub sidecar_backdrop: Option<VfsPath>,
    /// 同目录透明 Logo 路径（如有，如 `clearlogo.png` / `logo.png` / `<stem>-clearlogo.png`）。
    pub sidecar_clearlogo: Option<VfsPath>,
    /// 分季海报路径（如有，如 `Season 01/poster.jpg` / `season01-poster.jpg` / `season-specials-poster.jpg` / `season-all-poster.jpg`）。
    pub sidecar_season_poster: Option<VfsPath>,
    /// 单集专属侧车缩略图 / 剧照路径（如 `<ep_stem>-thumb.{jpg,jpeg,png,webp}` 或 `<ep_stem>.{jpg,jpeg,png,webp}`）。
    pub sidecar_episode_thumb: Option<VfsPath>,
}

impl ScannedVideo {
    /// 是否为识别出的 Jellyfin / 动漫特典附加视频。
    pub fn is_extra(&self) -> bool {
        self.parsed.is_extra()
    }

    /// 特典分类标识（如 `trailer` / `behind_the_scenes` / `ncop_nced` / `bonus`）。
    pub fn extra_kind(&self) -> Option<&str> {
        self.parsed.extra_kind.as_deref()
    }

    /// 特典所属父影片 / 剧集的规范化相对目录路径。
    pub fn extra_parent_dir(&self) -> Option<&str> {
        self.parsed.extra_parent_dir.as_deref()
    }

    /// 特典所属父影片 / 剧集的清洗后片名。
    pub fn extra_parent_title(&self) -> Option<&str> {
        self.parsed.extra_parent_title.as_deref()
    }
}

/// 扫描选项。
#[derive(Debug, Clone)]
pub struct ScanOptions {
    /// 是否执行轻量容器头尾探测（大网盘极速建库时可设为 `false`）。
    pub probe_headers: bool,
    /// 是否解析同目录 `.nfo` 文件。
    pub read_nfo: bool,
    /// 是否优先读取 `.fira/index` 共享索引复用已解析条目。
    pub use_shared_index: bool,
    /// 扫描变更目录后是否把分片写回 `.fira/index`（仅在可写 VFS 上生效）。
    pub write_shared_index: bool,
    /// 写入共享索引分片时记录的设备 ID。
    pub device_id: String,
    /// 预加载的已入库文件快照（`vfs_path -> (size, mtime_ms)`）：命中且未变更时跳过探针、NFO 读与入库，
    /// 并通过 [`ScanStreamReport::skipped_paths`] 回传以保护增量清理安全。
    pub known_files: HashMap<String, (u64, i64)>,
    /// 预加载的已入库文件关联 `.nfo` 指纹快照（`vfs_path -> nfo_fingerprint`）：
    /// 当视频 `(size, mtime_ms)` 未变更但 `.nfo`（含侧车/`movie.nfo`/`tvshow.nfo`/`season.nfo`）变更时，
    /// 增量扫描会刷新元数据并跳过重复视频容器探测。
    pub known_nfo_fingerprints: HashMap<String, u64>,
    /// 是否严格跟踪 NFO 变更（为 `true` 时，已入库文件若尚无历史 NFO 指纹且当前存在关联 NFO，则刷新一次 NFO 并复用既有探针）。
    pub track_nfo_changes: bool,
    /// 可选的已缓存视频探测结果（`vfs_path -> VideoProbeInfo`），供仅 NFO 变更的增量刷新直接复用而无需重复探测视频文件。
    pub known_probes: HashMap<String, VideoProbeInfo>,
    /// 可选协作式取消标记：置 `true` 后扫描器将在下一安全点（列目录/单文件探测/批次回调前）尽快返回 `ErrorCode::Cancelled`。
    pub cancel: Option<Arc<AtomicBool>>,
}

impl ScanOptions {
    /// 返回是否已收到外部协作式取消请求。
    pub fn is_cancelled(&self) -> bool {
        self.cancel
            .as_ref()
            .is_some_and(|flag| flag.load(Ordering::Relaxed))
    }
}

impl Default for ScanOptions {
    fn default() -> Self {
        Self {
            probe_headers: true,
            read_nfo: true,
            use_shared_index: true,
            write_shared_index: false,
            device_id: String::new(),
            known_files: HashMap::new(),
            known_nfo_fingerprints: HashMap::new(),
            track_nfo_changes: false,
            known_probes: HashMap::new(),
            cancel: None,
        }
    }
}

/// 带目录错误标记的扫描结果（用于区分干净全量扫描与部分子目录失败扫描）。
#[derive(Debug, Clone, Default)]
pub struct ScanDirectoryReport {
    /// 扫描得到的全部视频条目（不含因命中 `known_files` 而跳过的未变更条目）。
    pub videos: Vec<ScannedVideo>,
    /// 遍历过程中是否有任意子目录发生列目录错误（为 `true` 时禁止执行已删除文件清理）。
    pub had_dir_errors: bool,
    /// 命中 `known_files` 且未发生尺寸/修改时间变化、因而跳过探测与重复入库的存活路径列表。
    pub skipped_paths: Vec<String>,
    /// 本次扫描观测到的每个视频文件关联 `.nfo` 指纹（含跳过项与新扫描项），供调用方持久化。
    pub nfo_fingerprints: HashMap<String, u64>,
}

/// 流式目录扫描汇总报告（批次回调完成后返回）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ScanStreamReport {
    /// 扫描并通过回调交付的视频总条数。
    pub total_videos: u64,
    /// 遍历过程中是否有任意子目录发生列目录错误（为 `true` 时禁止执行已删除文件清理）。
    pub had_dir_errors: bool,
    /// 命中 `known_files` 且未变更而跳过的存活路径列表（调用方应并入 `seen_paths`）。
    pub skipped_paths: Vec<String>,
    /// 本次扫描观测到的每个视频文件关联 `.nfo` 指纹（含跳过项与新扫描项），供调用方持久化。
    pub nfo_fingerprints: HashMap<String, u64>,
}

/// 判断历史探测结果是否为缺失 `dv_profile` 的存量杜比视界条目（如 v0.5.8/v18 升级前缓存），
/// 在开启 `probe_headers` 时应视为缓存未命中以懒回填 `dv_profile`/`dv_compat_id`。
fn probe_needs_dv_backfill(probe: &VideoProbeInfo) -> bool {
    probe.hdr == HdrFormat::DolbyVision && probe.dv_profile.is_none()
}

/// 采样/预告片类垃圾视频体积阈值（150 MiB）。
const SAMPLE_JUNK_MAX_BYTES: u64 = 150 * 1024 * 1024;

/// 判断路径是否为支持的视频文件。
pub fn is_video_file(name: &str) -> bool {
    ext_lower(name).is_some_and(|e| VIDEO_EXTENSIONS.contains(&e.as_str()))
}

/// 判断视频文件是否为应忽略的垃圾文件（AppleDouble `._*`、隐藏点文件、`sample` / `trailer` / `RARBG.com` 等）。
pub fn is_ignored_video_file(name: &str, size_bytes: u64) -> bool {
    if name.starts_with('.') {
        return true;
    }
    let lower = name.to_ascii_lowercase();
    if lower.contains("rarbg.com") {
        return true;
    }
    let stem = stem_of(&lower).trim();
    if matches!(stem, "sample" | "trailer" | "preview" | "rarbg") {
        return true;
    }
    for suffix in [
        "-sample", "_sample", ".sample", " sample", "-trailer", "_trailer", ".trailer", " trailer",
        "-preview", "_preview", ".preview", " preview",
    ] {
        if stem.ends_with(suffix) {
            return true;
        }
    }
    for marker in [
        ".sample.",
        "-sample-",
        "_sample_",
        ".trailer.",
        "-trailer-",
        "_trailer_",
    ] {
        if stem.contains(marker) {
            return true;
        }
    }
    size_bytes < SAMPLE_JUNK_MAX_BYTES
        && stem
            .split(['.', '_', '-', ' ', '[', ']', '(', ')'])
            .any(|tok| matches!(tok, "sample" | "trailer" | "preview"))
}

/// 判断路径是否为外挂字幕文件。
pub fn is_subtitle_file(name: &str) -> bool {
    ext_lower(name).is_some_and(|e| SUBTITLE_EXTENSIONS.contains(&e.as_str()))
}

fn ext_lower(name: &str) -> Option<String> {
    let (_, ext) = name.rsplit_once('.')?;
    (!ext.is_empty() && ext.len() <= 6).then(|| ext.to_ascii_lowercase())
}

fn stem_of(name: &str) -> &str {
    name.rsplit_once('.').map(|(s, _)| s).unwrap_or(name)
}

/// 判断目录名是否为应跳过的 NAS 回收站 / 快照 / 系统垃圾 / 样片目录。
///
/// Jellyfin / 动漫二级特典目录（`Extras`、`Trailers`、`Behind the Scenes`、`Deleted Scenes`、
/// `Featurettes`、`Interviews`、`Bonus`、`Specials`、`特典`、`花絮` 等）会被正常进入并识别为附属特典。
pub fn is_ignored_dir(name: &str) -> bool {
    if name.starts_with('.') {
        return true;
    }
    let lower = name.trim().to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "@eadir"
            | "#recycle"
            | "#snapshot"
            | "@recycle"
            | "@recently-snapshot"
            | "$recycle.bin"
            | "system volume information"
            | "__macosx"
            | "lost+found"
            | "sample"
            | "samples"
    )
}

/// 判断外挂字幕文件名是否与指定视频主干（不含扩展名）严格匹配。
///
/// 匹配规则（大小写不敏感）：
/// - 忽略隐藏点文件（以 `.` 开头）或空视频主干；
/// - 必须为受支持的外挂字幕扩展名（[`SUBTITLE_EXTENSIONS`]）；
/// - 字幕主干必须与 `video_stem` 完全一致（如 `Movie.srt`），或紧跟标准分隔符
///   `.`、`_`、`-`、空格、`(`、`[`（如 `Movie.zh-CN.srt`、`Movie forced.srt`、`Movie.zh-Hans.forced.srt`），
///   避免将 `Movie2.srt` / `MovieExtra.srt` 误匹配给 `Movie.mkv`。
pub fn sidecar_subtitle_matches_stem(sub_file_name: &str, video_stem: &str) -> bool {
    if sub_file_name.starts_with('.') || !is_subtitle_file(sub_file_name) {
        return false;
    }
    let video_stem_lower = video_stem.trim().to_lowercase();
    if video_stem_lower.is_empty() {
        return false;
    }
    let sub_stem_lower = stem_of(sub_file_name).to_lowercase();
    let Some(rest) = sub_stem_lower.strip_prefix(&video_stem_lower) else {
        return false;
    };
    rest.is_empty() || matches!(rest.chars().next(), Some('.' | '_' | '-' | ' ' | '(' | '['))
}

/// 判断外挂字幕文件名是否归属于指定视频主干（并在同目录存在更具体的相似片名时做最长主干消歧）。
///
/// 例如同目录同时存在 `Movie.mkv` 与 `Movie.2024.mkv`（或 `Dune.mkv` 与 `Dune.Part.Two.mkv`）时：
/// - `Movie.2024.zh.srt` 只会匹配 `Movie.2024.mkv`，不会错误关联到 `Movie.mkv`；
/// - 若同目录存在同主干多版本（如 `Movie.mkv` 与 `Movie.mp4`），二者主干长度相同，均可共享 `Movie.zh.srt`。
pub fn sidecar_subtitle_matches_video<I, S>(
    sub_file_name: &str,
    video_stem: &str,
    sibling_video_stems: I,
) -> bool
where
    I: IntoIterator<Item = S>,
    S: AsRef<str>,
{
    if !sidecar_subtitle_matches_stem(sub_file_name, video_stem) {
        return false;
    }
    let target_len = video_stem.trim().to_lowercase().len();
    for sibling in sibling_video_stems {
        let sib = sibling.as_ref().trim();
        let sib_lower = sib.to_lowercase();
        if sib_lower.len() > target_len && sidecar_subtitle_matches_stem(sub_file_name, sib) {
            return false;
        }
    }
    true
}

/// 从外挂字幕文件名后缀提取语言标签（如 `ep01.chs.ass` -> `zh-Hans`，`Movie.zh-Hans.forced.srt` -> `zh-Hans`）。
pub fn detect_subtitle_language(sub_file_name: &str, video_stem: &str) -> Option<String> {
    let sub_stem_lower = stem_of(sub_file_name).to_lowercase();
    let video_stem_lower = video_stem.trim().to_lowercase();
    let suffix = if !video_stem_lower.is_empty() {
        sub_stem_lower
            .strip_prefix(&video_stem_lower)
            .unwrap_or(&sub_stem_lower)
    } else {
        &sub_stem_lower
    }
    .trim_start_matches(['.', '_', '-', ' ', '(', '[']);
    if suffix.is_empty() {
        return None;
    }
    let tokens: Vec<&str> = suffix
        .split(['.', '_', '-', ' ', '(', ')', '[', ']'])
        .filter(|t| !t.is_empty())
        .collect();
    for (idx, &token) in tokens.iter().enumerate() {
        let next = tokens.get(idx + 1).copied();
        match (token, next) {
            ("zh" | "chi" | "zho", Some("cn" | "hans" | "sg" | "chs" | "sc" | "gb")) => {
                return Some("zh-Hans".to_string());
            }
            ("zh" | "chi" | "zho", Some("tw" | "hant" | "hk" | "mo" | "cht" | "tc" | "big5")) => {
                return Some("zh-Hant".to_string());
            }
            ("chs" | "sc" | "gb" | "hans" | "jpsc" | "jpchs", _) => {
                return Some("zh-Hans".to_string());
            }
            ("cht" | "tc" | "big5" | "hant" | "jptc" | "jpcht", _) => {
                return Some("zh-Hant".to_string());
            }
            ("zh" | "chi" | "zho" | "cn", _) => return Some("zh".to_string()),
            ("en" | "eng", _) => return Some("en".to_string()),
            ("ja" | "jp" | "jpn", _) => return Some("ja".to_string()),
            ("ko" | "kor", _) => return Some("ko".to_string()),
            _ => {}
        }
    }
    None
}

/// 遍历 VFS 目录树，输出带文件名解析、NFO、外挂字幕和可选头尾探测的扫描结果。
pub async fn scan_directory(
    vfs: &dyn Vfs,
    root: &VfsPath,
    options: &ScanOptions,
) -> Result<Vec<ScannedVideo>> {
    Ok(scan_directory_with_report(vfs, root, options).await?.videos)
}

/// 遍历 VFS 目录树，并返回包含目录错误标记的完整 [`ScanDirectoryReport`]。
pub async fn scan_directory_with_report(
    vfs: &dyn Vfs,
    root: &VfsPath,
    options: &ScanOptions,
) -> Result<ScanDirectoryReport> {
    let videos = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let sink = std::sync::Arc::clone(&videos);
    let report = scan_directory_streaming(vfs, root, options, move |batch| {
        let sink = std::sync::Arc::clone(&sink);
        async move {
            if let Ok(mut guard) = sink.lock() {
                guard.extend(batch);
            }
            Ok(())
        }
    })
    .await?;
    let collected = std::sync::Arc::try_unwrap(videos)
        .ok()
        .and_then(|m| m.into_inner().ok())
        .unwrap_or_default();
    Ok(ScanDirectoryReport {
        videos: collected,
        had_dir_errors: report.had_dir_errors,
        skipped_paths: report.skipped_paths,
        nfo_fingerprints: report.nfo_fingerprints,
    })
}

/// 流式遍历 VFS 目录树：每个目录完成扫描后立即回调交付批次，且目录内探测按 VFS 建议并发度并行执行。
///
/// 相比一次性攒完全部结果再返回，NAS 首次扫库可在几百毫秒至数秒内开始入库，避免大片库长时间空白。
pub async fn scan_directory_streaming<F, Fut>(
    vfs: &dyn Vfs,
    root: &VfsPath,
    options: &ScanOptions,
    mut on_batch: F,
) -> Result<ScanStreamReport>
where
    F: FnMut(Vec<ScannedVideo>) -> Fut,
    Fut: Future<Output = Result<()>>,
{
    let mut current_level = vec![root.clone()];
    let mut is_root_level = true;
    let mut total_videos = 0u64;
    let mut had_dir_errors = false;
    let mut skipped_paths = Vec::new();
    let mut nfo_fingerprints: HashMap<String, u64> = HashMap::new();
    // 缓存剧集根目录的 `tvshow.nfo`、`season.nfo` 元数据指纹（0 网络读）与按需解析缓存，
    // 以便 `Show/Season 01/ep.mkv` 与 `Show/Season 01/Extras/ep.mkv` 子目录准确继承并支持仅 NFO 变更增量刷新。
    let mut dir_tvshow_meta_cache: HashMap<String, (VfsPath, u64)> = HashMap::new();
    let mut dir_season_meta_cache: HashMap<String, (VfsPath, u64)> = HashMap::new();
    let mut dir_tvshow_parsed_cache: HashMap<String, Option<ParsedNfo>> = HashMap::new();
    let mut dir_season_parsed_cache: HashMap<String, Option<ParsedNfo>> = HashMap::new();
    let mut dir_artwork_cache: HashMap<String, DirArtwork> = HashMap::new();
    let mut dir_artwork_fp_cache: HashMap<String, u64> = HashMap::new();
    let mut shared_index_writable = options.write_shared_index && vfs.capabilities().writable;
    let concurrency = vfs.capabilities().suggested_concurrency.clamp(1, 8);
    let probe_concurrency = concurrency;

    while !current_level.is_empty() {
        if options.is_cancelled() {
            return Err(FiraError::new(ErrorCode::Cancelled, "scan cancelled"));
        }
        // 同一层目录优先遍历正片与分季目录，再遍历 Extras/特典等二级目录，确保流式入库时父影片/剧集先建库；
        // 同层互不为祖先，按 VFS 建议并发度并行执行 `list_dir` 显著加速大库与远端 NAS 遍历。
        current_level.sort_by_key(|p| {
            let is_extra = p.file_name().is_some_and(extras::is_extra_dir_name);
            (is_extra, p.as_str().to_string())
        });
        let mut next_level: Vec<VfsPath> = Vec::new();
        let mut listed_stream = stream::iter(current_level.into_iter().map(|dir| async move {
            if options.is_cancelled() {
                return (
                    dir,
                    Err(FiraError::new(ErrorCode::Cancelled, "scan cancelled")),
                );
            }
            let res = vfs.list_dir(&dir).await;
            (dir, res)
        }))
        .buffered(concurrency);

        while let Some((dir, entries_res)) = listed_stream.next().await {
            if options.is_cancelled() {
                return Err(FiraError::new(ErrorCode::Cancelled, "scan cancelled"));
            }
            let entries = match entries_res {
                Ok(e) => e,
                Err(err) if err.code == ErrorCode::Cancelled => return Err(err),
                Err(err) => {
                    if is_root_level {
                        // 根目录本身列目录失败（断连 / 认证失败 / 路径不存在）必须把错误冒泡给调用方，
                        // 绝不能静默返回空列表假装“扫描成功 0 个文件”。
                        return Err(err);
                    }
                    had_dir_errors = true;
                    tracing::warn!(
                        target: "fira_scanner",
                        dir = %dir.as_str(),
                        error = %fira_vfs::redact_url_credentials(&err.to_string()),
                        "list_dir failed"
                    );
                    continue;
                }
            };

            let mut videos = Vec::new();
            let mut subtitles = Vec::new();
            let mut nfo_files: Vec<(VfsPath, u64, i64)> = Vec::new();
            let mut image_files = Vec::new();
            let mut image_entries: Vec<(VfsPath, u64, i64)> = Vec::new();
            let mut image_meta_map: HashMap<String, (u64, i64)> = HashMap::new();
            let mut sub_dirs = Vec::new();
            let mut has_bdmv_subdir = false;
            let mut has_video_ts_subdir = false;

            for entry in entries {
                let name = entry.path.file_name().unwrap_or_default().to_string();
                match entry.meta.kind {
                    EntryKind::Dir => {
                        if name.eq_ignore_ascii_case("BDMV") {
                            has_bdmv_subdir = true;
                        } else if name.eq_ignore_ascii_case("VIDEO_TS") {
                            has_video_ts_subdir = true;
                        }
                        if !is_ignored_dir(&name) {
                            sub_dirs.push(entry.path);
                        }
                    }
                    EntryKind::File => {
                        // 跳过隐藏点文件与 macOS AppleDouble 资源分叉（如 `._Movie.mkv`）
                        if name.starts_with('.') {
                            continue;
                        }
                        let lower = name.to_ascii_lowercase();
                        if is_video_file(&lower) {
                            let extra_hit =
                                extras::detect_jellyfin_extra(entry.path.as_str(), &name);
                            let keep_as_extra = extra_hit.as_ref().is_some_and(|e| {
                                // 根目录裸 `-sample` 垃圾样片仍过滤；位于影片目录或特典子目录内的特典全部保留
                                !(e.extra_kind == "sample"
                                    && !e.matched_by_dir
                                    && e.parent_dir.is_none()
                                    && entry.meta.size < SAMPLE_JUNK_MAX_BYTES)
                            });
                            if keep_as_extra || !is_ignored_video_file(&name, entry.meta.size) {
                                videos.push(entry);
                            }
                        } else if is_subtitle_file(&lower) {
                            subtitles.push(entry.path);
                        } else if lower.ends_with(".nfo")
                            || matches!(lower.as_str(), "movie.xml" | "series.xml" | "season.xml")
                        {
                            nfo_files.push((entry.path, entry.meta.size, entry.meta.mtime_ms));
                        } else if is_image_file(&lower) {
                            image_meta_map.insert(
                                entry.path.as_str().to_string(),
                                (entry.meta.size, entry.meta.mtime_ms),
                            );
                            image_entries.push((
                                entry.path.clone(),
                                entry.meta.size,
                                entry.meta.mtime_ms,
                            ));
                            image_files.push(entry.path);
                        }
                    }
                    EntryKind::Other => {}
                }
            }

            // 探测 Emby 专属侧车子目录：`metadata/`（单集缩略图与 XML）、`extrafanart/`、`backdrops/`
            let mut emby_metadata_images: Vec<VfsPath> = Vec::new();
            let mut emby_metadata_image_entries: Vec<(VfsPath, u64, i64)> = Vec::new();
            let mut emby_metadata_xmls: Vec<(VfsPath, u64, i64)> = Vec::new();
            let mut emby_extra_backdrop: Option<VfsPath> = None;
            let mut emby_extra_backdrop_entry: Option<(VfsPath, u64, i64)> = None;
            for sd in &sub_dirs {
                let sname = sd.file_name().unwrap_or_default().to_ascii_lowercase();
                if sname == "metadata" {
                    if let Ok(meta_entries) = vfs.list_dir(sd).await {
                        for me in meta_entries {
                            if me.meta.kind != EntryKind::File {
                                continue;
                            }
                            let mname = me.path.file_name().unwrap_or_default();
                            if mname.starts_with('.') {
                                continue;
                            }
                            let mlower = mname.to_ascii_lowercase();
                            if is_image_file(&mlower) {
                                image_meta_map.insert(
                                    me.path.as_str().to_string(),
                                    (me.meta.size, me.meta.mtime_ms),
                                );
                                emby_metadata_image_entries.push((
                                    me.path.clone(),
                                    me.meta.size,
                                    me.meta.mtime_ms,
                                ));
                                emby_metadata_images.push(me.path);
                            } else if mlower.ends_with(".xml") || mlower.ends_with(".nfo") {
                                emby_metadata_xmls.push((me.path, me.meta.size, me.meta.mtime_ms));
                            }
                        }
                    }
                } else if matches!(sname.as_str(), "extrafanart" | "backdrops")
                    && emby_extra_backdrop.is_none()
                {
                    if let Ok(fan_entries) = vfs.list_dir(sd).await {
                        let mut fan_imgs: Vec<(VfsPath, u64, i64)> = fan_entries
                            .into_iter()
                            .filter(|fe| {
                                fe.meta.kind == EntryKind::File
                                    && fe.path.file_name().is_some_and(|n| {
                                        !n.starts_with('.')
                                            && is_image_file(&n.to_ascii_lowercase())
                                    })
                            })
                            .map(|fe| (fe.path, fe.meta.size, fe.meta.mtime_ms))
                            .collect();
                        fan_imgs.sort_by(|a, b| a.0.as_str().cmp(b.0.as_str()));
                        if let Some((fp, fsz, fmt)) = fan_imgs.into_iter().next() {
                            image_meta_map.insert(fp.as_str().to_string(), (fsz, fmt));
                            emby_extra_backdrop = Some(fp.clone());
                            emby_extra_backdrop_entry = Some((fp, fsz, fmt));
                        }
                    }
                }
            }
            nfo_files.extend(emby_metadata_xmls.iter().cloned());
            let mut artwork_entries: Vec<(VfsPath, u64, i64)> = image_entries;
            artwork_entries.extend(emby_metadata_image_entries);
            if let Some(extra_bg) = emby_extra_backdrop_entry {
                artwork_entries.push(extra_bg);
            }

            let dir_art = select_dir_artwork(&image_files);
            let mut poster = dir_art.poster.clone();
            let mut backdrop = dir_art.backdrop.clone().or(emby_extra_backdrop);
            let mut clearlogo = dir_art.clearlogo.clone();
            let mut season_posters = dir_art.season_posters.clone();
            let mut season_all_poster = dir_art.season_all_poster.clone();

            // 若当前目录为蓝光原盘根目录（存在 `BDMV/index.bdmv` 或 `BDMV/MovieObject.bdmv`），
            // 将整个 BDMV 目录折叠为单条蓝光原盘条目，不再递归扫描 `BDMV/STREAM/*.m2ts` 碎片。
            if has_bdmv_subdir {
                let bdmv_index = dir.join("BDMV").join("index.bdmv");
                let bdmv_mobj = dir.join("BDMV").join("MovieObject.bdmv");
                let index_meta = match vfs.stat(&bdmv_index).await {
                    Ok(m) => Some((bdmv_index, m)),
                    Err(_) => vfs.stat(&bdmv_mobj).await.ok().map(|m| (bdmv_mobj, m)),
                };
                if let Some((descriptor_path, descriptor_meta)) = index_meta {
                    let disc_menu = bdmv::inspect_bdmv_disc(vfs, &dir).await.ok();
                    let folder_title = dir
                        .file_name()
                        .filter(|s| !s.is_empty())
                        .unwrap_or("Blu-ray Disc");
                    let mut parsed = smart_parser::parse_disc_dir_smart(&dir);
                    if let Some(disc_title) = disc_menu
                        .as_ref()
                        .and_then(|m| m.disc_title.as_deref())
                        .map(str::trim)
                        .filter(|s| !s.is_empty() && !bdmv::is_generic_bdmv_disc_title(s))
                    {
                        let disc_parsed = parse_video_filename(&format!("{disc_title}.bdmv"), None);
                        if !disc_parsed.title.is_empty() {
                            parsed.title = disc_parsed.title;
                        }
                        if disc_parsed.secondary_title.is_some() && parsed.secondary_title.is_none()
                        {
                            parsed.secondary_title = disc_parsed.secondary_title;
                        }
                        if disc_parsed.year.is_some() {
                            parsed.year = disc_parsed.year;
                        }
                        if parsed.resolution.is_none() {
                            parsed.resolution = disc_parsed.resolution;
                        }
                        if parsed.hdr == HdrFormat::Sdr {
                            parsed.hdr = disc_parsed.hdr;
                        }
                        if parsed.video_codec.is_none() {
                            parsed.video_codec = disc_parsed.video_codec;
                        }
                    }
                    let mut item_nfo = None;
                    if options.read_nfo {
                        if let Some((nfo_path, _, _)) = nfo_files
                            .iter()
                            .find(|(p, _, _)| {
                                p.file_name()
                                    .unwrap_or_default()
                                    .eq_ignore_ascii_case("movie.nfo")
                            })
                            .or_else(|| {
                                nfo_files.iter().find(|(p, _, _)| {
                                    p.file_name()
                                        .unwrap_or_default()
                                        .eq_ignore_ascii_case("movie.xml")
                                })
                            })
                            .or_else(|| nfo_files.first())
                        {
                            item_nfo = read_nfo_file(vfs, nfo_path).await;
                        }
                    }
                    // 若光盘根目录无侧车海报，自动从 `BDMV/META/DL/bdmt_*.xml` 选取最高分辨率原生缩略图
                    let disc_poster = if poster.is_some() {
                        poster.clone()
                    } else if let Some(ref menu) = disc_menu {
                        bdmv::resolve_bdmv_thumbnail_path(vfs, &dir, &menu.thumbnails).await
                    } else {
                        None
                    };
                    // 汇总 `BDMV/STREAM/*.m2ts` 实际体积（若为空则回退至 `index.bdmv` 大小）
                    let stream_dir = dir.join("BDMV").join("STREAM");
                    let total_disc_size = match vfs.list_dir(&stream_dir).await {
                        Ok(stream_entries) => {
                            let sum: u64 = stream_entries
                                .iter()
                                .filter(|e| {
                                    e.meta.kind == EntryKind::File
                                        && e.path.file_name().is_some_and(|n| {
                                            n.to_ascii_lowercase().ends_with(".m2ts")
                                        })
                                })
                                .map(|e| e.meta.size)
                                .sum();
                            if sum > 0 {
                                sum
                            } else {
                                descriptor_meta.size
                            }
                        }
                        Err(_) => descriptor_meta.size,
                    };
                    // 顺带收集光盘根目录与 `Subs/`/`Subtitles/` 下的外挂字幕（仅遍历实际存在的子目录，避免 Windows 大小写重复与无效网络 IO）
                    let mut bdmv_subs = subtitles.clone();
                    for sd in &sub_dirs {
                        if sd.file_name().is_some_and(|n| {
                            let l = n.to_ascii_lowercase();
                            l == "subs" || l == "subtitles"
                        }) {
                            if let Ok(sub_entries) = vfs.list_dir(sd).await {
                                for se in sub_entries {
                                    if se.meta.kind == EntryKind::File
                                        && is_subtitle_file(se.path.file_name().unwrap_or_default())
                                    {
                                        bdmv_subs.push(se.path);
                                    }
                                }
                            }
                        }
                    }
                    let external_subtitles: Vec<MediaStreamInfo> = bdmv_subs
                        .iter()
                        .enumerate()
                        .map(|(idx, sub_path)| {
                            let sub_name = sub_path.file_name().unwrap_or_default();
                            let format = ext_lower(sub_name).unwrap_or_else(|| "srt".to_string());
                            let lang = detect_subtitle_language(sub_name, folder_title);
                            MediaStreamInfo {
                                index: -((idx as i32) + 1),
                                kind: StreamKind::Subtitle,
                                codec: format,
                                language: lang,
                                title: Some(sub_name.to_string()),
                                width: None,
                                height: None,
                                channels: None,
                                is_default: false,
                                is_forced: false,
                                is_external: true,
                                external_path: Some(sub_path.as_str().to_string()),
                            }
                        })
                        .collect();
                    let probe = build_bdmv_probe_info(disc_menu.as_ref());
                    total_videos += 1;
                    on_batch(vec![ScannedVideo {
                        path: descriptor_path,
                        size: total_disc_size,
                        mtime_ms: descriptor_meta.mtime_ms,
                        parsed,
                        nfo: item_nfo,
                        series_nfo: None,
                        season_nfo: None,
                        probe: Some(probe),
                        external_subtitles,
                        sidecar_poster: disc_poster,
                        sidecar_backdrop: backdrop.clone(),
                        sidecar_clearlogo: clearlogo.clone(),
                        sidecar_season_poster: None,
                        sidecar_episode_thumb: None,
                    }])
                    .await?;
                    // 仅跳过 BDMV 内部光盘结构目录，同级其他目录（如有）仍正常继续遍历
                    for sd in sub_dirs {
                        let sname = sd.file_name().unwrap_or_default();
                        if !matches!(
                            sname.to_ascii_uppercase().as_str(),
                            "BDMV" | "CERTIFICATE" | "AACS" | "MAKEMKV" | "ANY!" | "BDSVM" | "SLY!"
                        ) {
                            next_level.push(sd);
                        }
                    }
                    continue;
                }
            }

            // 若当前目录包含 DVD `VIDEO_TS` 结构（含 `VIDEO_TS.IFO` 或 `VTS_*.VOB`），
            // 折叠为单条 `dvd` 影片条目并继承多级祖先目录片名，不再展开内部 VOB 碎片。
            if has_video_ts_subdir {
                let vts_dir = dir.join("VIDEO_TS");
                if let Ok(vts_entries) = vfs.list_dir(&vts_dir).await {
                    let ifo_entry = vts_entries.iter().find(|e| {
                        e.meta.kind == EntryKind::File
                            && e.path
                                .file_name()
                                .is_some_and(|n| n.eq_ignore_ascii_case("VIDEO_TS.IFO"))
                    });
                    let vob_entries: Vec<_> = vts_entries
                        .iter()
                        .filter(|e| {
                            e.meta.kind == EntryKind::File
                                && e.path
                                    .file_name()
                                    .is_some_and(|n| n.to_ascii_lowercase().ends_with(".vob"))
                        })
                        .collect();
                    if let Some(descriptor) = ifo_entry.or_else(|| vob_entries.first().copied()) {
                        let parsed = smart_parser::parse_disc_dir_smart(&dir);
                        let total_vob_size: u64 = vob_entries.iter().map(|e| e.meta.size).sum();
                        let disc_size = if total_vob_size > 0 {
                            total_vob_size
                        } else {
                            descriptor.meta.size
                        };
                        let mut item_nfo = None;
                        if options.read_nfo {
                            if let Some((nfo_path, _, _)) = nfo_files
                                .iter()
                                .find(|(p, _, _)| {
                                    p.file_name()
                                        .unwrap_or_default()
                                        .eq_ignore_ascii_case("movie.nfo")
                                })
                                .or_else(|| {
                                    nfo_files.iter().find(|(p, _, _)| {
                                        p.file_name()
                                            .unwrap_or_default()
                                            .eq_ignore_ascii_case("movie.xml")
                                    })
                                })
                                .or_else(|| nfo_files.first())
                            {
                                item_nfo = read_nfo_file(vfs, nfo_path).await;
                            }
                        }
                        let probe = VideoProbeInfo {
                            container: "dvd".to_string(),
                            ..Default::default()
                        };
                        total_videos += 1;
                        on_batch(vec![ScannedVideo {
                            path: descriptor.path.clone(),
                            size: disc_size,
                            mtime_ms: descriptor.meta.mtime_ms,
                            parsed,
                            nfo: item_nfo,
                            series_nfo: None,
                            season_nfo: None,
                            probe: Some(probe),
                            external_subtitles: Vec::new(),
                            sidecar_poster: poster.clone(),
                            sidecar_backdrop: backdrop.clone(),
                            sidecar_clearlogo: clearlogo.clone(),
                            sidecar_season_poster: None,
                            sidecar_episode_thumb: None,
                        }])
                        .await?;
                        for sd in sub_dirs {
                            let sname = sd.file_name().unwrap_or_default();
                            if !matches!(
                                sname.to_ascii_uppercase().as_str(),
                                "VIDEO_TS" | "AUDIO_TS" | "JACKET_P"
                            ) {
                                next_level.push(sd);
                            }
                        }
                        continue;
                    }
                }
            }

            // 优先遍历正片与分季目录，再遍历 Extras/特典等二级目录，确保流式入库时父影片/剧集先建库。
            // Emby 元数据/艺术图辅助目录（`metadata`/`extrafanart`/`extrathumbs`/`backdrops`）已在上方读取，不再作为视频目录递归。
            sub_dirs.sort_by_key(|p| {
                let is_extra = p.file_name().is_some_and(extras::is_extra_dir_name);
                (is_extra, p.as_str().to_string())
            });
            for sd in &sub_dirs {
                let is_emby_aux = sd.file_name().is_some_and(|n| {
                    matches!(
                        n.to_ascii_lowercase().as_str(),
                        "metadata" | "extrafanart" | "extrathumbs" | "backdrops"
                    )
                });
                if !is_emby_aux {
                    next_level.push(sd.clone());
                }
            }

            // 即使当前目录不含直属视频（典型结构：`Show/tvshow.nfo` + `Show/poster.jpg` + `Show/Season 01/ep.mkv`），
            // 也先记录该目录的 `tvshow.nfo`/`series.xml`、`season.nfo`/`season.xml` 元数据指纹与侧车艺术图供子目录继承。
            let mut local_tvshow_entry: Option<(VfsPath, u64)> = None;
            let mut local_season_entry: Option<(VfsPath, u64)> = None;
            if options.read_nfo {
                if let Some((tv_path, tv_size, tv_mtime)) = nfo_files
                    .iter()
                    .find(|(p, _, _)| {
                        p.file_name()
                            .unwrap_or_default()
                            .eq_ignore_ascii_case("tvshow.nfo")
                    })
                    .or_else(|| {
                        nfo_files.iter().find(|(p, _, _)| {
                            p.file_name()
                                .unwrap_or_default()
                                .eq_ignore_ascii_case("series.xml")
                        })
                    })
                {
                    let lower_tv = tv_path.file_name().unwrap_or_default().to_ascii_lowercase();
                    let fp = hash_nfo_entry(&lower_tv, *tv_size, *tv_mtime);
                    let entry = (tv_path.clone(), fp);
                    dir_tvshow_meta_cache.insert(dir.as_str().to_string(), entry.clone());
                    local_tvshow_entry = Some(entry);
                }
                if let Some((season_path, s_size, s_mtime)) = nfo_files
                    .iter()
                    .find(|(p, _, _)| {
                        p.file_name()
                            .unwrap_or_default()
                            .eq_ignore_ascii_case("season.nfo")
                    })
                    .or_else(|| {
                        nfo_files.iter().find(|(p, _, _)| {
                            p.file_name()
                                .unwrap_or_default()
                                .eq_ignore_ascii_case("season.xml")
                        })
                    })
                {
                    let lower_sn = season_path
                        .file_name()
                        .unwrap_or_default()
                        .to_ascii_lowercase();
                    let fp = hash_nfo_entry(&lower_sn, *s_size, *s_mtime);
                    let entry = (season_path.clone(), fp);
                    dir_season_meta_cache.insert(dir.as_str().to_string(), entry.clone());
                    local_season_entry = Some(entry);
                }
            }
            let effective_dir_art = DirArtwork {
                poster: poster.clone(),
                backdrop: backdrop.clone(),
                clearlogo: clearlogo.clone(),
                season_posters: season_posters.clone(),
                season_all_poster: season_all_poster.clone(),
            };
            if !effective_dir_art.is_empty() {
                let dir_art_fp = hash_dir_artwork_fp(&effective_dir_art, &image_meta_map);
                if dir_art_fp != 0 {
                    dir_artwork_fp_cache.insert(dir.as_str().to_string(), dir_art_fp);
                }
                dir_artwork_cache.insert(dir.as_str().to_string(), effective_dir_art);
            }

            if videos.is_empty() {
                continue;
            }

            let cur_dir_is_season = dir.file_name().is_some_and(is_season_dir_name);
            let cur_dir_season_poster = if cur_dir_is_season {
                dir_art.poster.clone()
            } else {
                None
            };

            // 若本目录无 `tvshow.nfo` / `season.nfo` 或海报（如位于 `Show/Season 01/` 或 `Show/Season 01/Extras/` 下），
            // 自动向最多 3 级祖先目录回退继承；位于分季目录内时，剧集主海报优先继承剧集根目录 `poster.*`。
            let mut effective_tvshow_entry = local_tvshow_entry.clone();
            let mut effective_season_entry = local_season_entry.clone();
            let mut inherited_tvshow_fp: u64 = 0;
            let mut inherited_season_fp: u64 = 0;
            let mut inherited_artwork_fp: u64 = 0;
            let mut ancestor_cursor = dir.parent();
            for depth in 0..3u32 {
                let Some(anc) = ancestor_cursor else {
                    break;
                };
                if effective_tvshow_entry.is_none() {
                    if let Some((anc_path, fp)) = dir_tvshow_meta_cache.get(anc.as_str()) {
                        effective_tvshow_entry = Some((anc_path.clone(), *fp));
                        inherited_tvshow_fp = *fp;
                    }
                }
                if effective_season_entry.is_none() {
                    if let Some((anc_path, fp)) = dir_season_meta_cache.get(anc.as_str()) {
                        effective_season_entry = Some((anc_path.clone(), *fp));
                        inherited_season_fp = *fp;
                    }
                }
                if let Some(parent_art) = dir_artwork_cache.get(anc.as_str()) {
                    if cur_dir_is_season {
                        if let Some(ref show_poster) = parent_art.poster {
                            poster = Some(show_poster.clone());
                        }
                    } else if poster.is_none() {
                        poster = parent_art.poster.clone();
                    }
                    if backdrop.is_none() {
                        backdrop = parent_art.backdrop.clone();
                    }
                    if clearlogo.is_none() {
                        clearlogo = parent_art.clearlogo.clone();
                    }
                    for (sno, spath) in &parent_art.season_posters {
                        season_posters.entry(*sno).or_insert_with(|| spath.clone());
                    }
                    if season_all_poster.is_none() {
                        season_all_poster = parent_art.season_all_poster.clone();
                    }
                    if let Some(&anc_art_fp) = dir_artwork_fp_cache.get(anc.as_str()) {
                        inherited_artwork_fp ^= anc_art_fp.rotate_left(depth * 11 + 5);
                        if inherited_artwork_fp == 0 {
                            inherited_artwork_fp = 1;
                        }
                    }
                }
                ancestor_cursor = anc.parent();
            }
            let inherited_nfo_fp = inherited_tvshow_fp ^ inherited_season_fp.rotate_left(7);
            // 先计算目录及继承祖先 `.nfo` 与本地侧车艺术图指纹，再做 `known_files` 增量跳过判定：
            // 这样仅编辑 sidecar/`movie.nfo`/`tvshow.nfo`/`season.nfo` 或仅增改 `poster.jpg`/`fanart.jpg`/`clearlogo.png` 等侧车图也能被增量扫描及时感知。
            let dir_nfo_fingerprint = if options.read_nfo {
                compute_dir_nfo_fingerprint(
                    &nfo_files,
                    &artwork_entries,
                    inherited_nfo_fp,
                    inherited_artwork_fp,
                )
            } else {
                0
            };

            // 仅在存在 `Subs` / `Subtitles` 子目录时顺带收集外挂字幕（避免重复与无效网络列目录）
            for sd in &sub_dirs {
                if sd.file_name().is_some_and(|n| {
                    let l = n.to_ascii_lowercase();
                    l == "subs" || l == "subtitles"
                }) {
                    if let Ok(sub_entries) = vfs.list_dir(sd).await {
                        for se in sub_entries {
                            if se.meta.kind == EntryKind::File
                                && is_subtitle_file(se.path.file_name().unwrap_or_default())
                            {
                                subtitles.push(se.path);
                            }
                        }
                    }
                }
            }

            // 分析同目录兄弟文件是否属于剧集集合（拯救 `繁花/01.mkv` 等无 `Season` 子目录的散落分集），
            // 并对每个视频运行 7 阶段多级祖先融合智能解析器。
            let video_names: Vec<String> = videos
                .iter()
                .map(|v| v.path.file_name().unwrap_or_default().to_string())
                .collect();
            let dir_video_stems: Vec<String> =
                video_names.iter().map(|n| stem_of(n).to_string()).collect();
            let video_name_refs: Vec<&str> = video_names.iter().map(String::as_str).collect();
            let dir_sibling_hint = smart_parser::analyze_dir_siblings(&video_name_refs);

            // 对每个视频运行智能解析（自动识别 Jellyfin / 动漫二级特典文件夹与后缀），
            // 仅跳过无任何所属父影片/剧集目录的根目录孤立特典文件夹（如 `<root>/Trailers/Ghost.mkv`）。
            // 命中 `known_files` 且视频 `(size, mtime_ms)` 与关联 `.nfo` 指纹均未变化时直接跳过探针、NFO 与重复入库；
            // 若仅 `.nfo` 变更，则刷新 NFO 元数据并标记 `video_unchanged = true` 以复用既有视频探针结果。
            let mut eligible_videos = Vec::with_capacity(videos.len());
            let mut skipped_in_dir = 0usize;
            for (video, file_name) in videos.into_iter().zip(video_names) {
                let video_nfo_fp = if options.read_nfo {
                    compute_video_nfo_fingerprint(
                        &file_name,
                        &nfo_files,
                        &artwork_entries,
                        inherited_tvshow_fp,
                        inherited_season_fp,
                        inherited_artwork_fp,
                    )
                } else {
                    0
                };
                let mut video_unchanged = false;
                let known_probe_needs_dv_backfill = options.probe_headers
                    && options
                        .known_probes
                        .get(video.path.as_str())
                        .is_some_and(probe_needs_dv_backfill);
                if !known_probe_needs_dv_backfill {
                    if let Some(&(known_size, known_mtime)) =
                        options.known_files.get(video.path.as_str())
                    {
                        if known_size == video.meta.size && known_mtime == video.meta.mtime_ms {
                            video_unchanged = true;
                            let nfo_changed = if !options.read_nfo {
                                false
                            } else if let Some(&known_fp) =
                                options.known_nfo_fingerprints.get(video.path.as_str())
                            {
                                known_fp != video_nfo_fp
                            } else {
                                options.track_nfo_changes && video_nfo_fp != 0
                            };
                            if !nfo_changed {
                                skipped_paths.push(video.path.as_str().to_string());
                                nfo_fingerprints
                                    .insert(video.path.as_str().to_string(), video_nfo_fp);
                                skipped_in_dir += 1;
                                continue;
                            }
                        }
                    }
                }
                let fresh_parsed =
                    smart_parser::parse_path_smart(&video.path, Some(&dir_sibling_hint));
                if fresh_parsed.is_extra()
                    && fresh_parsed.extra_parent_dir.is_none()
                    && fresh_parsed.extra_parent_title.is_none()
                {
                    continue;
                }
                nfo_fingerprints.insert(video.path.as_str().to_string(), video_nfo_fp);
                eligible_videos.push((video, file_name, fresh_parsed, video_unchanged));
            }
            if eligible_videos.is_empty() {
                continue;
            }

            // 按需解析当前目录或祖先目录的 `tvshow.nfo` 与 `season.nfo`（已跳过目录零读取）。
            let dir_tvshow_nfo: Option<ParsedNfo> = if options.read_nfo {
                if let Some((ref tv_path, _)) = effective_tvshow_entry {
                    let key = tv_path.as_str().to_string();
                    if let Some(cached) = dir_tvshow_parsed_cache.get(&key) {
                        cached.clone()
                    } else {
                        let parsed = read_nfo_file(vfs, tv_path).await;
                        dir_tvshow_parsed_cache.insert(key, parsed.clone());
                        parsed
                    }
                } else {
                    None
                }
            } else {
                None
            };
            let dir_season_nfo: Option<ParsedNfo> = if options.read_nfo {
                if let Some((ref season_path, _)) = effective_season_entry {
                    let key = season_path.as_str().to_string();
                    if let Some(cached) = dir_season_parsed_cache.get(&key) {
                        cached.clone()
                    } else {
                        let parsed = read_nfo_file(vfs, season_path).await;
                        dir_season_parsed_cache.insert(key, parsed.clone());
                        parsed
                    }
                } else {
                    None
                }
            } else {
                None
            };

            // 尝试加载该目录的 .fira/index 共享分片（命中 size + mtime 且 nfo_fingerprint 未变更时跳过 NFO 与探针网络读；
            // 即使 nfo_fingerprint 变更导致 NFO 缓存失效，仍可保留匹配 `(size, mtime_ms)` 的旧探针结果复用）。
            let raw_shard = if options.use_shared_index {
                shared_index::read_shard(vfs, &dir).await.ok().flatten()
            } else {
                None
            };
            let shard_nfo_valid = raw_shard.as_ref().is_some_and(|(hdr, _)| {
                !options.read_nfo
                    || if dir_nfo_fingerprint == 0 {
                        hdr.nfo_fingerprint.is_none_or(|fp| fp == 0)
                    } else {
                        hdr.nfo_fingerprint == Some(dir_nfo_fingerprint)
                    }
            });
            let cached_map: HashMap<String, ShardEntry> = if shard_nfo_valid {
                raw_shard
                    .as_ref()
                    .map(|(_, list)| list.iter().cloned().map(|e| (e.name.clone(), e)).collect())
                    .unwrap_or_default()
            } else {
                HashMap::new()
            };
            let shard_probe_map: HashMap<String, (u64, i64, VideoProbeInfo)> = raw_shard
                .map(|(_, list)| {
                    list.into_iter()
                        .filter_map(|e| e.probe.map(|p| (e.name, (e.size, e.mtime_ms, p))))
                        .collect()
                })
                .unwrap_or_default();

            let mut shard_dirty = cached_map.len() != eligible_videos.len();
            let has_cache_miss = eligible_videos.iter().any(|(video, file_name, _, _)| {
                cached_map
                    .get(file_name)
                    .filter(|e| {
                        e.size == video.meta.size
                            && e.mtime_ms == video.meta.mtime_ms
                            && (!options.probe_headers
                                || e.probe
                                    .as_ref()
                                    .is_some_and(|p| !probe_needs_dv_backfill(p)))
                    })
                    .is_none()
            });

            let mut dir_movie_nfo: Option<ParsedNfo> = None;
            if has_cache_miss && options.read_nfo {
                if let Some((nfo_path, _, _)) = nfo_files
                    .iter()
                    .find(|(p, _, _)| {
                        p.file_name()
                            .unwrap_or_default()
                            .eq_ignore_ascii_case("movie.nfo")
                    })
                    .or_else(|| {
                        nfo_files.iter().find(|(p, _, _)| {
                            p.file_name()
                                .unwrap_or_default()
                                .eq_ignore_ascii_case("movie.xml")
                        })
                    })
                {
                    dir_movie_nfo = read_nfo_file(vfs, nfo_path).await;
                }
            }

            let dir_movie_nfo_ref = &dir_movie_nfo;
            let dir_tvshow_nfo_ref = &dir_tvshow_nfo;
            let dir_season_nfo_ref = &dir_season_nfo;
            let nfo_files_ref = &nfo_files;
            let subtitles_ref = &subtitles;
            let image_files_ref = &image_files;
            let emby_metadata_images_ref = &emby_metadata_images;
            let poster_ref = &poster;
            let backdrop_ref = &backdrop;
            let clearlogo_ref = &clearlogo;
            let cur_dir_season_poster_ref = &cur_dir_season_poster;
            let season_posters_ref = &season_posters;
            let season_all_poster_ref = &season_all_poster;
            let cached_map_ref = &cached_map;
            let shard_probe_map_ref = &shard_probe_map;
            let dir_video_stems_ref = &dir_video_stems;

            let processed_dir: Vec<(ShardEntry, ScannedVideo, bool)> =
            stream::iter(eligible_videos.into_iter().map(
                |(video, file_name, fresh_parsed, video_unchanged)| async move {
                    let v_stem = stem_of(&file_name);
                    let v_stem_lower = v_stem.to_ascii_lowercase();

                    // 匹配外挂字幕（直接来自已列出的目录项，无额外网络 IO；
                    // 严格分隔符边界 + 同目录相似片名最长主干消歧，与实时播放侧车发现保持统一）
                    let mut ext_subs = Vec::new();
                    for (idx, sub_path) in subtitles_ref.iter().enumerate() {
                        let sub_name = sub_path.file_name().unwrap_or_default();
                        if sidecar_subtitle_matches_video(
                            sub_name,
                            v_stem,
                            dir_video_stems_ref.iter().map(String::as_str),
                        ) {
                            let format = ext_lower(sub_name).unwrap_or_else(|| "srt".to_string());
                            let lang = detect_subtitle_language(sub_name, v_stem);
                            ext_subs.push(MediaStreamInfo {
                                index: -((idx as i32) + 1),
                                kind: StreamKind::Subtitle,
                                codec: format,
                                language: lang,
                                title: Some(sub_name.to_string()),
                                width: None,
                                height: None,
                                channels: None,
                                is_default: false,
                                is_forced: false,
                                is_external: true,
                                external_path: Some(sub_path.as_str().to_string()),
                            });
                        }
                    }

                    let cache_hit = cached_map_ref.get(&file_name).filter(|e| {
                        e.size == video.meta.size
                            && e.mtime_ms == video.meta.mtime_ms
                            && (!options.probe_headers
                                || e.probe
                                    .as_ref()
                                    .is_some_and(|p| !probe_needs_dv_backfill(p)))
                    });

                    let (mut parsed, item_nfo, series_nfo, season_nfo, probe, entry_dirty) =
                        if let Some(hit) = cache_hit {
                            let upgraded = hit.parsed != fresh_parsed;
                            (
                                fresh_parsed,
                                hit.nfo.clone(),
                                hit.series_nfo.clone(),
                                hit.season_nfo.clone().or_else(|| dir_season_nfo_ref.clone()),
                                hit.probe.clone(),
                                upgraded,
                            )
                        } else {
                            let mut item_nfo = None;
                            if options.read_nfo {
                                // 优先同名 `.nfo`，其次 Emby `metadata/<stem>.xml`，最后目录级 `movie.nfo`/`movie.xml`
                                let matched_nfo = nfo_files_ref
                                    .iter()
                                    .find(|(p, _, _)| {
                                        let name = p.file_name().unwrap_or_default();
                                        name.to_ascii_lowercase().ends_with(".nfo")
                                            && stem_of(name).eq_ignore_ascii_case(v_stem)
                                    })
                                    .or_else(|| {
                                        nfo_files_ref.iter().find(|(p, _, _)| {
                                            let name = p.file_name().unwrap_or_default();
                                            name.to_ascii_lowercase().ends_with(".xml")
                                                && stem_of(name).eq_ignore_ascii_case(v_stem)
                                        })
                                    });
                                if let Some((matched_path, _, _)) = matched_nfo {
                                    item_nfo = read_nfo_file(vfs, matched_path).await;
                                } else if !fresh_parsed.is_extra() && dir_movie_nfo_ref.is_some() {
                                    item_nfo = dir_movie_nfo_ref.clone();
                                }
                            }

                            let reusable_shard_probe = || {
                                shard_probe_map_ref
                                    .get(&file_name)
                                    .filter(|(sz, mt, p)| {
                                        *sz == video.meta.size
                                            && *mt == video.meta.mtime_ms
                                            && (!options.probe_headers
                                                || !probe_needs_dv_backfill(p))
                                    })
                                    .map(|(_, _, p)| p.clone())
                            };
                            let reused_probe = if video_unchanged {
                                options
                                    .known_probes
                                    .get(video.path.as_str())
                                    .filter(|p| {
                                        !options.probe_headers || !probe_needs_dv_backfill(p)
                                    })
                                    .cloned()
                                    .or_else(reusable_shard_probe)
                            } else {
                                reusable_shard_probe()
                            };

                            let probe = if options.is_cancelled() {
                                None
                            } else if reused_probe.is_some() {
                                reused_probe
                            } else if video_unchanged {
                                // 视频文件 `(size, mtime_ms)` 未变更且仅因 `.nfo` 变更触发增量刷新：
                                // 跳过昂贵的容器头尾重探，由入库层保留数据库已有探测与内封轨信息。
                                None
                            } else if options.probe_headers {
                                if ext_lower(&file_name).as_deref() == Some("iso") {
                                    let mut info = VideoProbeInfo {
                                        container: "iso".to_string(),
                                        ..Default::default()
                                    };
                                    if let Ok(head) = vfs
                                        .read_range(&video.path, 0..video.meta.size.min(64 * 1024))
                                        .await
                                    {
                                        if bdmv::detect_bluray_iso_signature(&head) {
                                            info.container = "bdmv_iso".to_string();
                                        }
                                    }
                                    Some(info)
                                } else {
                                    match fira_media_probe::probe_vfs(
                                        vfs,
                                        &video.path,
                                        Some(video.meta.size),
                                    )
                                    .await
                                    {
                                        Ok(p) => Some(p),
                                        Err(err) => {
                                            tracing::debug!(
                                                target: "fira_scanner",
                                                path = %video.path.as_str(),
                                                error = %fira_vfs::redact_url_credentials(&err.to_string()),
                                                "media probe failed, continuing with filename metadata"
                                            );
                                            None
                                        }
                                    }
                                }
                            } else {
                                None
                            };

                            (
                                fresh_parsed,
                                item_nfo,
                                dir_tvshow_nfo_ref.clone(),
                                dir_season_nfo_ref.clone(),
                                probe,
                                true,
                            )
                        };

                    apply_nfo_kind_override(&mut parsed, item_nfo.as_ref(), series_nfo.as_ref());

                    let shard_entry = ShardEntry {
                        name: file_name,
                        size: video.meta.size,
                        mtime_ms: video.meta.mtime_ms,
                        parsed: parsed.clone(),
                        nfo: item_nfo.clone(),
                        series_nfo: series_nfo.clone(),
                        season_nfo: season_nfo.clone(),
                        probe: probe.clone(),
                    };

                    let is_episode = parsed.kind == fira_types::MediaKind::Episode;
                    let stem_art = select_video_stem_artwork(
                        image_files_ref,
                        &v_stem_lower,
                        is_episode,
                    );
                    let effective_poster = if is_episode {
                        poster_ref.clone()
                    } else {
                        stem_art.poster.or_else(|| poster_ref.clone())
                    };
                    let effective_backdrop = if is_episode {
                        backdrop_ref.clone()
                    } else {
                        stem_art.backdrop.or_else(|| backdrop_ref.clone())
                    };
                    let effective_clearlogo = stem_art
                        .clearlogo
                        .or_else(|| clearlogo_ref.clone());
                    let sidecar_episode_thumb = if is_episode || parsed.is_extra() {
                        find_episode_sidecar_thumb(image_files_ref, &v_stem_lower).or_else(|| {
                            find_episode_sidecar_thumb(emby_metadata_images_ref, &v_stem_lower)
                        })
                    } else {
                        None
                    };
                    let effective_season_poster = if is_episode {
                        let season_no = item_nfo
                            .as_ref()
                            .and_then(|n| n.season)
                            .or_else(|| season_nfo.as_ref().and_then(|n| n.season))
                            .or(parsed.season)
                            .unwrap_or(1);
                        cur_dir_season_poster_ref
                            .clone()
                            .or_else(|| season_posters_ref.get(&season_no).cloned())
                            .or_else(|| season_all_poster_ref.clone())
                    } else {
                        None
                    };

                    let scanned = ScannedVideo {
                        path: video.path,
                        size: video.meta.size,
                        mtime_ms: video.meta.mtime_ms,
                        parsed,
                        nfo: item_nfo,
                        series_nfo,
                        season_nfo,
                        probe,
                        external_subtitles: ext_subs,
                        sidecar_poster: effective_poster,
                        sidecar_backdrop: effective_backdrop,
                        sidecar_clearlogo: effective_clearlogo,
                        sidecar_season_poster: effective_season_poster,
                        sidecar_episode_thumb,
                    };

                    (shard_entry, scanned, entry_dirty)
                },
            ))
            .buffered(probe_concurrency)
            .collect()
            .await;

            if options.is_cancelled() {
                return Err(FiraError::new(ErrorCode::Cancelled, "scan cancelled"));
            }
            let mut shard_entries: Vec<ShardEntry> = Vec::with_capacity(processed_dir.len());
            let mut dir_batch: Vec<ScannedVideo> = Vec::with_capacity(processed_dir.len());
            for (shard_entry, scanned, entry_dirty) in processed_dir {
                if entry_dirty {
                    shard_dirty = true;
                }
                shard_entries.push(shard_entry);
                dir_batch.push(scanned);
            }

            if shared_index_writable && shard_dirty && skipped_in_dir == 0 {
                let dir_mtime = vfs.stat(&dir).await.map(|m| m.mtime_ms).unwrap_or(0);
                if let Err(err) = shared_index::write_shard_with_nfo_fingerprint(
                    vfs,
                    &dir,
                    dir_mtime,
                    Some(dir_nfo_fingerprint),
                    &options.device_id,
                    &shard_entries,
                )
                .await
                {
                    if matches!(
                        err.code,
                        fira_types::ErrorCode::PermissionDenied
                            | fira_types::ErrorCode::Auth
                            | fira_types::ErrorCode::Unsupported
                    ) {
                        // 只读 NAS 共享 / 不支持 MKCOL/PUT 的 WebDAV：立即降级为本次扫描不再尝试写入，
                        // 避免每个子目录都触发多次无谓的 MKCOL/PUT 403/405 往返。
                        shared_index_writable = false;
                    }
                    tracing::warn!(
                        target: "fira_scanner::shared_index",
                        dir = %dir.as_str(),
                        error = %fira_vfs::redact_url_credentials(&err.to_string()),
                        "failed to write shared index shard; continuing scan"
                    );
                }
            }

            if !dir_batch.is_empty() {
                total_videos += dir_batch.len() as u64;
                on_batch(dir_batch).await?;
            }
        }
        current_level = next_level;
        is_root_level = false;
    }

    Ok(ScanStreamReport {
        total_videos,
        had_dir_errors,
        skipped_paths,
        nfo_fingerprints,
    })
}

fn build_bdmv_probe_info(menu: Option<&BdmvDiscMenu>) -> VideoProbeInfo {
    let mut info = VideoProbeInfo {
        container: "bdmv".to_string(),
        ..Default::default()
    };
    let Some(menu) = menu else {
        return info;
    };
    let Some(primary) = menu
        .main_feature
        .as_ref()
        .or_else(|| menu.alternate_editions.first())
        .or_else(|| menu.extras.first())
    else {
        return info;
    };

    info.duration_ms = primary.total_duration_ms;
    info.chapters = primary.to_chapter_marks();
    let (videos, audios, subs) = primary.primary_streams();
    let mut idx = 0i32;

    if let Some(v) = videos.first() {
        info.video_codec = Some(v.codec.clone());
        let (w, h) = match v.resolution.as_deref() {
            Some("2160p") => (Some(3840), Some(2160)),
            Some("1080p") | Some("1080i") => (Some(1920), Some(1080)),
            Some("720p") => (Some(1280), Some(720)),
            Some("576p") | Some("576i") => (Some(720), Some(576)),
            Some("480p") | Some("480i") => (Some(720), Some(480)),
            _ => (None, None),
        };
        info.width = w;
        info.height = h;
        info.hdr = match v.dynamic_range.as_deref() {
            Some("dolby_vision") => HdrFormat::DolbyVision,
            Some("hdr10") => HdrFormat::Hdr10,
            _ => HdrFormat::Sdr,
        };
        info.streams.push(MediaStreamInfo {
            index: idx,
            kind: StreamKind::Video,
            codec: v.codec.clone(),
            language: None,
            title: v.resolution.clone(),
            width: w,
            height: h,
            channels: None,
            is_default: true,
            is_forced: false,
            is_external: false,
            external_path: None,
        });
        idx += 1;
    }

    for (ai, a) in audios.iter().enumerate() {
        info.streams.push(MediaStreamInfo {
            index: idx,
            kind: StreamKind::Audio,
            codec: a.codec.clone(),
            language: a.language.clone(),
            title: a.channels.clone(),
            width: None,
            height: None,
            channels: None,
            is_default: ai == 0,
            is_forced: false,
            is_external: false,
            external_path: None,
        });
        idx += 1;
    }

    for s in subs {
        info.streams.push(MediaStreamInfo {
            index: idx,
            kind: StreamKind::Subtitle,
            codec: s.codec.clone(),
            language: s.language.clone(),
            title: None,
            width: None,
            height: None,
            channels: None,
            is_default: false,
            is_forced: false,
            is_external: false,
            external_path: None,
        });
        idx += 1;
    }

    info
}

fn is_image_file(lower_name: &str) -> bool {
    matches!(
        ext_lower(lower_name).as_deref(),
        Some("jpg" | "jpeg" | "png" | "webp")
    )
}

/// 从分季子目录名提取季号（如 `Season 02` -> `Some(2)`、`S02` -> `Some(2)`、
/// `第2季` / `第二季` -> `Some(2)`、`Specials` / `OVA` / `SP` -> `Some(0)`）。
pub fn extract_season_from_dir_name(name: &str) -> Option<u32> {
    let trimmed = name.trim();
    let lower = trimmed.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "specials" | "extras" | "ova" | "sp" | "特别篇" | "特典" | "番外"
    ) {
        return Some(0);
    }
    if let Some(rest) = lower.strip_prefix("season") {
        let r = rest.trim_start_matches([' ', '_', '-', '.']);
        if !r.is_empty() && r.chars().all(|c| c.is_ascii_digit()) {
            return r.parse::<u32>().ok();
        }
    }
    if let Some(rest) = lower.strip_prefix('s') {
        if (1..=3).contains(&rest.len()) && rest.chars().all(|c| c.is_ascii_digit()) {
            return rest.parse::<u32>().ok();
        }
    }
    if let Some(inner) = trimmed
        .strip_prefix('第')
        .and_then(|s| s.strip_suffix('季').or_else(|| s.strip_suffix('部')))
    {
        let inner = inner.trim();
        if !inner.is_empty() && inner.chars().all(|c| c.is_ascii_digit()) {
            return inner.parse::<u32>().ok();
        }
        return parse_chinese_season_number(inner);
    }
    None
}

fn parse_chinese_season_number(raw: &str) -> Option<u32> {
    let digit = |c: char| -> Option<u32> {
        match c {
            '零' | '〇' => Some(0),
            '一' => Some(1),
            '二' | '两' => Some(2),
            '三' => Some(3),
            '四' => Some(4),
            '五' => Some(5),
            '六' => Some(6),
            '七' => Some(7),
            '八' => Some(8),
            '九' => Some(9),
            _ => None,
        }
    };
    let chars: Vec<char> = raw.chars().collect();
    match chars.as_slice() {
        [c] if *c == '十' => Some(10),
        [c] => digit(*c),
        ['十', u] => Some(10 + digit(*u)?),
        [t, '十'] => Some(digit(*t)? * 10),
        [t, '十', u] => Some(digit(*t)? * 10 + digit(*u)?),
        _ => None,
    }
}

/// 判断目录名是否为剧集分季子目录（如 `Season 01`、`S01`、`Specials`、`第1季`）。
pub fn is_season_dir_name(name: &str) -> bool {
    extract_season_from_dir_name(name).is_some()
}

fn find_episode_sidecar_thumb(image_files: &[VfsPath], video_stem_lower: &str) -> Option<VfsPath> {
    let thumb_stem = format!("{video_stem_lower}-thumb");
    // 优先 `<ep_stem>-thumb.{jpg,jpeg,png,webp}`（Kodi/Jellyfin/TMM 标准分集剧照）
    if let Some(found) = pick_best_image_by_stem(image_files, &thumb_stem, false) {
        return Some(found);
    }
    // 其次 `<ep_stem>.{jpg,jpeg,png,webp}`
    if let Some(found) = pick_best_image_by_stem(image_files, video_stem_lower, false) {
        return Some(found);
    }
    // 最后回退通用 `thumb.*`
    pick_best_image_by_stem(image_files, "thumb", false)
}

#[derive(Debug, Clone, Default)]
struct DirArtwork {
    poster: Option<VfsPath>,
    backdrop: Option<VfsPath>,
    clearlogo: Option<VfsPath>,
    season_posters: HashMap<u32, VfsPath>,
    season_all_poster: Option<VfsPath>,
}

impl DirArtwork {
    fn is_empty(&self) -> bool {
        self.poster.is_none()
            && self.backdrop.is_none()
            && self.clearlogo.is_none()
            && self.season_posters.is_empty()
            && self.season_all_poster.is_none()
    }
}

#[derive(Debug, Clone, Default)]
struct StemArtwork {
    poster: Option<VfsPath>,
    backdrop: Option<VfsPath>,
    clearlogo: Option<VfsPath>,
}

fn image_ext_rank(ext: &str, prefer_png: bool) -> u8 {
    if prefer_png {
        match ext {
            "png" => 0,
            "webp" => 1,
            "jpg" => 2,
            "jpeg" => 3,
            _ => 9,
        }
    } else {
        match ext {
            "jpg" => 0,
            "jpeg" => 1,
            "png" => 2,
            "webp" => 3,
            _ => 9,
        }
    }
}

fn pick_best_image_by_stem(
    image_files: &[VfsPath],
    target_stem_lower: &str,
    prefer_png: bool,
) -> Option<VfsPath> {
    let mut best: Option<(u8, String, VfsPath)> = None;
    for path in image_files {
        let name = path.file_name().unwrap_or_default().to_ascii_lowercase();
        let Some((stem, ext)) = name.rsplit_once('.') else {
            continue;
        };
        if stem != target_stem_lower {
            continue;
        }
        let rank = image_ext_rank(ext, prefer_png);
        let key = (rank, name);
        let replace = match &best {
            None => true,
            Some((br, bn, _)) => key < (*br, bn.clone()),
        };
        if replace {
            best = Some((key.0, key.1, path.clone()));
        }
    }
    best.map(|(_, _, p)| p)
}

fn parse_season_poster_stem(stem_lower: &str) -> Option<Option<u32>> {
    if stem_lower == "season-specials-poster" {
        return Some(Some(0));
    }
    if stem_lower == "season-all-poster" {
        return Some(None);
    }
    let rest = stem_lower.strip_prefix("season")?.strip_suffix("-poster")?;
    if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
        return rest.parse::<u32>().ok().map(Some);
    }
    None
}

fn select_dir_artwork(image_files: &[VfsPath]) -> DirArtwork {
    let mut best_poster: Option<(u8, u8, String, VfsPath)> = None;
    let mut best_backdrop: Option<(u8, u8, String, VfsPath)> = None;
    let mut best_clearlogo: Option<(u8, u8, String, VfsPath)> = None;
    let mut best_season_all: Option<(u8, String, VfsPath)> = None;
    let mut best_seasons: HashMap<u32, (u8, String, VfsPath)> = HashMap::new();

    for path in image_files {
        let name = path.file_name().unwrap_or_default().to_ascii_lowercase();
        let Some((stem, ext)) = name.rsplit_once('.') else {
            continue;
        };
        let ext_r = image_ext_rank(ext, false);
        let logo_ext_r = image_ext_rank(ext, true);

        let poster_tier = match stem {
            "poster" => Some(0u8),
            "primary" => Some(1),
            "folder" => Some(2),
            "cover" => Some(3),
            "default" => Some(4),
            _ => None,
        };
        if let Some(tier) = poster_tier {
            let replace = match &best_poster {
                None => true,
                Some((bt, be, bn, _)) => (tier, ext_r, &name) < (*bt, *be, bn),
            };
            if replace {
                best_poster = Some((tier, ext_r, name.clone(), path.clone()));
            }
            continue;
        }

        let backdrop_tier = match stem {
            "fanart" => Some(0u8),
            "backdrop" => Some(1),
            "backdrop1" => Some(2),
            "landscape" => Some(4),
            s if s.starts_with("backdrop")
                && s["backdrop".len()..].chars().all(|c| c.is_ascii_digit())
                && !s["backdrop".len()..].is_empty() =>
            {
                Some(3)
            }
            _ => None,
        };
        if let Some(tier) = backdrop_tier {
            let replace = match &best_backdrop {
                None => true,
                Some((bt, be, bn, _)) => (tier, ext_r, &name) < (*bt, *be, bn),
            };
            if replace {
                best_backdrop = Some((tier, ext_r, name.clone(), path.clone()));
            }
            continue;
        }

        let clearlogo_tier = match stem {
            "clearlogo" => Some(0u8),
            "logo" => Some(1),
            _ => None,
        };
        if let Some(tier) = clearlogo_tier {
            let replace = match &best_clearlogo {
                None => true,
                Some((bt, be, bn, _)) => (tier, logo_ext_r, &name) < (*bt, *be, bn),
            };
            if replace {
                best_clearlogo = Some((tier, logo_ext_r, name.clone(), path.clone()));
            }
            continue;
        }

        if let Some(season_opt) = parse_season_poster_stem(stem) {
            match season_opt {
                Some(sno) => {
                    let replace = match best_seasons.get(&sno) {
                        None => true,
                        Some((be, bn, _)) => (ext_r, &name) < (*be, bn),
                    };
                    if replace {
                        best_seasons.insert(sno, (ext_r, name.clone(), path.clone()));
                    }
                }
                None => {
                    let replace = match &best_season_all {
                        None => true,
                        Some((be, bn, _)) => (ext_r, &name) < (*be, bn),
                    };
                    if replace {
                        best_season_all = Some((ext_r, name.clone(), path.clone()));
                    }
                }
            }
        }
    }

    DirArtwork {
        poster: best_poster.map(|(_, _, _, p)| p),
        backdrop: best_backdrop.map(|(_, _, _, p)| p),
        clearlogo: best_clearlogo.map(|(_, _, _, p)| p),
        season_posters: best_seasons
            .into_iter()
            .map(|(k, (_, _, p))| (k, p))
            .collect(),
        season_all_poster: best_season_all.map(|(_, _, p)| p),
    }
}

fn select_video_stem_artwork(
    image_files: &[VfsPath],
    video_stem_lower: &str,
    is_episode: bool,
) -> StemArtwork {
    let mut best_poster: Option<(u8, u8, String, VfsPath)> = None;
    let mut best_backdrop: Option<(u8, u8, String, VfsPath)> = None;
    let mut best_clearlogo: Option<(u8, u8, String, VfsPath)> = None;

    let poster_stem = format!("{video_stem_lower}-poster");
    let primary_stem = format!("{video_stem_lower}-primary");
    let folder_stem = format!("{video_stem_lower}-folder");
    let cover_stem = format!("{video_stem_lower}-cover");
    let fanart_stem = format!("{video_stem_lower}-fanart");
    let backdrop_stem = format!("{video_stem_lower}-backdrop");
    let landscape_stem = format!("{video_stem_lower}-landscape");
    let clearlogo_stem = format!("{video_stem_lower}-clearlogo");
    let logo_stem = format!("{video_stem_lower}-logo");

    for path in image_files {
        let name = path.file_name().unwrap_or_default().to_ascii_lowercase();
        let Some((stem, ext)) = name.rsplit_once('.') else {
            continue;
        };
        let ext_r = image_ext_rank(ext, false);
        let logo_ext_r = image_ext_rank(ext, true);

        if !is_episode {
            let p_tier = if stem == poster_stem {
                Some(0u8)
            } else if stem == primary_stem {
                Some(1)
            } else if stem == folder_stem {
                Some(2)
            } else if stem == cover_stem {
                Some(3)
            } else if stem == video_stem_lower {
                Some(4)
            } else {
                None
            };
            if let Some(tier) = p_tier {
                let replace = match &best_poster {
                    None => true,
                    Some((bt, be, bn, _)) => (tier, ext_r, &name) < (*bt, *be, bn),
                };
                if replace {
                    best_poster = Some((tier, ext_r, name.clone(), path.clone()));
                }
                continue;
            }

            let b_tier = if stem == fanart_stem {
                Some(0u8)
            } else if stem == backdrop_stem {
                Some(1)
            } else if stem == landscape_stem {
                Some(2)
            } else {
                None
            };
            if let Some(tier) = b_tier {
                let replace = match &best_backdrop {
                    None => true,
                    Some((bt, be, bn, _)) => (tier, ext_r, &name) < (*bt, *be, bn),
                };
                if replace {
                    best_backdrop = Some((tier, ext_r, name.clone(), path.clone()));
                }
                continue;
            }
        }

        let l_tier = if stem == clearlogo_stem {
            Some(0u8)
        } else if stem == logo_stem {
            Some(1)
        } else {
            None
        };
        if let Some(tier) = l_tier {
            let replace = match &best_clearlogo {
                None => true,
                Some((bt, be, bn, _)) => (tier, logo_ext_r, &name) < (*bt, *be, bn),
            };
            if replace {
                best_clearlogo = Some((tier, logo_ext_r, name.clone(), path.clone()));
            }
        }
    }

    StemArtwork {
        poster: best_poster.map(|(_, _, _, p)| p),
        backdrop: best_backdrop.map(|(_, _, _, p)| p),
        clearlogo: best_clearlogo.map(|(_, _, _, p)| p),
    }
}

/// 本地元数据解析器版本盐：升级 Emby / `.nfo` 与本地侧车艺术图指纹能力时递增，使存量库与 `.fira/index`
/// 在下次常规增量扫描时自动刷新本地元数据与艺术图（复用既有视频探针，零额外容器探测开销）。
pub const NFO_METADATA_PARSER_VERSION: u64 = 3;

/// 当本地 `.nfo` / Emby `.xml` 明确声明了 `<movie>` / `<episodedetails>` 或所在目录存在 `tvshow.nfo` 时，
/// 严格以本地元数据声明的媒体类型覆盖文件名启发式猜测，避免特别篇被归入特典或电影被误判为单集。
pub fn apply_nfo_kind_override(
    parsed: &mut ParsedFilename,
    item_nfo: Option<&ParsedNfo>,
    series_nfo: Option<&ParsedNfo>,
) {
    match item_nfo.and_then(|n| n.kind) {
        Some(NfoKind::Episode) => {
            parsed.kind = fira_types::MediaKind::Episode;
            parsed.extra_kind = None;
            parsed.extra_parent_dir = None;
            parsed.extra_parent_title = None;
            if let Some(s) = item_nfo.and_then(|n| n.season) {
                parsed.season = Some(s);
            }
            if let Some(e) = item_nfo.and_then(|n| n.episode) {
                parsed.episode = Some(e);
            }
        }
        Some(NfoKind::Movie) => {
            parsed.kind = fira_types::MediaKind::Movie;
            parsed.season = None;
            parsed.episode = None;
            parsed.extra_kind = None;
            parsed.extra_parent_dir = None;
            parsed.extra_parent_title = None;
        }
        _ => {
            if series_nfo.is_some()
                && !parsed.is_extra()
                && parsed.kind != fira_types::MediaKind::Episode
            {
                parsed.kind = fira_types::MediaKind::Episode;
            }
        }
    }
}

fn hash_nfo_entry(lower_name: &str, size: u64, mtime_ms: i64) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in lower_name.as_bytes() {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    for b in size.to_le_bytes() {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    for b in mtime_ms.to_le_bytes() {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    h
}

fn hash_dir_artwork_fp(dir_art: &DirArtwork, meta_map: &HashMap<String, (u64, i64)>) -> u64 {
    let mut items: Vec<(String, u64, i64)> = Vec::new();
    let mut push_art = |slot: &str, p: &VfsPath| {
        let (sz, mt) = meta_map.get(p.as_str()).copied().unwrap_or((0, 0));
        let name = p.file_name().unwrap_or_default().to_ascii_lowercase();
        items.push((format!("{slot}:{name}"), sz, mt));
    };
    if let Some(ref p) = dir_art.poster {
        push_art("p", p);
    }
    if let Some(ref p) = dir_art.backdrop {
        push_art("b", p);
    }
    if let Some(ref p) = dir_art.clearlogo {
        push_art("l", p);
    }
    if let Some(ref p) = dir_art.season_all_poster {
        push_art("sa", p);
    }
    let mut seasons: Vec<(u32, &VfsPath)> = dir_art
        .season_posters
        .iter()
        .map(|(k, v)| (*k, v))
        .collect();
    seasons.sort_by_key(|(k, _)| *k);
    for (sno, p) in seasons {
        push_art(&format!("s{sno}"), p);
    }
    if items.is_empty() {
        return 0;
    }
    items.sort_by(|a, b| a.0.cmp(&b.0));
    let mut h: u64 = 0xcbf2_9ce4_8422_2325 ^ NFO_METADATA_PARSER_VERSION.rotate_left(23);
    for (name, sz, mt) in items {
        let entry_h = hash_nfo_entry(&name, sz, mt);
        for b in entry_h.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
    }
    if h == 0 {
        1
    } else {
        h
    }
}

fn is_dir_level_sidecar_image_stem(stem_lower: &str) -> bool {
    matches!(
        stem_lower,
        "poster"
            | "primary"
            | "folder"
            | "cover"
            | "default"
            | "fanart"
            | "backdrop"
            | "landscape"
            | "clearlogo"
            | "logo"
            | "thumb"
    ) || parse_season_poster_stem(stem_lower).is_some()
        || (stem_lower.starts_with("backdrop")
            && !stem_lower["backdrop".len()..].is_empty()
            && stem_lower["backdrop".len()..]
                .chars()
                .all(|c| c.is_ascii_digit()))
}

fn is_video_relevant_artwork(art_path: &VfsPath, video_stem_lower: &str) -> bool {
    let name = art_path
        .file_name()
        .unwrap_or_default()
        .to_ascii_lowercase();
    let Some((stem, _)) = name.rsplit_once('.') else {
        return false;
    };
    if let Some(parent_name) = art_path
        .parent()
        .and_then(|p| p.file_name().map(str::to_ascii_lowercase))
    {
        if matches!(parent_name.as_str(), "extrafanart" | "backdrops") {
            return true;
        }
        if parent_name == "metadata" {
            return stem == video_stem_lower
                || stem == format!("{video_stem_lower}-thumb")
                || stem == "thumb";
        }
    }
    if is_dir_level_sidecar_image_stem(stem) {
        return true;
    }
    if stem == video_stem_lower {
        return true;
    }
    if let Some(rest) = stem.strip_prefix(video_stem_lower) {
        if let Some(suffix) = rest.strip_prefix('-') {
            return matches!(
                suffix,
                "poster" | "fanart" | "backdrop" | "landscape" | "clearlogo" | "logo" | "thumb"
            ) || (suffix.starts_with("backdrop")
                && !suffix["backdrop".len()..].is_empty()
                && suffix["backdrop".len()..]
                    .chars()
                    .all(|c| c.is_ascii_digit()));
        }
    }
    false
}

fn artwork_fp_label(path: &VfsPath) -> String {
    let lower = path.file_name().unwrap_or_default().to_ascii_lowercase();
    if let Some(parent_name) = path
        .parent()
        .and_then(|p| p.file_name().map(str::to_ascii_lowercase))
    {
        if matches!(
            parent_name.as_str(),
            "metadata" | "extrafanart" | "backdrops"
        ) {
            return format!("art:{parent_name}/{lower}");
        }
    }
    format!("art:{lower}")
}

fn compute_dir_nfo_fingerprint(
    nfo_files: &[(VfsPath, u64, i64)],
    artwork_files: &[(VfsPath, u64, i64)],
    inherited_fp: u64,
    inherited_artwork_fp: u64,
) -> u64 {
    if nfo_files.is_empty()
        && artwork_files.is_empty()
        && inherited_fp == 0
        && inherited_artwork_fp == 0
    {
        return 0;
    }
    let mut items: Vec<(String, u64, i64)> = nfo_files
        .iter()
        .map(|(p, sz, mt)| {
            (
                p.file_name().unwrap_or_default().to_ascii_lowercase(),
                *sz,
                *mt,
            )
        })
        .collect();
    for (p, sz, mt) in artwork_files {
        items.push((artwork_fp_label(p), *sz, *mt));
    }
    items.sort_by(|a, b| a.0.cmp(&b.0));
    let combined_inherited = inherited_fp ^ inherited_artwork_fp.rotate_left(13);
    let mut h: u64 =
        0xcbf2_9ce4_8422_2325 ^ combined_inherited ^ NFO_METADATA_PARSER_VERSION.rotate_left(17);
    for (name, sz, mt) in items {
        let entry_h = hash_nfo_entry(&name, sz, mt);
        for b in entry_h.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
    }
    if h == 0 {
        1
    } else {
        h
    }
}

/// 计算单个视频文件关联的所有 `.nfo` / Emby `.xml`（同名侧车 `<stem>.nfo` / `metadata/<stem>.xml`、
/// `movie.nfo`/`movie.xml`、`tvshow.nfo`/`series.xml`、`season.nfo`/`season.xml` 及祖先继承元数据）
/// 以及关联本地侧车艺术图（`poster.*`/`fanart.*`/`clearlogo.*`/`season*-poster.*`/`<stem>-thumb.*`、
/// `metadata/*`、`extrafanart/*` 与祖先继承艺术图）的确定性指纹；无任何关联本地元数据与侧车图时返回 `0`。
pub fn compute_video_nfo_fingerprint(
    file_name: &str,
    nfo_files: &[(VfsPath, u64, i64)],
    artwork_files: &[(VfsPath, u64, i64)],
    inherited_tvshow_fp: u64,
    inherited_season_fp: u64,
    inherited_artwork_fp: u64,
) -> u64 {
    let v_stem = stem_of(file_name);
    let v_stem_lower = v_stem.to_ascii_lowercase();
    let mut items: Vec<(String, u64, i64)> = Vec::new();
    let mut has_local_tvshow = false;
    let mut has_local_season = false;
    for (p, sz, mt) in nfo_files {
        let nfo_name = p.file_name().unwrap_or_default();
        let lower = nfo_name.to_ascii_lowercase();
        let is_tvshow = matches!(lower.as_str(), "tvshow.nfo" | "series.xml");
        let is_season = matches!(lower.as_str(), "season.nfo" | "season.xml");
        let is_movie = matches!(lower.as_str(), "movie.nfo" | "movie.xml");
        let is_sidecar = stem_of(nfo_name).eq_ignore_ascii_case(v_stem);
        if is_tvshow {
            has_local_tvshow = true;
        }
        if is_season {
            has_local_season = true;
        }
        if is_sidecar || is_movie || is_tvshow || is_season {
            items.push((lower, *sz, *mt));
        }
    }
    for (p, sz, mt) in artwork_files {
        if is_video_relevant_artwork(p, &v_stem_lower) {
            items.push((artwork_fp_label(p), *sz, *mt));
        }
    }
    let eff_tv_fp = if has_local_tvshow {
        0
    } else {
        inherited_tvshow_fp
    };
    let eff_season_fp = if has_local_season {
        0
    } else {
        inherited_season_fp
    };
    let inherited_fp =
        eff_tv_fp ^ eff_season_fp.rotate_left(7) ^ inherited_artwork_fp.rotate_left(13);
    if items.is_empty() && inherited_fp == 0 {
        return 0;
    }
    items.sort_by(|a, b| a.0.cmp(&b.0));
    let mut h: u64 =
        0xcbf2_9ce4_8422_2325 ^ inherited_fp ^ NFO_METADATA_PARSER_VERSION.rotate_left(17);
    for (name, sz, mt) in items {
        let entry_h = hash_nfo_entry(&name, sz, mt);
        for b in entry_h.to_le_bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
    }
    if h == 0 {
        1
    } else {
        h
    }
}

/// 为单个选定视频文件计算同目录（含 Emby `metadata/`、`extrafanart/`、`backdrops/`）及最多 3 级祖先目录关联 `.nfo`/`.xml` 与侧车艺术图的指纹（仅执行 `list_dir`，不读取 NFO/图片正文）。
pub async fn compute_single_file_nfo_fingerprint(vfs: &dyn Vfs, file_path: &VfsPath) -> u64 {
    let Some(file_name) = file_path.file_name() else {
        return 0;
    };
    let parent_dir = file_path.parent().unwrap_or_else(VfsPath::root);
    let entries = match vfs.list_dir(&parent_dir).await {
        Ok(e) => e,
        Err(_) => return 0,
    };
    let mut nfo_files: Vec<(VfsPath, u64, i64)> = Vec::new();
    let mut artwork_files: Vec<(VfsPath, u64, i64)> = Vec::new();
    let mut has_local_tvshow = false;
    let mut has_local_season = false;
    let mut metadata_dir: Option<VfsPath> = None;
    let mut extra_bg_dirs: Vec<VfsPath> = Vec::new();
    for entry in entries {
        let name = entry.path.file_name().unwrap_or_default();
        if name.starts_with('.') {
            continue;
        }
        let lower = name.to_ascii_lowercase();
        if entry.meta.kind == EntryKind::Dir {
            if lower == "metadata" {
                metadata_dir = Some(entry.path);
            } else if matches!(lower.as_str(), "extrafanart" | "backdrops") {
                extra_bg_dirs.push(entry.path);
            }
            continue;
        }
        if entry.meta.kind != EntryKind::File {
            continue;
        }
        if lower.ends_with(".nfo")
            || matches!(lower.as_str(), "movie.xml" | "series.xml" | "season.xml")
        {
            if matches!(lower.as_str(), "tvshow.nfo" | "series.xml") {
                has_local_tvshow = true;
            } else if matches!(lower.as_str(), "season.nfo" | "season.xml") {
                has_local_season = true;
            }
            nfo_files.push((entry.path, entry.meta.size, entry.meta.mtime_ms));
        } else if is_image_file(&lower) {
            artwork_files.push((entry.path, entry.meta.size, entry.meta.mtime_ms));
        }
    }
    if let Some(mdir) = metadata_dir {
        if let Ok(m_entries) = vfs.list_dir(&mdir).await {
            for me in m_entries {
                if me.meta.kind != EntryKind::File {
                    continue;
                }
                let mname = me.path.file_name().unwrap_or_default();
                if mname.starts_with('.') {
                    continue;
                }
                let mlower = mname.to_ascii_lowercase();
                if mlower.ends_with(".xml") || mlower.ends_with(".nfo") {
                    nfo_files.push((me.path, me.meta.size, me.meta.mtime_ms));
                } else if is_image_file(&mlower) {
                    artwork_files.push((me.path, me.meta.size, me.meta.mtime_ms));
                }
            }
        }
    }
    for bg_dir in extra_bg_dirs {
        if let Ok(fan_entries) = vfs.list_dir(&bg_dir).await {
            let mut fan_imgs: Vec<(VfsPath, u64, i64)> = fan_entries
                .into_iter()
                .filter(|fe| {
                    fe.meta.kind == EntryKind::File
                        && fe.path.file_name().is_some_and(|n| {
                            !n.starts_with('.') && is_image_file(&n.to_ascii_lowercase())
                        })
                })
                .map(|fe| (fe.path, fe.meta.size, fe.meta.mtime_ms))
                .collect();
            fan_imgs.sort_by(|a, b| a.0.as_str().cmp(b.0.as_str()));
            if let Some(first_bg) = fan_imgs.into_iter().next() {
                artwork_files.push(first_bg);
                break;
            }
        }
    }
    let mut inherited_tvshow_fp: u64 = 0;
    let mut inherited_season_fp: u64 = 0;
    let mut inherited_artwork_fp: u64 = 0;
    let mut cursor = parent_dir.parent();
    for depth in 0..3u32 {
        let Some(anc) = cursor else {
            break;
        };
        if let Ok(anc_entries) = vfs.list_dir(&anc).await {
            let mut anc_tv: Option<(String, u64, i64)> = None;
            let mut anc_sn: Option<(String, u64, i64)> = None;
            let mut anc_images: Vec<VfsPath> = Vec::new();
            let mut anc_meta_map: HashMap<String, (u64, i64)> = HashMap::new();
            for entry in anc_entries {
                if entry.meta.kind != EntryKind::File {
                    continue;
                }
                let name = entry.path.file_name().unwrap_or_default();
                if name.starts_with('.') {
                    continue;
                }
                let lower = name.to_ascii_lowercase();
                if !has_local_tvshow
                    && inherited_tvshow_fp == 0
                    && (lower == "tvshow.nfo" || (lower == "series.xml" && anc_tv.is_none()))
                {
                    anc_tv = Some((lower, entry.meta.size, entry.meta.mtime_ms));
                    continue;
                }
                if !has_local_season
                    && inherited_season_fp == 0
                    && (lower == "season.nfo" || (lower == "season.xml" && anc_sn.is_none()))
                {
                    anc_sn = Some((lower, entry.meta.size, entry.meta.mtime_ms));
                    continue;
                }
                if is_image_file(&lower) {
                    anc_meta_map.insert(
                        entry.path.as_str().to_string(),
                        (entry.meta.size, entry.meta.mtime_ms),
                    );
                    anc_images.push(entry.path);
                }
            }
            if let Some((name, sz, mt)) = anc_tv {
                inherited_tvshow_fp = hash_nfo_entry(&name, sz, mt);
            }
            if let Some((name, sz, mt)) = anc_sn {
                inherited_season_fp = hash_nfo_entry(&name, sz, mt);
            }
            if !anc_images.is_empty() {
                let anc_art = select_dir_artwork(&anc_images);
                let anc_art_fp = hash_dir_artwork_fp(&anc_art, &anc_meta_map);
                if anc_art_fp != 0 {
                    inherited_artwork_fp ^= anc_art_fp.rotate_left(depth * 11 + 5);
                    if inherited_artwork_fp == 0 {
                        inherited_artwork_fp = 1;
                    }
                }
            }
        }
        cursor = anc.parent();
    }
    compute_video_nfo_fingerprint(
        file_name,
        &nfo_files,
        &artwork_files,
        inherited_tvshow_fp,
        inherited_season_fp,
        inherited_artwork_fp,
    )
}

/// 单文件扫描时探测出的同目录及祖先目录侧车 NFO、外挂字幕与 Emby/Kodi 本地艺术图。
#[derive(Debug, Clone, Default)]
pub struct SingleFileSidecars {
    /// 同名 `<stem>.nfo` 或 `movie.nfo`。
    pub nfo: Option<ParsedNfo>,
    /// 所属剧集根目录 `tvshow.nfo`。
    pub series_nfo: Option<ParsedNfo>,
    /// 所属分季目录 `season.nfo`。
    pub season_nfo: Option<ParsedNfo>,
    /// 匹配到的外挂字幕。
    pub external_subtitles: Vec<MediaStreamInfo>,
    /// 本地海报。
    pub sidecar_poster: Option<VfsPath>,
    /// 本地背景图 / 横幅。
    pub sidecar_backdrop: Option<VfsPath>,
    /// 本地透明 Logo。
    pub sidecar_clearlogo: Option<VfsPath>,
    /// 本地分季海报。
    pub sidecar_season_poster: Option<VfsPath>,
    /// 本地单集剧照。
    pub sidecar_episode_thumb: Option<VfsPath>,
}

/// 为单个选定视频文件探测同目录（含 Emby `metadata/`、`extrafanart/`、`backdrops/`）及最多 2 级祖先目录的 `.nfo`/`.xml`、外挂字幕与 Emby/Kodi 本地艺术图。
pub async fn probe_single_file_sidecars(
    vfs: &dyn Vfs,
    file_path: &VfsPath,
    parsed: &ParsedFilename,
    read_nfo: bool,
) -> SingleFileSidecars {
    let mut out = SingleFileSidecars::default();
    let Some(file_name) = file_path.file_name() else {
        return out;
    };
    let parent_dir = file_path.parent().unwrap_or_else(VfsPath::root);
    let entries = match vfs.list_dir(&parent_dir).await {
        Ok(e) => e,
        Err(_) => return out,
    };

    let v_stem = stem_of(file_name);
    let v_stem_lower = v_stem.to_ascii_lowercase();

    let mut sibling_video_stems = Vec::new();
    let mut subtitles = Vec::new();
    let mut nfo_paths = Vec::new();
    let mut image_files = Vec::new();
    let mut emby_metadata_images = Vec::new();
    let mut emby_extrafanart_images = Vec::new();
    let mut aux_dirs = Vec::new();

    for entry in entries {
        let name = entry.path.file_name().unwrap_or_default();
        if name.starts_with('.') {
            continue;
        }
        let lower = name.to_ascii_lowercase();
        if entry.meta.kind == EntryKind::Dir {
            if matches!(
                lower.as_str(),
                "metadata" | "extrafanart" | "backdrops" | "subs" | "subtitles"
            ) {
                aux_dirs.push((lower, entry.path));
            }
            continue;
        }
        if entry.meta.kind != EntryKind::File {
            continue;
        }
        if is_video_file(&lower) {
            sibling_video_stems.push(stem_of(name).to_string());
        } else if is_subtitle_file(&lower) {
            subtitles.push(entry.path);
        } else if lower.ends_with(".nfo")
            || matches!(lower.as_str(), "movie.xml" | "series.xml" | "season.xml")
        {
            nfo_paths.push(entry.path);
        } else if is_image_file(&lower) {
            image_files.push(entry.path);
        }
    }

    for (lower, dir_path) in aux_dirs {
        if let Ok(aux_entries) = vfs.list_dir(&dir_path).await {
            for ae in aux_entries {
                if ae.meta.kind != EntryKind::File {
                    continue;
                }
                let aname = ae.path.file_name().unwrap_or_default();
                if aname.starts_with('.') {
                    continue;
                }
                let alower = aname.to_ascii_lowercase();
                if lower == "metadata" {
                    if alower.ends_with(".xml") {
                        nfo_paths.push(ae.path);
                    } else if is_image_file(&alower) {
                        emby_metadata_images.push(ae.path);
                    }
                } else if matches!(lower.as_str(), "subs" | "subtitles") {
                    if is_subtitle_file(&alower) {
                        subtitles.push(ae.path);
                    }
                } else if is_image_file(&alower) {
                    emby_extrafanart_images.push(ae.path);
                }
            }
        }
    }

    for (idx, sub_path) in subtitles.iter().enumerate() {
        let sub_name = sub_path.file_name().unwrap_or_default();
        if sidecar_subtitle_matches_video(
            sub_name,
            v_stem,
            sibling_video_stems.iter().map(String::as_str),
        ) {
            let format = ext_lower(sub_name).unwrap_or_else(|| "srt".to_string());
            let lang = detect_subtitle_language(sub_name, v_stem);
            out.external_subtitles.push(MediaStreamInfo {
                index: -((idx as i32) + 1),
                kind: StreamKind::Subtitle,
                codec: format,
                language: lang,
                title: Some(sub_name.to_string()),
                width: None,
                height: None,
                channels: None,
                is_default: false,
                is_forced: false,
                is_external: true,
                external_path: Some(sub_path.as_str().to_string()),
            });
        }
    }

    let parent_is_season = parent_dir.file_name().is_some_and(is_season_dir_name);

    if read_nfo {
        let matched_sidecar = nfo_paths
            .iter()
            .find(|p| {
                let n = p.file_name().unwrap_or_default();
                n.to_ascii_lowercase().ends_with(".nfo") && stem_of(n).eq_ignore_ascii_case(v_stem)
            })
            .or_else(|| {
                nfo_paths.iter().find(|p| {
                    let n = p.file_name().unwrap_or_default();
                    n.to_ascii_lowercase().ends_with(".xml")
                        && stem_of(n).eq_ignore_ascii_case(v_stem)
                })
            });
        if let Some(matched) = matched_sidecar {
            out.nfo = read_nfo_file(vfs, matched).await;
        } else if !parsed.is_extra() {
            if let Some(movie_nfo) = nfo_paths
                .iter()
                .find(|p| {
                    p.file_name()
                        .unwrap_or_default()
                        .eq_ignore_ascii_case("movie.nfo")
                })
                .or_else(|| {
                    nfo_paths.iter().find(|p| {
                        p.file_name()
                            .unwrap_or_default()
                            .eq_ignore_ascii_case("movie.xml")
                    })
                })
            {
                out.nfo = read_nfo_file(vfs, movie_nfo).await;
            }
        }
        if let Some(tv_nfo) = nfo_paths
            .iter()
            .find(|p| {
                p.file_name()
                    .unwrap_or_default()
                    .eq_ignore_ascii_case("tvshow.nfo")
            })
            .or_else(|| {
                nfo_paths.iter().find(|p| {
                    p.file_name()
                        .unwrap_or_default()
                        .eq_ignore_ascii_case("series.xml")
                })
            })
        {
            out.series_nfo = read_nfo_file(vfs, tv_nfo).await;
        }
        if let Some(season_nfo) = nfo_paths
            .iter()
            .find(|p| {
                p.file_name()
                    .unwrap_or_default()
                    .eq_ignore_ascii_case("season.nfo")
            })
            .or_else(|| {
                nfo_paths.iter().find(|p| {
                    p.file_name()
                        .unwrap_or_default()
                        .eq_ignore_ascii_case("season.xml")
                })
            })
        {
            out.season_nfo = read_nfo_file(vfs, season_nfo).await;
        }
    }

    let mut effective_parsed = parsed.clone();
    apply_nfo_kind_override(
        &mut effective_parsed,
        out.nfo.as_ref(),
        out.series_nfo.as_ref(),
    );
    let mut is_episode = effective_parsed.kind == fira_types::MediaKind::Episode;

    let mut anc_art_loaded: Option<DirArtwork> = None;
    let should_check_parent_show = (is_episode || parent_is_season)
        || (read_nfo
            && out.series_nfo.is_none()
            && out.nfo.as_ref().and_then(|n| n.kind) != Some(NfoKind::Movie));
    if should_check_parent_show {
        if let Some(show_dir) = parent_dir.parent() {
            if let Ok(anc_entries) = vfs.list_dir(&show_dir).await {
                let mut anc_images = Vec::new();
                let mut anc_tvshow: Option<VfsPath> = None;
                let mut anc_extrafanart_dir: Option<VfsPath> = None;
                for e in anc_entries {
                    let name = e.path.file_name().unwrap_or_default();
                    if name.starts_with('.') {
                        continue;
                    }
                    let lower = name.to_ascii_lowercase();
                    if e.meta.kind == EntryKind::Dir {
                        if matches!(lower.as_str(), "extrafanart" | "backdrops")
                            && anc_extrafanart_dir.is_none()
                        {
                            anc_extrafanart_dir = Some(e.path);
                        }
                        continue;
                    }
                    if e.meta.kind != EntryKind::File {
                        continue;
                    }
                    if lower == "tvshow.nfo" || (lower == "series.xml" && anc_tvshow.is_none()) {
                        anc_tvshow = Some(e.path);
                    } else if is_image_file(&lower) {
                        anc_images.push(e.path);
                    }
                }
                if read_nfo && out.series_nfo.is_none() {
                    if let Some(ref tvp) = anc_tvshow {
                        out.series_nfo = read_nfo_file(vfs, tvp).await;
                    }
                }
                apply_nfo_kind_override(
                    &mut effective_parsed,
                    out.nfo.as_ref(),
                    out.series_nfo.as_ref(),
                );
                is_episode = effective_parsed.kind == fira_types::MediaKind::Episode;
                if is_episode {
                    let mut anc_art = select_dir_artwork(&anc_images);
                    if anc_art.backdrop.is_none() {
                        if let Some(ef_dir) = anc_extrafanart_dir {
                            if let Ok(ef_entries) = vfs.list_dir(&ef_dir).await {
                                let mut ef_imgs: Vec<VfsPath> = ef_entries
                                    .into_iter()
                                    .filter(|e| {
                                        e.meta.kind == EntryKind::File
                                            && is_image_file(
                                                &e.path
                                                    .file_name()
                                                    .unwrap_or_default()
                                                    .to_ascii_lowercase(),
                                            )
                                    })
                                    .map(|e| e.path)
                                    .collect();
                                ef_imgs.sort_by(|a, b| a.as_str().cmp(b.as_str()));
                                anc_art.backdrop = ef_imgs.into_iter().next();
                            }
                        }
                    }
                    anc_art_loaded = Some(anc_art);
                }
            }
        }
    }

    let mut dir_art = select_dir_artwork(&image_files);
    if dir_art.backdrop.is_none() && !emby_extrafanart_images.is_empty() {
        emby_extrafanart_images.sort_by(|a, b| a.as_str().cmp(b.as_str()));
        dir_art.backdrop = emby_extrafanart_images.into_iter().next();
    }
    let stem_art = select_video_stem_artwork(&image_files, &v_stem_lower, is_episode);

    let mut poster = if is_episode {
        dir_art.poster.clone()
    } else {
        stem_art.poster.or_else(|| dir_art.poster.clone())
    };
    let mut backdrop = if is_episode {
        dir_art.backdrop.clone()
    } else {
        stem_art.backdrop.or_else(|| dir_art.backdrop.clone())
    };
    let mut clearlogo = stem_art.clearlogo.or_else(|| dir_art.clearlogo.clone());
    let mut season_poster = if is_episode && parent_is_season {
        dir_art.poster.clone()
    } else {
        None
    };

    if let Some(anc_art) = anc_art_loaded {
        if parent_is_season {
            if let Some(sp) = anc_art.poster {
                poster = Some(sp);
            }
        } else if poster.is_none() {
            poster = anc_art.poster;
        }
        if backdrop.is_none() {
            backdrop = anc_art.backdrop;
        }
        if clearlogo.is_none() {
            clearlogo = anc_art.clearlogo;
        }
        if season_poster.is_none() {
            let sno = out
                .nfo
                .as_ref()
                .and_then(|n| n.season)
                .or_else(|| out.season_nfo.as_ref().and_then(|n| n.season))
                .or(effective_parsed.season)
                .unwrap_or(1);
            season_poster = anc_art
                .season_posters
                .get(&sno)
                .cloned()
                .or(anc_art.season_all_poster);
        }
    }

    if is_episode && season_poster.is_none() {
        let sno = out
            .nfo
            .as_ref()
            .and_then(|n| n.season)
            .or_else(|| out.season_nfo.as_ref().and_then(|n| n.season))
            .or(effective_parsed.season)
            .unwrap_or(1);
        season_poster = dir_art
            .season_posters
            .get(&sno)
            .cloned()
            .or(dir_art.season_all_poster);
    }

    out.sidecar_poster = poster;
    out.sidecar_backdrop = backdrop;
    out.sidecar_clearlogo = clearlogo;
    out.sidecar_season_poster = season_poster;
    out.sidecar_episode_thumb = if is_episode || effective_parsed.is_extra() {
        find_episode_sidecar_thumb(&image_files, &v_stem_lower)
            .or_else(|| find_episode_sidecar_thumb(&emby_metadata_images, &v_stem_lower))
    } else {
        None
    };
    out
}

/// 解码 `.nfo` 文件原始字节（支持 UTF-16LE/BE BOM、UTF-8 BOM 与容错 UTF-8）。
pub fn decode_nfo_bytes(bytes: &[u8]) -> String {
    if let Some(rest) = bytes.strip_prefix(&[0xFF, 0xFE]) {
        let units: Vec<u16> = rest
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16_lossy(&units);
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFE, 0xFF]) {
        let units: Vec<u16> = rest
            .chunks_exact(2)
            .map(|c| u16::from_be_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16_lossy(&units);
    }
    let clean = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes);
    String::from_utf8_lossy(clean).into_owned()
}

async fn read_nfo_file(vfs: &dyn Vfs, path: &VfsPath) -> Option<ParsedNfo> {
    let bytes = vfs.read_range(path, 0..256 * 1024).await.ok()?;
    let text = decode_nfo_bytes(&bytes);
    parse_nfo(&text)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_types::MediaKind;
    use fira_vfs::LocalVfs;

    #[tokio::test]
    async fn scans_local_directory_with_nfo_and_external_subtitles() {
        let dir = std::env::temp_dir().join(format!("fira_scan_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        std::fs::write(dir.join("Inception (2010) 2160p HDR10.mkv"), b"dummy").expect("write mkv");
        std::fs::write(
            dir.join("Inception (2010) 2160p HDR10.chs.ass"),
            b"[Script Info]",
        )
        .expect("write sub");
        std::fs::write(
            dir.join("movie.nfo"),
            "<movie><title>盗梦空间</title><year>2010</year><uniqueid type=\"tmdb\">27205</uniqueid></movie>",
        )
        .expect("write nfo");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(&vfs, &VfsPath::root(), &ScanOptions::default())
            .await
            .expect("scan");

        assert_eq!(scanned.len(), 1);
        let item = &scanned[0];
        assert_eq!(
            item.nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("盗梦空间")
        );
        assert_eq!(item.external_subtitles.len(), 1);
        assert_eq!(item.external_subtitles[0].codec, "ass");
        assert_eq!(
            item.external_subtitles[0].language.as_deref(),
            Some("zh-Hans")
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn shared_index_skips_nfo_reads_on_second_scan() {
        use async_trait::async_trait;
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct CountingVfs {
            inner: LocalVfs,
            non_index_reads: AtomicUsize,
        }

        #[async_trait]
        impl Vfs for CountingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }
            fn capabilities(&self) -> VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                if !path.as_str().starts_with(".fira/") {
                    self.non_index_reads.fetch_add(1, Ordering::Relaxed);
                }
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!("fira_shared_idx_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        std::fs::write(dir.join("Dune (2021) 2160p.mkv"), b"dummy-video").expect("write mkv");
        std::fs::write(
            dir.join("movie.nfo"),
            "<movie><title>沙丘</title><year>2021</year></movie>",
        )
        .expect("write nfo");

        let vfs = CountingVfs {
            inner: LocalVfs::new(&dir).expect("local vfs"),
            non_index_reads: AtomicUsize::new(0),
        };
        let opts = ScanOptions {
            probe_headers: false,
            read_nfo: true,
            use_shared_index: true,
            write_shared_index: true,
            device_id: "device-a".into(),
            ..Default::default()
        };

        let first = scan_directory(&vfs, &VfsPath::root(), &opts)
            .await
            .expect("first scan");
        assert_eq!(first.len(), 1);
        assert_eq!(
            first[0].nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("沙丘")
        );
        assert!(vfs.non_index_reads.load(Ordering::Relaxed) >= 1);
        assert!(dir.join(".fira").join("index").exists());

        vfs.non_index_reads.store(0, Ordering::Relaxed);
        let second = scan_directory(&vfs, &VfsPath::root(), &opts)
            .await
            .expect("second scan");
        assert_eq!(second.len(), 1);
        assert_eq!(
            second[0].nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("沙丘")
        );
        assert_eq!(vfs.non_index_reads.load(Ordering::Relaxed), 0);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn detects_episode_sidecar_thumbs_with_thumb_suffix_priority() {
        let dir = std::env::temp_dir().join(format!("fira_ep_thumb_scan_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        std::fs::write(dir.join("poster.jpeg"), b"series-poster").expect("write poster");
        std::fs::write(dir.join("Show.S01E01.mkv"), b"ep1").expect("write ep1");
        std::fs::write(dir.join("Show.S01E01.png"), b"bare-thumb").expect("write bare");
        std::fs::write(dir.join("Show.S01E01-thumb.jpg"), b"preferred-thumb")
            .expect("write preferred");
        std::fs::write(dir.join("Show.S01E02.mkv"), b"ep2").expect("write ep2");
        std::fs::write(dir.join("Show.S01E02.webp"), b"ep2-thumb").expect("write ep2 thumb");
        std::fs::write(dir.join("Show.S01E03.mkv"), b"ep3").expect("write ep3");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(&vfs, &VfsPath::root(), &ScanOptions::default())
            .await
            .expect("scan");
        assert_eq!(scanned.len(), 3);

        let ep1 = scanned
            .iter()
            .find(|v| v.path.file_name() == Some("Show.S01E01.mkv"))
            .expect("ep1");
        assert_eq!(
            ep1.sidecar_episode_thumb
                .as_ref()
                .and_then(|p| p.file_name()),
            Some("Show.S01E01-thumb.jpg")
        );
        assert_eq!(
            ep1.sidecar_poster.as_ref().and_then(|p| p.file_name()),
            Some("poster.jpeg")
        );

        let ep2 = scanned
            .iter()
            .find(|v| v.path.file_name() == Some("Show.S01E02.mkv"))
            .expect("ep2");
        assert_eq!(
            ep2.sidecar_episode_thumb
                .as_ref()
                .and_then(|p| p.file_name()),
            Some("Show.S01E02.webp")
        );

        let ep3 = scanned
            .iter()
            .find(|v| v.path.file_name() == Some("Show.S01E03.mkv"))
            .expect("ep3");
        assert!(ep3.sidecar_episode_thumb.is_none());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn root_list_dir_failure_propagates_and_season_dir_inherits_parent_tvshow_nfo() {
        use async_trait::async_trait;
        use bytes::Bytes;
        use fira_types::{ErrorCode, FiraError, SourceKind};
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;

        struct FailingRootVfs;

        #[async_trait]
        impl Vfs for FailingRootVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::WebDav
            }
            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 2,
                }
            }
            async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
                Err(FiraError::new(ErrorCode::Auth, "401 Unauthorized"))
            }
            async fn stat(&self, _path: &VfsPath) -> Result<FileMeta> {
                Err(FiraError::new(ErrorCode::Auth, "401 Unauthorized"))
            }
            async fn read_range(&self, _path: &VfsPath, _range: Range<u64>) -> Result<Bytes> {
                Err(FiraError::new(ErrorCode::Auth, "401 Unauthorized"))
            }
            async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
                Err(FiraError::new(ErrorCode::PermissionDenied, "read-only"))
            }
            async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
                Err(FiraError::new(ErrorCode::PermissionDenied, "read-only"))
            }
        }

        // 1. Root list_dir error must surface (never return Ok(vec![]))
        let err = scan_directory(&FailingRootVfs, &VfsPath::root(), &ScanOptions::default())
            .await
            .expect_err("root failure must return Err");
        assert_eq!(err.code, ErrorCode::Auth);

        // 2. Standard NAS layout: TV/Frieren/tvshow.nfo + poster.jpg + Season 01/S01E01.MKV
        let dir =
            std::env::temp_dir().join(format!("fira_season_inherit_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let show_dir = dir.join("TV").join("Frieren");
        let season_dir = show_dir.join("Season 01");
        std::fs::create_dir_all(&season_dir).expect("mkdir season");
        std::fs::write(
            show_dir.join("tvshow.nfo"),
            "<tvshow><title>葬送的芙莉莲</title><year>2023</year><uniqueid type=\"tmdb\">209867</uniqueid></tvshow>",
        )
        .expect("write tvshow.nfo");
        std::fs::write(show_dir.join("poster.jpg"), b"poster-bytes").expect("write poster");
        std::fs::write(season_dir.join("S01E01.MKV"), b"ep1").expect("write ep1");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                ..ScanOptions::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(scanned.len(), 1);
        let ep = &scanned[0];
        assert_eq!(ep.parsed.title, "Frieren");
        assert_eq!(ep.parsed.season, Some(1));
        assert_eq!(ep.parsed.episode, Some(1));
        assert_eq!(
            ep.series_nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("葬送的芙莉莲")
        );
        assert_eq!(ep.series_nfo.as_ref().and_then(|n| n.tmdb_id), Some(209867));
        assert_eq!(
            ep.sidecar_poster.as_ref().map(|p| p.as_str()),
            Some("TV/Frieren/poster.jpg")
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn collapses_bdmv_disc_folder_and_detects_iso_images() {
        let dir =
            std::env::temp_dir().join(format!("fira_bdmv_iso_scan_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        // 1. Blu-ray BDMV folder with multiple .m2ts clips inside STREAM/
        let disc_dir = dir.join("Dune_2021_4K_UHD");
        let bdmv = disc_dir.join("BDMV");
        std::fs::create_dir_all(bdmv.join("STREAM")).expect("mkdir stream");
        std::fs::create_dir_all(bdmv.join("PLAYLIST")).expect("mkdir playlist");
        std::fs::write(bdmv.join("index.bdmv"), b"INDX0200").expect("write index");
        std::fs::write(bdmv.join("STREAM").join("00001.m2ts"), b"clip1").expect("write m2ts 1");
        std::fs::write(bdmv.join("STREAM").join("00002.m2ts"), b"clip2").expect("write m2ts 2");
        std::fs::write(disc_dir.join("poster.jpg"), b"poster").expect("write poster");

        // 2. Standalone Blu-ray UDF ISO image
        let mut iso = vec![0u8; 40_960];
        iso[32_768 + 1..32_768 + 6].copy_from_slice(b"BEA01");
        iso[34_816 + 1..34_816 + 6].copy_from_slice(b"NSR03");
        std::fs::write(dir.join("Interstellar.2014.UHD.iso"), &iso).expect("write iso");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(&vfs, &VfsPath::root(), &ScanOptions::default())
            .await
            .expect("scan");

        // Must produce exactly 2 items (1 collapsed BDMV disc + 1 ISO), NOT raw .m2ts clips!
        assert_eq!(scanned.len(), 2);
        let bdmv_item = scanned
            .iter()
            .find(|v| v.path.as_str().ends_with("BDMV/index.bdmv"))
            .expect("collapsed BDMV entry");
        assert_eq!(
            bdmv_item.probe.as_ref().map(|p| p.container.as_str()),
            Some("bdmv")
        );
        assert_eq!(
            bdmv_item.sidecar_poster.as_ref().map(|p| p.as_str()),
            Some("Dune_2021_4K_UHD/poster.jpg")
        );

        let iso_item = scanned
            .iter()
            .find(|v| v.path.as_str().ends_with(".iso"))
            .expect("ISO entry");
        assert_eq!(
            iso_item.probe.as_ref().map(|p| p.container.as_str()),
            Some("bdmv_iso")
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn enriches_bdmv_folder_from_bdmt_title_thumbnail_stream_size_and_subtitles() {
        let dir =
            std::env::temp_dir().join(format!("fira_bdmv_bdmt_enrich_scan_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        // Disc 1: no root poster.jpg, has bdmt_zho.xml title + BDMV/META/DL/cover_lg.jpg + Subs/ + .m2ts clips
        let disc1 = dir.join("The Matrix (1999) 2160p HDR10");
        let bdmv1 = disc1.join("BDMV");
        std::fs::create_dir_all(bdmv1.join("STREAM")).expect("mkdir stream");
        std::fs::create_dir_all(bdmv1.join("META").join("DL")).expect("mkdir meta");
        std::fs::create_dir_all(disc1.join("Subs")).expect("mkdir subs");
        std::fs::write(bdmv1.join("index.bdmv"), b"INDX0300").expect("write index");
        std::fs::write(bdmv1.join("STREAM").join("00001.m2ts"), vec![0u8; 4096]).expect("m2ts1");
        std::fs::write(bdmv1.join("STREAM").join("00002.m2ts"), vec![0u8; 2048]).expect("m2ts2");
        std::fs::write(
            bdmv1.join("META").join("DL").join("bdmt_zho.xml"),
            r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>黑客帝国</di:name></di:title><di:description><di:thumbnail href="cover_sm.jpg" size="416x240"/><di:thumbnail href="cover_lg.jpg" size="640x360"/></di:description></di:discinfo></disclib>"#,
        )
        .expect("write bdmt");
        std::fs::write(bdmv1.join("META").join("DL").join("cover_sm.jpg"), b"sm").expect("sm");
        std::fs::write(
            bdmv1.join("META").join("DL").join("cover_lg.jpg"),
            b"lg-jpg",
        )
        .expect("lg");
        std::fs::write(disc1.join("Subs").join("matrix.chs.ass"), b"[Script Info]").expect("sub");

        // Disc 2: generic bdmt title ("DISC 1") must fall back to clean folder title
        let disc2 = dir.join("Arrival (2016) 1080p");
        let bdmv2 = disc2.join("BDMV");
        std::fs::create_dir_all(bdmv2.join("META").join("DL")).expect("mkdir meta2");
        std::fs::write(bdmv2.join("index.bdmv"), b"INDX0200").expect("write index2");
        std::fs::write(
            bdmv2.join("META").join("DL").join("bdmt_eng.xml"),
            r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>DISC 1</di:name></di:title></di:discinfo></disclib>"#,
        )
        .expect("write bdmt2");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(&vfs, &VfsPath::root(), &ScanOptions::default())
            .await
            .expect("scan");
        assert_eq!(scanned.len(), 2);

        let m1 = scanned
            .iter()
            .find(|v| v.path.as_str().contains("The Matrix"))
            .expect("disc1");
        assert_eq!(m1.parsed.title, "黑客帝国");
        assert_eq!(m1.parsed.year, Some(1999));
        assert_eq!(m1.parsed.hdr, HdrFormat::Hdr10);
        assert_eq!(m1.size, 6144);
        assert_eq!(
            m1.sidecar_poster.as_ref().map(|p| p.as_str()),
            Some("The Matrix (1999) 2160p HDR10/BDMV/META/DL/cover_lg.jpg")
        );
        assert_eq!(m1.external_subtitles.len(), 1);
        assert_eq!(
            m1.external_subtitles[0].language.as_deref(),
            Some("zh-Hans")
        );

        let m2 = scanned
            .iter()
            .find(|v| v.path.as_str().contains("Arrival"))
            .expect("disc2");
        assert_eq!(m2.parsed.title, "Arrival");
        assert_eq!(m2.parsed.year, Some(2016));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn skips_appledouble_sample_trailer_and_nas_trash_dirs_while_keeping_specials() {
        let dir = std::env::temp_dir().join(format!("fira_nas_junk_scan_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        // Real movie + Specials episode (MUST keep)
        std::fs::write(dir.join("Dune (2021) 2160p.mkv"), b"movie").expect("movie");
        std::fs::create_dir_all(dir.join("Frieren/Specials")).expect("mkdir specials");
        std::fs::write(dir.join("Frieren/Specials/SP01.mkv"), b"sp").expect("sp");

        // AppleDouble & dotfiles (MUST skip)
        std::fs::write(dir.join("._Dune (2021) 2160p.mkv"), b"fork").expect("fork");
        std::fs::write(dir.join(".hidden.mkv"), b"hidden").expect("hidden");

        // Sample / trailer / RARBG junk files (MUST skip)
        std::fs::write(dir.join("Dune.2021-sample.mkv"), b"sample").expect("sample");
        std::fs::write(dir.join("Dune.2021.Trailer.mp4"), b"trailer").expect("trailer");
        std::fs::write(dir.join("RARBG.com.mp4"), b"rarbg").expect("rarbg");

        // NAS trash & sample/trailer directories (MUST skip)
        for junk_dir in [
            "#snapshot",
            "@Recycle",
            "@Recently-Snapshot",
            "__MACOSX",
            "lost+found",
            "Samples",
            "Trailers",
            "Featurettes",
            "Behind The Scenes",
        ] {
            let p = dir.join(junk_dir);
            std::fs::create_dir_all(&p).expect("mkdir junk");
            std::fs::write(p.join("Ghost (2024).mkv"), b"ghost").expect("ghost");
        }

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let report = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("scan");
        assert!(!report.had_dir_errors);
        assert_eq!(report.videos.len(), 2);
        let paths: Vec<&str> = report.videos.iter().map(|v| v.path.as_str()).collect();
        assert!(paths.contains(&"Dune (2021) 2160p.mkv"));
        assert!(paths.contains(&"Frieren/Specials/SP01.mkv"));

        let sp = report
            .videos
            .iter()
            .find(|v| v.path.as_str().ends_with("SP01.mkv"))
            .expect("sp");
        assert_eq!(sp.parsed.kind, fira_types::MediaKind::Episode);
        assert_eq!(sp.parsed.title, "Frieren");
        assert_eq!(sp.parsed.season, Some(0));
        assert_eq!(sp.parsed.episode, Some(1));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn preserves_season_number_from_chinese_and_english_season_folders() {
        let dir =
            std::env::temp_dir().join(format!("fira_nas_season_folder_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        std::fs::create_dir_all(dir.join("三体 (2023)/第2季")).expect("mkdir s2");
        std::fs::write(dir.join("三体 (2023)/第2季/第01集.mkv"), b"ep1").expect("ep1");
        std::fs::write(dir.join("三体 (2023)/第2季/02.mkv"), b"ep2").expect("ep2");

        std::fs::create_dir_all(dir.join("葬送的芙莉莲/Season 02")).expect("mkdir anime s2");
        std::fs::write(
            dir.join("葬送的芙莉莲/Season 02/[ANi] 葬送的芙莉莲 - 01 [1080P].mp4"),
            b"anime",
        )
        .expect("anime");
        std::fs::write(dir.join("葬送的芙莉莲/Season 02/EP02.mkv"), b"ep2").expect("ep2");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("scan");
        assert_eq!(scanned.len(), 4);

        for v in &scanned {
            assert_eq!(
                v.parsed.kind,
                fira_types::MediaKind::Episode,
                "expected episode for {}",
                v.path.as_str()
            );
            assert_eq!(
                v.parsed.season,
                Some(2),
                "expected season 2 for {}",
                v.path.as_str()
            );
        }

        let santi_ep1 = scanned
            .iter()
            .find(|v| v.path.as_str().contains("第01集"))
            .expect("santi ep1");
        assert_eq!(santi_ep1.parsed.title, "三体");
        assert_eq!(santi_ep1.parsed.year, Some(2023));
        assert_eq!(santi_ep1.parsed.episode, Some(1));

        let anime_ep1 = scanned
            .iter()
            .find(|v| v.path.as_str().contains("[ANi]"))
            .expect("anime ep1");
        assert_eq!(anime_ep1.parsed.title, "葬送的芙莉莲");
        assert_eq!(anime_ep1.parsed.episode, Some(1));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn shared_index_recomputes_stale_parsed_filename_without_re_reading_nfo() {
        use async_trait::async_trait;
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct CountingVfs {
            inner: LocalVfs,
            non_index_reads: AtomicUsize,
        }

        #[async_trait]
        impl Vfs for CountingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }
            fn capabilities(&self) -> VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                if !path.as_str().starts_with(".fira/") {
                    self.non_index_reads.fetch_add(1, Ordering::Relaxed);
                }
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir =
            std::env::temp_dir().join(format!("fira_stale_shared_idx_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let ep_dir = dir.join("SSSS.GRIDMAN (2018)/Season 01");
        std::fs::create_dir_all(&ep_dir).expect("mkdir");
        let ep_file = ep_dir.join("S01E01-E03.mkv");
        std::fs::write(&ep_file, b"gridman-ep").expect("write ep");
        std::fs::write(
            ep_dir.join("S01E01-E03.nfo"),
            "<episodedetails><title>Awakening</title><season>1</season><episode>1</episode></episodedetails>",
        )
        .expect("write nfo");

        let vfs = CountingVfs {
            inner: LocalVfs::new(&dir).expect("vfs"),
            non_index_reads: AtomicUsize::new(0),
        };
        let vfs_dir = VfsPath::parse("SSSS.GRIDMAN (2018)/Season 01").expect("vfs dir");
        let meta = vfs
            .stat(&vfs_dir.join("S01E01-E03.mkv"))
            .await
            .expect("stat");

        // 模拟旧版 Fira 写入 NAS 的脏 `.fira/index` 分片（标题被误解析为 "Season 01"）
        let stale_entry = ShardEntry {
            name: "S01E01-E03.mkv".to_string(),
            size: meta.size,
            mtime_ms: meta.mtime_ms,
            parsed: ParsedFilename {
                title: "Season 01".to_string(),
                kind: MediaKind::Episode,
                year: None,
                season: Some(1),
                episode: Some(1),
                resolution: None,
                hdr: HdrFormat::Sdr,
                video_codec: None,
                release_group: None,
                ..Default::default()
            },
            nfo: Some(ParsedNfo {
                kind: Some(NfoKind::Episode),
                title: Some("Awakening".to_string()),
                ..Default::default()
            }),
            series_nfo: None,
            season_nfo: None,
            probe: None,
        };
        let nfo_path = vfs_dir.join("S01E01-E03.nfo");
        let nfo_meta = vfs.stat(&nfo_path).await.expect("stat nfo");
        let current_nfo_fp =
            compute_dir_nfo_fingerprint(&[(nfo_path, nfo_meta.size, nfo_meta.mtime_ms)], &[], 0, 0);
        shared_index::write_shard_with_nfo_fingerprint(
            &vfs,
            &vfs_dir,
            0,
            Some(current_nfo_fp),
            "legacy-device",
            &[stale_entry],
        )
        .await
        .expect("seed stale shard with matching nfo fingerprint");

        vfs.non_index_reads.store(0, Ordering::Relaxed);
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: true,
                write_shared_index: true,
                device_id: "new-device".into(),
                ..Default::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(scanned.len(), 1);
        assert_eq!(scanned[0].parsed.title, "SSSS GRIDMAN");
        assert_eq!(scanned[0].parsed.year, Some(2018));
        assert_eq!(
            scanned[0].nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("Awakening")
        );
        // 依然命中共享索引缓存的 NFO，不发生额外的远端 NFO 读取
        assert_eq!(vfs.non_index_reads.load(Ordering::Relaxed), 0);

        // 可写共享上的分片应已自动自愈升级
        let (_, upgraded) = shared_index::read_shard(&vfs, &vfs_dir)
            .await
            .expect("read upgraded")
            .expect("shard present");
        assert_eq!(upgraded[0].parsed.title, "SSSS GRIDMAN");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn detects_movie_extras_as_attached_other_while_preserving_tv_special_episodes() {
        let dir =
            std::env::temp_dir().join(format!("fira_movie_extras_filter_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        // Movie + Jellyfin/anime extra subfolders (MUST be detected as Other extras attached to Akira)
        std::fs::create_dir_all(dir.join("Akira (1988)/extras")).expect("mkdir extras");
        std::fs::create_dir_all(dir.join("Akira (1988)/Deleted Scenes")).expect("mkdir del");
        std::fs::create_dir_all(dir.join("Akira (1988)/Bonus")).expect("mkdir bonus");
        std::fs::write(dir.join("Akira (1988)/Akira (1988) - 4K UHD.mkv"), b"main")
            .expect("write main");
        std::fs::write(dir.join("Akira (1988)/extras/Akira_t01.mkv"), b"extra1")
            .expect("write extra1");
        std::fs::write(dir.join("Akira (1988)/Deleted Scenes/cut01.mkv"), b"del")
            .expect("write del");
        std::fs::write(dir.join("Akira (1988)/Bonus/making_of.mkv"), b"bonus")
            .expect("write bonus");

        // TV show Extras with actual S00E01 episode (MUST keep as season 0 episode)
        std::fs::create_dir_all(dir.join("Ultraman (1966)/Extras")).expect("mkdir tv extras");
        std::fs::write(
            dir.join("Ultraman (1966)/Extras/Ultraman (1966) - S00E01.mkv"),
            b"tv-sp",
        )
        .expect("write tv sp");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(scanned.len(), 5);
        let movie = scanned
            .iter()
            .find(|v| v.parsed.kind == MediaKind::Movie)
            .expect("main movie");
        assert_eq!(movie.parsed.title, "Akira");
        assert_eq!(movie.parsed.year, Some(1988));

        let extras: Vec<_> = scanned.iter().filter(|v| v.is_extra()).collect();
        assert_eq!(extras.len(), 3);
        for extra in &extras {
            assert_eq!(extra.parsed.kind, MediaKind::Other);
            assert_eq!(extra.extra_parent_dir(), Some("Akira (1988)"));
            assert_eq!(extra.extra_parent_title(), Some("Akira"));
        }
        assert!(extras
            .iter()
            .any(|e| e.extra_kind() == Some("deleted_scene")));
        assert!(extras
            .iter()
            .any(|e| e.extra_kind() == Some("behind_the_scenes")));

        let tv_sp = scanned
            .iter()
            .find(|v| v.parsed.kind == MediaKind::Episode)
            .expect("tv special");
        assert_eq!(tv_sp.parsed.title, "Ultraman");
        assert_eq!(tv_sp.parsed.season, Some(0));
        assert_eq!(tv_sp.parsed.episode, Some(1));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn scans_dune_movie_and_frieren_series_jellyfin_extras_with_parent_ordering() {
        let dir =
            std::env::temp_dir().join(format!("fira_jellyfin_extras_scan_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        // Movie: Dune (2021) + Extras + Trailers + 特典
        std::fs::create_dir_all(dir.join("Dune (2021)/Extras")).expect("mkdir");
        std::fs::create_dir_all(dir.join("Dune (2021)/Trailers")).expect("mkdir");
        std::fs::create_dir_all(dir.join("Dune (2021)/特典")).expect("mkdir");
        std::fs::write(dir.join("Dune (2021)/Dune.2021.mkv"), b"dune").expect("write");
        std::fs::write(dir.join("Dune (2021)/Extras/Behind the Scenes.mkv"), b"bts")
            .expect("write");
        std::fs::write(
            dir.join("Dune (2021)/Trailers/Official-trailer.mkv"),
            b"trailer",
        )
        .expect("write");
        std::fs::write(dir.join("Dune (2021)/特典/Making Of.mkv"), b"making").expect("write");

        // Series: Frieren/Season 1 + Extras + 特典
        std::fs::create_dir_all(dir.join("Frieren/Season 1")).expect("mkdir");
        std::fs::create_dir_all(dir.join("Frieren/Extras")).expect("mkdir");
        std::fs::create_dir_all(dir.join("Frieren/特典")).expect("mkdir");
        std::fs::write(dir.join("Frieren/Season 1/Frieren S01E01.mkv"), b"ep1").expect("write");
        std::fs::write(dir.join("Frieren/Extras/NCOP01.mkv"), b"ncop").expect("write");
        std::fs::write(dir.join("Frieren/特典/PV01.mkv"), b"pv").expect("write");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(scanned.len(), 7);
        let dune_extras: Vec<_> = scanned
            .iter()
            .filter(|v| v.extra_parent_dir() == Some("Dune (2021)"))
            .collect();
        assert_eq!(dune_extras.len(), 3);
        assert!(dune_extras
            .iter()
            .any(|v| v.extra_kind() == Some("trailer") && v.parsed.title == "Official"));
        assert!(dune_extras
            .iter()
            .any(|v| v.extra_kind() == Some("behind_the_scenes")
                && v.parsed.title == "Behind the Scenes"));
        assert!(dune_extras.iter().any(|v| v.parsed.title == "Making Of"));

        let frieren_extras: Vec<_> = scanned
            .iter()
            .filter(|v| v.extra_parent_dir() == Some("Frieren"))
            .collect();
        assert_eq!(frieren_extras.len(), 2);
        assert!(frieren_extras
            .iter()
            .any(|v| v.extra_kind() == Some("ncop_nced") && v.parsed.title == "NCOP01"));
        assert!(frieren_extras
            .iter()
            .any(|v| v.extra_kind() == Some("trailer") && v.parsed.title == "PV01"));

        // Verify Season 1 episode is scanned BEFORE Extras/NCOP01 (BFS ordering rule)
        let ep_idx = scanned
            .iter()
            .position(|v| v.path.as_str().ends_with("Frieren S01E01.mkv"))
            .expect("ep idx");
        let ncop_idx = scanned
            .iter()
            .position(|v| v.path.as_str().ends_with("NCOP01.mkv"))
            .expect("ncop idx");
        assert!(ep_idx < ncop_idx, "Season 1 must be scanned before Extras/");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn streaming_scan_delivers_batches_incrementally_per_directory() {
        let dir = std::env::temp_dir().join(format!("fira_streaming_scan_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        for name in ["Alpha (2020)", "Beta (2021)", "Gamma (2022)"] {
            let sub = dir.join(name);
            std::fs::create_dir_all(&sub).expect("mkdir");
            std::fs::write(sub.join(format!("{name}.mkv")), b"video").expect("write");
        }

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let batch_sizes = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let sink = std::sync::Arc::clone(&batch_sizes);
        let report = scan_directory_streaming(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
            move |batch| {
                let sink = std::sync::Arc::clone(&sink);
                async move {
                    if let Ok(mut g) = sink.lock() {
                        g.push(batch.len());
                    }
                    Ok(())
                }
            },
        )
        .await
        .expect("stream scan");

        assert!(!report.had_dir_errors);
        assert_eq!(report.total_videos, 3);
        let sizes = batch_sizes.lock().expect("lock").clone();
        assert_eq!(sizes, vec![1, 1, 1]);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn collapses_dvd_video_ts_and_uses_multi_level_ancestor_for_bdmv() {
        let dir = std::env::temp_dir().join(format!("fira_disc_smart_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        // 1. DVD VIDEO_TS under wrapper folder
        let vts = dir.join("电影").join("霸王别姬 (1993)").join("VIDEO_TS");
        std::fs::create_dir_all(&vts).expect("mkdir vts");
        std::fs::write(vts.join("VIDEO_TS.IFO"), b"DVDVIDEO-VMG").expect("ifo");
        std::fs::write(vts.join("VTS_01_1.VOB"), vec![0u8; 4096]).expect("vob");
        std::fs::write(vts.join("VTS_01_2.VOB"), vec![0u8; 2048]).expect("vob2");

        // 2. BDMV under `Disc 1` wrapper folder
        let bdmv_dir = dir
            .join("电影")
            .join("星际穿越 (2014)")
            .join("Disc 1")
            .join("BDMV");
        std::fs::create_dir_all(bdmv_dir.join("STREAM")).expect("mkdir bdmv");
        std::fs::write(bdmv_dir.join("index.bdmv"), b"INDX0200").expect("index");
        std::fs::write(bdmv_dir.join("STREAM").join("00001.m2ts"), vec![0u8; 8192]).expect("m2ts");

        // 3. Loose series folder without Season subfolder
        let show_dir = dir.join("剧集").join("繁花 (2023)");
        std::fs::create_dir_all(&show_dir).expect("mkdir show");
        std::fs::write(show_dir.join("01.mkv"), b"ep1").expect("ep1");
        std::fs::write(show_dir.join("02.mkv"), b"ep2").expect("ep2");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(scanned.len(), 4);

        let dvd = scanned
            .iter()
            .find(|v| v.probe.as_ref().is_some_and(|p| p.container == "dvd"))
            .expect("dvd item");
        assert_eq!(dvd.parsed.title, "霸王别姬");
        assert_eq!(dvd.parsed.year, Some(1993));
        assert_eq!(dvd.size, 6144);

        let bdmv = scanned
            .iter()
            .find(|v| v.probe.as_ref().is_some_and(|p| p.container == "bdmv"))
            .expect("bdmv item");
        assert_eq!(bdmv.parsed.title, "星际穿越");
        assert_eq!(bdmv.parsed.year, Some(2014));

        let eps: Vec<_> = scanned
            .iter()
            .filter(|v| v.parsed.kind == MediaKind::Episode)
            .collect();
        assert_eq!(eps.len(), 2);
        assert!(eps.iter().all(|e| e.parsed.title == "繁花"
            && e.parsed.year == Some(2023)
            && e.parsed.season == Some(1)));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn scanner_log_redaction_strips_credentials_and_tokens() {
        let raw_err = "webdav: error sending request for url (https://admin:hunter2@nas.local/movies?token=jwt_secret&page=1): timed out";
        let sanitized = fira_vfs::redact_url_credentials(raw_err);
        assert!(!sanitized.contains("admin"));
        assert!(!sanitized.contains("hunter2"));
        assert!(!sanitized.contains("jwt_secret"));
        assert!(sanitized.contains("https://[REDACTED]@nas.local/movies?token=[REDACTED]&page=1"));
    }

    #[tokio::test]
    async fn known_files_skips_unchanged_nfo_and_probe_and_rescans_changed() {
        use async_trait::async_trait;
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct ReadCountingVfs {
            inner: LocalVfs,
            reads: AtomicUsize,
        }

        #[async_trait]
        impl Vfs for ReadCountingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Local
            }
            fn capabilities(&self) -> VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                self.reads.fetch_add(1, Ordering::Relaxed);
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_known_files_skip_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        std::fs::write(dir.join("MovieA (2020).mkv"), b"dummy-a").expect("write a");
        std::fs::write(dir.join("MovieB (2021).mkv"), b"dummy-b").expect("write b");
        std::fs::write(
            dir.join("MovieA (2020).nfo"),
            "<movie><title>影片A</title></movie>",
        )
        .expect("nfo a");
        std::fs::write(
            dir.join("MovieB (2021).nfo"),
            "<movie><title>影片B</title></movie>",
        )
        .expect("nfo b");

        let vfs = ReadCountingVfs {
            inner: LocalVfs::new(&dir).expect("vfs"),
            reads: AtomicUsize::new(0),
        };
        let initial = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("initial scan");
        assert_eq!(initial.videos.len(), 2);
        assert!(initial.skipped_paths.is_empty());
        assert!(vfs.reads.load(Ordering::Relaxed) >= 2);

        // Preload both known files -> second scan MUST do 0 read_range calls and skip both!
        let mut known = HashMap::new();
        for v in &initial.videos {
            known.insert(v.path.as_str().to_string(), (v.size, v.mtime_ms));
        }
        vfs.reads.store(0, Ordering::Relaxed);
        let second = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files: known.clone(),
                ..Default::default()
            },
        )
        .await
        .expect("second scan");
        assert!(second.videos.is_empty());
        assert_eq!(second.skipped_paths.len(), 2);
        assert_eq!(vfs.reads.load(Ordering::Relaxed), 0);

        // Modify MovieB size -> only MovieB is rescanned while MovieA stays skipped!
        std::fs::write(dir.join("MovieB (2021).mkv"), b"dummy-b-longer").expect("modify b");
        let third = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: false,
                known_files: known,
                ..Default::default()
            },
        )
        .await
        .expect("third scan");
        assert_eq!(third.videos.len(), 1);
        assert_eq!(third.videos[0].path.as_str(), "MovieB (2021).mkv");
        assert_eq!(third.skipped_paths, vec!["MovieA (2020).mkv".to_string()]);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn parallel_bfs_lists_sibling_directories_concurrently() {
        use async_trait::async_trait;
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::time::Duration;

        struct ConcurrentCountingVfs {
            inner: LocalVfs,
            in_flight: AtomicUsize,
            peak: AtomicUsize,
        }

        #[async_trait]
        impl Vfs for ConcurrentCountingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }
            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    suggested_concurrency: 4,
                    ..self.inner.capabilities()
                }
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                let cur = self.in_flight.fetch_add(1, Ordering::SeqCst) + 1;
                self.peak.fetch_max(cur, Ordering::SeqCst);
                tokio::time::sleep(Duration::from_millis(20)).await;
                let res = self.inner.list_dir(dir).await;
                self.in_flight.fetch_sub(1, Ordering::SeqCst);
                res
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_parallel_bfs_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        for name in ["DirA", "DirB", "DirC", "DirD"] {
            let sub = dir.join(name);
            std::fs::create_dir_all(&sub).expect("mkdir sub");
            std::fs::write(sub.join(format!("{name}.2024.mkv")), b"vid").expect("write vid");
        }

        let vfs = ConcurrentCountingVfs {
            inner: LocalVfs::new(&dir).expect("vfs"),
            in_flight: AtomicUsize::new(0),
            peak: AtomicUsize::new(0),
        };
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("parallel scan");
        assert_eq!(scanned.len(), 4);
        assert!(
            vfs.peak.load(Ordering::SeqCst) >= 2,
            "expected concurrent list_dir calls, observed peak={}",
            vfs.peak.load(Ordering::SeqCst)
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn reads_season_nfo_utf16_nfo_ranks_emby_artwork_and_invalidates_shard_on_nfo_edit() {
        let dir = std::env::temp_dir().join(format!(
            "fira_emby_nfo_art_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);

        // 1. Movie folder with deterministic artwork ranking + UTF-16LE BOM NFO
        let movie_dir = dir.join("Dune (2021)");
        std::fs::create_dir_all(&movie_dir).unwrap();
        std::fs::write(movie_dir.join("Dune.2021.mkv"), b"movie-bytes").unwrap();
        std::fs::write(movie_dir.join("default.jpg"), b"d").unwrap();
        std::fs::write(movie_dir.join("cover.jpg"), b"c").unwrap();
        std::fs::write(movie_dir.join("folder.jpg"), b"f").unwrap();
        std::fs::write(movie_dir.join("poster.jpg"), b"p").unwrap();
        std::fs::write(movie_dir.join("Dune.2021-poster.png"), b"sp").unwrap();
        std::fs::write(movie_dir.join("landscape.jpg"), b"l").unwrap();
        std::fs::write(movie_dir.join("backdrop1.jpg"), b"b1").unwrap();
        std::fs::write(movie_dir.join("backdrop.jpg"), b"b").unwrap();
        std::fs::write(movie_dir.join("fanart.jpg"), b"fa").unwrap();
        std::fs::write(movie_dir.join("Dune.2021-fanart.jpg"), b"sfa").unwrap();
        std::fs::write(movie_dir.join("logo.png"), b"lo").unwrap();
        std::fs::write(movie_dir.join("clearlogo.png"), b"cl").unwrap();

        let utf16_xml =
            "<movie><title>沙丘·本地UTF16</title><sorttitle>Dune 01</sorttitle></movie>";
        let mut utf16_bytes = vec![0xFFu8, 0xFEu8];
        for unit in utf16_xml.encode_utf16() {
            utf16_bytes.extend_from_slice(&unit.to_le_bytes());
        }
        std::fs::write(movie_dir.join("Dune.2021.nfo"), &utf16_bytes).unwrap();

        // 2. TV Show folder with tvshow.nfo, season01-poster.jpg, Season 01/season.nfo, clearlogo
        let show_dir = dir.join("Andor");
        let s01_dir = show_dir.join("Season 01");
        std::fs::create_dir_all(&s01_dir).unwrap();
        std::fs::write(
            show_dir.join("tvshow.nfo"),
            "<tvshow><title>安多</title></tvshow>",
        )
        .unwrap();
        std::fs::write(show_dir.join("poster.jpg"), b"show-poster").unwrap();
        std::fs::write(show_dir.join("folder.jpg"), b"show-folder").unwrap();
        std::fs::write(show_dir.join("season01-poster.jpg"), b"s01-poster").unwrap();
        std::fs::write(show_dir.join("clearlogo.png"), b"show-logo").unwrap();
        std::fs::write(
            s01_dir.join("season.nfo"),
            "<season><seasonnumber>1</seasonnumber><title>第一季：起义</title><plot>卡西安·安多的觉醒。</plot></season>",
        )
        .unwrap();
        std::fs::write(s01_dir.join("Andor.S01E01.mkv"), b"ep1-bytes").unwrap();

        let vfs = LocalVfs::new(&dir).unwrap();
        let opts = ScanOptions {
            probe_headers: false,
            read_nfo: true,
            use_shared_index: true,
            write_shared_index: true,
            device_id: "test-dev".into(),
            ..Default::default()
        };
        let scanned = scan_directory(&vfs, &VfsPath::root(), &opts).await.unwrap();
        assert_eq!(scanned.len(), 2);

        let dune = scanned
            .iter()
            .find(|v| v.path.as_str().contains("Dune.2021.mkv"))
            .unwrap();
        assert_eq!(
            dune.nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("沙丘·本地UTF16")
        );
        assert_eq!(
            dune.nfo.as_ref().and_then(|n| n.sort_title.as_deref()),
            Some("Dune 01")
        );
        // Ranked artwork: <stem>-poster beats poster > folder > cover > default
        assert_eq!(
            dune.sidecar_poster.as_ref().map(|p| p.as_str()),
            Some("Dune (2021)/Dune.2021-poster.png")
        );
        assert_eq!(
            dune.sidecar_backdrop.as_ref().map(|p| p.as_str()),
            Some("Dune (2021)/Dune.2021-fanart.jpg")
        );
        assert_eq!(
            dune.sidecar_clearlogo.as_ref().map(|p| p.as_str()),
            Some("Dune (2021)/clearlogo.png")
        );

        let ep = scanned
            .iter()
            .find(|v| v.path.as_str().contains("Andor.S01E01.mkv"))
            .unwrap();
        assert_eq!(
            ep.series_nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("安多")
        );
        assert_eq!(
            ep.season_nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("第一季：起义")
        );
        assert_eq!(
            ep.sidecar_poster.as_ref().map(|p| p.as_str()),
            Some("Andor/poster.jpg")
        );
        assert_eq!(
            ep.sidecar_season_poster.as_ref().map(|p| p.as_str()),
            Some("Andor/season01-poster.jpg")
        );
        assert_eq!(
            ep.sidecar_clearlogo.as_ref().map(|p| p.as_str()),
            Some("Andor/clearlogo.png")
        );

        // Editing the NFO without touching the video MUST invalidate `.fira/index` shard!
        std::fs::write(
            movie_dir.join("Dune.2021.nfo"),
            "<movie><title>沙丘·已更新NFO</title><plot>新的本地简介</plot></movie>",
        )
        .unwrap();
        let rescanned = scan_directory(&vfs, &VfsPath::root(), &opts).await.unwrap();
        let dune2 = rescanned
            .iter()
            .find(|v| v.path.as_str().contains("Dune.2021.mkv"))
            .unwrap();
        assert_eq!(
            dune2.nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("沙丘·已更新NFO")
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn nfo_only_edit_triggers_incremental_refresh_and_reuses_probe() {
        use async_trait::async_trait;
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::Mutex;

        struct TrackingVfs {
            inner: LocalVfs,
            read_paths: Mutex<Vec<String>>,
        }

        #[async_trait]
        impl Vfs for TrackingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Local
            }
            fn capabilities(&self) -> VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                if let Ok(mut g) = self.read_paths.lock() {
                    g.push(path.as_str().to_string());
                }
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_nfo_incremental_reuse_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let movie_dir = dir.join("Arrival (2016)");
        let show_dir = dir.join("Andor");
        let s01_dir = show_dir.join("Season 01");
        std::fs::create_dir_all(&movie_dir).unwrap();
        std::fs::create_dir_all(&s01_dir).unwrap();

        std::fs::write(movie_dir.join("Arrival.2016.mkv"), b"movie-video-bytes").unwrap();
        std::fs::write(
            movie_dir.join("Arrival.2016.nfo"),
            "<movie><title>Arrival</title><plot>Original movie plot.</plot></movie>",
        )
        .unwrap();

        std::fs::write(
            show_dir.join("tvshow.nfo"),
            "<tvshow><title>Andor</title><plot>Original show plot.</plot></tvshow>",
        )
        .unwrap();
        std::fs::write(
            s01_dir.join("season.nfo"),
            "<season><seasonnumber>1</seasonnumber><title>Season 1</title><plot>Original season plot.</plot></season>",
        )
        .unwrap();
        std::fs::write(s01_dir.join("Andor.S01E01.mkv"), b"ep1-video-bytes").unwrap();
        std::fs::write(
            s01_dir.join("Andor.S01E01.nfo"),
            "<episodedetails><title>Kassa</title><plot>Original ep1 plot.</plot></episodedetails>",
        )
        .unwrap();
        std::fs::write(s01_dir.join("Andor.S01E02.mkv"), b"ep2-video-bytes").unwrap();

        let vfs = TrackingVfs {
            inner: LocalVfs::new(&dir).unwrap(),
            read_paths: Mutex::new(Vec::new()),
        };

        // 1. Initial scan collects known files & NFO fingerprints
        let initial = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: false,
                track_nfo_changes: true,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(initial.videos.len(), 3);
        assert_eq!(initial.nfo_fingerprints.len(), 3);

        let mut known_files = HashMap::new();
        let mut known_probes = HashMap::new();
        for v in &initial.videos {
            known_files.insert(v.path.as_str().to_string(), (v.size, v.mtime_ms));
            known_probes.insert(
                v.path.as_str().to_string(),
                VideoProbeInfo {
                    container: "mkv".to_string(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".to_string()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::Hdr10,
                    ..Default::default()
                },
            );
        }
        let mut known_fps = initial.nfo_fingerprints.clone();

        // 2. Unchanged incremental scan -> 0 reads, all 3 videos skipped
        vfs.read_paths.lock().unwrap().clear();
        let unchanged = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files: known_files.clone(),
                known_nfo_fingerprints: known_fps.clone(),
                track_nfo_changes: true,
                known_probes: known_probes.clone(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert!(unchanged.videos.is_empty());
        assert_eq!(unchanged.skipped_paths.len(), 3);
        assert!(vfs.read_paths.lock().unwrap().is_empty());

        // 3. Edit ONLY `<plot>` in movie sidecar NFO -> ONLY Arrival is refreshed, video file is NOT read, probe is reused!
        std::fs::write(
            movie_dir.join("Arrival.2016.nfo"),
            "<movie><title>Arrival</title><plot>Updated movie plot with extra details for incremental scan.</plot></movie>",
        )
        .unwrap();
        vfs.read_paths.lock().unwrap().clear();
        let movie_nfo_only = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files: known_files.clone(),
                known_nfo_fingerprints: known_fps.clone(),
                track_nfo_changes: true,
                known_probes: known_probes.clone(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(movie_nfo_only.videos.len(), 1);
        assert_eq!(movie_nfo_only.skipped_paths.len(), 2);
        let refreshed_movie = &movie_nfo_only.videos[0];
        assert_eq!(
            refreshed_movie
                .nfo
                .as_ref()
                .and_then(|n| n.overview.as_deref()),
            Some("Updated movie plot with extra details for incremental scan.")
        );
        assert_eq!(
            refreshed_movie
                .probe
                .as_ref()
                .and_then(|p| p.video_codec.as_deref()),
            Some("hevc"),
            "existing video probe MUST be reused on NFO-only refresh"
        );
        let reads = vfs.read_paths.lock().unwrap().clone();
        assert!(
            reads.iter().all(|p| !p.ends_with(".mkv")),
            "video file must NOT be re-probed on NFO-only edit, reads={reads:?}"
        );
        known_fps.extend(movie_nfo_only.nfo_fingerprints);

        // 4. Edit ONLY `<plot>` in `season.nfo` -> BOTH Season 01 episodes refresh while Arrival stays skipped!
        std::fs::write(
            s01_dir.join("season.nfo"),
            "<season><seasonnumber>1</seasonnumber><title>Season 1</title><plot>Updated season plot after editing season.nfo.</plot></season>",
        )
        .unwrap();
        vfs.read_paths.lock().unwrap().clear();
        let season_nfo_only = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files: known_files.clone(),
                known_nfo_fingerprints: known_fps.clone(),
                track_nfo_changes: true,
                known_probes: known_probes.clone(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(season_nfo_only.videos.len(), 2);
        assert_eq!(season_nfo_only.skipped_paths.len(), 1);
        assert!(season_nfo_only.videos.iter().all(|v| {
            v.season_nfo.as_ref().and_then(|n| n.overview.as_deref())
                == Some("Updated season plot after editing season.nfo.")
                && v.probe.as_ref().and_then(|p| p.width) == Some(3840)
        }));
        let reads = vfs.read_paths.lock().unwrap().clone();
        assert!(
            reads.iter().all(|p| !p.ends_with(".mkv")),
            "episode video files must NOT be re-probed on season.nfo edit, reads={reads:?}"
        );
        known_fps.extend(season_nfo_only.nfo_fingerprints);

        // 5. Edit ONLY episode sidecar `Andor.S01E01.nfo` -> ONLY S01E01 refreshes while S01E02 & Arrival stay skipped!
        std::fs::write(
            s01_dir.join("Andor.S01E01.nfo"),
            "<episodedetails><title>Kassa</title><plot>Updated ep1 plot after episode NFO edit.</plot></episodedetails>",
        )
        .unwrap();
        vfs.read_paths.lock().unwrap().clear();
        let ep_nfo_only = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files,
                known_nfo_fingerprints: known_fps,
                track_nfo_changes: true,
                known_probes,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(ep_nfo_only.videos.len(), 1);
        assert_eq!(ep_nfo_only.skipped_paths.len(), 2);
        assert_eq!(
            ep_nfo_only.videos[0]
                .nfo
                .as_ref()
                .and_then(|n| n.overview.as_deref()),
            Some("Updated ep1 plot after episode NFO edit.")
        );
        assert!(vfs
            .read_paths
            .lock()
            .unwrap()
            .iter()
            .all(|p| !p.ends_with(".mkv")));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn incremental_scan_detects_artwork_only_additions_and_updates_without_reprobing_video() {
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::Mutex;

        struct TrackingVfs {
            inner: LocalVfs,
            read_paths: Mutex<Vec<String>>,
        }
        #[async_trait::async_trait]
        impl Vfs for TrackingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Local
            }
            fn capabilities(&self) -> VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                self.read_paths
                    .lock()
                    .unwrap()
                    .push(path.as_str().to_string());
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_artwork_only_inc_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let movie_dir = dir.join("Dune (2021)");
        let show_dir = dir.join("Cosmos");
        let s01_dir = show_dir.join("Season 01");
        std::fs::create_dir_all(&movie_dir).unwrap();
        std::fs::create_dir_all(&s01_dir).unwrap();
        std::fs::write(movie_dir.join("Dune.2021.mkv"), b"fake-movie-bytes").unwrap();
        std::fs::write(s01_dir.join("Cosmos.S01E01.mkv"), b"fake-ep1-bytes").unwrap();

        let vfs = TrackingVfs {
            inner: LocalVfs::new(&dir).unwrap(),
            read_paths: Mutex::new(Vec::new()),
        };

        // 1. Initial scan with NO NFO and NO artwork -> fingerprints are 0.
        let initial = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: false,
                track_nfo_changes: true,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(initial.videos.len(), 2);
        let mut known_files = HashMap::new();
        let mut known_probes = HashMap::new();
        for v in &initial.videos {
            known_files.insert(v.path.as_str().to_string(), (v.size, v.mtime_ms));
            known_probes.insert(
                v.path.as_str().to_string(),
                VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 5_400_000,
                    video_codec: Some("hevc".into()),
                    ..Default::default()
                },
            );
        }
        let mut known_fps = initial.nfo_fingerprints.clone();

        // 2. Add ONLY local artwork (`poster.jpg`, `clearlogo.png`) to movie dir (NO .nfo!)
        //    and inherited `poster.jpg` + `season01-poster.jpg` to show root (NO .nfo!).
        std::fs::write(movie_dir.join("poster.jpg"), b"poster-v1").unwrap();
        std::fs::write(movie_dir.join("clearlogo.png"), b"logo-v1").unwrap();
        std::fs::write(show_dir.join("poster.jpg"), b"show-poster-v1").unwrap();
        std::fs::write(show_dir.join("season01-poster.jpg"), b"season1-v1").unwrap();
        vfs.read_paths.lock().unwrap().clear();

        let after_art_add = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files: known_files.clone(),
                known_nfo_fingerprints: known_fps.clone(),
                track_nfo_changes: true,
                known_probes: known_probes.clone(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(
            after_art_add.videos.len(),
            2,
            "artwork-only additions must trigger incremental refresh without .nfo"
        );
        assert!(vfs
            .read_paths
            .lock()
            .unwrap()
            .iter()
            .all(|p| !p.ends_with(".mkv")));
        let refreshed_movie = after_art_add
            .videos
            .iter()
            .find(|v| v.path.as_str().contains("Dune"))
            .unwrap();
        assert!(refreshed_movie.sidecar_poster.is_some());
        assert!(refreshed_movie.sidecar_clearlogo.is_some());
        assert_eq!(
            refreshed_movie
                .probe
                .as_ref()
                .and_then(|p| p.video_codec.as_deref()),
            Some("hevc")
        );
        let refreshed_ep = after_art_add
            .videos
            .iter()
            .find(|v| v.path.as_str().contains("Cosmos"))
            .unwrap();
        assert!(refreshed_ep.sidecar_poster.is_some());
        assert!(refreshed_ep.sidecar_season_poster.is_some());
        known_fps.extend(after_art_add.nfo_fingerprints);

        // 3. Unchanged re-scan skips both with 0 reads.
        vfs.read_paths.lock().unwrap().clear();
        let unchanged = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files: known_files.clone(),
                known_nfo_fingerprints: known_fps.clone(),
                track_nfo_changes: true,
                known_probes: known_probes.clone(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert!(unchanged.videos.is_empty());
        assert_eq!(unchanged.skipped_paths.len(), 2);

        // 4. Replace ONLY movie `poster.jpg` with different size -> ONLY movie refreshes; show stays skipped!
        std::fs::write(
            movie_dir.join("poster.jpg"),
            b"poster-v2-updated-larger-bytes",
        )
        .unwrap();
        let after_art_replace = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: true,
                use_shared_index: false,
                known_files,
                known_nfo_fingerprints: known_fps,
                track_nfo_changes: true,
                known_probes,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(after_art_replace.videos.len(), 1);
        assert!(after_art_replace.videos[0].path.as_str().contains("Dune"));
        assert_eq!(after_art_replace.skipped_paths.len(), 1);

        // 5. Single-file fingerprint also reflects artwork-only presence.
        let single_fp = compute_single_file_nfo_fingerprint(
            &vfs,
            &VfsPath::parse("Dune (2021)/Dune.2021.mkv").unwrap(),
        )
        .await;
        assert_ne!(single_fp, 0);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn legacy_unfingerprinted_shard_is_invalidated_when_nfo_present() {
        use bytes::Bytes;
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, FileMeta, VfsCapabilities};
        use std::ops::Range;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct CountingVfs {
            inner: LocalVfs,
            nfo_reads: AtomicUsize,
        }
        #[async_trait::async_trait]
        impl Vfs for CountingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }
            fn capabilities(&self) -> VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
                if path.as_str().ends_with(".nfo") {
                    self.nfo_reads.fetch_add(1, Ordering::Relaxed);
                }
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_legacy_shard_nfo_invalidation_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let movie_dir = dir.join("Solaris (1972)");
        std::fs::create_dir_all(&movie_dir).expect("mkdir");
        std::fs::write(movie_dir.join("Solaris.1972.mkv"), b"solaris-video").expect("write mkv");
        std::fs::write(
            movie_dir.join("Solaris.1972.nfo"),
            "<movie><title>飞向太空</title><imdb_id>tt0069293</imdb_id><lockdata>true</lockdata></movie>",
        )
        .expect("write nfo");

        let vfs = CountingVfs {
            inner: LocalVfs::new(&dir).expect("vfs"),
            nfo_reads: AtomicUsize::new(0),
        };
        let vfs_dir = VfsPath::parse("Solaris (1972)").expect("vfs dir");
        let meta = vfs
            .stat(&vfs_dir.join("Solaris.1972.mkv"))
            .await
            .expect("stat");

        // 模拟旧版无 nfo_fingerprint 的分片（缺少 imdb_id / lock_data）
        let legacy_entry = ShardEntry {
            name: "Solaris.1972.mkv".to_string(),
            size: meta.size,
            mtime_ms: meta.mtime_ms,
            parsed: ParsedFilename {
                title: "Solaris".to_string(),
                kind: MediaKind::Movie,
                year: Some(1972),
                ..Default::default()
            },
            nfo: Some(ParsedNfo {
                kind: Some(NfoKind::Movie),
                title: Some("Old Cached Title".to_string()),
                ..Default::default()
            }),
            series_nfo: None,
            season_nfo: None,
            probe: None,
        };
        shared_index::write_shard(&vfs, &vfs_dir, 0, "old-device", &[legacy_entry])
            .await
            .expect("seed legacy shard");

        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: true,
                write_shared_index: true,
                device_id: "new-device".into(),
                ..Default::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(vfs.nfo_reads.load(Ordering::Relaxed), 1);
        assert_eq!(scanned.len(), 1);
        let nfo = scanned[0].nfo.as_ref().expect("re-read nfo");
        assert_eq!(nfo.title.as_deref(), Some("飞向太空"));
        assert_eq!(nfo.imdb_id.as_deref(), Some("tt0069293"));
        assert!(nfo.lock_data);

        // 升级后的分片必须携带非空 nfo_fingerprint
        let (hdr, _) = shared_index::read_shard(&vfs, &vfs_dir)
            .await
            .expect("read shard")
            .expect("shard present");
        assert!(hdr.nfo_fingerprint.is_some_and(|fp| fp != 0));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn scans_emby_metadata_dir_extrafanart_classic_xml_and_nfo_kind_overrides() {
        let dir =
            std::env::temp_dir().join(format!("fira_emby_aux_and_override_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);

        // 1. Classic Emby TV structure: series.xml + primary.jpg + extrafanart/ + Season 01/metadata/<ep>.xml & <ep>.jpg
        let show_dir = dir.join("Emby Classic Show");
        let season_dir = show_dir.join("Season 01");
        let meta_dir = season_dir.join("metadata");
        let extra_fanart_dir = show_dir.join("extrafanart");
        let bonus_dir = show_dir.join("Bonus");
        std::fs::create_dir_all(&meta_dir).expect("mkdir metadata");
        std::fs::create_dir_all(&extra_fanart_dir).expect("mkdir extrafanart");
        std::fs::create_dir_all(&bonus_dir).expect("mkdir bonus");

        std::fs::write(
            show_dir.join("series.xml"),
            "<Series><SeriesName>经典 Emby 剧集</SeriesName><FirstAired>2020-01-01</FirstAired></Series>",
        )
        .expect("write series.xml");
        std::fs::write(show_dir.join("primary.jpg"), b"primary-poster").expect("write primary");
        std::fs::write(extra_fanart_dir.join("bg_01.jpg"), b"extrafanart-bg")
            .expect("write extrafanart");
        // Emby metadata/ 中的误放视频文件绝不可被扫描入库
        std::fs::write(meta_dir.join("ignored.mkv"), b"not-a-library-video").expect("write dummy");
        std::fs::write(season_dir.join("Ep01.mkv"), b"ep1-video").expect("write ep1");
        std::fs::write(
            meta_dir.join("Ep01.xml"),
            "<Item><EpisodeName>Emby XML 分集名</EpisodeName><SeasonNumber>1</SeasonNumber><EpisodeNumber>1</EpisodeNumber></Item>",
        )
        .expect("write ep1 xml");
        std::fs::write(meta_dir.join("Ep01.jpg"), b"ep1-thumb").expect("write ep1 thumb");

        // 2. Bonus/OVA.mkv 虽在 Bonus 目录但自带 <episodedetails>，必须强制归类为 Episode（非 Extra）
        std::fs::write(bonus_dir.join("OVA.mkv"), b"ova-video").expect("write ova");
        std::fs::write(
            bonus_dir.join("OVA.nfo"),
            "<episodedetails><title>特别篇 OVA</title><season>0</season><episode>1</episode></episodedetails>",
        )
        .expect("write ova nfo");

        // 3. 文件名含 S01E01 但自带 <movie> NFO，必须强制归类为 Movie
        let movie_dir = dir.join("Movie Override");
        std::fs::create_dir_all(&movie_dir).expect("mkdir movie");
        std::fs::write(movie_dir.join("Event.S01E01.mkv"), b"movie-video").expect("write movie");
        std::fs::write(
            movie_dir.join("Event.S01E01.nfo"),
            "<movie><title>强制电影条目</title><year>2023</year></movie>",
        )
        .expect("write movie nfo");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .expect("scan");

        assert_eq!(scanned.len(), 3, "metadata/ignored.mkv must NOT be scanned");

        let ep1 = scanned
            .iter()
            .find(|v| v.path.as_str().ends_with("Ep01.mkv"))
            .expect("ep1");
        assert_eq!(ep1.parsed.kind, MediaKind::Episode);
        assert_eq!(
            ep1.series_nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("经典 Emby 剧集")
        );
        assert_eq!(
            ep1.nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("Emby XML 分集名")
        );
        assert!(ep1
            .sidecar_poster
            .as_ref()
            .is_some_and(|p| p.as_str().ends_with("primary.jpg")));
        assert!(ep1
            .sidecar_backdrop
            .as_ref()
            .is_some_and(|p| p.as_str().ends_with("extrafanart/bg_01.jpg")));
        assert!(ep1
            .sidecar_episode_thumb
            .as_ref()
            .is_some_and(|p| p.as_str().ends_with("metadata/Ep01.jpg")));

        let ova = scanned
            .iter()
            .find(|v| v.path.as_str().ends_with("OVA.mkv"))
            .expect("ova");
        assert_eq!(ova.parsed.kind, MediaKind::Episode);
        assert!(
            !ova.parsed.is_extra(),
            "<episodedetails> must override Extra"
        );
        assert_eq!(ova.parsed.season, Some(0));
        assert_eq!(ova.parsed.episode, Some(1));

        let forced_movie = scanned
            .iter()
            .find(|v| v.path.as_str().ends_with("Event.S01E01.mkv"))
            .expect("forced movie");
        assert_eq!(
            forced_movie.parsed.kind,
            MediaKind::Movie,
            "<movie> NFO must override S01E01 filename heuristic"
        );

        // 验证单文件（Selected 模式）探测同样识别 series.xml / metadata/ / extrafanart/
        let ep_vpath = VfsPath::parse("Emby Classic Show/Season 01/Ep01.mkv").expect("ep vpath");
        let fp = compute_single_file_nfo_fingerprint(&vfs, &ep_vpath).await;
        assert_ne!(fp, 0);
        let initial_parsed = filename::parse_video_filename("Ep01.mkv", Some("Season 01"));
        let single = probe_single_file_sidecars(&vfs, &ep_vpath, &initial_parsed, true).await;
        assert_eq!(
            single.series_nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("经典 Emby 剧集")
        );
        assert_eq!(
            single.nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("Emby XML 分集名")
        );
        assert!(single
            .sidecar_poster
            .as_ref()
            .is_some_and(|p| p.as_str().ends_with("primary.jpg")));
        assert!(single
            .sidecar_backdrop
            .as_ref()
            .is_some_and(|p| p.as_str().ends_with("extrafanart/bg_01.jpg")));
        assert!(single
            .sidecar_episode_thumb
            .as_ref()
            .is_some_and(|p| p.as_str().ends_with("metadata/Ep01.jpg")));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn scan_directory_streaming_honors_cooperative_cancel_token() {
        let dir = std::env::temp_dir().join(format!(
            "fira-scanner-cancel-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(dir.join("DirA")).unwrap();
        std::fs::create_dir_all(dir.join("DirB")).unwrap();
        std::fs::write(dir.join("DirA/MovieA (2024).mkv"), b"a").unwrap();
        std::fs::write(dir.join("DirB/MovieB (2024).mkv"), b"b").unwrap();

        let vfs = fira_vfs::LocalVfs::new(&dir).unwrap();
        let cancel = Arc::new(AtomicBool::new(true));
        let err = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                cancel: Some(cancel),
                ..Default::default()
            },
        )
        .await
        .expect_err("pre-cancelled scan must return ErrorCode::Cancelled");
        assert_eq!(err.code, ErrorCode::Cancelled);

        // 中途在首个批次回调中触发取消，后续目录不再继续遍历。
        let cancel_mid = Arc::new(AtomicBool::new(false));
        let cancel_trigger = Arc::clone(&cancel_mid);
        let batches = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let batches_ref = Arc::clone(&batches);
        let err = scan_directory_streaming(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                cancel: Some(cancel_mid),
                ..Default::default()
            },
            move |_batch| {
                let trigger = Arc::clone(&cancel_trigger);
                let count = Arc::clone(&batches_ref);
                async move {
                    count.fetch_add(1, Ordering::SeqCst);
                    trigger.store(true, Ordering::SeqCst);
                    Ok(())
                }
            },
        )
        .await
        .expect_err("mid-scan cancellation must abort remaining dirs");
        assert_eq!(err.code, ErrorCode::Cancelled);
        assert_eq!(batches.load(Ordering::SeqCst), 1);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn sidecar_subtitle_matching_enforces_delimiters_case_and_language_tags() {
        // 1. Movie.mkv vs Movie2.srt / MovieExtra.srt must NOT match
        assert!(!sidecar_subtitle_matches_stem("Movie2.srt", "Movie"));
        assert!(!sidecar_subtitle_matches_stem("MovieExtra.srt", "Movie"));
        assert!(!sidecar_subtitle_matches_stem(".Movie.srt", "Movie"));

        // 2. Movie.2024.mkv vs Movie.2024.zh.srt
        assert!(sidecar_subtitle_matches_stem(
            "Movie.2024.zh.srt",
            "Movie.2024"
        ));
        assert!(!sidecar_subtitle_matches_stem(
            "Movie.202401.zh.srt",
            "Movie.2024"
        ));
        assert_eq!(
            detect_subtitle_language("Movie.2024.zh.srt", "Movie.2024").as_deref(),
            Some("zh")
        );

        // 3. Movie.mkv vs Movie.zh-Hans.forced.srt / zh-CN / chs / forced
        assert!(sidecar_subtitle_matches_stem("Movie.srt", "Movie"));
        assert!(sidecar_subtitle_matches_stem("Movie.zh-CN.srt", "Movie"));
        assert!(sidecar_subtitle_matches_stem("Movie.chs.ass", "Movie"));
        assert!(sidecar_subtitle_matches_stem(
            "Movie.zh-Hans.forced.srt",
            "Movie"
        ));
        assert_eq!(
            detect_subtitle_language("Movie.zh-Hans.forced.srt", "Movie").as_deref(),
            Some("zh-Hans")
        );
        assert_eq!(
            detect_subtitle_language("Movie.zh-CN.srt", "Movie").as_deref(),
            Some("zh-Hans")
        );
        assert_eq!(
            detect_subtitle_language("Movie.zh-Hant.srt", "Movie").as_deref(),
            Some("zh-Hant")
        );

        // 4. Case differences
        assert!(sidecar_subtitle_matches_stem("MOVIE.SRT", "movie"));
        assert!(sidecar_subtitle_matches_stem(
            "movie.zh-Hans.forced.SRT",
            "MOVIE"
        ));
        assert_eq!(
            detect_subtitle_language("movie.zh-Hans.forced.SRT", "MOVIE").as_deref(),
            Some("zh-Hans")
        );

        // 5. Space, underscore, and hyphen delimiters
        assert!(sidecar_subtitle_matches_stem("Movie forced.srt", "Movie"));
        assert!(sidecar_subtitle_matches_stem("Movie_en.srt", "Movie"));
        assert!(sidecar_subtitle_matches_stem("Movie-ja.vtt", "Movie"));
        assert_eq!(
            detect_subtitle_language("Movie_en.srt", "Movie").as_deref(),
            Some("en")
        );
        assert_eq!(
            detect_subtitle_language("Movie-ja.vtt", "Movie").as_deref(),
            Some("ja")
        );

        // 6. Multiple similar titles in the same directory: longest matching stem owns subtitle
        let siblings = ["Movie", "Movie.2024", "Movie 2", "Movie2"];
        assert!(sidecar_subtitle_matches_video(
            "Movie.zh-Hans.forced.srt",
            "Movie",
            siblings
        ));
        assert!(!sidecar_subtitle_matches_video(
            "Movie.2024.zh.srt",
            "Movie",
            siblings
        ));
        assert!(sidecar_subtitle_matches_video(
            "Movie.2024.zh.srt",
            "Movie.2024",
            siblings
        ));
        assert!(!sidecar_subtitle_matches_video(
            "Movie 2.en.srt",
            "Movie",
            siblings
        ));
        assert!(sidecar_subtitle_matches_video(
            "Movie 2.en.srt",
            "Movie 2",
            siblings
        ));
        assert!(!sidecar_subtitle_matches_video(
            "Movie2.srt",
            "Movie",
            siblings
        ));
        assert!(sidecar_subtitle_matches_video(
            "Movie2.srt",
            "Movie2",
            siblings
        ));
    }

    #[tokio::test]
    async fn scan_directory_and_single_file_sidecar_prevent_similar_title_subtitle_bleed() {
        let dir = std::env::temp_dir().join(format!(
            "fira-scanner-sidecar-strict-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        for name in [
            "Movie.mkv",
            "Movie.srt",
            "Movie.zh-Hans.forced.srt",
            "Movie forced.srt",
            "Movie_en.srt",
            "Movie-ja.vtt",
            "Movie2.mkv",
            "Movie2.srt",
            "MovieExtra.srt",
            "Movie.2024.mkv",
            "Movie.2024.zh.srt",
        ] {
            std::fs::write(dir.join(name), b"test").unwrap();
        }

        let vfs = fira_vfs::LocalVfs::new(&dir).unwrap();
        let scanned = scan_directory(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .unwrap();

        let subs_for = |video_name: &str| -> Vec<String> {
            let mut list: Vec<String> = scanned
                .iter()
                .find(|v| v.path.file_name() == Some(video_name))
                .expect("video found")
                .external_subtitles
                .iter()
                .filter_map(|s| s.title.clone())
                .collect();
            list.sort();
            list
        };

        assert_eq!(
            subs_for("Movie.mkv"),
            vec![
                "Movie forced.srt",
                "Movie-ja.vtt",
                "Movie.srt",
                "Movie.zh-Hans.forced.srt",
                "Movie_en.srt",
            ]
        );
        assert_eq!(subs_for("Movie2.mkv"), vec!["Movie2.srt"]);
        assert_eq!(subs_for("Movie.2024.mkv"), vec!["Movie.2024.zh.srt"]);

        // Single-file sidecar probing must produce the exact same strict result.
        let single_movie = probe_single_file_sidecars(
            &vfs,
            &VfsPath::parse("/Movie.mkv").unwrap(),
            &parse_video_filename("Movie.mkv", None),
            false,
        )
        .await;
        let mut single_names: Vec<String> = single_movie
            .external_subtitles
            .into_iter()
            .filter_map(|s| s.title)
            .collect();
        single_names.sort();
        assert_eq!(single_names, subs_for("Movie.mkv"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn dv_probe_without_profile_triggers_shard_and_known_cache_miss_when_probing() {
        fn mkbox(fourcc: &[u8; 4], body: &[u8]) -> Vec<u8> {
            let mut out = Vec::with_capacity(8 + body.len());
            out.extend_from_slice(&((8 + body.len()) as u32).to_be_bytes());
            out.extend_from_slice(fourcc);
            out.extend_from_slice(body);
            out
        }
        let build_p81_mp4 = || {
            let mut dv_rec = [0u8; 24];
            dv_rec[0] = 1;
            dv_rec[2] = 8 << 1; // profile 8
            dv_rec[3] = (6 << 3) | 0x05; // level 6, rpu=1, bl=1
            dv_rec[4] = 1 << 4; // compat 1 (P8.1)
            let mut mvhd_body = vec![0u8; 20];
            mvhd_body[12..16].copy_from_slice(&1000u32.to_be_bytes());
            mvhd_body[16..20].copy_from_slice(&60_000u32.to_be_bytes());
            let mut tkhd_body = vec![0u8; 84];
            tkhd_body[12..16].copy_from_slice(&1u32.to_be_bytes());
            tkhd_body[76..80].copy_from_slice(&(3840u32 << 16).to_be_bytes());
            tkhd_body[80..84].copy_from_slice(&(2160u32 << 16).to_be_bytes());
            let mut hdlr_v = vec![0u8; 12];
            hdlr_v[8..12].copy_from_slice(b"vide");
            let mut entry_body = vec![0u8; 78];
            entry_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
            entry_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
            entry_body.extend(mkbox(b"dvcC", &dv_rec));
            let mut stsd_body = vec![0u8; 8];
            stsd_body[7] = 1;
            stsd_body.extend(mkbox(b"hev1", &entry_body));
            let minf = mkbox(b"minf", &mkbox(b"stbl", &mkbox(b"stsd", &stsd_body)));
            let mut mdia = mkbox(b"hdlr", &hdlr_v);
            mdia.extend(minf);
            let mut trak = mkbox(b"tkhd", &tkhd_body);
            trak.extend(mkbox(b"mdia", &mdia));
            let mut moov = mkbox(b"mvhd", &mvhd_body);
            moov.extend(mkbox(b"trak", &trak));
            let mut out = mkbox(b"ftyp", b"isom\0\0\x02\0isom");
            out.extend(mkbox(b"moov", &moov));
            out
        };

        let dir = std::env::temp_dir().join(format!(
            "fira-scanner-dv-backfill-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let file_name = "Legacy.2024.2160p.DV.mp4";
        let bytes = build_p81_mp4();
        std::fs::write(dir.join(file_name), &bytes).unwrap();

        let vfs = fira_vfs::LocalVfs::new(&dir).unwrap();
        let vpath = VfsPath::parse(file_name).unwrap();
        let meta = vfs.stat(&vpath).await.unwrap();
        let stale_probe = VideoProbeInfo {
            container: "mp4".into(),
            duration_ms: 60_000,
            video_codec: Some("hevc".into()),
            width: Some(3840),
            height: Some(2160),
            hdr: HdrFormat::DolbyVision,
            dv_profile: None,
            dv_compat_id: None,
            ..Default::default()
        };

        // 1. Seed a stale `.fira/index` shard with `hdr: DolbyVision, dv_profile: None`.
        let stale_shard_entry = ShardEntry {
            name: file_name.to_string(),
            size: meta.size,
            mtime_ms: meta.mtime_ms,
            parsed: parse_video_filename(file_name, None),
            nfo: None,
            series_nfo: None,
            season_nfo: None,
            probe: Some(stale_probe.clone()),
        };
        shared_index::write_shard_with_nfo_fingerprint(
            &vfs,
            &VfsPath::root(),
            0,
            Some(0),
            "dev-old",
            &[stale_shard_entry],
        )
        .await
        .unwrap();

        // 2. Scan with both stale shard AND stale known_files/known_probes and `probe_headers: true`:
        //    must treat as cache miss and re-probe real P8.1 metadata!
        let mut known_files = HashMap::new();
        known_files.insert(vpath.as_str().to_string(), (meta.size, meta.mtime_ms));
        let mut known_probes = HashMap::new();
        known_probes.insert(vpath.as_str().to_string(), stale_probe);

        let report = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: true,
                read_nfo: false,
                use_shared_index: true,
                write_shared_index: true,
                device_id: "dev-new".into(),
                known_files: known_files.clone(),
                known_probes: known_probes.clone(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert!(report.skipped_paths.is_empty());
        assert_eq!(report.videos.len(), 1);
        let refreshed_probe = report.videos[0].probe.as_ref().expect("re-probed");
        assert_eq!(refreshed_probe.hdr, HdrFormat::DolbyVision);
        assert_eq!(refreshed_probe.dv_profile, Some(8));
        assert_eq!(refreshed_probe.dv_compat_id, Some(1));

        // 3. When `probe_headers: false`, stale known_files still skips cleanly (no re-probe).
        let report_no_probe = scan_directory_with_report(
            &vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: false,
                use_shared_index: true,
                known_files,
                known_probes,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(report_no_probe.skipped_paths.len(), 1);
        assert!(report_no_probe.videos.is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
