<div align="center">

<img src="icon.webp" alt="Fira Player Logo" width="112" height="112" />

# Fira Player

**Open-Source, Cross-Platform Local & NAS Cinema Player — Zero Server Required**

[![Release](https://img.shields.io/badge/Release-v0.3.1-FF6B1A.svg)](https://github.com/aoxzh/fira-player/releases)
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

### Zero-Server NAS, Streaming Scanner & TMM/fnOS Smart Recognition
Connect straight to **local folders, SMB 2/3, OpenList / Alist native REST API v3, WebDAV, NFSv3, SFTP, `.strm` shortcuts, and DLNA/UPnP `ContentDirectory:1`** with a **Streaming Incremental NAS Scanner**, automatic **Home / Away** failover, and **Network Share Speed Test**. Includes **TinyMediaManager + fnOS-style Smart Recognition** (messy NAS/PT/Chinese filename parser, live multi-candidate **Fix Match**, **Match Workbench**, and Kodi/TMM `.nfo` + artwork bundle export) plus customizable **Home shelves** and **Library** views.

</td>
<td width="50%" valign="top">

### LGPL `libmpv` 4K HDR / DV, Blu-ray Disc Menu & Anime4K
Dynamically linked **LGPL `libmpv`** fed through an in-process **`127.0.0.1`-only one-time-token Rust Range proxy** (zero NAS credentials ever leave the core). Hardware decoding, **4K HDR / Dolby Vision** tone-mapping (`libplacebo`), **Kodi-grade Blu-ray BDMV Disc Menus** (HDMV / BD-J with built-in minimal **JRE 21** runtime + interactive Titles/Chapters/Extras/PGS menu & native `bd://` `discnav` remote), full **`libass`** subtitles, and real-time **Anime4K** shaders.

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Pro Player Suite, Background Audio, 24p AFR & Multi-Provider Subtitles
**Android Background Audio + `MediaSession` + 24p Auto Frame Rate (AFR)** and **Windows SMTC**, alongside **A-B loop**, **Video EQ**, **pinch-zoom**, rotation & mirror flip, audio gain & Night DRC, **chapter seekbar ticks**, **BIF / WebVTT trickplay**, **Intro / Outro auto-skip**, desktop always-on-top mini window, and an **external player launcher**. Features **Multi-Provider Online Subtitles** (**SubtitleCat / Thunder CID hash / Shooter MD5 hash / optional OpenSubtitles**, `.zip`/`.gz` + CJK encoding), lossless **AI bilingual subtitle translation** (SRT/VTT/ASS via OpenAI / DeepSeek / Ollama / HY-MT), and **Bilibili / Dandanplay danmaku**.

</td>
<td width="50%" valign="top">

### Pure Local & NAS Core + Default-OFF Official Modular Plugins
Pure Local & NAS Cinema Core out of the box, with all 3 **Official Modular Plugins strictly OFF by default**: **Online Anime (Kazumi JSON rules)**, **IPTV Live TV (M3U/M3U8 + XMLTV EPG)**, and **Peach-Mitao / MHTI NSFW Online Metadata & Private Vault** (PIN-locked, auto-locking, discreet blur, mandatory 18+ legal disclaimer, and hidden on App Store builds), plus **Fira Plugin API 1.0** (QuickJS + `wasmi` WASM + Ed25519 signing). **Zero third-party streaming sources, IPTV channels, or adult media are ever bundled.**

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Jellyfin/Emby/Plex Zero-Index Direct Mode, HLC Sync & Offline Cache
Browse massive **Jellyfin / Emby / Plex** libraries instantly with **Zero-Index Direct Mode** alongside full **2-way** watched/progress/segment sync and **Trakt.tv / Bangumi.tv / Simkl** scrobbling (OS keychain encrypted). **Automatic HLC + LWW** cross-device sync over shared NAS folders (`.fira/sync/`) or the optional **`fira-node`** Docker hub, plus **pause/resume** `.part` **offline downloads**.

</td>
<td width="50%" valign="top">

### Obsidian Cinema UI Kit, Liquid Glass, Foldable Tabletop & TV Mode
Unified **Obsidian Cinema UI Kit** with **2026 Liquid Glass / Material 3 Expressive** polish across **English, 简体中文, 繁體中文, and 日本語**. Deep **Tablet & Foldable Optimization** with hinge-aware **Two-Pane** Detail/Settings/Sources and half-opened **Tabletop / Flex Mode** cinema playback, dedicated **10-Foot TV Mode**, **Fira Connect Phone-as-Remote**, and a **SHA-256 verified GitHub Release updater**.

</td>
</tr>
</table>

---

## Screenshots & Showcase

<table>
<tr>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-poster-wall.jpg" alt="Desktop Home &amp; 4K Poster Wall" width="100%" />
<br /><sub><strong>Desktop Home &amp; 4K Poster Wall</strong></sub>
</td>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-cinema-player.jpg" alt="Cinema Playback OSD, AI Bilingual Subtitles &amp; Anime4K Studio" width="100%" />
<br /><sub><strong>Cinema Playback OSD, AI Bilingual Subtitles &amp; Anime4K Studio</strong></sub>
</td>
</tr>
<tr>
<td width="50%" align="center">
<img src="docs/screenshots/mobile-showcase.jpg" alt="Mobile Home, Media Detail &amp; Zero-Source Online Anime" width="100%" />
<br /><sub><strong>Mobile Home, Media Detail &amp; Zero-Source Online Anime</strong></sub>
</td>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-bluray-menu.jpg" alt="Kodi-Grade Interactive Blu-ray Disc Menu (BDMV / HDMV / BD-J)" width="100%" />
<br /><sub><strong>Kodi-Grade Interactive Blu-ray Disc Menu (BDMV / HDMV / BD-J)</strong></sub>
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

## Installation (v0.3.1)

All release binaries and installers are built automatically by GitHub Actions and published with a verifiable [`SHA256SUMS.txt`](https://github.com/aoxzh/fira-player/releases).

| Platform | Status | Download / Package |
|---|---|---|
| **Windows** (10/11 x64) | **v0.3.1** | [`fira-player-0.3.1-windows-x64-setup.exe`](https://github.com/aoxzh/fira-player/releases) *(Per-User Installer)* · [`fira-player-0.3.1-windows-x64.zip`](https://github.com/aoxzh/fira-player/releases) *(Portable ZIP)* |
| **Android** (8.0+, arm64 · Phone / Tablet / TV) | **v0.3.1** | [`fira-player-0.3.1-android-arm64.apk`](https://github.com/aoxzh/fira-player/releases) *(Signed APK with in-app SHA-256 auto-updater; zero Google Play Services)* |
| **Linux** (x86_64) | **v0.3.1** | [`fira-player-0.3.1-linux-x64.AppImage`](https://github.com/aoxzh/fira-player/releases) *(AppImage)* · [`fira-player-0.3.1-linux-x64.tar.gz`](https://github.com/aoxzh/fira-player/releases) *(Portable Tarball)* |
| **macOS** (Apple Silicon) | **v0.3.1** | [`fira-player-0.3.1-macos-arm64.dmg`](https://github.com/aoxzh/fira-player/releases) *(DMG Installer)* · [`fira-player-0.3.1-macos-arm64.tar.gz`](https://github.com/aoxzh/fira-player/releases) *(Archive)* |
| **`fira-node`** (Optional Headless NAS Hub) | **v0.3.1** | [Linux / Windows / macOS binaries](https://github.com/aoxzh/fira-player/releases) · `ghcr.io/aoxzh/fira-node:latest` (`amd64` / `arm64`) |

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
| **Local, NAS & IPTV** | Local folders, SMB 2/3, **OpenList / Alist native REST v3**, WebDAV, NFSv3, SFTP, DLNA/UPnP `ContentDirectory:1`, **Network Share Speed Test**, **IPTV Live TV (Extended M3U/M3U8 + XMLTV EPG, zero bundled streams)**, Home/Away failover |
| **Media Servers & Scrobble** | **2-way** Jellyfin & Emby (`PlaybackInfo` + `MediaSegments`), **2-way** Plex watched/progress sync, **2-way Trakt.tv (OAuth2 Device Code) / Bangumi.tv / Simkl** watch-history sync (OS keychain) |
| **Playback & Pro Controls** | Dynamically linked LGPL `libmpv` + `127.0.0.1` one-time-token Rust Range proxy, hardware acceleration, Anime4K shaders, **Video EQ** & **pinch-zoom**, A-B loop, rotation & mirror flip, software audio boost & Night DRC, chapter seekbar ticks, BIF / WebVTT trickplay, Intro/Outro auto-skip & season propagation, **Fira Connect Phone-as-Remote** (Touchpad/D-Pad), desktop always-on-top mini window, external player launcher (`mpv`, `IINA`, `PotPlayer`, `VLC`, `MX Player`) |
| **Subtitles, AI & Danmaku** | Full `libass` ASS/SSA, SRT, WebVTT, PGS/SUP; **unified subtitle styling & audio/subtitle language rules**; OpenSubtitles hash search (64 KiB head+tail); lossless **AI bilingual subtitle translation** (SRT/VTT/ASS via OpenAI / DeepSeek / Ollama / HY-MT with playback-priority scheduling & SQLite cache); Bilibili XML/JSON & Dandanplay danmaku (16 MiB VFS range MD5) |
| **Library, Sync & Offline** | **Customizable Home shelves**, **Library grid/list view, A-Z index, pagination & context menus**, Kodi/Jellyfin/TMM NFO parse & atomic writeback, TMDB & Bangumi scraping, **Library Health Report** (optical disc / unmatched / missing metadata diagnostics), cast & crew filmography (`PersonDetailPage`), network-aware multi-version smart picker, **automatic HLC + LWW** serverless sync (`.fira/sync/` & `fira-node`), **pause/resume** `.part` Range offline downloads with sidecar subtitles |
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
