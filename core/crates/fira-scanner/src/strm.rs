// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 增强型 `.strm` 直链快捷方式解析器（兼容 Kodi / Jellyfin / Infuse / OpenList）。
//!
//! 支持：
//! - 标准 HTTP/HTTPS 直链或安全的相对本地/NAS 路径；
//! - `#KODIPROP:`（含 `inputstream.adaptive.stream_headers`）与 `#EXTVLCOPT:`
//!   （`http-user-agent`、`http-referrer`、`http-header`）指令；
//! - Kodi URL 尾部的 `|Header=Value&Header2=Value2` 管道头语法；
//! - 严格 URL 协议与路径穿越校验（拦截 `file://`、绝对系统路径、`..` 穿越与不安全 scheme）。

use fira_types::{FiraError, Result};
use fira_vfs::VfsPath;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 解析后的 `.strm` 播放目标与附加请求头/属性。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedStrm {
    /// 清洗后的播放目标（远端 HTTP/HTTPS URL 或规范化相对 VFS 路径）。
    pub target_url: String,
    /// 提取并合并后的 HTTP 请求头（如 `User-Agent`、`Referer`、`Authorization`）。
    pub headers: BTreeMap<String, String>,
    /// `true` 表示远端 HTTP/HTTPS 直链，`false` 表示同源相对路径。
    pub is_remote: bool,
    /// 原始 `#KODIPROP:` 键值属性集合。
    pub kodi_props: BTreeMap<String, String>,
}

/// 从字节流解析 `.strm` 文件内容（自动剥离 UTF-8 BOM）。
pub fn parse_strm_bytes(bytes: &[u8]) -> Result<ParsedStrm> {
    let text = std::str::from_utf8(bytes)
        .map_err(|e| FiraError::invalid(format!("strm: invalid UTF-8 content: {e}")))?;
    parse_strm(text)
}

/// 解析 `.strm` 文本，提取目标直链/相对路径、HTTP 请求头与 `#KODIPROP:` 元数据。
pub fn parse_strm(content: &str) -> Result<ParsedStrm> {
    let stripped = content.strip_prefix('\u{FEFF}').unwrap_or(content);
    let mut headers: BTreeMap<String, String> = BTreeMap::new();
    let mut kodi_props: BTreeMap<String, String> = BTreeMap::new();
    let mut raw_target: Option<String> = None;

    for raw_line in stripped.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(prop) = strip_prefix_ignore_ascii_case(line, "#KODIPROP:") {
            if let Some((k, v)) = prop.split_once('=') {
                let key = k.trim();
                let val = v.trim();
                if !key.is_empty() && !val.is_empty() {
                    kodi_props.insert(key.to_string(), val.to_string());
                    apply_kodi_prop_header(key, val, &mut headers);
                }
            }
            continue;
        }
        if let Some(opt) = strip_prefix_ignore_ascii_case(line, "#EXTVLCOPT:") {
            if let Some((k, v)) = opt.split_once('=') {
                apply_vlc_opt_header(k.trim(), v.trim(), &mut headers);
            }
            continue;
        }
        if line.starts_with('#') {
            // 忽略 #EXTINF 等普通注释行
            continue;
        }
        raw_target = Some(line.to_string());
        break;
    }

    let raw_line = raw_target
        .filter(|s| !s.is_empty())
        .ok_or_else(|| FiraError::invalid("strm: file contains no target URL or path"))?;

    // 拆分 Kodi 风格的 `url|Header1=Val1&Header2=Val2` 管道附加头
    let (candidate_target, pipe_headers) = match raw_line.split_once('|') {
        Some((url_part, header_part)) => (url_part.trim(), Some(header_part.trim())),
        None => (raw_line.as_str(), None),
    };

    if candidate_target.is_empty() {
        return Err(FiraError::invalid("strm: target URL is empty"));
    }

    if let Some(pipe) = pipe_headers {
        parse_encoded_header_pairs(pipe, &mut headers);
    }

    let (target_url, is_remote) = validate_and_normalize_target(candidate_target)?;

    Ok(ParsedStrm {
        target_url,
        headers,
        is_remote,
        kodi_props,
    })
}

fn validate_and_normalize_target(target: &str) -> Result<(String, bool)> {
    if target.chars().any(|c| c.is_control()) {
        return Err(FiraError::invalid(
            "strm: target contains forbidden control characters",
        ));
    }

    // 检查是否包含 URI scheme（例如 http://、https://、file://、javascript:）
    if let Some(colon_idx) = target.find(':') {
        let prefix = &target[..colon_idx];
        // 拦截 Windows 盘符绝对路径（如 C:\... 或 D:/...）
        if prefix.len() == 1 && prefix.bytes().all(|b| b.is_ascii_alphabetic()) {
            return Err(FiraError::invalid(
                "strm: absolute local drive paths are forbidden for security",
            ));
        }
        if !prefix.is_empty()
            && prefix
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
        {
            let scheme = prefix.to_ascii_lowercase();
            if scheme == "http" || scheme == "https" {
                let rest = target
                    .get(colon_idx + 1..)
                    .and_then(|r| r.strip_prefix("//"))
                    .unwrap_or_default();
                let host = rest.split(['/', '?', '#']).next().unwrap_or_default();
                if host.is_empty() || host.contains(char::is_whitespace) {
                    return Err(FiraError::invalid(
                        "strm: remote HTTP(S) URL has an invalid host",
                    ));
                }
                return Ok((target.to_string(), true));
            }
            return Err(FiraError::invalid(format!(
                "strm: unsupported or unsafe URL scheme '{scheme}'"
            )));
        }
    }

    // 拦截绝对 POSIX/UNC 路径（/etc/passwd 或 \\server\share）
    if target.starts_with('/') || target.starts_with('\\') {
        return Err(FiraError::invalid(
            "strm: absolute filesystem paths are forbidden; use a relative path or http(s) URL",
        ));
    }

    // 规范化相对本地/NAS 路径并严格拦截 `..` 路径穿越
    let normalized_slashes = target.replace('\\', "/");
    let without_dot = normalized_slashes
        .strip_prefix("./")
        .unwrap_or(&normalized_slashes);
    for seg in without_dot.split('/') {
        if seg == ".." {
            return Err(FiraError::invalid(
                "strm: relative target path must not contain '..' traversal",
            ));
        }
    }

    let vpath = VfsPath::parse(without_dot).ok_or_else(|| {
        FiraError::invalid(format!("strm: invalid relative target path '{target}'"))
    })?;
    if vpath.is_root() {
        return Err(FiraError::invalid("strm: relative target path is empty"));
    }

    Ok((vpath.as_str().to_string(), false))
}

fn apply_kodi_prop_header(key: &str, val: &str, headers: &mut BTreeMap<String, String>) {
    let lower = key.to_ascii_lowercase();
    match lower.as_str() {
        "inputstream.adaptive.stream_headers"
        | "inputstream.adaptive.manifest_headers"
        | "http-headers" => {
            parse_encoded_header_pairs(val, headers);
        }
        "http-user-agent" => {
            headers.insert("User-Agent".to_string(), val.to_string());
        }
        "http-referrer" | "http-referer" => {
            headers.insert("Referer".to_string(), val.to_string());
        }
        "http-header" => {
            if let Some((hk, hv)) = val.split_once(':') {
                insert_clean_header(hk, hv, headers);
            }
        }
        _ => {}
    }
}

fn apply_vlc_opt_header(key: &str, val: &str, headers: &mut BTreeMap<String, String>) {
    if val.is_empty() {
        return;
    }
    match key.to_ascii_lowercase().as_str() {
        "http-user-agent" => {
            headers.insert("User-Agent".to_string(), val.to_string());
        }
        "http-referrer" | "http-referer" => {
            headers.insert("Referer".to_string(), val.to_string());
        }
        "http-origin" => {
            headers.insert("Origin".to_string(), val.to_string());
        }
        "http-header" => {
            if let Some((hk, hv)) = val.split_once(':') {
                insert_clean_header(hk, hv, headers);
            }
        }
        _ => {}
    }
}

fn parse_encoded_header_pairs(raw: &str, headers: &mut BTreeMap<String, String>) {
    for pair in raw.split(['&', '|']) {
        let trimmed = pair.trim();
        if trimmed.is_empty() {
            continue;
        }
        if let Some((k, v)) = trimmed.split_once('=') {
            let decoded_k = percent_decode_lossy(k.trim());
            let decoded_v = percent_decode_lossy(v.trim());
            insert_clean_header(&decoded_k, &decoded_v, headers);
        } else if let Some((k, v)) = trimmed.split_once(':') {
            insert_clean_header(k, v, headers);
        }
    }
}

fn insert_clean_header(raw_key: &str, raw_val: &str, headers: &mut BTreeMap<String, String>) {
    let key = raw_key.trim();
    let val = raw_val.trim();
    if key.is_empty()
        || val.is_empty()
        || key.chars().any(|c| c.is_control())
        || val.chars().any(|c| c.is_control())
    {
        return;
    }
    let canonical = match key.to_ascii_lowercase().as_str() {
        "user-agent" => "User-Agent".to_string(),
        "referer" | "referrer" => "Referer".to_string(),
        "origin" => "Origin".to_string(),
        "authorization" => "Authorization".to_string(),
        "cookie" => "Cookie".to_string(),
        _ => key.to_string(),
    };
    headers.insert(canonical, val.to_string());
}

fn strip_prefix_ignore_ascii_case<'a>(s: &'a str, prefix: &str) -> Option<&'a str> {
    if s.len() < prefix.len() {
        return None;
    }
    let head = s.get(..prefix.len())?;
    if head.eq_ignore_ascii_case(prefix) {
        s.get(prefix.len()..)
    } else {
        None
    }
}

fn percent_decode_lossy(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((hi << 4) | lo);
                i += 3;
                continue;
            }
        } else if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn parses_remote_strm_with_kodiprop_extvlcopt_and_pipe_headers() {
        let strm = "\u{FEFF}\
#EXTM3U
#KODIPROP:inputstream.adaptive.manifest_type=hls
#KODIPROP:inputstream.adaptive.stream_headers=User-Agent=FiraKodi%2F1.0&X-Token=abc123
#EXTVLCOPT:http-referrer=https://pan.example.invalid/watch
#EXTVLCOPT:http-header=Origin: https://pan.example.invalid
https://cdn.example.invalid/stream/master.m3u8?id=42|Cookie=sid%3Dxyz
";
        let parsed = parse_strm(strm).expect("valid strm");
        assert!(parsed.is_remote);
        assert_eq!(
            parsed.target_url,
            "https://cdn.example.invalid/stream/master.m3u8?id=42"
        );
        assert_eq!(
            parsed.headers.get("User-Agent").map(String::as_str),
            Some("FiraKodi/1.0")
        );
        assert_eq!(
            parsed.headers.get("Referer").map(String::as_str),
            Some("https://pan.example.invalid/watch")
        );
        assert_eq!(
            parsed.headers.get("Origin").map(String::as_str),
            Some("https://pan.example.invalid")
        );
        assert_eq!(
            parsed.headers.get("X-Token").map(String::as_str),
            Some("abc123")
        );
        assert_eq!(
            parsed.headers.get("Cookie").map(String::as_str),
            Some("sid=xyz")
        );
        assert_eq!(
            parsed
                .kodi_props
                .get("inputstream.adaptive.manifest_type")
                .map(String::as_str),
            Some("hls")
        );
    }

    #[test]
    fn parses_safe_relative_nas_path() {
        let parsed = parse_strm("./Movies/Dune (2021)/Dune.2160p.mkv\n").expect("relative path");
        assert!(!parsed.is_remote);
        assert_eq!(parsed.target_url, "Movies/Dune (2021)/Dune.2160p.mkv");
    }

    #[test]
    fn blocks_unsafe_schemes_absolute_paths_and_traversal() {
        for bad in [
            "file:///etc/passwd",
            "file://localhost/media/secret.mkv",
            "javascript:alert(1)",
            "data:text/plain,hello",
            "ftp://files.example.invalid/movie.mkv",
            "../../etc/shadow",
            "Movies/../../../secret.mkv",
            "/etc/passwd",
            r"D:\Media\secret.mkv",
            "   \n# only comments",
        ] {
            assert!(
                parse_strm(bad).is_err(),
                "expected parse_strm to reject {bad:?}"
            );
        }
    }
}
