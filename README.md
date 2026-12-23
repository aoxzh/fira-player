# Fira Player (焰狮影院)

**Open-source, cross-platform local & NAS video player and personal poster wall — zero server setup required.**

> **Fira Player** is a privacy-first, MPL-2.0 open-source video player powered by a **Rust media & VFS core**, **Flutter UI**, and a **dynamically linked LGPL `libmpv` playback engine**. Sharing proven Rust infrastructure with its sister project **Lekis Music**, Fira Player connects directly to local storage, **SMB 2/3, WebDAV (OpenList / Alist), NFS v3, SFTP, and DLNA MediaServers** with local NFO / TMDB / Bangumi scraping and serverless HLC watch-progress sync, while also aggregating **Jellyfin, Emby, and Plex** servers and offering an optional lightweight Rust headless node (`fira-node`).

[中文说明](README.zh-CN.md) · [Releases](https://github.com/aoxzh/fira-player/releases) · [Docker / `fira-node` Guide](docker/README.md) · [Design Tokens](design/tokens.json) · [Third-Party Notices](THIRD_PARTY_NOTICES.md)

## Key Capabilities

### Serverless-First Media Sources & Library
- **Direct Storage & Network VFS**: Local folders, SMB 2/3, WebDAV (OpenList / Alist / Nextcloud), NFS v3, SFTP, multi-address Home/Away failover, and **DLNA / UPnP `ContentDirectory:1`** browsing.
- **Media Server Aggregation**: Native Jellyfin, Emby (`PlaybackInfo` direct-play/transcode negotiation + `MediaSegments`), and Plex (watch-progress & scrobble writeback).
- **Rich Poster Wall & Multi-Version Library**: Lightweight head/tail container probing (MKV/MP4/TS), Kodi/Jellyfin/TMM NFO reading & opt-in atomic NFO writeback, TMDB & Bangumi scraping, cast/crew filmography (`PersonDetailPage`), multi-dimensional filtering (Movies / Series / Anime / Genre / Year / 4K / HDR / Watched), and smart multi-version selection across local, NAS, and server copies.
- **Serverless Multi-Device Sync & Offline Cache**: HLC + LWW conflict-free sync via `.fira/sync/` or `fira-node` HTTP sync hub; true HTTP/VFS `.part` Range-resumable offline caching with bundled sidecar subtitles and watched auto-cleanup.

### Enthusiast Video Playback & Subtitles
- **LGPL `libmpv` Direct Playback**: 127.0.0.1 one-time-token Rust loopback HTTP Range proxy with prefetch buffering and zero credential leakage; 4K HDR / Dolby Vision tone mapping (`libplacebo`), full ASS/SSA rendering (`libass`), and Anime4K shaders.
- **Pro Player Controls**: A-B repeat looping, video rotation/mirroring, audio gain & Night Mode (DRC), seekbar chapter ticks, **BIF & WebVTT/Jellyfin Trickplay** thumbnail scrub support, Intro/Outro skip (chapter heuristics, Jellyfin `MediaSegments`, manual mark & season propagation), desktop always-on-top mini window, and **External Player Launcher** (mpv / IINA / PotPlayer / VLC / MX Player).
- **Subtitles & Danmaku**: Online subtitle search (OpenSubtitles with 64 KiB head/tail hash), **AI Bilingual Subtitle Translation** (SRT / WebVTT / ASS preserving styling tags, playback-focus priority scheduling, SQLite cache, OpenAI-compatible / DeepSeek / Ollama / HY-MT backends), and Bilibili XML / JSON / Dandanplay danmaku (16 MiB prefix MD5 over `Vfs::read_range`).

### Cross-Platform UI & Open Plugin Platform
- **4-Language UI & 10-Foot TV Mode**: Full localization in **English, 简体中文, 繁體中文, and 日本語**, responsive desktop/mobile layouts, and D-Pad navigable **TV 10-Foot Mode** (`TvNavRail` & focus rings).
- **Sandboxed Plugin Platform (Fira Plugin API 1.0)**: QuickJS worker pool, `wasmi` WASM sandbox, zero-code declarative JSON rules, Ed25519 manifest signing, explicit domain allowlisting, and App Store distribution channel compliance filtering (hiding `source`/`rule` catalog categories while retaining `metadata`, `subtitle`, `danmaku`, `scrobbler`, `theme`, and `shader`). Ships with a public-domain Internet Archive (`archive.org`) declarative rule example only; no infringing sources are built in or hosted.

### Optional Headless Server (`fira-node`)
Deploy the optional same-core Rust server (`core/bins/fira-node`) as a single binary or multi-arch (`amd64` / `arm64`) Docker image for Synology DSM, fnOS, Unraid, and TrueNAS:
- **Remote Sync Hub**: `/api/sync/v1/*` wire-compatible with `fira-sync::HttpSyncChannel`.
- **7×24 Background Scanner & REST API**: periodic scanning plus `/api/v1/{info,library/summary,items,genres,people,scan}` and item versions/intro-segments endpoints.
- **Adaptive Hardware HLS Transcoder**: host FFmpeg subprocess invocation supporting VAAPI, Intel QSV, NVIDIA NVENC, Apple VideoToolbox, and software fallback with idle session reaping and path-traversal protection.

See [docker/README.md](docker/README.md) and [docker/docker-compose.yml](docker/docker-compose.yml) to deploy with Docker.

## Development & Verification

```bash
# Rust core workspace
cargo clippy --manifest-path core/Cargo.toml --workspace --all-targets -- -D warnings
cargo test --manifest-path core/Cargo.toml --workspace

# Optional headless node (fira-node)
cargo clippy --manifest-path core/bins/fira-node/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path core/bins/fira-node/Cargo.toml

# Flutter app
cd app && flutter analyze && flutter test
```

## License

Core Rust crates, `fira-node`, and Flutter UI are licensed under the **Mozilla Public License 2.0 (MPL-2.0)**. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). `libmpv` and `FFmpeg` are used strictly under LGPLv2.1+ dynamic-linking / external-process boundaries with automated CI checks.
