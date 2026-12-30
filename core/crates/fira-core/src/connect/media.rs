// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 媒体解析：两台设备的片库不一样，被控端要从**自己能访问**的地方播放。
//!
//! 被控端按顺序尝试：
//! 1. **同一个媒体源**：控制端的文件在某个 SMB / WebDAV / NFS / SFTP 共享或媒体服务器上，
//!    被控端也接了同一个（按地址匹配，允许一边接的是另一边的子目录）→ 直接解析播放目标；
//! 2. **自己片库里的同一条目**：跨设备 ID（`MediaUid`）；
//! 3. **局域网流**：控制端用自己的核心以 HTTP Range 的方式把文件流过来（随机令牌）。
//!
//! 控制端在转交队列时用 [`describe_item`] 把本机条目描述成 [`MediaRef`]。

use super::protocol::{FileRef, MediaRef, QueueReport};
use crate::{FiraCore, SourceRecord};
use fira_types::{
    ExternalSubtitleTarget, MediaItemId, MediaItemSummary, PlaybackTarget, Result, SourceId,
    SourceKind,
};
/// 被控端上一条远端媒体是如何匹配上的（用于统计）。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum MediaVia {
    Library,
    SameSource,
    Stream,
}

/// 规范化媒体源地址，用于比较两台设备上的"同一个源"：
/// 去掉凭据、协议和主机名转小写、`\` 换成 `/`、去掉末尾的 `/`。
pub(crate) fn normalize_address(raw: &str) -> String {
    let raw = raw.trim().replace('\\', "/");
    if let Ok(url) = url::Url::parse(&raw) {
        if url.has_host() {
            let host = url.host_str().unwrap_or_default().to_ascii_lowercase();
            let port = url.port().map(|p| format!(":{p}")).unwrap_or_default();
            let path = percent_decode(url.path());
            return format!("{}://{host}{port}{}", url.scheme(), path)
                .trim_end_matches('/')
                .to_string();
        }
    }
    raw.trim_end_matches('/').to_string()
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(b) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(b);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8(out).unwrap_or_else(|_| s.to_string())
}

/// 去掉地址里的 `user:pass@`（发给别的设备前）。
pub(crate) fn strip_credentials(raw: &str) -> String {
    match url::Url::parse(raw) {
        Ok(mut url) if url.has_host() => {
            let _ = url.set_username("");
            let _ = url.set_password(None);
            url.to_string()
        }
        _ => raw.to_string(),
    }
}

/// 控制端的文件能不能在被控端的某个源里找到：返回 (源 ID, 被控端上的相对路径)。
pub(crate) fn match_file(file: &FileRef, sources: &[SourceRecord]) -> Option<(SourceId, String)> {
    let file_kind = SourceKind::parse(&file.kind)?;
    // 本地文件夹的路径只在那台机器上有意义。
    if file_kind == SourceKind::Local {
        return None;
    }
    for record in sources {
        let config = &record.config;
        let Some(id) = config.id else { continue };
        if !config.enabled || config.kind != file_kind {
            continue;
        }
        for theirs in &file.addresses {
            let theirs = normalize_address(theirs);
            for mine in &config.addresses {
                let mine = normalize_address(mine);
                if file_kind.is_filesystem() {
                    let full = if file.path.is_empty() {
                        theirs.clone()
                    } else {
                        format!("{theirs}/{}", file.path.trim_start_matches('/'))
                    };
                    if let Some(rest) = full.strip_prefix(&format!("{mine}/")) {
                        if !rest.is_empty() {
                            return Some((id, rest.to_string()));
                        }
                    }
                } else if theirs == mine {
                    return Some((id, file.path.clone()));
                }
            }
        }
    }
    None
}

/// 解析被控端上的一条 [`MediaRef`]；实在没法播放时返回 `None`。
pub(crate) async fn resolve_media_ref(
    core: &FiraCore,
    sources: &[SourceRecord],
    r: &MediaRef,
) -> Option<(PlaybackTarget, MediaVia)> {
    // 1. 同一个媒体源。
    for file in &r.files {
        let Some(kind) = SourceKind::parse(&file.kind) else {
            continue;
        };
        let Some((source_id, rel_path)) = match_file(file, sources) else {
            continue;
        };
        if kind.is_filesystem() {
            if let Ok(target) = core
                .resolve_remote_file_playback(source_id, &rel_path)
                .await
            {
                return Some((target, MediaVia::SameSource));
            }
        } else if !r.uid.is_empty() {
            if let Ok(Some(id)) = core.library().find_media_id_by_uid(r.uid.clone()).await {
                if let Ok(target) = core.resolve_playback(id).await {
                    return Some((target, MediaVia::SameSource));
                }
            }
        }
    }
    // 2. 自己片库里的同一条目。
    if !r.uid.is_empty() {
        if let Ok(Some(id)) = core.library().find_media_id_by_uid(r.uid.clone()).await {
            if let Ok(target) = core.resolve_playback(id).await {
                return Some((target, MediaVia::Library));
            }
        }
    }
    // 3. 控制端的局域网流或直连 HTTP/HTTPS URL（严格校验 scheme 且拒绝云元数据/非 HTTP SSRF）。
    let url = r.stream_url.clone().filter(|u| !u.trim().is_empty())?;
    if crate::ssrf::validate_outbound_url(
        &url,
        crate::ssrf::OutboundUrlPolicy::AllowExplicitLanOrLoopback,
    )
    .is_err()
    {
        return None;
    }
    Some((
        PlaybackTarget {
            item_id: MediaItemId(0),
            item_uid: r.uid.clone(),
            title: r.title.clone(),
            subtitle: r.subtitle.clone(),
            uri: url,
            via_proxy: false,
            container: r.container.clone(),
            size_bytes: 0,
            resume_position_ms: 0,
            duration_ms: r.duration_ms,
            dolby_vision_profile: None,
            dolby_vision_compat_id: None,
            external_subtitles: Vec::<ExternalSubtitleTarget>::new(),
        },
        MediaVia::Stream,
    ))
}

/// 解析整个队列。`start` 指向的那条解析失败时，从它后面第一条能播的开始。
pub(crate) async fn resolve_queue(
    core: &FiraCore,
    items: &[MediaRef],
    start: u32,
) -> Result<(Vec<PlaybackTarget>, usize, QueueReport)> {
    let sources = core.library().list_sources().await?;
    let mut report = QueueReport {
        total: items.len() as u32,
        ..Default::default()
    };
    let mut targets = Vec::with_capacity(items.len());
    let mut new_start = None;
    for (i, item) in items.iter().enumerate() {
        match resolve_media_ref(core, &sources, item).await {
            Some((target, via)) => {
                match via {
                    MediaVia::Library => report.library += 1,
                    MediaVia::SameSource => report.same_source += 1,
                    MediaVia::Stream => report.stream += 1,
                }
                if i as u32 >= start && new_start.is_none() {
                    new_start = Some(targets.len());
                }
                targets.push(target);
            }
            None => report.skipped += 1,
        }
    }
    let start = new_start.unwrap_or(targets.len().saturating_sub(1));
    Ok((targets, start, report))
}

/// 描述一条本机片库条目，供转交给其他设备播放。
/// `stream_url` 由调用方（拿到局域网流令牌后）传进来。
pub(crate) async fn describe_item(
    core: &FiraCore,
    item_id: MediaItemId,
    stream_url: Option<String>,
) -> Result<MediaRef> {
    let mut detail = core.library().get_media_detail(item_id).await?;
    if detail.summary.kind == fira_types::MediaKind::Series {
        let next = detail
            .episodes
            .iter()
            .find(|e| !e.is_watched)
            .or_else(|| detail.episodes.first())
            .cloned()
            .ok_or_else(|| fira_types::FiraError::not_found("series has no playable episodes"))?;
        detail = core.library().get_media_detail(next.id).await?;
    }
    let summary: &MediaItemSummary = &detail.summary;
    let mut files = Vec::new();
    if let (Some(source_id), Some(path)) = (detail.source_id, detail.file_path.clone()) {
        if let Ok(source) = core.library().get_source(source_id).await {
            files.push(FileRef {
                kind: source.config.kind.as_str().to_string(),
                addresses: source
                    .config
                    .addresses
                    .iter()
                    .map(|a| strip_credentials(a))
                    .collect(),
                path,
            });
        }
    }
    Ok(MediaRef {
        uid: summary.uid.0.clone(),
        title: summary.title.clone(),
        subtitle: None,
        container: detail.container,
        duration_ms: summary.duration_ms,
        stream_url,
        files,
    })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_types::SourceConfig;
    use std::collections::BTreeMap;

    fn record(id: i64, kind: SourceKind, address: &str) -> SourceRecord {
        SourceRecord {
            config: SourceConfig {
                id: Some(SourceId(id)),
                kind,
                name: "s".into(),
                addresses: vec![address.into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            },
            last_scanned_at: None,
            last_scan_error: None,
        }
    }

    fn file(kind: SourceKind, address: &str, path: &str) -> FileRef {
        FileRef {
            kind: kind.as_str().into(),
            addresses: vec![address.into()],
            path: path.into(),
        }
    }

    #[test]
    fn same_share_matches_with_case_and_credentials_ignored() {
        let mine = [record(3, SourceKind::Smb, "smb://NAS.local/Movies/")];
        let f = file(
            SourceKind::Smb,
            "smb://user:pw@nas.local/Movies",
            "Dune/Dune.2021.mkv",
        );
        assert_eq!(
            match_file(&f, &mine),
            Some((SourceId(3), "Dune/Dune.2021.mkv".into()))
        );
    }

    #[test]
    fn subfolder_share_maps_the_remaining_path() {
        let mine = [record(5, SourceKind::Smb, "smb://nas/movies/华语")];
        let f = file(SourceKind::Smb, "smb://nas/movies", "华语/周杰伦/晴天.flac");
        assert_eq!(
            match_file(&f, &mine),
            Some((SourceId(5), "周杰伦/晴天.flac".into()))
        );
    }

    #[test]
    fn different_host_kind_or_local_does_not_match() {
        let mine = [
            record(1, SourceKind::Smb, "smb://other/movies"),
            record(2, SourceKind::WebDav, "http://nas/movies"),
            record(3, SourceKind::Local, "C:/Movies"),
        ];
        assert_eq!(
            match_file(&file(SourceKind::Smb, "smb://nas/movies", "a.mkv"), &mine),
            None
        );
        assert_eq!(
            match_file(&file(SourceKind::Local, "C:/Movies", "a.mkv"), &mine),
            None
        );
        let mine = [record(4, SourceKind::Smb, "smb://nas/mov")];
        assert_eq!(
            match_file(&file(SourceKind::Smb, "smb://nas/movies", "a.mkv"), &mine),
            None
        );
    }

    #[test]
    fn server_sources_match_by_address() {
        let mine = [record(9, SourceKind::Jellyfin, "http://192.168.1.2:8096/")];
        let f = file(SourceKind::Jellyfin, "http://192.168.1.2:8096", "");
        assert_eq!(match_file(&f, &mine), Some((SourceId(9), String::new())));
    }

    #[test]
    fn credentials_are_stripped_before_sending() {
        assert_eq!(
            strip_credentials("smb://bob:secret@nas/movies"),
            "smb://nas/movies"
        );
        assert_eq!(strip_credentials("D:\\Movies"), "D:\\Movies");
    }
}
