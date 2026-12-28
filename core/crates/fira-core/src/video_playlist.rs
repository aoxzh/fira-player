// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Pure-Rust local and HTTP video playlist parser (M3U / M3U8, XSPF, PLS).
//!
//! Strictly focused on **video playback** (excluding `.cue` audio CD sheets and
//! pure-audio entries). Relative local entries are resolved safely against the
//! playlist's parent directory without allowing directory traversal escape.

use fira_types::{ErrorCode, FiraError, Result};
use percent_encoding::percent_decode_str;
use quick_xml::events::Event;
use quick_xml::Reader;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Component, Path, PathBuf};

/// Zero-FRB `get_setting` query prefix for parsing local or inline video playlists.
///
/// Accepts either a raw local file path (`__fira_query__:playlist:parse:/path/to/list.m3u`)
/// or a JSON payload (`__fira_query__:playlist:parse:{"path":...}` /
/// `{"content":...,"format":"xspf","base_dir":...}`).
pub const QUERY_PLAYLIST_PARSE_PREFIX: &str = "__fira_query__:playlist:parse:";

/// Zero-FRB `get_setting` query prefix for serializing/exporting a video queue as `.m3u8`.
///
/// Accepts either a JSON array of playlist entries (`[{"uri":...,"title":...,"duration_ms":...}]`)
/// or a JSON object (`{"entries":[...],"output_path":"/optional/path/queue.m3u8"}`).
/// When `output_path` is omitted, returns the UTF-8 `#EXTM3U` string directly; when provided,
/// writes the `.m3u`/`.m3u8` file and returns `{"path":...,"entries":N,"content":...}`.
pub const QUERY_PLAYLIST_EXPORT_PREFIX: &str = "__fira_query__:playlist:export:";

/// Maximum playlist file or inline payload size (8 MiB).
pub const MAX_PLAYLIST_BYTES: usize = 8 * 1024 * 1024;

/// Maximum number of parsed entries returned for a single playlist.
pub const MAX_PLAYLIST_ENTRIES: usize = 20_000;

/// Supported local/HTTP video playlist formats.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum VideoPlaylistFormat {
    /// Extended or simple M3U / M3U8 playlist.
    M3u,
    /// XML Shareable Playlist Format (`.xspf`).
    Xspf,
    /// INI-style PLS playlist (`.pls`).
    Pls,
}

/// A single resolved video entry parsed from a playlist.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoPlaylistEntry {
    /// Resolved local path or remote video stream URL.
    pub uri: String,
    /// Display title (from `#EXTINF`, `<title>`, `TitleN=`, or inferred filename).
    pub title: String,
    /// Optional entry duration in milliseconds.
    pub duration_ms: Option<u64>,
    /// Whether `uri` points to a remote network stream (`http://`, `https://`, `rtsp://`, etc.).
    pub is_remote: bool,
}

/// JSON request accepted by `__fira_query__:playlist:parse:{...}`.
#[derive(Debug, Clone, Deserialize)]
struct PlaylistParseQuery {
    path: Option<String>,
    content: Option<String>,
    format: Option<String>,
    base_dir: Option<String>,
}

/// Flexible entry shape accepted by `__fira_query__:playlist:export:{...}`.
#[derive(Debug, Clone, Deserialize)]
struct PlaylistExportEntryInput {
    uri: String,
    #[serde(default)]
    title: String,
    #[serde(default, alias = "durationMs")]
    duration_ms: Option<u64>,
    #[serde(default, alias = "isRemote")]
    is_remote: bool,
}

/// JSON object request accepted by `__fira_query__:playlist:export:{...}`.
#[derive(Debug, Clone, Deserialize)]
struct PlaylistExportQuery {
    #[serde(default, alias = "items")]
    entries: Vec<PlaylistExportEntryInput>,
    #[serde(default, alias = "outputPath", alias = "path")]
    output_path: Option<String>,
}

/// JSON response returned by `__fira_query__:playlist:export:` when `output_path` is written.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct PlaylistExportFileResult {
    path: String,
    entries: usize,
    content: String,
}

/// Video container and streaming extensions permitted for local playlist entries.
const ALLOWED_LOCAL_VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "mp4", "m4v", "mov", "avi", "webm", "ts", "m2ts", "mts", "flv", "wmv", "mpg", "mpeg",
    "rmvb", "rm", "vob", "ogv", "3gp", "3g2", "f4v", "asf", "divx", "iso", "strm", "m3u8", "mpd",
];

/// Pure audio / non-video extensions explicitly excluded from video playlists.
const EXCLUDED_NON_VIDEO_EXTENSIONS: &[&str] = &[
    "cue", "mp3", "flac", "wav", "aac", "ogg", "opus", "m4a", "wma", "alac", "ape", "aiff", "aif",
    "dsf", "dff", "mid", "midi", "wv", "mpc", "ac3", "dts", "jpg", "jpeg", "png", "webp", "gif",
    "bmp", "txt", "nfo", "xml", "json", "srt", "ass", "ssa", "vtt", "sub", "idx", "sup",
];

/// Remote stream schemes accepted in video playlists.
const ALLOWED_REMOTE_SCHEMES: &[&str] = &[
    "http", "https", "rtsp", "rtmp", "rtmps", "rtp", "udp", "mms",
];

/// Returns `true` if the extension (case-insensitive, with or without leading dot)
/// is an accepted local video extension.
pub fn is_video_extension(ext: &str) -> bool {
    let clean = ext.trim().trim_start_matches('.').to_ascii_lowercase();
    ALLOWED_LOCAL_VIDEO_EXTENSIONS.contains(&clean.as_str())
}

/// Detects the playlist format from an extension or format string.
pub fn format_from_hint(hint: &str) -> Option<VideoPlaylistFormat> {
    let clean = hint.trim().trim_start_matches('.').to_ascii_lowercase();
    match clean.as_str() {
        "m3u" | "m3u8" => Some(VideoPlaylistFormat::M3u),
        "xspf" => Some(VideoPlaylistFormat::Xspf),
        "pls" => Some(VideoPlaylistFormat::Pls),
        _ => None,
    }
}

/// Strips a leading UTF-8 BOM (`\u{FEFF}`) if present.
fn strip_utf8_bom(input: &str) -> &str {
    input.strip_prefix('\u{FEFF}').unwrap_or(input)
}

/// Sniffs playlist format from content when no file extension hint is provided.
pub fn detect_playlist_format(content: &str) -> VideoPlaylistFormat {
    let trimmed = strip_utf8_bom(content).trim_start();
    let lower_prefix: String = trimmed
        .chars()
        .take(128)
        .collect::<String>()
        .to_ascii_lowercase();
    if lower_prefix.starts_with("<?xml") || lower_prefix.contains("<playlist") {
        return VideoPlaylistFormat::Xspf;
    }
    for line in trimmed.lines().take(16) {
        let l = line.trim().to_ascii_lowercase();
        if l.is_empty() || l.starts_with(';') {
            continue;
        }
        if l == "[playlist]" {
            return VideoPlaylistFormat::Pls;
        }
        break;
    }
    VideoPlaylistFormat::M3u
}

/// Returns `true` if `content` contains HLS manifest tags (`#EXT-X-TARGETDURATION`,
/// `#EXT-X-STREAM-INF`, `#EXT-X-MEDIA-SEQUENCE`, `#EXT-X-PLAYLIST-TYPE`, etc.) rather than
/// a plain M3U/M3U8 video playlist.
pub fn is_hls_manifest(content: &str) -> bool {
    let clean = strip_utf8_bom(content);
    for raw_line in clean.lines().take(128) {
        let line = raw_line.trim();
        if line.is_empty() || !line.starts_with('#') {
            continue;
        }
        if strip_ascii_prefix_ignore_case(line, "#EXT-X-TARGETDURATION:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-STREAM-INF:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-MEDIA-SEQUENCE:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-PLAYLIST-TYPE:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-VERSION:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-MAP:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-KEY:").is_some()
            || strip_ascii_prefix_ignore_case(line, "#EXT-X-MEDIA:").is_some()
            || line.eq_ignore_ascii_case("#EXT-X-ENDLIST")
        {
            return true;
        }
    }
    false
}

/// Estimates total duration (in milliseconds) for a VOD HLS media playlist by summing `#EXTINF` tags.
fn estimate_hls_duration_ms(content: &str) -> Option<u64> {
    let clean = strip_utf8_bom(content);
    let mut total_secs = 0.0_f64;
    for raw_line in clean.lines() {
        let line = raw_line.trim();
        if let Some(rest) = strip_ascii_prefix_ignore_case(line, "#EXTINF:") {
            let head = rest.split(',').next().unwrap_or_default().trim();
            if let Ok(secs) = head.parse::<f64>() {
                if secs.is_finite() && secs > 0.0 {
                    total_secs += secs;
                }
            }
        }
    }
    if total_secs > 0.0 && total_secs.is_finite() {
        let ms = (total_secs * 1000.0).round();
        if ms <= u64::MAX as f64 {
            return Some(ms as u64);
        }
    }
    None
}

/// Serializes video playlist entries into an Extended M3U8 (`#EXTM3U`) string.
///
/// Entries with empty URIs or embedded control characters (`\r`, `\n`, `\0`) are skipped to
/// prevent line injection; titles have control characters normalized to spaces.
pub fn serialize_m3u8_playlist(entries: &[VideoPlaylistEntry]) -> String {
    let mut out = String::from("#EXTM3U\n");
    for entry in entries {
        let uri = entry.uri.trim();
        if uri.is_empty() || has_control_chars(uri) {
            continue;
        }
        let duration_secs: i64 = match entry.duration_ms {
            Some(ms) if ms > 0 => ((ms as f64) / 1000.0).round().max(1.0) as i64,
            _ => -1,
        };
        let raw_title = if entry.title.trim().is_empty() {
            infer_title_from_uri(uri, entry.is_remote)
        } else {
            entry.title.clone()
        };
        let clean_title: String = raw_title
            .chars()
            .map(|c| match c {
                '\r' | '\n' | '\0' => ' ',
                other => other,
            })
            .collect();
        let clean_title = clean_title.trim();
        out.push_str(&format!("#EXTINF:{duration_secs},{clean_title}\n"));
        out.push_str(uri);
        out.push('\n');
    }
    out
}

/// Reads and parses a local video playlist file (`.m3u`, `.m3u8`, `.xspf`, `.pls`).
///
/// Explicitly rejects `.cue` audio CD sheets and files exceeding [`MAX_PLAYLIST_BYTES`].
/// Local HLS manifests (`#EXT-X-TARGETDURATION`, `#EXT-X-STREAM-INF`, `#EXT-X-MEDIA-SEQUENCE`,
/// etc.) are returned as a single playable HLS stream entry rather than shattering into `.ts` chunks.
pub fn parse_video_playlist_file(path: &Path) -> Result<Vec<VideoPlaylistEntry>> {
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        if ext.eq_ignore_ascii_case("cue") {
            return Err(FiraError::unsupported(
                "CUE audio sheets are not supported in video playlists",
            ));
        }
    }
    let meta = std::fs::metadata(path).map_err(|e| {
        FiraError::new(
            ErrorCode::NotFound,
            format!("playlist file not accessible: {e}"),
        )
    })?;
    if !meta.is_file() {
        return Err(FiraError::invalid("playlist path must be a regular file"));
    }
    if meta.len() as usize > MAX_PLAYLIST_BYTES {
        return Err(FiraError::invalid(format!(
            "playlist file exceeds {MAX_PLAYLIST_BYTES} bytes limit"
        )));
    }
    let bytes = std::fs::read(path)?;
    let content = String::from_utf8(bytes)
        .map_err(|_| FiraError::invalid("playlist file is not valid UTF-8"))?;
    let hint = path
        .extension()
        .and_then(|e| e.to_str())
        .and_then(format_from_hint);
    let effective_format = hint.unwrap_or_else(|| detect_playlist_format(&content));
    if effective_format == VideoPlaylistFormat::M3u && is_hls_manifest(&content) {
        let uri = path.to_string_lossy().into_owned();
        let title = infer_title_from_uri(&uri, false);
        return Ok(vec![VideoPlaylistEntry {
            uri,
            title,
            duration_ms: estimate_hls_duration_ms(&content),
            is_remote: false,
        }]);
    }
    let base_dir = path.parent();
    parse_video_playlist(&content, hint, base_dir)
}

/// Parses a video playlist string using an optional format hint and base directory.
pub fn parse_video_playlist(
    content: &str,
    format_hint: Option<VideoPlaylistFormat>,
    base_dir: Option<&Path>,
) -> Result<Vec<VideoPlaylistEntry>> {
    if content.len() > MAX_PLAYLIST_BYTES {
        return Err(FiraError::invalid(format!(
            "playlist payload exceeds {MAX_PLAYLIST_BYTES} bytes limit"
        )));
    }
    let clean = strip_utf8_bom(content);
    let format = format_hint.unwrap_or_else(|| detect_playlist_format(clean));
    match format {
        VideoPlaylistFormat::M3u => Ok(parse_m3u_playlist(clean, base_dir)),
        VideoPlaylistFormat::Xspf => parse_xspf_playlist(clean, base_dir),
        VideoPlaylistFormat::Pls => Ok(parse_pls_playlist(clean, base_dir)),
    }
}

/// Parses an M3U / M3U8 playlist into video entries.
pub fn parse_m3u_playlist(content: &str, base_dir: Option<&Path>) -> Vec<VideoPlaylistEntry> {
    let clean = strip_utf8_bom(content);
    let mut entries = Vec::new();
    let mut pending_title: Option<String> = None;
    let mut pending_duration_ms: Option<u64> = None;

    for raw_line in clean.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(rest) = strip_ascii_prefix_ignore_case(line, "#EXTINF:") {
            let (dur, title) = parse_extinf_fields(rest);
            pending_duration_ms = dur;
            pending_title = title;
            continue;
        }
        if line.starts_with('#') {
            continue;
        }

        let title_hint = pending_title.take();
        let duration_ms = pending_duration_ms.take();
        if let Some(entry) = resolve_entry(line, title_hint, duration_ms, base_dir) {
            entries.push(entry);
            if entries.len() >= MAX_PLAYLIST_ENTRIES {
                break;
            }
        }
    }
    entries
}

/// Parses an XSPF XML playlist using `quick-xml` into video entries.
pub fn parse_xspf_playlist(
    content: &str,
    base_dir: Option<&Path>,
) -> Result<Vec<VideoPlaylistEntry>> {
    let clean = strip_utf8_bom(content);
    let mut reader = Reader::from_str(clean);

    let mut entries = Vec::new();
    let mut in_track = false;
    let mut current_tag: Option<String> = None;
    let mut location = String::new();
    let mut title = String::new();
    let mut duration_raw = String::new();

    loop {
        let event = reader
            .read_event()
            .map_err(|e| FiraError::invalid(format!("XSPF XML parse failed: {e}")))?;
        match event {
            Event::Start(start) => {
                let local = local_tag_name(start.local_name().as_ref());
                if local == "track" {
                    in_track = true;
                    location.clear();
                    title.clear();
                    duration_raw.clear();
                    current_tag = None;
                } else if in_track && matches!(local.as_str(), "location" | "title" | "duration") {
                    current_tag = Some(local);
                }
            }
            Event::Text(text) => {
                if in_track {
                    if let Some(tag) = current_tag.as_deref() {
                        let raw = text.into_inner();
                        let decoded = quick_xml::escape::unescape(&raw)
                            .map(|cow| cow.into_owned())
                            .unwrap_or_else(|_| raw.into_owned());
                        match tag {
                            "location" => location.push_str(&decoded),
                            "title" => title.push_str(&decoded),
                            "duration" => duration_raw.push_str(&decoded),
                            _ => {}
                        }
                    }
                }
            }
            Event::GeneralRef(entity) => {
                if in_track {
                    if let Some(tag) = current_tag.as_deref() {
                        if let Some(ch) = decode_xml_entity(entity.as_ref()) {
                            match tag {
                                "location" => location.push(ch),
                                "title" => title.push(ch),
                                "duration" => duration_raw.push(ch),
                                _ => {}
                            }
                        }
                    }
                }
            }
            Event::CData(cdata) => {
                if in_track {
                    if let Some(tag) = current_tag.as_deref() {
                        let raw = cdata.into_inner();
                        match tag {
                            "location" => location.push_str(&raw),
                            "title" => title.push_str(&raw),
                            "duration" => duration_raw.push_str(&raw),
                            _ => {}
                        }
                    }
                }
            }
            Event::End(end) => {
                let local = local_tag_name(end.local_name().as_ref());
                if local == "track" && in_track {
                    in_track = false;
                    current_tag = None;
                    let loc = location.trim();
                    if !loc.is_empty() {
                        let title_opt = {
                            let t = title.trim();
                            (!t.is_empty()).then(|| t.to_string())
                        };
                        let dur_ms = duration_raw
                            .trim()
                            .parse::<i64>()
                            .ok()
                            .filter(|&v| v > 0)
                            .map(|v| v as u64);
                        if let Some(entry) = resolve_entry(loc, title_opt, dur_ms, base_dir) {
                            entries.push(entry);
                            if entries.len() >= MAX_PLAYLIST_ENTRIES {
                                break;
                            }
                        }
                    }
                } else if in_track && current_tag.as_deref() == Some(local.as_str()) {
                    current_tag = None;
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }

    Ok(entries)
}

/// Parses an INI-style PLS playlist (`FileN=`, `TitleN=`, `LengthN=`) into video entries.
pub fn parse_pls_playlist(content: &str, base_dir: Option<&Path>) -> Vec<VideoPlaylistEntry> {
    let clean = strip_utf8_bom(content);

    #[derive(Default)]
    struct RawPlsTrack {
        file: Option<String>,
        title: Option<String>,
        length_ms: Option<u64>,
    }

    let mut tracks: BTreeMap<usize, RawPlsTrack> = BTreeMap::new();
    let mut in_playlist_section = false;
    let mut saw_any_section = false;

    for raw_line in clean.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with(';') || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            saw_any_section = true;
            in_playlist_section = line.eq_ignore_ascii_case("[playlist]");
            continue;
        }
        if saw_any_section && !in_playlist_section {
            continue;
        }
        let Some((key, val)) = line.split_once('=') else {
            continue;
        };
        let key = key.trim();
        let val = val.trim();
        if let Some(idx) = parse_indexed_key(key, "file") {
            if !val.is_empty() {
                tracks.entry(idx).or_default().file = Some(val.to_string());
            }
        } else if let Some(idx) = parse_indexed_key(key, "title") {
            if !val.is_empty() {
                tracks.entry(idx).or_default().title = Some(val.to_string());
            }
        } else if let Some(idx) = parse_indexed_key(key, "length") {
            tracks.entry(idx).or_default().length_ms = parse_duration_seconds_to_ms(val);
        }
    }

    let mut entries = Vec::new();
    for (_, track) in tracks {
        let Some(file) = track.file else {
            continue;
        };
        if let Some(entry) = resolve_entry(&file, track.title, track.length_ms, base_dir) {
            entries.push(entry);
            if entries.len() >= MAX_PLAYLIST_ENTRIES {
                break;
            }
        }
    }
    entries
}

/// Zero-FRB `get_setting` query dispatcher for `__fira_query__:playlist:parse:*`
/// and `__fira_query__:playlist:export:*`.
pub(crate) fn handle_playlist_query(key: &str) -> Result<Option<String>> {
    if let Some(arg) = key.strip_prefix(QUERY_PLAYLIST_EXPORT_PREFIX) {
        return handle_playlist_export_query(arg);
    }
    let Some(arg) = key.strip_prefix(QUERY_PLAYLIST_PARSE_PREFIX) else {
        return Ok(None);
    };
    let trimmed = arg.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("playlist parse query argument is empty"));
    }

    let entries = if trimmed.starts_with('{') {
        let req: PlaylistParseQuery = serde_json::from_str(trimmed)
            .map_err(|e| FiraError::invalid(format!("invalid playlist parse json: {e}")))?;
        if let Some(content) = req.content {
            if let Some(fmt_raw) = req.format.as_deref() {
                if fmt_raw
                    .trim()
                    .trim_start_matches('.')
                    .eq_ignore_ascii_case("cue")
                {
                    return Err(FiraError::unsupported(
                        "CUE audio sheets are not supported in video playlists",
                    ));
                }
            }
            let format_hint = req.format.as_deref().and_then(format_from_hint);
            let effective_format = format_hint.unwrap_or_else(|| detect_playlist_format(&content));
            if effective_format == VideoPlaylistFormat::M3u && is_hls_manifest(&content) {
                if let Some(raw_path) = req.path.as_deref().map(str::trim).filter(|s| !s.is_empty())
                {
                    let is_remote = detect_uri_scheme(raw_path)
                        .is_some_and(|s| ALLOWED_REMOTE_SCHEMES.contains(&s.as_str()));
                    vec![VideoPlaylistEntry {
                        uri: raw_path.to_string(),
                        title: infer_title_from_uri(raw_path, is_remote),
                        duration_ms: estimate_hls_duration_ms(&content),
                        is_remote,
                    }]
                } else {
                    Vec::new()
                }
            } else {
                let base = req.base_dir.as_deref().map(Path::new);
                parse_video_playlist(&content, format_hint, base)?
            }
        } else if let Some(path) = req.path {
            parse_video_playlist_file(Path::new(path.trim()))?
        } else {
            return Err(FiraError::invalid(
                "playlist parse json requires either 'path' or 'content'",
            ));
        }
    } else {
        parse_video_playlist_file(Path::new(trimmed))?
    };

    let json = serde_json::to_string(&entries)
        .map_err(|e| FiraError::internal(format!("encode video playlist: {e}")))?;
    Ok(Some(json))
}

fn validate_export_output_path(raw: &str) -> Result<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || has_control_chars(trimmed)
        || is_unc_path(trimmed)
        || contains_parent_dir_segment(trimmed)
    {
        return Err(FiraError::invalid("invalid playlist export output path"));
    }
    let ext = extract_extension(trimmed).ok_or_else(|| {
        FiraError::invalid("playlist export output path must end with .m3u or .m3u8")
    })?;
    if ext != "m3u" && ext != "m3u8" {
        return Err(FiraError::unsupported(format!(
            "unsupported playlist export extension: .{ext}"
        )));
    }
    Ok(PathBuf::from(trimmed))
}

fn handle_playlist_export_query(arg: &str) -> Result<Option<String>> {
    let trimmed = arg.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid(
            "playlist export query argument is empty",
        ));
    }
    if trimmed.len() > MAX_PLAYLIST_BYTES {
        return Err(FiraError::invalid(format!(
            "playlist export payload exceeds {MAX_PLAYLIST_BYTES} bytes limit"
        )));
    }

    let (raw_entries, output_path) = if trimmed.starts_with('[') {
        let entries: Vec<PlaylistExportEntryInput> =
            serde_json::from_str(trimmed).map_err(|e| {
                FiraError::invalid(format!("invalid playlist export entries json: {e}"))
            })?;
        (entries, None)
    } else if trimmed.starts_with('{') {
        let req: PlaylistExportQuery = serde_json::from_str(trimmed)
            .map_err(|e| FiraError::invalid(format!("invalid playlist export json: {e}")))?;
        (req.entries, req.output_path)
    } else {
        return Err(FiraError::invalid(
            "playlist export argument must be a JSON array or object",
        ));
    };

    let entries: Vec<VideoPlaylistEntry> = raw_entries
        .into_iter()
        .take(MAX_PLAYLIST_ENTRIES)
        .map(|item| {
            let inferred_remote = item.is_remote
                || detect_uri_scheme(item.uri.trim())
                    .is_some_and(|s| ALLOWED_REMOTE_SCHEMES.contains(&s.as_str()));
            VideoPlaylistEntry {
                uri: item.uri,
                title: item.title,
                duration_ms: item.duration_ms,
                is_remote: inferred_remote,
            }
        })
        .collect();

    let m3u8 = serialize_m3u8_playlist(&entries);

    if let Some(raw_out) = output_path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let out_path = validate_export_output_path(raw_out)?;
        if let Some(parent) = out_path.parent().filter(|p| !p.as_os_str().is_empty()) {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::write(&out_path, m3u8.as_bytes())?;
        let exported_count = m3u8
            .lines()
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .count();
        let payload = PlaylistExportFileResult {
            path: out_path.to_string_lossy().into_owned(),
            entries: exported_count,
            content: m3u8,
        };
        let json = serde_json::to_string(&payload)
            .map_err(|e| FiraError::internal(format!("encode playlist export result: {e}")))?;
        return Ok(Some(json));
    }

    Ok(Some(m3u8))
}

fn local_tag_name(name: &str) -> String {
    name.to_ascii_lowercase()
}

fn decode_xml_entity(entity: &str) -> Option<char> {
    match entity {
        "amp" => Some('&'),
        "lt" => Some('<'),
        "gt" => Some('>'),
        "quot" => Some('"'),
        "apos" => Some('\''),
        _ => {
            let body = entity.strip_prefix('#')?;
            let code = if let Some(hex) = body.strip_prefix('x').or_else(|| body.strip_prefix('X'))
            {
                u32::from_str_radix(hex, 16).ok()?
            } else {
                body.parse::<u32>().ok()?
            };
            char::from_u32(code)
        }
    }
}

fn strip_ascii_prefix_ignore_case<'a>(input: &'a str, prefix: &str) -> Option<&'a str> {
    let head = input.get(..prefix.len())?;
    if head.eq_ignore_ascii_case(prefix) {
        input.get(prefix.len()..)
    } else {
        None
    }
}

fn parse_indexed_key(key: &str, prefix: &str) -> Option<usize> {
    let rest = strip_ascii_prefix_ignore_case(key, prefix)?;
    if rest.is_empty() || !rest.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    rest.parse::<usize>().ok()
}

fn parse_duration_seconds_to_ms(raw: &str) -> Option<u64> {
    let secs: f64 = raw.trim().parse().ok()?;
    if !secs.is_finite() || secs <= 0.0 {
        return None;
    }
    let ms = (secs * 1000.0).round();
    if ms > u64::MAX as f64 {
        None
    } else {
        Some(ms as u64)
    }
}

fn parse_extinf_fields(rest: &str) -> (Option<u64>, Option<String>) {
    let (head, title_part) = match rest.split_once(',') {
        Some((h, t)) => (h.trim(), Some(t.trim())),
        None => (rest.trim(), None),
    };
    let duration_token = head.split_whitespace().next().unwrap_or_default();
    let duration_ms = parse_duration_seconds_to_ms(duration_token);
    let title = title_part.filter(|t| !t.is_empty()).map(str::to_string);
    (duration_ms, title)
}

fn extract_extension(path_or_url: &str) -> Option<String> {
    let without_query = path_or_url.split(['?', '#']).next().unwrap_or(path_or_url);
    let file_name = without_query.rsplit(['/', '\\']).next()?;
    let (_, ext) = file_name.rsplit_once('.')?;
    let clean = ext.trim().to_ascii_lowercase();
    (!clean.is_empty() && clean.len() <= 10 && clean.bytes().all(|b| b.is_ascii_alphanumeric()))
        .then_some(clean)
}

fn has_control_chars(s: &str) -> bool {
    s.bytes().any(|b| b == 0 || (b < 0x20 && b != b'\t'))
}

fn detect_uri_scheme(raw: &str) -> Option<String> {
    let colon = raw.find(':')?;
    // Ignore Windows drive letters like `C:\...` or `C:/...`.
    if colon == 1 && raw.as_bytes()[0].is_ascii_alphabetic() {
        return None;
    }
    let scheme = &raw[..colon];
    if scheme.is_empty()
        || !scheme.as_bytes()[0].is_ascii_alphabetic()
        || !scheme
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
    {
        return None;
    }
    Some(scheme.to_ascii_lowercase())
}

fn decode_file_uri(raw: &str) -> Option<String> {
    let parsed = url::Url::parse(raw).ok()?;
    if parsed.scheme() != "file" {
        return None;
    }
    // Reject non-local hosts in `file://evilhost/share/...` to avoid UNC/SMB leaks.
    if let Some(host) = parsed.host_str() {
        if !host.is_empty() && !host.eq_ignore_ascii_case("localhost") {
            return None;
        }
    }
    let decoded = percent_decode_str(parsed.path()).decode_utf8().ok()?;
    let decoded_str = decoded.as_ref();
    if has_control_chars(decoded_str) {
        return None;
    }
    // Handle Windows drive paths encoded as `file:///C:/Videos/a.mkv`.
    let bytes = decoded_str.as_bytes();
    if bytes.len() >= 3 && bytes[0] == b'/' && bytes[1].is_ascii_alphabetic() && bytes[2] == b':' {
        return Some(decoded_str[1..].to_string());
    }
    Some(decoded_str.to_string())
}

fn is_windows_drive_path(path: &str) -> bool {
    let bytes = path.as_bytes();
    bytes.len() >= 3
        && bytes[0].is_ascii_alphabetic()
        && bytes[1] == b':'
        && matches!(bytes[2], b'/' | b'\\')
}

fn is_unc_path(path: &str) -> bool {
    path.starts_with("\\\\") || path.starts_with("//")
}

fn is_absolute_local_path(path: &str) -> bool {
    path.starts_with('/') || is_windows_drive_path(path)
}

/// Resolves a local path safely, preventing directory traversal (`..`) from escaping `base_dir`.
fn resolve_safe_local_path(raw_path: &str, base_dir: Option<&Path>) -> Option<String> {
    let trimmed = raw_path.trim();
    if trimmed.is_empty() || has_control_chars(trimmed) || is_unc_path(trimmed) {
        return None;
    }

    // Check local extension: must be an explicit video extension (never `.cue` or audio).
    let ext = extract_extension(trimmed)?;
    if EXCLUDED_NON_VIDEO_EXTENSIONS.contains(&ext.as_str()) || !is_video_extension(&ext) {
        return None;
    }

    if is_absolute_local_path(trimmed) {
        // Reject raw `..` traversal components in absolute paths.
        if contains_parent_dir_segment(trimmed) {
            return None;
        }
        return Some(normalize_separators_for_display(trimmed));
    }

    // Relative path: resolve lexically without escaping `base_dir`.
    let mut rel_segments: Vec<&str> = Vec::new();
    for seg in trimmed.split(['/', '\\']) {
        match seg {
            "" | "." => continue,
            ".." => {
                // Never allow `..` to escape above `base_dir` (or root of relative path).
                rel_segments.pop()?;
            }
            normal => rel_segments.push(normal),
        }
    }
    if rel_segments.is_empty() {
        return None;
    }

    if let Some(base) = base_dir {
        let mut combined = normalize_base_path(base);
        for seg in rel_segments {
            combined.push(seg);
        }
        Some(combined.to_string_lossy().into_owned())
    } else {
        Some(rel_segments.join("/"))
    }
}

fn contains_parent_dir_segment(path: &str) -> bool {
    path.split(['/', '\\']).any(|seg| seg == "..")
}

fn normalize_separators_for_display(path: &str) -> String {
    path.to_string()
}

fn normalize_base_path(base: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for comp in base.components() {
        match comp {
            Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            other => out.push(other.as_os_str()),
        }
    }
    out
}

fn infer_title_from_uri(uri: &str, is_remote: bool) -> String {
    let without_query = uri.split(['?', '#']).next().unwrap_or(uri);
    let raw_name = without_query
        .rsplit(['/', '\\'])
        .find(|s| !s.is_empty())
        .unwrap_or(uri);
    let decoded = if is_remote {
        percent_decode_str(raw_name)
            .decode_utf8()
            .map(|c| c.into_owned())
            .unwrap_or_else(|_| raw_name.to_string())
    } else {
        raw_name.to_string()
    };
    if let Some((stem, ext)) = decoded.rsplit_once('.') {
        if !stem.is_empty() && ext.len() <= 8 {
            return stem.to_string();
        }
    }
    decoded
}

fn resolve_entry(
    raw_uri: &str,
    title_hint: Option<String>,
    duration_ms: Option<u64>,
    base_dir: Option<&Path>,
) -> Option<VideoPlaylistEntry> {
    let trimmed = raw_uri.trim();
    if trimmed.is_empty() || has_control_chars(trimmed) {
        return None;
    }

    if let Some(scheme) = detect_uri_scheme(trimmed) {
        if scheme == "file" {
            let local_path = decode_file_uri(trimmed)?;
            let resolved = resolve_safe_local_path(&local_path, base_dir)?;
            let title = title_hint
                .filter(|t| !t.trim().is_empty())
                .unwrap_or_else(|| infer_title_from_uri(&resolved, false));
            return Some(VideoPlaylistEntry {
                uri: resolved,
                title,
                duration_ms,
                is_remote: false,
            });
        }

        if !ALLOWED_REMOTE_SCHEMES.contains(&scheme.as_str()) {
            return None;
        }
        let parsed = url::Url::parse(trimmed).ok()?;
        if parsed.host_str().is_none_or(str::is_empty) {
            return None;
        }
        // Reject remote URLs whose explicit extension is `.cue` or a pure audio/non-video file.
        if let Some(ext) = extract_extension(parsed.path()) {
            if EXCLUDED_NON_VIDEO_EXTENSIONS.contains(&ext.as_str()) {
                return None;
            }
        }
        let normalized_url = parsed.to_string();
        let title = title_hint
            .filter(|t| !t.trim().is_empty())
            .unwrap_or_else(|| infer_title_from_uri(&normalized_url, true));
        return Some(VideoPlaylistEntry {
            uri: normalized_url,
            title,
            duration_ms,
            is_remote: true,
        });
    }

    let resolved = resolve_safe_local_path(trimmed, base_dir)?;
    let title = title_hint
        .filter(|t| !t.trim().is_empty())
        .unwrap_or_else(|| infer_title_from_uri(&resolved, false));
    Some(VideoPlaylistEntry {
        uri: resolved,
        title,
        duration_ms,
        is_remote: false,
    })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    #[test]
    fn parses_m3u_with_bom_extinf_relative_file_and_remote_entries() {
        let content = "\u{FEFF}#EXTM3U\r\n\
            #EXTINF:125,Episode 01 - Arrival\r\n\
            ./sub/ep01.mkv\r\n\
            #EXTINF:90.5,Trailer Clip\r\n\
            file:///media/videos/Trailer%204K.mp4\r\n\
            #EXTINF:-1,Live Cinema Stream\r\n\
            https://cdn.example.com/live/master.m3u8?token=abc\r\n\
            # Audio & CUE must be excluded\r\n\
            #EXTINF:240,OST Track 1\r\n\
            ./soundtrack/track01.flac\r\n\
            ./album/disc1.cue\r\n\
            https://cdn.example.com/music/song.mp3\r\n";

        let base = Path::new("/media/anime");
        let entries =
            parse_video_playlist(content, Some(VideoPlaylistFormat::M3u), Some(base)).unwrap();
        assert_eq!(entries.len(), 3);

        assert_eq!(entries[0].title, "Episode 01 - Arrival");
        assert_eq!(entries[0].duration_ms, Some(125_000));
        assert!(!entries[0].is_remote);
        assert!(entries[0].uri.ends_with("ep01.mkv"));
        assert!(entries[0].uri.contains("sub"));

        assert_eq!(entries[1].title, "Trailer Clip");
        assert_eq!(entries[1].duration_ms, Some(90_500));
        assert!(!entries[1].is_remote);
        assert_eq!(entries[1].uri, "/media/videos/Trailer 4K.mp4");

        assert_eq!(entries[2].title, "Live Cinema Stream");
        assert_eq!(entries[2].duration_ms, None);
        assert!(entries[2].is_remote);
        assert_eq!(
            entries[2].uri,
            "https://cdn.example.com/live/master.m3u8?token=abc"
        );
    }

    #[test]
    fn parses_xspf_with_xml_entities_and_cdata() {
        let xspf = "\u{FEFF}<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
            <playlist version=\"1\" xmlns=\"http://xspf.org/ns/0/\">\n\
              <trackList>\n\
                <track>\n\
                  <location>movies/Dune%20Part%202.mkv</location>\n\
                  <title>Dune &amp; Arrakis</title>\n\
                  <duration>9960000</duration>\n\
                </track>\n\
                <track>\n\
                  <location><![CDATA[https://stream.example.com/vod/ep2.mp4?hd=1&sig=xyz]]></location>\n\
                  <title>Episode 2</title>\n\
                  <duration>1440000</duration>\n\
                </track>\n\
                <track>\n\
                  <location>audio/cd.cue</location>\n\
                  <title>Ignored Audio CUE</title>\n\
                </track>\n\
              </trackList>\n\
            </playlist>";

        let entries = parse_video_playlist(xspf, None, Some(Path::new("/library"))).unwrap();
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].title, "Dune & Arrakis");
        assert_eq!(entries[0].duration_ms, Some(9_960_000));
        assert!(!entries[0].is_remote);

        assert_eq!(entries[1].title, "Episode 2");
        assert_eq!(entries[1].duration_ms, Some(1_440_000));
        assert!(entries[1].is_remote);
        assert_eq!(
            entries[1].uri,
            "https://stream.example.com/vod/ep2.mp4?hd=1&sig=xyz"
        );
    }

    #[test]
    fn parses_pls_sorted_numerically() {
        let pls = "[playlist]\n\
            File10=ep10.mkv\n\
            Title10=Episode 10\n\
            Length10=1500\n\
            File2=https://video.example.com/stream?id=2\n\
            Title2=Episode 2\n\
            Length2=-1\n\
            File1=ep01.mp4\n\
            Length1=1400\n\
            File3=soundtrack.mp3\n\
            Title3=Excluded Audio\n\
            NumberOfEntries=4\n\
            Version=2\n";

        let entries = parse_video_playlist(pls, None, Some(Path::new("/shows"))).unwrap();
        assert_eq!(entries.len(), 3);
        assert_eq!(entries[0].title, "ep01");
        assert_eq!(entries[0].duration_ms, Some(1_400_000));
        assert_eq!(entries[1].title, "Episode 2");
        assert_eq!(entries[1].duration_ms, None);
        assert!(entries[1].is_remote);
        assert_eq!(entries[2].title, "Episode 10");
        assert_eq!(entries[2].duration_ms, Some(1_500_000));
    }

    #[test]
    fn blocks_path_traversal_unc_dangerous_schemes_and_cue_files() {
        let malicious = "#EXTM3U\n\
            ../../etc/passwd.mkv\n\
            ../outside/secret.mp4\n\
            /media/../etc/leak.mkv\n\
            \\\\evil-smb-host\\share\\video.mkv\n\
            //evil-smb-host/share/video.mkv\n\
            file://evil-smb-host/share/video.mkv\n\
            javascript:alert(1)\n\
            data:video/mp4;base64,AAAA\n\
            safe_sub/../still_inside.mkv\n";

        let entries = parse_video_playlist(
            malicious,
            Some(VideoPlaylistFormat::M3u),
            Some(Path::new("/media/box")),
        )
        .unwrap();
        assert_eq!(entries.len(), 1);
        assert!(entries[0].uri.ends_with("still_inside.mkv"));
        assert!(!entries[0].uri.contains(".."));

        // Explicit .cue file rejection
        let cue_err = parse_video_playlist_file(Path::new("/music/album.cue")).unwrap_err();
        assert_eq!(cue_err.code, ErrorCode::Unsupported);
    }

    #[test]
    fn zero_frb_query_hook_parses_file_and_inline_json() {
        let dir = std::env::temp_dir().join(format!("fira-playlist-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let m3u_path = dir.join("watch_later.m3u8");
        std::fs::write(
            &m3u_path,
            "#EXTM3U\n#EXTINF:60,Opening\nclip01.mkv\nhttps://example.com/v.mp4\n",
        )
        .unwrap();

        let key = format!("{QUERY_PLAYLIST_PARSE_PREFIX}{}", m3u_path.display());
        let raw = handle_playlist_query(&key).unwrap().unwrap();
        let parsed: Vec<VideoPlaylistEntry> = serde_json::from_str(&raw).unwrap();
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].title, "Opening");
        assert_eq!(parsed[0].duration_ms, Some(60_000));
        assert!(parsed[1].is_remote);

        let inline_json = serde_json::json!({
            "content": "[playlist]\nFile1=https://example.com/a.mkv\nTitle1=Inline Video\n",
            "format": "pls"
        });
        let inline_key = format!("{QUERY_PLAYLIST_PARSE_PREFIX}{inline_json}");
        let inline_raw = handle_playlist_query(&inline_key).unwrap().unwrap();
        let inline_parsed: Vec<VideoPlaylistEntry> = serde_json::from_str(&inline_raw).unwrap();
        assert_eq!(inline_parsed.len(), 1);
        assert_eq!(inline_parsed[0].title, "Inline Video");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn local_hls_media_and_master_manifests_return_single_hls_entry() {
        let dir = std::env::temp_dir().join(format!("fira-hls-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();

        let media_m3u8 = dir.join("episode_4k.m3u8");
        std::fs::write(
            &media_m3u8,
            "#EXTM3U\n\
             #EXT-X-VERSION:3\n\
             #EXT-X-TARGETDURATION:6\n\
             #EXT-X-MEDIA-SEQUENCE:0\n\
             #EXTINF:6.000,\n\
             seg_0001.ts\n\
             #EXTINF:5.500,\n\
             seg_0002.ts\n\
             #EXT-X-ENDLIST\n",
        )
        .unwrap();

        let media_entries = parse_video_playlist_file(&media_m3u8).unwrap();
        assert_eq!(media_entries.len(), 1);
        assert_eq!(media_entries[0].uri, media_m3u8.to_string_lossy());
        assert_eq!(media_entries[0].title, "episode_4k");
        assert_eq!(media_entries[0].duration_ms, Some(11_500));
        assert!(!media_entries[0].is_remote);

        let master_m3u8 = dir.join("master.m3u8");
        std::fs::write(
            &master_m3u8,
            "#EXTM3U\n\
             #EXT-X-STREAM-INF:BANDWIDTH=12000000,RESOLUTION=3840x2160\n\
             2160p/index.m3u8\n\
             #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080\n\
             1080p/index.m3u8\n",
        )
        .unwrap();

        let master_entries = parse_video_playlist_file(&master_m3u8).unwrap();
        assert_eq!(master_entries.len(), 1);
        assert_eq!(master_entries[0].uri, master_m3u8.to_string_lossy());
        assert_eq!(master_entries[0].title, "master");
        assert_eq!(master_entries[0].duration_ms, None);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn serializes_m3u8_and_handles_export_query_rpc() {
        let entries = vec![
            VideoPlaylistEntry {
                uri: "/media/movies/Arrival.mkv".to_string(),
                title: "Arrival\r\n4K".to_string(),
                duration_ms: Some(6_960_000),
                is_remote: false,
            },
            VideoPlaylistEntry {
                uri: "https://cdn.example.com/live/ch1.m3u8".to_string(),
                title: "Live Cinema".to_string(),
                duration_ms: None,
                is_remote: true,
            },
            VideoPlaylistEntry {
                uri: "bad\nuri.mkv".to_string(),
                title: "Injected".to_string(),
                duration_ms: Some(1_000),
                is_remote: false,
            },
        ];

        let m3u8 = serialize_m3u8_playlist(&entries);
        assert!(m3u8.starts_with("#EXTM3U\n"));
        assert!(m3u8.contains("#EXTINF:6960,Arrival  4K\n/media/movies/Arrival.mkv\n"));
        assert!(m3u8.contains("#EXTINF:-1,Live Cinema\nhttps://cdn.example.com/live/ch1.m3u8\n"));
        assert!(!m3u8.contains("Injected"));

        // Round-trip array query (returns raw M3U8 string)
        let array_req = serde_json::json!([
            {"uri": "/media/ep01.mkv", "title": "Ep 01", "durationMs": 1440000},
            {"uri": "https://cdn.example.com/ep02.mp4", "title": "Ep 02"}
        ]);
        let key = format!("{QUERY_PLAYLIST_EXPORT_PREFIX}{array_req}");
        let raw = handle_playlist_query(&key).unwrap().unwrap();
        assert!(raw.starts_with("#EXTM3U\n"));
        assert!(raw.contains("#EXTINF:1440,Ep 01\n/media/ep01.mkv\n"));
        assert!(raw.contains("#EXTINF:-1,Ep 02\nhttps://cdn.example.com/ep02.mp4\n"));

        // Object query with output_path writes file to disk
        let dir = std::env::temp_dir().join(format!("fira-export-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let out_file = dir.join("queue_export.m3u8");
        let obj_req = serde_json::json!({
            "entries": [
                {"uri": "/media/ep01.mkv", "title": "Ep 01", "duration_ms": 60000}
            ],
            "output_path": out_file.to_string_lossy()
        });
        let obj_key = format!("{QUERY_PLAYLIST_EXPORT_PREFIX}{obj_req}");
        let obj_res_raw = handle_playlist_query(&obj_key).unwrap().unwrap();
        let obj_res: PlaylistExportFileResult = serde_json::from_str(&obj_res_raw).unwrap();
        assert_eq!(obj_res.entries, 1);
        assert!(out_file.is_file());
        let disk = std::fs::read_to_string(&out_file).unwrap();
        assert_eq!(disk, obj_res.content);
        assert!(disk.contains("#EXTINF:60,Ep 01\n/media/ep01.mkv\n"));

        // Reject path traversal & non-playlist extension on export
        let bad_req = serde_json::json!({
            "entries": [{"uri": "/media/ep01.mkv", "title": "Ep 01"}],
            "output_path": dir.join("../evil.txt").to_string_lossy()
        });
        assert!(
            handle_playlist_query(&format!("{QUERY_PLAYLIST_EXPORT_PREFIX}{bad_req}")).is_err()
        );

        let _ = std::fs::remove_dir_all(&dir);
    }
}
