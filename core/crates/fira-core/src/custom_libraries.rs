// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 自定义媒体库核心编排、零 FRB 变更 JSON RPC 通道（`__fira_query__:` / `__fira_cmd__:`）
//! 与本地非 UTF-8 字幕安全转码缓存助手。

use crate::FiraCore;
use fira_library::{
    CustomLibraryFolderInput, CustomLibraryInput, CustomLibrarySummary, LibraryFilter,
};
use fira_scanner::ScanOptions;
use fira_types::{CoreEvent, FiraError, LibraryScope, Result, SourceId};
use fira_vfs::VfsPath;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

/// 内部 RPC 查询前缀：自定义媒体库列表。
pub const QUERY_CUSTOM_LIBS_LIST: &str = "__fira_query__:custom_libraries:list";
/// 内部 RPC 查询前缀：按档案过滤的自定义媒体库列表。
pub const QUERY_CUSTOM_LIBS_LIST_PREFIX: &str = "__fira_query__:custom_libraries:list:";
/// 内部 RPC 查询前缀：自定义媒体库内影片列表（后缀为 JSON 请求）。
pub const QUERY_CUSTOM_LIBS_ITEMS_PREFIX: &str = "__fira_query__:custom_libraries:items:";
/// 内部 RPC 查询前缀：自定义媒体库内类型计数（后缀为 `<library_id>`）。
pub const QUERY_CUSTOM_LIBS_GENRES_PREFIX: &str = "__fira_query__:custom_libraries:genres:";
/// 内部 RPC 查询前缀：标准资料库多维筛选列表（支持编码/分辨率/动态范围/最低评分等 SQL 下推，零 FRB 变更）。
pub const QUERY_LIBRARY_ITEMS_FILTERED_PREFIX: &str = "__fira_query__:library:items_filtered:";
/// 内部 RPC 命令结果读取前缀（读取即弹出，避免落盘 SQLite 写放大）。
pub const CMD_RESULT_CUSTOM_LIBS_PREFIX: &str = "__fira_cmd_result__:custom_libraries:";
/// 内部 RPC 查询前缀：本地外挂字幕安全转码为 UTF-8 缓存文件（后缀为本地绝对路径）。
pub const QUERY_SUBTITLE_ENSURE_UTF8_PREFIX: &str = "__fira_query__:subtitle:ensure_utf8:";

/// 内部 RPC 命令键：创建自定义媒体库。
pub const CMD_CUSTOM_LIBS_CREATE: &str = "__fira_cmd__:custom_libraries:create";
/// 内部 RPC 命令键：更新自定义媒体库。
pub const CMD_CUSTOM_LIBS_UPDATE: &str = "__fira_cmd__:custom_libraries:update";
/// 内部 RPC 命令键：删除自定义媒体库。
pub const CMD_CUSTOM_LIBS_DELETE: &str = "__fira_cmd__:custom_libraries:delete";
/// 内部 RPC 命令键：重排自定义媒体库顺序。
pub const CMD_CUSTOM_LIBS_REORDER: &str = "__fira_cmd__:custom_libraries:reorder";
/// 内部 RPC 命令键：单库精准重扫。
pub const CMD_CUSTOM_LIBS_RESCAN: &str = "__fira_cmd__:custom_libraries:rescan";

/// 内存 RPC 结果缓存上限（防未读结果无限增长）。
const MAX_RPC_RESULTS: usize = 64;

/// 允许通过 `ensure_utf8` 读取转码的文本字幕最大体积（16 MiB）。
const MAX_LOCAL_SUBTITLE_BYTES: u64 = 16 * 1024 * 1024;

/// 允许通过 `ensure_utf8` 读取的纯文本字幕扩展名白名单（严格拒绝数据库/密钥/任意文件）。
const TEXT_SUBTITLE_EXTENSIONS: &[&str] = &[
    "srt", "ass", "ssa", "vtt", "sub", "lrc", "smi", "sami", "txt",
];

/// 单自定义媒体库精准重扫统计报告。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomLibraryRescanReport {
    /// 目标自定义媒体库 ID。
    pub library_id: i64,
    /// 实际触发扫描的关联媒体源数。
    pub sources_scanned: usize,
    /// 新增文件数。
    pub added: u64,
    /// 更新文件数。
    pub updated: u64,
    /// 在绑定目录前缀内清理的失效文件数。
    pub removed: u64,
}

#[derive(Debug, Deserialize)]
struct CustomLibItemsRequest {
    library_id: i64,
    #[serde(default)]
    profile_id: Option<i64>,
    #[serde(default)]
    filter: LibraryFilter,
}

#[derive(Debug, Deserialize)]
struct FilteredLibraryQuery {
    #[serde(default)]
    profile_id: Option<i64>,
    #[serde(flatten)]
    filter: LibraryFilter,
}

#[derive(Debug, Deserialize)]
struct CreateCustomLibCmd {
    #[serde(default)]
    req_id: Option<String>,
    name: String,
    #[serde(default = "default_mixed")]
    content_type: String,
    #[serde(default = "default_icon")]
    icon: String,
    #[serde(default)]
    accent_color: Option<String>,
    #[serde(default = "default_cover_mode")]
    cover_mode: String,
    #[serde(default)]
    custom_cover_path: Option<String>,
    #[serde(default)]
    default_view_mode: Option<String>,
    #[serde(default = "default_true")]
    show_on_home: bool,
    #[serde(default)]
    strict_kind: bool,
    #[serde(default)]
    hide_for_kids: bool,
    #[serde(default)]
    allowed_profile_ids: Vec<i64>,
    #[serde(default)]
    folders: Vec<CustomLibraryFolderInput>,
}

#[derive(Debug, Deserialize)]
struct UpdateCustomLibCmd {
    #[serde(default)]
    req_id: Option<String>,
    id: i64,
    name: String,
    #[serde(default = "default_mixed")]
    content_type: String,
    #[serde(default = "default_icon")]
    icon: String,
    #[serde(default)]
    accent_color: Option<String>,
    #[serde(default = "default_cover_mode")]
    cover_mode: String,
    #[serde(default)]
    custom_cover_path: Option<String>,
    #[serde(default)]
    default_view_mode: Option<String>,
    #[serde(default = "default_true")]
    show_on_home: bool,
    #[serde(default)]
    strict_kind: bool,
    #[serde(default)]
    hide_for_kids: bool,
    #[serde(default)]
    allowed_profile_ids: Vec<i64>,
    #[serde(default)]
    folders: Vec<CustomLibraryFolderInput>,
}

#[derive(Debug, Deserialize)]
struct DeleteCustomLibCmd {
    #[serde(default)]
    req_id: Option<String>,
    id: i64,
}

#[derive(Debug, Deserialize)]
struct ReorderCustomLibCmd {
    #[serde(default)]
    req_id: Option<String>,
    ids: Vec<i64>,
}

#[derive(Debug, Deserialize)]
struct RescanCustomLibCmd {
    #[serde(default)]
    req_id: Option<String>,
    id: i64,
    #[serde(default = "default_true")]
    probe_headers: bool,
}

fn default_mixed() -> String {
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

impl FiraCore {
    pub(crate) fn store_rpc_result(&self, req_id: Option<&str>, payload: String) {
        let key = req_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("last")
            .to_string();
        if let Ok(mut guard) = self.rpc_results.lock() {
            if guard.len() >= MAX_RPC_RESULTS && !guard.contains_key(&key) {
                guard.clear();
            }
            guard.insert(key, payload);
        }
    }

    pub(crate) fn take_rpc_result(&self, req_id: &str) -> Option<String> {
        let key = req_id.trim();
        let lookup = if key.is_empty() { "last" } else { key };
        self.rpc_results
            .lock()
            .ok()
            .and_then(|mut guard| guard.remove(lookup))
    }

    /// 透明分发只读 `__fira_query__:*` 与 `__fira_cmd_result__:*` 请求。
    pub(crate) async fn try_handle_setting_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(req_id) = key.strip_prefix(CMD_RESULT_CUSTOM_LIBS_PREFIX) {
            return Ok(self.take_rpc_result(req_id));
        }
        if let Some(req_id) = key.strip_prefix(crate::subtitles_danmaku::CMD_RESULT_SUBTITLE_PREFIX)
        {
            return Ok(self.take_rpc_result(req_id));
        }
        if let Some(req_id) = key.strip_prefix(crate::enrich::CMD_RESULT_ENRICH_PREFIX) {
            return Ok(self.take_rpc_result(req_id));
        }
        if let Some(req_id) =
            key.strip_prefix(crate::batch_actions::CMD_RESULT_LIBRARY_BATCH_PREFIX)
        {
            return Ok(self.take_rpc_result(req_id));
        }

        if key == QUERY_CUSTOM_LIBS_LIST {
            let list = self.library.list_custom_libraries(None).await?;
            let json = serde_json::to_string(&list)
                .map_err(|e| FiraError::internal(format!("encode custom libraries: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(profile_raw) = key.strip_prefix(QUERY_CUSTOM_LIBS_LIST_PREFIX) {
            let trimmed = profile_raw.trim();
            let profile_id = if trimmed.is_empty() {
                None
            } else {
                Some(trimmed.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid profile_id in query: {trimmed}"))
                })?)
            };
            let list = self.library.list_custom_libraries(profile_id).await?;
            let json = serde_json::to_string(&list)
                .map_err(|e| FiraError::internal(format!("encode custom libraries: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(json_arg) = key.strip_prefix(QUERY_LIBRARY_ITEMS_FILTERED_PREFIX) {
            let req: FilteredLibraryQuery = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid library:items_filtered json: {e}"))
            })?;
            let profile_id = match req.profile_id {
                Some(id) if id > 0 => Some(id),
                _ => self.get_active_profile().await.ok().map(|p| p.id),
            };
            let items = self
                .library
                .list_items_filtered_for_profile(req.filter, profile_id)
                .await?;
            let json = serde_json::to_string(&items)
                .map_err(|e| FiraError::internal(format!("encode library items: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(json_arg) = key.strip_prefix(QUERY_CUSTOM_LIBS_ITEMS_PREFIX) {
            let req: CustomLibItemsRequest = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid custom_libraries:items json: {e}"))
            })?;
            let profile_id = match req.profile_id {
                Some(id) => Some(id),
                None => self.get_active_profile().await.ok().map(|p| p.id),
            };
            let items = self
                .library
                .list_custom_library_items(req.library_id, profile_id, req.filter)
                .await?;
            let json = serde_json::to_string(&items)
                .map_err(|e| FiraError::internal(format!("encode custom library items: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(lib_raw) = key.strip_prefix(QUERY_CUSTOM_LIBS_GENRES_PREFIX) {
            let trimmed = lib_raw.trim();
            let (lib_id, profile_id) = match trimmed.split_once(':') {
                Some((l, p)) => (
                    l.trim().parse::<i64>().map_err(|_| {
                        FiraError::invalid(format!("invalid library_id in genres query: {trimmed}"))
                    })?,
                    if p.trim().is_empty() {
                        None
                    } else {
                        Some(p.trim().parse::<i64>().map_err(|_| {
                            FiraError::invalid(format!(
                                "invalid profile_id in genres query: {trimmed}"
                            ))
                        })?)
                    },
                ),
                None => (
                    trimmed.parse::<i64>().map_err(|_| {
                        FiraError::invalid(format!("invalid library_id in genres query: {trimmed}"))
                    })?,
                    None,
                ),
            };
            let resolved_profile = match profile_id {
                Some(id) if id > 0 => Some(id),
                _ => self.get_active_profile().await.ok().map(|p| p.id),
            };
            let genres = self
                .library
                .list_custom_library_genres(lib_id, resolved_profile)
                .await?;
            let json = serde_json::to_string(&genres)
                .map_err(|e| FiraError::internal(format!("encode custom library genres: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(sub_path) = key.strip_prefix(QUERY_SUBTITLE_ENSURE_UTF8_PREFIX) {
            let resolved = self.ensure_utf8_subtitle_file(sub_path).await?;
            return Ok(Some(resolved));
        }

        Ok(None)
    }

    /// 透明分发 `__fira_cmd__:custom_libraries:*` 变更命令并将响应存入内存 `rpc_results`。
    pub(crate) async fn handle_custom_library_cmd(&self, key: &str, value: &str) -> Result<()> {
        match key {
            CMD_CUSTOM_LIBS_CREATE => {
                let cmd: CreateCustomLibCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid custom_libraries:create payload: {e}"))
                })?;
                let created = self
                    .create_custom_library(CustomLibraryInput {
                        name: cmd.name,
                        content_type: cmd.content_type,
                        icon: cmd.icon,
                        accent_color: cmd.accent_color,
                        cover_mode: cmd.cover_mode,
                        custom_cover_path: cmd.custom_cover_path,
                        default_view_mode: cmd.default_view_mode,
                        show_on_home: cmd.show_on_home,
                        strict_kind: cmd.strict_kind,
                        hide_for_kids: cmd.hide_for_kids,
                        allowed_profile_ids: cmd.allowed_profile_ids,
                        folders: cmd.folders,
                    })
                    .await?;
                let payload = serde_json::to_string(&created)
                    .map_err(|e| FiraError::internal(format!("encode created library: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_CUSTOM_LIBS_UPDATE => {
                let cmd: UpdateCustomLibCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid custom_libraries:update payload: {e}"))
                })?;
                let updated = self
                    .update_custom_library(
                        cmd.id,
                        CustomLibraryInput {
                            name: cmd.name,
                            content_type: cmd.content_type,
                            icon: cmd.icon,
                            accent_color: cmd.accent_color,
                            cover_mode: cmd.cover_mode,
                            custom_cover_path: cmd.custom_cover_path,
                            default_view_mode: cmd.default_view_mode,
                            show_on_home: cmd.show_on_home,
                            strict_kind: cmd.strict_kind,
                            hide_for_kids: cmd.hide_for_kids,
                            allowed_profile_ids: cmd.allowed_profile_ids,
                            folders: cmd.folders,
                        },
                    )
                    .await?;
                let payload = serde_json::to_string(&updated)
                    .map_err(|e| FiraError::internal(format!("encode updated library: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_CUSTOM_LIBS_DELETE => {
                let cmd: DeleteCustomLibCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid custom_libraries:delete payload: {e}"))
                })?;
                let deleted = self.delete_custom_library(cmd.id).await?;
                let payload = serde_json::json!({ "deleted": deleted }).to_string();
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_CUSTOM_LIBS_REORDER => {
                let cmd: ReorderCustomLibCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid custom_libraries:reorder payload: {e}"))
                })?;
                self.reorder_custom_libraries(cmd.ids).await?;
                self.store_rpc_result(
                    cmd.req_id.as_deref(),
                    serde_json::json!({ "ok": true }).to_string(),
                );
                Ok(())
            }
            CMD_CUSTOM_LIBS_RESCAN => {
                let cmd: RescanCustomLibCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid custom_libraries:rescan payload: {e}"))
                })?;
                let report = self
                    .rescan_custom_library(cmd.id, cmd.probe_headers)
                    .await?;
                let payload = serde_json::to_string(&report)
                    .map_err(|e| FiraError::internal(format!("encode rescan report: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            _ => Err(FiraError::invalid(format!(
                "unknown custom library command: {key}"
            ))),
        }
    }

    /// 创建自定义媒体库并广播目录变更事件。
    pub async fn create_custom_library(
        &self,
        input: CustomLibraryInput,
    ) -> Result<CustomLibrarySummary> {
        let created = self.library.create_custom_library(input).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(created)
    }

    /// 更新自定义媒体库并广播目录变更事件。
    pub async fn update_custom_library(
        &self,
        id: i64,
        input: CustomLibraryInput,
    ) -> Result<CustomLibrarySummary> {
        let updated = self.library.update_custom_library(id, input).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(updated)
    }

    /// 删除自定义媒体库（绝不删除底层媒体源/文件/影片）并广播目录变更事件。
    pub async fn delete_custom_library(&self, id: i64) -> Result<bool> {
        let deleted = self.library.delete_custom_library(id).await?;
        if deleted {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(deleted)
    }

    /// 重排自定义媒体库并广播目录变更事件。
    pub async fn reorder_custom_libraries(&self, ids: Vec<i64>) -> Result<()> {
        self.library.reorder_custom_libraries(ids).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 列出对指定档案可见的自定义媒体库。
    pub async fn list_custom_libraries(
        &self,
        profile_id: Option<i64>,
    ) -> Result<Vec<CustomLibrarySummary>> {
        self.library.list_custom_libraries(profile_id).await
    }

    /// 精准重新扫描单个自定义媒体库绑定的源目录，并在绑定前缀内安全清理失效文件。
    pub async fn rescan_custom_library(
        &self,
        library_id: i64,
        probe_headers: bool,
    ) -> Result<CustomLibraryRescanReport> {
        let lib_summary = self.library.get_custom_library(library_id).await?;
        let mut by_source: BTreeMap<i64, Vec<String>> = BTreeMap::new();
        for folder in &lib_summary.folders {
            by_source
                .entry(folder.source_id)
                .or_default()
                .push(folder.folder_path.clone());
        }

        let mut report = CustomLibraryRescanReport {
            library_id,
            ..Default::default()
        };

        let shared_index_enabled = self
            .library
            .get_setting("scanner.shared_index".to_string())
            .await
            .ok()
            .flatten()
            .is_none_or(|v| v != "false");
        let device_id = self.library.local_device_id().await.unwrap_or_default();

        for (raw_sid, folder_paths) in by_source {
            let source_id = SourceId(raw_sid);
            let record = match self.library.get_source(source_id).await {
                Ok(r) => r,
                Err(_) => continue,
            };

            let scan_whole_source = !record.config.kind.is_filesystem()
                || folder_paths.iter().any(|p| p.trim().is_empty());
            if scan_whole_source {
                let stats = self.scan_source(source_id, probe_headers).await?;
                report.sources_scanned += 1;
                report.added += stats.added;
                report.updated += stats.updated;
                report.removed += stats.removed;
                continue;
            }

            let vfs = self.vfs_for_source(&record.config)?;
            let root = if record.config.root_path.trim().is_empty() {
                VfsPath::root()
            } else {
                VfsPath::parse(&record.config.root_path)
                    .ok_or_else(|| FiraError::invalid("invalid source root_path"))?
            };
            let known_files = self
                .library
                .list_known_source_files(source_id)
                .await
                .unwrap_or_default();
            let known_probes = self
                .library
                .list_known_source_probes(source_id)
                .await
                .unwrap_or_default();
            let nfo_fp_setting_key = format!("scanner.nfo_fingerprints.{}", source_id.0);
            let stored_nfo_fingerprints: std::collections::HashMap<String, u64> = self
                .library
                .get_setting(nfo_fp_setting_key.clone())
                .await
                .ok()
                .flatten()
                .and_then(|raw| serde_json::from_str(&raw).ok())
                .unwrap_or_default();
            let options = ScanOptions {
                probe_headers,
                read_nfo: true,
                use_shared_index: shared_index_enabled,
                write_shared_index: shared_index_enabled
                    && record.config.kind != fira_types::SourceKind::Local,
                device_id: device_id.clone(),
                known_files,
                known_nfo_fingerprints: stored_nfo_fingerprints.clone(),
                track_nfo_changes: true,
                known_probes,
                cancel: None,
            };

            let scan_res = crate::scan_selected_paths_with_report(
                vfs.as_ref(),
                &root,
                &folder_paths,
                &options,
            )
            .await?;
            if !scan_res.nfo_fingerprints.is_empty() {
                let mut merged_fps = stored_nfo_fingerprints;
                merged_fps.extend(scan_res.nfo_fingerprints);
                if let Ok(encoded) = serde_json::to_string(&merged_fps) {
                    let _ = self.library.set_setting(nfo_fp_setting_key, encoded).await;
                }
            }
            report.sources_scanned += 1;

            let mut seen_paths: HashSet<String> = HashSet::new();
            for p in &scan_res.skipped_paths {
                seen_paths.insert(p.clone());
            }
            for v in &scan_res.videos {
                seen_paths.insert(v.path.as_str().to_string());
            }

            const BATCH_SIZE: usize = 24;
            let mut remaining = scan_res.videos.into_iter();
            loop {
                let mut chunk: Vec<_> = remaining.by_ref().take(BATCH_SIZE).collect();
                if chunk.is_empty() {
                    break;
                }
                let resolved_artwork = self
                    .prepare_sidecar_artwork(&record.config, vfs.as_ref(), &mut chunk)
                    .await;
                let batch_stats = self
                    .library
                    .ingest_scanned_videos_with_artwork(source_id, chunk, resolved_artwork)
                    .await?;
                report.added += batch_stats.added;
                report.updated += batch_stats.updated;
            }

            if !scan_res.had_dir_errors {
                // `media_file.path` 存储相对于 `source` 的 VfsPath（即已拼接 root_path），
                // 将绑定前缀与 root 拼接后再精准清理。
                let effective_prefixes: Vec<String> = folder_paths
                    .iter()
                    .filter_map(|p| {
                        let parsed = VfsPath::parse(p)?;
                        let target = if root.is_root() {
                            parsed
                        } else if parsed.is_root() {
                            root.clone()
                        } else if parsed.as_str() == root.as_str()
                            || parsed
                                .as_str()
                                .strip_prefix(root.as_str())
                                .is_some_and(|rest| rest.starts_with('/'))
                        {
                            parsed
                        } else {
                            root.join(parsed.as_str())
                        };
                        Some(target.as_str().to_string())
                    })
                    .collect();

                let removed = self
                    .library
                    .prune_missing_files_in_prefixes(source_id, effective_prefixes, seen_paths)
                    .await?;
                report.removed += removed;
            }
        }

        self.library.mark_custom_library_scanned(library_id).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(report)
    }

    /// 校验本地文本字幕文件并在其非纯 UTF-8 时安全转码至 `<data_dir>/cache/subtitles_utf8/`。
    ///
    /// 安全校验：
    /// - 仅接受本地存在的常规文件（拒绝 URL、空路径、NUL 字节、目录）；
    /// - 仅接受文本字幕扩展名白名单（`srt`/`ass`/`ssa`/`vtt`/`sub`/`lrc`/`smi`/`sami`/`txt`）；
    /// - 限制最大文件体积为 16 MiB；
    /// - 已是无 BOM 合法 UTF-8 时直接返回原路径，零额外拷贝。
    pub async fn ensure_utf8_subtitle_file(&self, raw_path: &str) -> Result<String> {
        let trimmed = raw_path.trim();
        if trimmed.is_empty() || trimmed.contains('\0') {
            return Err(FiraError::invalid("subtitle path must not be empty"));
        }
        let lower = trimmed.to_ascii_lowercase();
        if lower.starts_with("http://")
            || lower.starts_with("https://")
            || lower.starts_with("file://")
            || lower.starts_with("smb://")
            || lower.starts_with("dav://")
            || lower.starts_with("ftp://")
        {
            return Err(FiraError::invalid(
                "ensure_utf8 only supports local filesystem subtitle paths",
            ));
        }

        let src_path = PathBuf::from(trimmed);
        let ext = src_path
            .extension()
            .and_then(|e| e.to_str())
            .map(|e| e.to_ascii_lowercase())
            .ok_or_else(|| {
                FiraError::invalid("subtitle file must have a supported text subtitle extension")
            })?;
        if !TEXT_SUBTITLE_EXTENSIONS.contains(&ext.as_str()) {
            return Err(FiraError::invalid(format!(
                "unsupported local subtitle extension '.{ext}'"
            )));
        }

        let cache_dir = self.data_dir.join("cache").join("subtitles_utf8");
        tokio::task::spawn_blocking(move || {
            ensure_utf8_subtitle_blocking(&src_path, &ext, &cache_dir)
        })
        .await
        .map_err(|e| FiraError::internal(format!("subtitle utf8 task join error: {e}")))?
    }
}

fn ensure_utf8_subtitle_blocking(src_path: &Path, ext: &str, cache_dir: &Path) -> Result<String> {
    let meta = std::fs::metadata(src_path).map_err(|e| {
        FiraError::not_found(format!(
            "local subtitle not readable ({}): {e}",
            src_path.display()
        ))
    })?;
    if !meta.is_file() {
        return Err(FiraError::invalid(
            "subtitle path must point to a regular file",
        ));
    }
    if meta.len() > MAX_LOCAL_SUBTITLE_BYTES {
        return Err(FiraError::invalid(format!(
            "subtitle file exceeds maximum size ({} bytes)",
            MAX_LOCAL_SUBTITLE_BYTES
        )));
    }

    let bytes = std::fs::read(src_path)?;
    // 二进制 VobSub `.sub`（MPEG-PS 包头 `00 00 01 BA`）不可当文本转码，原样返回路径。
    if ext == "sub" && bytes.starts_with(&[0x00, 0x00, 0x01, 0xBA]) {
        return Ok(src_path.to_string_lossy().into_owned());
    }
    // 若已经是严格合法的无 BOM UTF-8 且不含 NUL 字节（排除无 BOM UTF-16LE/BE），直接返回原路径，零多余 IO。
    if !bytes.starts_with(&[0xEF, 0xBB, 0xBF])
        && !bytes.contains(&0)
        && std::str::from_utf8(&bytes).is_ok()
    {
        return Ok(src_path.to_string_lossy().into_owned());
    }

    let mtime_ms = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let key_material = format!("{}|{}|{}", src_path.to_string_lossy(), meta.len(), mtime_ms);
    let digest = ring::digest::digest(&ring::digest::SHA256, key_material.as_bytes());
    let hash_hex = hex::encode(digest.as_ref());

    std::fs::create_dir_all(cache_dir)?;
    let out_path = cache_dir.join(format!("{hash_hex}.{ext}"));
    if out_path.is_file() {
        return Ok(out_path.to_string_lossy().into_owned());
    }

    let decoded = fira_enrich::decode_subtitle_bytes(&bytes);
    let tmp_path = cache_dir.join(format!(
        "{hash_hex}.{}.{ext}.tmp",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::write(&tmp_path, decoded.as_bytes())?;
    if let Err(err) = std::fs::rename(&tmp_path, &out_path) {
        let _ = std::fs::remove_file(&tmp_path);
        // 并发写入竞争时目标文件已就绪则直接复用
        if out_path.is_file() {
            return Ok(out_path.to_string_lossy().into_owned());
        }
        return Err(err.into());
    }
    Ok(out_path.to_string_lossy().into_owned())
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_types::{SourceConfig, SourceKind};
    use std::collections::BTreeMap;

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_clibs_{tag}_{}_{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        dir
    }

    #[tokio::test]
    async fn custom_libraries_rpc_roundtrip_and_scoped_rescan() {
        let data_dir = temp_dir("rpc_data");
        let media_dir = temp_dir("rpc_media");
        std::fs::create_dir_all(media_dir.join("Anime")).unwrap();
        std::fs::create_dir_all(media_dir.join("Anime2")).unwrap();
        std::fs::write(media_dir.join("Anime").join("Frieren.S01E01.mkv"), b"ep1").unwrap();
        std::fs::write(media_dir.join("Anime").join("OldEp.S01E02.mkv"), b"ep2").unwrap();
        std::fs::write(media_dir.join("Anime2").join("Decoy.2022.mkv"), b"decoy").unwrap();

        let core = FiraCore::open(&data_dir, None).await.expect("open core");
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "LocalDisk".into(),
                addresses: vec![media_dir.to_string_lossy().into_owned()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");
        core.scan_source(sid, false).await.expect("initial scan");

        // 1. Create via RPC set_setting + pop result via get_setting
        core.set_setting(
            CMD_CUSTOM_LIBS_CREATE.into(),
            serde_json::json!({
                "req_id": "req-1",
                "name": "番剧库",
                "content_type": "anime",
                "icon": "animation",
                "accent_color": "#FF6B1A",
                "cover_mode": "auto_collage",
                "show_on_home": true,
                "strict_kind": false,
                "hide_for_kids": false,
                "allowed_profile_ids": [],
                "folders": [{ "source_id": sid.0, "folder_path": "/Anime/" }]
            })
            .to_string(),
        )
        .await
        .expect("create cmd");

        let created_raw = core
            .get_setting(format!("{CMD_RESULT_CUSTOM_LIBS_PREFIX}req-1"))
            .await
            .expect("get result")
            .expect("result present");
        // Pop-on-read: second read returns None
        assert!(core
            .get_setting(format!("{CMD_RESULT_CUSTOM_LIBS_PREFIX}req-1"))
            .await
            .unwrap()
            .is_none());

        let created: CustomLibrarySummary = serde_json::from_str(&created_raw).expect("parse");
        assert_eq!(created.name, "番剧库");
        assert_eq!(created.item_count, 2);

        // 2. Query list & items via get_setting
        let list_json = core
            .get_setting(QUERY_CUSTOM_LIBS_LIST.into())
            .await
            .unwrap()
            .unwrap();
        let listed: Vec<CustomLibrarySummary> = serde_json::from_str(&list_json).unwrap();
        assert_eq!(listed.len(), 1);

        let items_query = format!(
            "{QUERY_CUSTOM_LIBS_ITEMS_PREFIX}{}",
            serde_json::json!({
                "library_id": created.id,
                "filter": { "sort_by": "title_asc", "limit": 20, "offset": 0 }
            })
        );
        let items_json = core.get_setting(items_query).await.unwrap().unwrap();
        let items: Vec<serde_json::Value> = serde_json::from_str(&items_json).unwrap();
        assert_eq!(items.len(), 2);
        assert!(items.iter().all(|v| v["title"].as_str() != Some("Decoy")));

        // 3. Remove one file in Anime/ and rescan ONLY this custom library -> prunes removed file, leaves Anime2 untouched
        std::fs::remove_file(media_dir.join("Anime").join("OldEp.S01E02.mkv")).unwrap();
        std::fs::write(media_dir.join("Anime").join("NewFilm.2025.mkv"), b"newfilm").unwrap();
        core.set_setting(
            CMD_CUSTOM_LIBS_RESCAN.into(),
            serde_json::json!({
                "req_id": "req-rescan",
                "id": created.id,
                "probe_headers": false
            })
            .to_string(),
        )
        .await
        .expect("rescan cmd");

        let rescan_raw = core
            .get_setting(format!("{CMD_RESULT_CUSTOM_LIBS_PREFIX}req-rescan"))
            .await
            .unwrap()
            .unwrap();
        let rescan: CustomLibraryRescanReport = serde_json::from_str(&rescan_raw).unwrap();
        assert_eq!(rescan.library_id, created.id);
        assert_eq!(rescan.sources_scanned, 1);
        assert_eq!(rescan.added, 1);
        assert_eq!(rescan.removed, 1);

        // Decoy in Anime2 still exists!
        let all_media = core.library().list_media(None, 50, 0).await.unwrap();
        assert!(all_media.iter().any(|m| m.title.contains("Decoy")));
        assert!(all_media.iter().any(|m| m.title.contains("NewFilm")));
        assert!(!all_media.iter().any(|m| m.title.contains("OldEp")));

        // 4. Delete custom library via RPC
        core.set_setting(
            CMD_CUSTOM_LIBS_DELETE.into(),
            serde_json::json!({ "req_id": "req-del", "id": created.id }).to_string(),
        )
        .await
        .expect("delete cmd");
        let del_raw = core
            .get_setting(format!("{CMD_RESULT_CUSTOM_LIBS_PREFIX}req-del"))
            .await
            .unwrap()
            .unwrap();
        let del_val: serde_json::Value = serde_json::from_str(&del_raw).unwrap();
        assert_eq!(del_val["deleted"], true);

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&media_dir);
    }

    #[tokio::test]
    async fn ensure_utf8_subtitle_transcodes_gbk_reuses_utf8_and_blocks_non_subtitles() {
        let data_dir = temp_dir("sub_utf8_data");
        let sub_dir = temp_dir("sub_utf8_files");
        let core = FiraCore::open(&data_dir, None).await.expect("open core");

        // 1. Already clean UTF-8 -> returns original plain path string directly
        let utf8_sub = sub_dir.join("clean.srt");
        std::fs::write(&utf8_sub, "1\n00:00:01,000 --> 00:00:03,000\n你好世界\n").unwrap();
        let utf8_resp = core
            .get_setting(format!(
                "{QUERY_SUBTITLE_ENSURE_UTF8_PREFIX}{}",
                utf8_sub.display()
            ))
            .await
            .expect("utf8 query")
            .expect("plain path");
        assert_eq!(utf8_resp, utf8_sub.to_string_lossy());

        // 2. Non-UTF-8 GBK/GB18030 subtitle -> transcoded to cached UTF-8 file (plain path returned)
        let gbk_sub = sub_dir.join("legacy_gbk.srt");
        // GBK bytes for "1\r\n00:00:01,000 --> 00:00:04,000\r\n你好世界\r\n"
        let mut gbk_bytes = b"1\r\n00:00:01,000 --> 00:00:04,000\r\n".to_vec();
        // "你好" in GBK: C4 E3 BA C3, "世界" in GBK: CA C0 BD E7
        gbk_bytes.extend_from_slice(&[0xC4, 0xE3, 0xBA, 0xC3, 0xCA, 0xC0, 0xBD, 0xE7]);
        gbk_bytes.extend_from_slice(b"\r\n");
        std::fs::write(&gbk_sub, &gbk_bytes).unwrap();

        let gbk_resp = core
            .get_setting(format!(
                "{QUERY_SUBTITLE_ENSURE_UTF8_PREFIX}{}",
                gbk_sub.display()
            ))
            .await
            .expect("gbk query")
            .expect("plain path");
        let cached_path = PathBuf::from(&gbk_resp);
        assert_ne!(cached_path, gbk_sub);
        assert!(cached_path.is_file());
        let transcoded = std::fs::read_to_string(&cached_path).expect("valid utf8 output");
        assert!(transcoded.contains("你好世界"));

        // 3. BOM-less UTF-16LE subtitle (even with ASCII-only bytes that pass str::from_utf8!) -> MUST be transcoded
        let utf16_sub = sub_dir.join("bomless_utf16le.srt");
        let utf16_text = "1\r\n00:00:01,000 --> 00:00:03,000\r\nHello World\r\n";
        let utf16le_bytes: Vec<u8> = utf16_text
            .encode_utf16()
            .flat_map(|u| u.to_le_bytes())
            .collect();
        assert!(
            std::str::from_utf8(&utf16le_bytes).is_ok(),
            "sanity check: ASCII UTF-16LE passes raw from_utf8 due to 0x00"
        );
        std::fs::write(&utf16_sub, &utf16le_bytes).unwrap();
        let utf16_resp = core
            .get_setting(format!(
                "{QUERY_SUBTITLE_ENSURE_UTF8_PREFIX}{}",
                utf16_sub.display()
            ))
            .await
            .expect("utf16 query")
            .expect("plain path");
        let utf16_cached = PathBuf::from(&utf16_resp);
        assert_ne!(utf16_cached, utf16_sub);
        assert!(utf16_cached.is_file());
        let utf16_decoded = std::fs::read_to_string(&utf16_cached).expect("valid utf8 output");
        assert!(utf16_decoded.contains("Hello World"));
        assert!(!utf16_decoded.contains('\0'));

        // 4. Binary VobSub .sub (MPEG-PS header 00 00 01 BA) -> returned untouched as original path
        let vobsub = sub_dir.join("movie.sub");
        std::fs::write(&vobsub, [0x00, 0x00, 0x01, 0xBA, 0x44, 0x00, 0x04, 0xFF]).unwrap();
        let vobsub_resp = core
            .get_setting(format!(
                "{QUERY_SUBTITLE_ENSURE_UTF8_PREFIX}{}",
                vobsub.display()
            ))
            .await
            .expect("vobsub query")
            .expect("plain path");
        assert_eq!(vobsub_resp, vobsub.to_string_lossy());

        // 5. Security validation: reject non-subtitle extension & URLs
        let secret_file = sub_dir.join("secret.sqlite");
        std::fs::write(&secret_file, b"not-a-subtitle").unwrap();
        assert!(core
            .get_setting(format!(
                "{QUERY_SUBTITLE_ENSURE_UTF8_PREFIX}{}",
                secret_file.display()
            ))
            .await
            .is_err());
        assert!(core
            .get_setting(format!(
                "{QUERY_SUBTITLE_ENSURE_UTF8_PREFIX}https://example.com/sub.srt"
            ))
            .await
            .is_err());

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&sub_dir);
    }

    #[tokio::test]
    async fn core_open_spawns_background_post_boot_orphan_purge() {
        let data_dir = temp_dir("post_boot_orphan");
        let db_path = data_dir.join("fira-library.sqlite");

        // Seed an orphan media_item directly into SQLite before FiraCore::open
        {
            let lib = fira_library::Library::open(&db_path).expect("open lib");
            let sid = lib
                .add_source(SourceConfig {
                    id: None,
                    kind: SourceKind::Local,
                    name: "Gone".into(),
                    addresses: vec!["/gone".into()],
                    root_path: String::new(),
                    credential_ref: None,
                    options: BTreeMap::new(),
                    enabled: true,
                    allow_insecure_tls: false,
                })
                .await
                .unwrap();
            lib.ingest_scanned_videos(
                sid,
                vec![fira_scanner::ScannedVideo {
                    path: VfsPath::parse("Ghost.2022.mkv").unwrap(),
                    size: 1024,
                    mtime_ms: 100,
                    parsed: fira_scanner::filename::parse_video_filename("Ghost.2022.mkv", None),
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
                }],
            )
            .await
            .unwrap();
            lib.write(move |conn| {
                conn.execute_batch(&format!(
                    "PRAGMA foreign_keys = OFF; DELETE FROM source WHERE id = {}; PRAGMA foreign_keys = ON;",
                    sid.0
                ))
                .map_err(|e| FiraError::internal(e.to_string()))
            })
            .await
            .unwrap();
        }

        // FiraCore::open returns immediately and heals orphans in background post-boot task
        let core = FiraCore::open(&data_dir, None).await.expect("open core");
        let mut healed = false;
        for _ in 0..40 {
            if core
                .library()
                .list_media(None, 20, 0)
                .await
                .unwrap()
                .is_empty()
            {
                healed = true;
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
        assert!(
            healed,
            "background post-boot orphan purge should heal legacy orphans"
        );

        let _ = std::fs::remove_dir_all(&data_dir);
    }
}
