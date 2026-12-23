<div align="center">

<img src="icon.webp" alt="Fira Player Logo" width="112" height="112" />

# Fira Player

**Open-Source, Cross-Platform Local & NAS Cinema Player — Zero Server Required**

[![Release](https://img.shields.io/badge/Release-v0.1.0--beta.1-FF6B1A.svg)](https://github.com/aoxzh/fira-player/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/aoxzh/fira-player/ci.yml?branch=main&label=CI&color=5CE1FF)](https://github.com/aoxzh/fira-player/actions/workflows/ci.yml)
[![License: MPL-2.0](https://img.shields.io/badge/License-MPL--2.0-FFB838.svg)](LICENSE)
[![Core: Rust](https://img.shields.io/badge/Core-Rust-FF6B1A.svg)](core/)
[![UI: Flutter](https://img.shields.io/badge/UI-Flutter-02569B.svg)](app/)
[![Platforms](https://img.shields.io/badge/Platforms-Windows%20%7C%20Android%20%26%20TV%20%7C%20Linux%20%7C%20macOS-0A080C.svg)](#installation)

**English** · **[简体中文](README.zh-CN.md)** · **[Releases](https://github.com/aoxzh/fira-player/releases)** · **[Docker Guide](docker/README.md)** · **[Design Tokens](design/tokens.json)** · **[Third-Party Notices](THIRD_PARTY_NOTICES.md)**

</div>

> **Fira Player** (*焰狮影院*) is a privacy-first, open-source cross-platform cinema player powered by a **Rust media & VFS core**, a **Flutter UI**, and a dynamically linked **LGPL `libmpv`** playback engine. Built as the video sister project to **[Lekis Music](https://github.com/aoxzh/lekis-music)**, Fira streams 4K HDR movies, TV series, and anime straight from local folders or your NAS (**SMB 2/3, WebDAV, NFSv3, SFTP, DLNA**) with **zero server setup** — while also aggregating **Jellyfin, Emby, and Plex** and supporting an optional headless Rust node (**`fira-node`**) when you want 24/7 scanning or WAN hardware transcoding.

---

## Key Highlights

<table>
<tr>
<td width="50%" valign="top">

### Zero-Server NAS, OpenList v3, `.strm` & Poster Wall
Connect straight to **local folders, SMB 2/3, OpenList / Alist native REST API v3, WebDAV, NFSv3, SFTP, `.strm` shortcuts, and DLNA/UPnP `ContentDirectory:1`** with automatic **Home / Away** failover. Pure-Rust header/tail container probing (MKV/MP4/TS), Kodi/Jellyfin/TMM **NFO parsing & atomic writeback**, **TMDB / Bangumi** scraping, cast filmography walls, and multi-version deduplication work with zero server software.

</td>
<td width="50%" valign="top">

### LGPL `libmpv` 4K HDR / DV, Blu-ray Disc Menu & Anime4K
Dynamically linked **LGPL `libmpv`** fed through an in-process **`127.0.0.1`-only one-time-token Rust Range proxy** (zero NAS credentials ever leave the core). Hardware decoding, **4K HDR / Dolby Vision** tone-mapping (`libplacebo`), **Kodi-grade Blu-ray BDMV Disc Menus** (HDMV / BD-J + interactive Titles/Chapters/Extras/PGS menu & native `bd://` `discnav` remote), full **`libass`** subtitles, and real-time **Anime4K** shaders.

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Pro Player Suite, AI Bilingual Subtitles & Danmaku
**A-B loop**, rotation & mirror flip, audio gain & Night Mode (DRC), **chapter seekbar ticks**, **BIF / WebVTT trickplay** thumbnails, **Intro / Outro auto-skip**, desktop always-on-top mini window, and an **external player launcher** (`mpv`, `IINA`, `PotPlayer`, `VLC`, `MX Player`). Includes **OpenSubtitles** hash search, lossless **AI bilingual subtitle translation** (SRT/VTT/ASS via OpenAI / DeepSeek / Ollama / HY-MT), and **Bilibili / Dandanplay danmaku**.

</td>
<td width="50%" valign="top">

### Zero-Source IPTV Live TV, Kazumi Rules & Sandboxed Plugins
Built-in **IPTV Live TV hub** (Extended M3U/M3U8 + XMLTV EPG timelines & Now/Next bars), clean-room pure-Dart **Kazumi JSON/XPath online anime rule engine**, and **Fira Plugin API 1.0** (QuickJS + `wasmi` WASM + Ed25519 signing + domain allowlists + store-channel filtering). **Zero third-party IPTV channels, streaming sources, or copyrighted rules are bundled** — only a public-domain `archive.org` sample is included.

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Media Servers, Trakt / Bangumi Sync & `fira-node`
First-class **Jellyfin / Emby** (`PlaybackInfo` + `MediaSegments`) and **Plex** aggregation alongside your NAS, plus **Trakt.tv / Bangumi.tv / Simkl** watch-history scrobbling (OS keychain encrypted). Sync watch progress across devices via **HLC + LWW** over shared NAS folders (`.fira/sync/`) or the optional **`fira-node`** Docker hub, plus resumable `.part` **offline caching**.

</td>
<td width="50%" valign="top">

### 4-Language Cinema UI, 10-Foot TV Mode & Verified Updates
Full **English, 简体中文, 繁體中文, and 日本語** localization crafted in the **Flame Cinema** design system. Responsive **Mobile / Tablet / Desktop** layouts plus a dedicated **10-Foot TV Mode** with D-Pad focus traversal (`TvNavRail`), and a built-in **SHA-256 verified GitHub Release updater** with native Android APK installation.

</td>
</tr>
</table>

---

## Brand Identity & Flame Lion Mascot

Fira Player uses the **Flame Cinema** palette (`#0A080C` Ember Night, `#FF6B1A` Accent Ember, `#FFB838` Flame Gold, `#5CE1FF` Cinema Cyan) and an 8-pose **Flame Lion** mascot woven into onboarding, empty states, playback status, and scan feedback.

<table>
<tr>
<td width="50%" align="center">
<img src="app/assets/brand/alt_ready_to_play.webp" alt="Fira Player — Ready to Play" width="220" />
<br /><sub><strong>Ready to Play — Flame Cinema Identity</strong></sub>
</td>
<td width="50%" align="center">
<img src="app/assets/brand/alt_headphones.webp" alt="Fira Player — Late-Night Cinema Mode" width="220" />
<br /><sub><strong>Late-Night Cinema &amp; Spatial Audio</strong></sub>
</td>
</tr>
</table>

<table>
<tr>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/happy.webp" alt="Happy Mascot" width="96" />
<br /><sub><strong>Happy</strong><br />Welcome &amp; Onboarding</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/roaring.webp" alt="Roaring Mascot" width="96" />
<br /><sub><strong>Roaring</strong><br />4K HDR &amp; Anime4K</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/flying.webp" alt="Flying Mascot" width="96" />
<br /><sub><strong>Flying</strong><br />Scanning &amp; Scraping</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/thinking.webp" alt="Thinking Mascot" width="96" />
<br /><sub><strong>Thinking</strong><br />Search &amp; Review Queue</sub>
</td>
</tr>
<tr>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/cheering.webp" alt="Cheering Mascot" width="96" />
<br /><sub><strong>Cheering</strong><br />Library Ready &amp; Favorites</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/sleeping.webp" alt="Sleeping Mascot" width="96" />
<br /><sub><strong>Sleeping</strong><br />Sleep Timer &amp; Idle</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/shocked.webp" alt="Shocked Mascot" width="96" />
<br /><sub><strong>Shocked</strong><br />Network &amp; Playback Alert</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/sad.webp" alt="Sad Mascot" width="96" />
<br /><sub><strong>Sad</strong><br />Offline &amp; Empty States</sub>
</td>
</tr>
</table>

---

## Why Fira Player?

| Capability | **Fira Player** | Jellyfin / Emby Clients | Infuse |
|---|---|---|---|
| **Zero-Server Direct NAS (SMB / WebDAV / NFS / SFTP)** | Built-in, zero setup | Requires dedicated server | Built-in |
| **Cross-Platform (Windows / Android / TV / Linux / macOS)** | All 4 OS + 10-Foot TV | Cross-platform | Apple ecosystem only |
| **Open Source & Free (No Subscription Paywall)** | **MPL-2.0**, 100% free | Open / Freemium | Paid Pro subscription |
| **Native `libmpv` + Full `libass` + Anime4K + Danmaku** | Built-in | Client-dependent | Limited ASS / no danmaku |
| **AI Bilingual Subtitles & Zero-Source Kazumi Rules** | Built-in (opt-in) | Plugin-dependent | Not supported |
| **Aggregates Local NAS + Jellyfin / Emby / Plex + `fira-node`** | Unified poster wall | Single ecosystem | Aggregated (Apple only) |

> [!NOTE]
> **Zero-Source Compliance & Kazumi Compatibility** — Fira Player ships with **zero** bundled third-party streaming rules, video URLs, or copyrighted catalogs. Users who wish to browse external anime sources can import their own Kazumi-compatible JSON rules (from local files, custom URLs, or clipboard) or install Fira Plugin API 1.0 extensions; store-channel builds automatically hide `source` / `rule` catalog categories.

---

<a id="installation"></a>

## Installation (v0.1.0-beta.1)

All release binaries are built automatically by GitHub Actions and published with a verifiable [`SHA256SUMS.txt`](https://github.com/aoxzh/fira-player/releases/latest).

| Platform | Status | Download / Package |
|---|---|---|
| **Windows** (10/11 x64) | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-windows-x64.zip`](https://github.com/aoxzh/fira-player/releases/latest) *(Portable ZIP)* |
| **Android** (8.0+, arm64 · Phone / Tablet / TV) | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-android-arm64.apk`](https://github.com/aoxzh/fira-player/releases/latest) *(Signed APK with in-app SHA-256 auto-updater; zero Google Play Services)* |
| **Linux** (x86_64) | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-linux-x64.tar.gz`](https://github.com/aoxzh/fira-player/releases/latest) |
| **macOS** (Apple Silicon) | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-macos-arm64.tar.gz`](https://github.com/aoxzh/fira-player/releases/latest) |
| **`fira-node`** (Optional Headless NAS Hub) | **v0.1.0-beta.1** | [Linux / Windows binaries](https://github.com/aoxzh/fira-player/releases/latest) · `ghcr.io/aoxzh/fira-node:latest` (`amd64` / `arm64`) |

### Optional: Deploy `fira-node` on Your NAS (Docker 1-Liner)

Fira Player needs **no server** for local or LAN NAS playback. Deploy `fira-node` on **Synology DSM, fnOS, Unraid, or TrueNAS SCALE** only if you want a WAN HLC sync hub, 24/7 background scanner, or hardware HLS transcoding (VAAPI / QSV / NVENC / VideoToolbox):

```bash
export FIRA_NODE_TOKEN="$(openssl rand -hex 32)"
docker compose -f docker/docker-compose.yml up -d
```

See the full **[`fira-node` Docker Deployment Guide](docker/README.md)** and **[`docker-compose.yml`](docker/docker-compose.yml)** for GPU passthrough and HTTP API details.

---

## Specifications & Supported Formats

| Category | Details |
|---|---|
| **Video, HDR & Blu-ray** | MKV, MP4, M4V, MOV, TS / M2TS, WebM, AVI, FLV, **Blu-ray BDMV (`index.bdmv` / `MovieObject.bdmv` / `*.mpls` / `STN_table`) & `.strm`**; H.264, HEVC, AV1, VP9; 4K HDR10 / HLG / Dolby Vision (`libplacebo`), Kodi-grade interactive Disc Menu & native `bd://` `discnav` remote |
| **Local, NAS & IPTV** | Local folders, SMB 2/3, **OpenList / Alist native REST v3**, WebDAV, NFSv3, SFTP, DLNA/UPnP `ContentDirectory:1`, **IPTV Live TV (Extended M3U/M3U8 + XMLTV EPG, zero bundled streams)**, Home/Away failover |
| **Media Servers & Scrobble** | Jellyfin & Emby (`PlaybackInfo` + `MediaSegments`), Plex (progress writeback), **Trakt.tv (OAuth2 Device Code) / Bangumi.tv / Simkl** watch-progress scrobbling (OS keychain) |
| **Playback & Pro Controls** | Dynamically linked LGPL `libmpv` + `127.0.0.1` one-time-token Rust Range proxy, hardware acceleration, Anime4K shaders, A-B loop, rotation & mirror flip, software audio boost & Night DRC, chapter seekbar ticks, BIF / WebVTT trickplay, Intro/Outro auto-skip & season propagation, desktop always-on-top mini window, external player launcher (`mpv`, `IINA`, `PotPlayer`, `VLC`, `MX Player`) |
| **Subtitles, AI & Danmaku** | Full `libass` ASS/SSA, SRT, WebVTT, PGS/SUP; OpenSubtitles hash search (64 KiB head+tail); lossless **AI bilingual subtitle translation** (SRT/VTT/ASS via OpenAI / DeepSeek / Ollama / HY-MT with playback-priority scheduling & SQLite cache); Bilibili XML/JSON & Dandanplay danmaku (16 MiB VFS range MD5) |
| **Library, Sync & Offline** | Kodi/Jellyfin/TMM NFO parse & atomic writeback, TMDB & Bangumi scraping, cast & crew filmography (`PersonDetailPage`), multi-version smart picker, HLC + LWW serverless sync (`.fira/sync/` & `fira-node`), `.part` Range resumable offline downloads with sidecar subtitles |
| **Plugins, i18n & Privacy** | Zero-source Kazumi JSON/XPath anime rules + Fira Plugin API 1.0 (QuickJS + `wasmi` WASM + Ed25519 verification + domain allowlist); **4 languages** (English, 简体中文, 繁體中文, 日本語); **10-Foot TV Mode**; 100% local SQLite + OS keystore; zero accounts, zero telemetry, zero ads |

---

## Architecture & Building from Source

| Layer | Technology | Path |
|---|---|---|
| **Media, VFS & Library Core** | Rust 2021, tokio, SQLite, pure-Rust container probe, Range HTTP proxy | [`core/`](core/) |
| **FFI Bridge** | `flutter_rust_bridge` v2 | [`core/crates/fira-bridge`](core/crates/fira-bridge) |
| **Cross-Platform Cinema UI** | Flutter + Riverpod + LGPL `libmpv` (`media_kit`) + ARB l10n | [`app/`](app/) |
| **Sandboxed Plugin Runtime** | QuickJS worker pool + `wasmi` WASM + declarative rules + Ed25519 | [`core/crates/fira-plugin-host`](core/crates/fira-plugin-host) |
| **Optional Headless NAS Node** | Axum HTTP sync hub, 24/7 scanner & FFmpeg HW HLS transcoder | [`core/bins/fira-node`](core/bins/fira-node) |
| **Design System Tokens** | Flame Cinema cross-platform color, typography & motion tokens | [`design/tokens.json`](design/tokens.json) |

<details>
<summary><strong>Repository Layout & Build Commands</strong></summary>

```text
core/                 Rust workspace (fira-types, fira-vfs, fira-media-probe, fira-library,
                      fira-scanner, fira-enrich, fira-sync, fira-plugin-host, fira-core,
                      fira-bridge, plus optional bins/fira-node)
app/                  Flutter client (Windows / Android & TV / Linux / macOS; Cargokit builds Rust)
docker/               Multi-arch fira-node Dockerfile, docker-compose.yml & NAS deployment guide
design/               Flame Cinema design tokens
tools/                Privacy & LGPL compliance audit scripts
```

**Prerequisites:** Rust stable ([`core/rust-toolchain.toml`](core/rust-toolchain.toml)), Flutter stable, JDK 17 + NDK `28.2.13676358` (Android), Visual Studio C++ MSVC (Windows).

```bash
# Rust core workspace: clippy & tests
cargo clippy --manifest-path core/Cargo.toml --workspace --all-targets -- -D warnings
cargo test --manifest-path core/Cargo.toml --workspace

# Optional headless node (fira-node)
cargo clippy --manifest-path core/bins/fira-node/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path core/bins/fira-node/Cargo.toml

# Flutter client: l10n, analyze & tests
cd app && flutter pub get && flutter gen-l10n && flutter analyze && flutter test

# Release builds
cd app && flutter build apk --release --target-platform android-arm64
cd app && flutter build windows --release
cd app && flutter build linux --release
```

</details>

---

<a id="faq"></a>

## FAQ

<details>
<summary><strong>Do I need to run Jellyfin, Emby, Plex, or fira-node to use Fira Player?</strong></summary>

**No.** Point Fira Player directly at local folders or NAS shares via **SMB, WebDAV, NFSv3, SFTP, or DLNA** — Fira scans metadata, builds your poster wall, and plays 4K HDR videos with zero server software. If you already run Jellyfin, Emby, or Plex, Fira connects natively and merges them into one unified library.

</details>

<details>
<summary><strong>How does Fira comply with LGPL for libmpv and FFmpeg?</strong></summary>

Core Rust crates, `fira-node`, and the Flutter client are licensed under **MPL-2.0**. Both `libmpv` and `FFmpeg` are strictly isolated via **LGPLv2.1+ dynamic linking** (never statically linked into proprietary/MPL code) or external host process invocation in `fira-node`, verified automatically in CI. See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for full details.

</details>

<details>
<summary><strong>Does Fira Player bundle any anime or movie streaming sites?</strong></summary>

**Never.** Fira is strictly a player and clean-room rule runtime. Zero third-party streaming rules or copyrighted catalogs are bundled or hosted by the project. Users can optionally import their own Kazumi-format JSON rules or install community plugins under domain-allowlist sandboxing.

</details>

<details>
<summary><strong>Where are my library database and NAS credentials stored?</strong></summary>

**100% locally on your device.** Library metadata lives in a local SQLite database; NAS passwords, API keys, and server tokens are stored in your OS keystore / secure storage and never transmitted to any third-party cloud. Local playback traffic flows through a loopback-only (`127.0.0.1`) ephemeral-token proxy.

</details>

<details>
<summary><strong>How is Fira Player related to Lekis Music?</strong></summary>

**[Lekis Music](https://github.com/aoxzh/lekis-music)** (*月兔音乐*) is Fira Player's sister project for local & NAS Hi-Fi audio. Both share the same zero-server Rust VFS, HLC multi-device sync architecture, MPL-2.0 open-source philosophy, and zero-telemetry privacy guarantee.

</details>

---

## Sister Project, Documentation & License

- **Sister Project:** **[Lekis Music (月兔音乐)](https://github.com/aoxzh/lekis-music)** — Open-Source Zero-Server Local & NAS Hi-Fi Music Player
- **Docs & References:** [`fira-node` Docker Guide](docker/README.md) · [`docker-compose.yml`](docker/docker-compose.yml) · [Design Tokens](design/tokens.json) · [Third-Party Notices](THIRD_PARTY_NOTICES.md)
- Licensed under the **[Mozilla Public License 2.0 (MPL-2.0)](LICENSE)**; `libmpv` and `FFmpeg` comply strictly with LGPLv2.1+ dynamic linking / process isolation.
