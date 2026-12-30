<div align="center">

<img src="icon.webp" alt="Fira Player Logo" width="112" height="112" />

# Fira Player

**Open-Source Cross-Platform NAS & Local 4K HDR Media Player & Poster Wall — Zero Server Required**

[![Release](https://img.shields.io/badge/Release-v0.5.10-FF6B1A.svg)](https://github.com/aoxzh/fira-player/releases)
[![CI](https://img.shields.io/github/actions/workflow/status/aoxzh/fira-player/ci.yml?branch=main&label=CI&color=5CE1FF)](https://github.com/aoxzh/fira-player/actions/workflows/ci.yml)
[![License: MPL-2.0](https://img.shields.io/badge/License-MPL--2.0-FFB838.svg)](LICENSE)
[![Core: Rust](https://img.shields.io/badge/Core-Rust-FF6B1A.svg)](core/)
[![UI: Flutter](https://img.shields.io/badge/UI-Flutter-02569B.svg)](app/)
[![Platforms](https://img.shields.io/badge/Platforms-Windows%20%7C%20Android%20%26%20TV%20%7C%20Linux%20%7C%20macOS-0A080C.svg)](#installation)

**English** · **[简体中文](README.zh-CN.md)** · **[🌐 Website](https://fira.aoxzh.org/)** · **[Releases](https://github.com/aoxzh/fira-player/releases)** · **[Docker Guide](docker/README.md)** · **[Design Tokens](design/tokens.json)** · **[Third-Party Notices](THIRD_PARTY_NOTICES.md)**

</div>

> **Fira Player** (*焰狮影院*) is a free, open-source (**MPL-2.0**), privacy-first **cross-platform media player and NAS poster wall** built with a **Rust media & VFS core**, a **Flutter UI**, and a **dual playback engine** (**LGPL `libmpv`** + **Android Media3 HDR10/HLG**). Built natively for **Windows, Android, Android TV, Linux, and macOS** — and the video sister project to **[Lekis Music](https://github.com/aoxzh/lekis-music)** — Fira streams 4K HDR/Dolby Vision movies, TV series, anime, and interactive **Blu-ray BDMV / DVD / ISO disc menus** straight from local storage or your NAS (**SMB 2/3, WebDAV, NFSv3, SFTP, OpenList/Alist, DLNA**) with **zero server setup**. It also unifies **Jellyfin, Emby, and Plex Direct Mode**, **Trakt.tv bidirectional playback sync**, **dual subtitles**, **Family Profiles & Parental Controls**, and an optional **`fira-node`** headless Docker companion.

---

## Key Highlights

<table>
<tr>
<td width="50%" valign="top">

### Dual-Engine 4K HDR / Dolby Vision (`libmpv` + Android Media3) & Blu-ray Menus
Dynamically linked **LGPL `libmpv`** (`gpu-next` native 10-bit HDR on Windows/Linux, macOS Metal EDR, `libplacebo` HDR/DV tone-mapping, `libass`, real-time **Anime4K** shaders) paired with **Android Media3 (ExoPlayer) SurfaceView HDR10/HLG** (`OkHttp` HTTP/2, HDMI/eARC passthrough, API 28+ `DynamicsProcessing` Night DRC & Dialogue Boost, audio/subtitle delay, frame-step, 1 Hz live Stats HUD, chapters & Skip Intro). On Android Auto mode, HDR10/HLG routes to Media3 when display/codec capability is verified, while Dolby Vision stays conservatively on `libmpv` (attempting `gpu-next` for Profile 5 with an opt-in experimental static GLSL fallback that does not apply frame-level RPU metadata; manual Media3 DV remains unverified). Displays **Dolby Vision Profile & Output Path** badges, detects runtime **HW→SW decode fallback**, streams 4K REMUX via a **4-way pipelined `127.0.0.1`-only Rust Range proxy** (`moka` SMB/NFS/WebDAV caches + 8-deep pipelined SFTP), and plays **interactive Blu-ray BDMV / DVD / ISO disc menus** (HDMV & BD-J via `libbluray` with isolated JRE 21 on desktop, plus remote NAS BDMV folders and direct **remote NAS `.iso` Blu-ray/DVD streaming** via a pure-Rust UDF/ISO-9660 `Vfs`).

</td>
<td width="50%" valign="top">

### Zero-Server Custom Media Libraries, Local-First NFO & 16:9 Backdrop Wall
Connect directly to **local folders, SMB 2/3, OpenList / Alist native REST API v3, WebDAV (with Digest nonce rotation), NFSv3, SFTP, `.strm`, and DLNA/UPnP** with a concurrent `(size, mtime)` **Incremental Scanner**, **unlimited Custom Media Libraries** (Movies/TV/Anime/Mixed/Home Videos bound to 1+ folders with Home 2×2 collage shelf & per-profile visibility), Home/Away failover, **opt-in Self-Signed TLS confirmation**, and **Network Share Speed Test**. Enforces **Strict Local NFO / Emby Metadata Priority** (`season.nfo`, extended Emby XML tags, ranked local artwork, never overwritten on auto-scan/enrich unless explicitly opted in during Fix Match), alongside Vertical Poster Grid, **16:9 Horizontal Backdrop Wall**, faceted filtering, and custom **Smart Collections**.

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Dual Subtitles, Folder Persistence, CJK Auto-Detect & Online Subtitles
Full **`libass`** ASS/SSA, SRT, WebVTT, and PGS/SUP rendering with **Dual Subtitles** (embedded + external or external + external pairing, plus **secondary vertical position & timing delay**) and **Mozilla `chardetng` + `encoding_rs` CJK encoding auto-detection**. Downloaded subtitles **persist directly next to movie, TV, and BDMV disc-root folders** (with immediate SQLite registration, live directory discovery, and deterministic FNV-1a fallback cache). Includes an **in-player NAS/remote subtitle browser**, **multi-provider online subtitle search & batch full-season download** (**SubtitleCat / Thunder CID / Shooter MD5 / optional OpenSubtitles**), **live visual subtitle baseline preview**, **HDR/DV subtitle luminance dimming**, lossless **AI bilingual subtitle translation** (OpenAI / DeepSeek / Ollama / HY-MT), and **Bilibili / Dandanplay danmaku**.

</td>
<td width="50%" valign="top">

### Jellyfin / Emby / Plex Direct Mode, Trakt Sync & Family Profiles
Browse massive **Jellyfin, Emby, and Plex** libraries instantly with **Zero-Index Direct Mode**, **federated search** across local + remote servers, and **2-way** watched/progress/segment sync. Features **Trakt.tv bidirectional playback progress sync (`/sync/playback`), watched history & scrobbling** (plus **Bangumi.tv / Simkl**), **Family Profiles & Parental Controls** (isolated per-profile Continue Watching & progress, **Kids Mode**, max content rating ceilings, salted SHA-256 4-digit PIN locks), **automatic HLC + LWW** cross-device sync (`.fira/sync/` or `fira-node`), and **pause/resume `.part` offline downloads**.

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Pro Cinema Controls, Adaptive Disk Cache & 10-Foot Android TV UX
Unified 4-tab cinema drawer with **0.1× fine-grained speed control** (`0.2×–4.0×`), **configurable disk read-ahead playback cache** (both `libmpv` and Media3 `SimpleCache`), **Mobile Cellular Data Guard**, A-B loop, Video EQ, pinch-zoom, rotation/mirror flip, audio boost/Night DRC/loudnorm/voice boost/delay, chapter seekbar ticks, BIF/WebVTT & live trickplay, Intro/Outro auto-skip ("Mark Intro/Outro Here"), Continue Watching **"Remove from Continue Watching"** & **"Play from Start"**, long-series episode range grid, **TV Double-Back-to-Exit guard**, **6×6 TV DPAD Pinyin keyboard**, Android Background Audio + `MediaSession` + 24p AFR, **Windows/macOS Desktop AFR**, **Windows SMTC / macOS Now Playing / Linux MPRIS2** media controls, **aspect-locked frameless Desktop PiP**, **Fira Connect Phone-as-Remote**, and `fira://` deep links.

</td>
<td width="50%" valign="top">

### Pure Local Core, Default-OFF Modular Plugins & Privacy-First Design
Ships as a pure Local & NAS Cinema Core out of the box. All three **Official Modular Plugins are strictly OFF by default**: **Online Anime (Kazumi JSON rules)**, **IPTV Live TV (M3U/M3U8 + XMLTV EPG with multi-line switching)**, and **NSFW Online Metadata / SurfSave & Private Vault** (direct local/NAS folder vault linking, salted PIN lock, auto-lock, discreet blur, mandatory 18+ compliance gate, hidden on App Store builds) — with user-completed visible built-in browser verification & clear upstream source error attribution — plus **Fira Plugin API 1.0** (QuickJS + `wasmi` WASM + Ed25519). **Zero third-party streams, channels, or media are bundled.** Styled with **Obsidian Cinema UI Kit** across **English, 简体中文, 繁體中文, and 日本語**.

</td>
</tr>
</table>

---

## Screenshots & Showcase

<table>
<tr>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-poster-wall.jpg" alt="Fira Player Desktop Home and 4K NAS Poster Wall" width="100%" />
<br /><sub><strong>Desktop Home &amp; 4K NAS Poster Wall</strong></sub>
</td>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-cinema-player.jpg" alt="Fira Player Cinema OSD, AI Bilingual Subtitles and Anime4K Studio" width="100%" />
<br /><sub><strong>Cinema Playback OSD, AI Bilingual Subtitles &amp; Anime4K Studio</strong></sub>
</td>
</tr>
<tr>
<td width="50%" align="center">
<img src="docs/screenshots/mobile-showcase.jpg" alt="Fira Player Mobile Home, Media Detail and Optional Online Anime Hub" width="100%" />
<br /><sub><strong>Mobile Home, Media Detail &amp; Zero-Source Online Anime</strong></sub>
</td>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-bluray-menu.jpg" alt="Fira Player Interactive Blu-ray BDMV HDMV and BD-J Disc Menu" width="100%" />
<br /><sub><strong>Interactive Blu-ray Disc Menu (BDMV / HDMV / BD-J via libbluray)</strong></sub>
</td>
</tr>
</table>

---

## Feature Comparison Matrix

How does **Fira Player** compare to **Infuse**, **Nova Video Player**, **Kodi**, and **Jellyfin / Emby** clients?

| Capability | **Fira Player** | **Infuse** | **Nova Video Player** | **Kodi** | **Jellyfin / Emby Clients** |
|---|---|---|---|---|---|
| **Open Source & Free (No Subscription)** | **MPL-2.0**, 100% free | Proprietary / Paid Pro | Apache-2.0, free | GPL-2.0, free | Open / Freemium |
| **Supported Platforms** | **Windows, Android & TV, Linux, macOS** | Apple ecosystem only | Android / Android TV only | Cross-platform | Cross-platform |
| **Zero-Server Direct NAS (SMB / WebDAV / NFS / SFTP / Alist)** | Built-in, zero setup | Built-in (SMB/WebDAV/NFS/FTP) | Built-in (SMB/WebDAV/SFTP/UPnP) | Built-in | Requires dedicated server |
| **Unified Jellyfin / Emby / Plex Direct Mode** | Built-in (Zero-Index + federated search) | Built-in (Apple only) | Via DLNA/UPnP only | Via add-ons | Single ecosystem |
| **Dual Engine (`libmpv` + Android Media3 HDR10/HLG)** | Built-in + HW capability probe (DV kept conservative on `libmpv`) | Custom Apple AV engine | Custom / MediaCodec | VideoPlayer (FFmpeg) | Client-dependent |
| **Interactive Blu-ray BDMV / DVD / ISO Menus** | Built-in HDMV & BD-J (local) + remote BDMV & NAS `.iso` UDF/ISO-9660 streaming | Basic title playback (no full BD-J) | Limited | Built-in (requires setup) | No native BD-J menus |
| **Full `libass` + Dual Subtitles + AI Bilingual Translation** | Built-in (incl. HDR dimming & danmaku) | Limited ASS / no AI or danmaku | Basic SRT/ASS | Via add-ons | Client-dependent |
| **Trakt.tv Bidirectional Progress & Family Profiles** | Built-in (`/sync/playback` + Kids PIN) | Paid Pro / iCloud | Trakt basic / no profiles | Via add-ons / profiles | Server-managed users |
| **Modern 10-Foot TV, Foldable & Desktop UI Out of the Box** | Unified Obsidian Cinema UI Kit | Native Apple UI | Android TV / Mobile UI | Skin-dependent | Client-dependent |

> [!NOTE]
> **Zero-Source Compliance & Kazumi Compatibility** — Fira Player ships with **zero** bundled third-party streaming rules, IPTV channels, video URLs, or copyrighted catalogs. Users who opt into external anime browsing can import their own Kazumi-compatible JSON rules (local file, custom URL, or clipboard) or install Fira Plugin API 1.0 extensions; store-channel builds automatically hide `source` / `rule` catalog categories.

---

## Quick Start

1. **Install Fira Player** — Download the signed installer, APK, AppImage, or DMG for your OS from [GitHub Releases](#installation).
2. **Add Your Media (No Server Needed)** — Open **Sources** and add a local folder, NAS share (**SMB 2/3, WebDAV, NFSv3, SFTP, OpenList/Alist, DLNA**), or connect an existing **Jellyfin / Emby / Plex** server in **Zero-Index Direct Mode**.
3. **Press Play** — Fira builds your 4K Poster Wall & 16:9 Backdrop Wall locally, probes your display & audio hardware for native **Dolby Vision / HDR10**, and syncs watch progress across devices via **Trakt.tv**, shared NAS `.fira/sync/`, or optional **`fira-node`**.

---

<a id="installation"></a>

## Installation (v0.5.10)

All release binaries and installers are built automatically by GitHub Actions and published with a verifiable [`SHA256SUMS.txt`](https://github.com/aoxzh/fira-player/releases).

| Platform | Version | Download / Package |
|---|---|---|
| **Windows** (10/11 x64) | **v0.5.10** | [`fira-player-0.5.10-windows-x64-setup.exe`](https://github.com/aoxzh/fira-player/releases) *(Per-User Installer)* · [`fira-player-0.5.10-windows-x64.zip`](https://github.com/aoxzh/fira-player/releases) *(Portable ZIP)* |
| **Android & Android TV** (8.0+, arm64 · Phone / Tablet / Foldable / TV) | **v0.5.10** | [`fira-player-0.5.10-android-arm64.apk`](https://github.com/aoxzh/fira-player/releases) *(Signed APK with in-app SHA-256 auto-updater; zero Google Play Services)* |
| **Linux** (x86_64) | **v0.5.10** | [`fira-player-0.5.10-linux-x64.AppImage`](https://github.com/aoxzh/fira-player/releases) *(AppImage)* · [`fira-player-0.5.10-linux-x64.tar.gz`](https://github.com/aoxzh/fira-player/releases) *(Portable Tarball)* |
| **macOS** (Apple Silicon arm64) | **v0.5.10** | [`fira-player-0.5.10-macos-arm64.dmg`](https://github.com/aoxzh/fira-player/releases) *(DMG Installer)* · [`fira-player-0.5.10-macos-arm64.tar.gz`](https://github.com/aoxzh/fira-player/releases) *(Archive)* |
| **`fira-node`** (Optional Headless NAS Hub) | **v0.5.10** | [Linux / Windows / macOS binaries](https://github.com/aoxzh/fira-player/releases) · `ghcr.io/aoxzh/fira-node:latest` (`amd64` / `arm64`) |

### Optional: Deploy `fira-node` on Your NAS (Docker 1-Liner)

Fira Player needs **no server** for local or LAN NAS playback. Deploy `fira-node` on **Synology DSM, fnOS, Unraid, or TrueNAS SCALE** only if you want a WAN HLC sync hub, 24/7 background scanner, or hardware HLS transcoding (VAAPI / QSV / NVENC / VideoToolbox):

```bash
export FIRA_NODE_TOKEN="$(openssl rand -hex 32)"
docker compose -f docker/docker-compose.yml up -d
```

See the full **[`fira-node` Docker Deployment Guide](docker/README.md)** and **[`docker-compose.yml`](docker/docker-compose.yml)** for GPU passthrough and HTTP API details.

---

## Supported Protocols, Formats & Specifications

| Category | Details |
|---|---|
| **Video, HDR/DV & Optical Discs** | MKV, MP4, M4V, MOV, TS / M2TS, WebM, AVI, FLV, **Blu-ray BDMV (`index.bdmv` / `MovieObject.bdmv` / `*.mpls` / `STN_table`)**, local & **remote NAS Blu-ray/DVD `.iso` direct streaming** (pure-Rust UDF 1.02–2.60 / ISO-9660 `Vfs`, zero full-ISO download), and **`.strm`**; H.264, HEVC (H.265), AV1, VP9; 4K **HDR10+ / HDR10 / HLG / Dolby Vision** via Android Media3 SurfaceView (probed HDR10/HLG auto-routed; manual DV unverified), PC `gpu-next` 10-bit HDR, macOS Metal EDR, and `libmpv` `gpu-next` / `libplacebo` tone-mapping (plus opt-in experimental static DoVi P5 GLSL fallback without frame-level RPU metadata); `libbluray` HDMV / BD-J disc menus & native `bd://` `discnav` remote |
| **Local, NAS & Network Protocols** | Local folders, **SMB 2/3**, **OpenList / Alist native REST API v3**, **WebDAV** (including Digest auth nonce rotation), **NFSv3**, **SFTP**, **DLNA/UPnP `ContentDirectory:1`**, Home/Away failover, **opt-in Self-Signed / Untrusted TLS confirmation** (strictly off by default), **Network Share Speed Test**, optional **IPTV Live TV** (Extended M3U/M3U8 + XMLTV EPG + multi-line switcher, zero bundled streams) |
| **Media Servers & Scrobbling** | **Jellyfin, Emby, and Plex** native integration with **Zero-Index Direct Mode**, federated search, and **2-way** watched/progress/`MediaSegments` sync; **Trakt.tv bidirectional playback progress (`/sync/playback`), watched history & scrobbling** (OAuth2 Device Code + auto-sync), **Bangumi.tv**, and **Simkl** (OS keychain encrypted) |
| **Playback Engines & Pro Controls** | Dual-engine **LGPL `libmpv`** + **Android Media3** with hardware display/codec/audio passthrough probing & manual SDR/HDR/DV override; `127.0.0.1` one-time-token Rust Range proxy; **configurable disk read-ahead playback cache** (`libmpv` + Media3 `SimpleCache`); runtime **HW→SW decode fallback toast**; **Mobile Cellular Data Guard**; **0.1× fine speed (`0.2×–4.0×`)**, Anime4K shaders, Video EQ, pinch-zoom, A-B loop, rotation/flip, audio boost/Night DRC/loudnorm/voice boost/delay, chapter seekbar ticks, BIF/WebVTT & live trickplay, Intro/Outro auto-skip ("Mark Intro/Outro Here"), categorized error recovery & end screen, **TV Double-Back-to-Exit guard**, Android Background Audio/`MediaSession`/24p AFR, **Windows/macOS Desktop AFR**, **Windows SMTC / macOS Now Playing / Linux MPRIS2**, **aspect-locked frameless Desktop PiP mini window**, **Fira Connect Phone-as-Remote**, external player launcher (`mpv`, `IINA`, `PotPlayer`, `VLC`, `MX Player`) |
| **Subtitles, Dual Subs, AI & Danmaku** | Full **`libass`** ASS/SSA, SRT, WebVTT, PGS/SUP; **Dual Subtitles** (embedded+external & external+external + secondary vertical position & timing delay); **in-player NAS/remote subtitle browser**; multi-provider online search & **batch full-season online subtitle download** (**SubtitleCat / Thunder CID / Shooter MD5 / optional OpenSubtitles**, bounded concurrency, skip-existing, `.zip`/`.gz` + CJK auto-detect, cached delete); **live visual baseline guide**, **HDR/DV subtitle luminance dimming**, **PGS/bitmap format guard**, 1-click Reset; lossless **AI bilingual subtitle translation** (OpenAI / DeepSeek / Ollama / HY-MT); Bilibili XML/JSON & Dandanplay danmaku (speed-aware) |
| **Library, Facets, Profiles & Sync** | Vertical Poster Grid, **16:9 Horizontal Backdrop Wall**, List & Folder views, A-Z index, long-series episode range grid, Continue Watching dedup + **"Remove from Continue Watching" / "Play from Start"**, Shuffle Play, **reduced-motion shimmer skeletons**; **expanded filter facets** (Resolution, Dynamic Range, Audio Spec, Video Codec, Match Status, Content Rating, Studio, Genre, Year) + **Smart Collection Rule Builder**; **Family Profiles & Parental Controls** (Kids Mode, max content rating, salted SHA-256 PINs, per-profile progress); **6×6 TV DPAD Pinyin keyboard**; Kodi/Jellyfin/TMM NFO parse & atomic export, TMDB & Bangumi scraping, Library Health Report, Cast & Crew filmography; **automatic HLC + LWW** serverless sync (`.fira/sync/` & `fira-node`), **pause/resume `.part` offline downloads**, JSON settings backup/restore |
| **Plugins, i18n & Privacy** | Default-OFF official modular plugins (Online Anime Kazumi JSON rules, IPTV Live TV, PIN-locked NSFW Metadata / SurfSave & Private Vault) + **Fira Plugin API 1.0** (QuickJS + `wasmi` WASM + Ed25519 + domain allowlist); **4 UI languages** (English, 简体中文, 繁體中文, 日本語); **10-Foot TV Mode** & Foldable Two-Pane/Tabletop Mode; 100% local SQLite + OS keystore; zero accounts, zero telemetry, zero ads |

---

## Architecture Overview & Building from Source

| Layer | Technology | Path |
|---|---|---|
| **Media, VFS & Library Core** | Rust 2021, tokio, SQLite (WAL + FTS5 + Pinyin), pure-Rust container probe, loopback Range proxy | [`core/`](core/) |
| **FFI Bridge** | `flutter_rust_bridge` v2 | [`core/crates/fira-bridge`](core/crates/fira-bridge) |
| **Cross-Platform Cinema UI & Playback** | Flutter + Riverpod + LGPL `libmpv` (`media_kit`) + Android Media3 (ExoPlayer) + ARB l10n | [`app/`](app/) |
| **Sandboxed Plugin Runtime** | QuickJS worker pool + `wasmi` WASM + declarative rules + Ed25519 signing | [`core/crates/fira-plugin-host`](core/crates/fira-plugin-host) |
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

**Prerequisites:** Rust stable ([`core/rust-toolchain.toml`](core/rust-toolchain.toml)), Flutter stable, JDK 21 + NDK `28.2.13676358` (Android), Visual Studio C++ MSVC (Windows).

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

## Frequently Asked Questions (FAQ)

<details>
<summary><strong>What is Fira Player?</strong></summary>

**Fira Player** (*焰狮影院*) is a free, open-source (**MPL-2.0**) cross-platform video player and personal NAS poster wall built with **Rust** and **Flutter**. It streams 4K HDR / Dolby Vision movies, TV series, anime, and Blu-ray disc menus directly from local drives, NAS shares (**SMB, WebDAV, NFSv3, SFTP, OpenList/Alist, DLNA**), or **Jellyfin / Emby / Plex** servers — with zero subscription paywalls, zero accounts, and zero telemetry.

</details>

<details>
<summary><strong>How does Fira Player compare to Infuse, Nova Video Player, and Kodi?</strong></summary>

- **vs. Infuse:** Infuse is Apple-only and requires a paid Pro subscription for HDR/Dolby Vision, Trakt sync, and cloud/NAS features. Fira Player delivers a zero-server NAS poster wall, Jellyfin/Emby/Plex Direct Mode, HDR10/HLG and conservative Dolby Vision playback, Family Profiles, and bidirectional Trakt sync natively on **Windows, Android, Android TV, Linux, and macOS** — 100% free and open source under **MPL-2.0**, with full `libass` subtitles, Anime4K shaders, danmaku, and interactive Blu-ray BD-J menus.
- **vs. Nova Video Player:** Nova targets Android only. Fira Player runs across desktop and Android/TV with a dual `libmpv` + Android Media3 engine, native Jellyfin/Emby/Plex Direct Mode, 16:9 Backdrop Wall, Smart Collections, dual subtitles, and AI bilingual subtitle translation.
- **vs. Kodi:** Kodi is powerful and extensible, while Fira Player focuses on a fast, modern out-of-the-box cinema UI across touch, desktop, foldable, and 10-foot TV without complex skinning or add-on setup, backed by a memory-safe Rust VFS and SQLite core.

</details>

<details>
<summary><strong>Which platforms are supported?</strong></summary>

Fira Player officially builds and ships releases for **Windows 10/11 (x64)**, **Android 8.0+ (arm64 — Phones, Tablets, Foldables, and Android TV)**, **Linux (x86_64 AppImage & tarball)**, and **macOS (Apple Silicon arm64)**. You can also optionally run **`fira-node`** on Linux, Windows, macOS, or Docker (`amd64`/`arm64`) on NAS platforms such as Synology DSM, fnOS, Unraid, and TrueNAS SCALE.

</details>

<details>
<summary><strong>Does Fira Player support Dolby Vision, HDR10, and Blu-ray BDMV / DVD / ISO menus?</strong></summary>

**Yes, with conservative Dolby Vision handling on Android.** On **Android & Android TV**, Fira probes your display, codecs, and HDMI/eARC audio capabilities to auto-route verified **HDR10 / HLG** content to native **Android Media3 SurfaceView**. Because Android Dolby Vision profile support is not yet runtime-verified, Auto mode keeps **Dolby Vision** conservatively on `libmpv` (attempting `gpu-next` / `libplacebo` for Profile 5, depending on build-time RPU support, plus an opt-in **experimental static GLSL shader fallback** without frame-level RPU metadata; manual Media3 DV remains available as unverified). Output badges indicate the active kernel and output path. On **Windows, Linux, and macOS**, `libmpv` renders native 10-bit `gpu-next` / Metal EDR HDR. For optical discs, Fira supports interactive **HDMV & BD-J Blu-ray BDMV menus** (via `libbluray`) and local **DVD / `.iso`** disc navigation (with an isolated minimal OpenJDK 21 LTS runtime on desktop), plus remote NAS **BDMV folder** and **remote `.iso` Blu-ray/DVD** direct streaming via a pure-Rust UDF/ISO-9660 `Vfs` without downloading the full disc image.

</details>

<details>
<summary><strong>Do I need to run Jellyfin, Emby, Plex, or fira-node to use Fira Player?</strong></summary>

**No.** Point Fira Player directly at local folders or NAS shares via **SMB 2/3, WebDAV, NFSv3, SFTP, OpenList/Alist, or DLNA** — Fira scans metadata, builds your poster wall, and plays 4K HDR videos locally with zero server software. If you already run **Jellyfin, Emby, or Plex**, Fira connects natively with **Zero-Index Direct Mode** and merges them into one unified experience.

</details>

<details>
<summary><strong>Does Fira Player support Trakt.tv sync and Family Profiles with Parental Controls?</strong></summary>

**Yes.** Fira supports **Trakt.tv OAuth2 Device Code** sign-in with **bidirectional playback progress sync (`/sync/playback`)**, watched history sync, and live scrobbling (alongside **Bangumi.tv** and **Simkl**). **Family Profiles & Parental Controls** provide separate per-profile Continue Watching & watch progress, **Kids Mode**, max content rating ceilings (G / PG / PG-13 / R / TV-MA), and salted SHA-256 4-digit PIN protection with a TV-DPAD-friendly switcher.

</details>

<details>
<summary><strong>How does Fira Player comply with LGPL for libmpv, libbluray, and FFmpeg?</strong></summary>

Core Rust crates, `fira-node`, and the Flutter client are licensed under **MPL-2.0**. `libmpv`, `libbluray`, and `FFmpeg` are strictly isolated via **LGPLv2.1+ dynamic linking** (never statically linked into MPL/proprietary code) or external host subprocess invocation in `fira-node`, verified automatically in CI. The desktop BD-J runtime (`bdj/jre/`, OpenJDK 21 LTS GPLv2+CE) lives in an isolated directory loaded dynamically by `libbluray` only for BD-J disc menus. See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) for full details.

</details>

<details>
<summary><strong>Does Fira Player bundle any streaming sites, IPTV channels, or adult media?</strong></summary>

**Never.** Fira Player is strictly a local/NAS player and clean-room rule runtime. Zero third-party streaming sources, IPTV playlists, or adult media are bundled or hosted by the project. All three official modular plugins (Online Anime, IPTV Live TV, NSFW Metadata/Vault) are strictly **OFF by default**, and store-channel builds automatically hide `source` / `rule` categories and adult vaults.

</details>

<details>
<summary><strong>Where are my library database and NAS credentials stored?</strong></summary>

**100% locally on your device.** Library metadata lives in a local SQLite database; NAS passwords, API keys, and server tokens are stored in your OS keystore / secure storage and never transmitted to any third-party cloud. Local playback traffic flows through a loopback-only (`127.0.0.1`) ephemeral-token proxy, and self-signed TLS acceptance is strictly opt-in with explicit user confirmation.

</details>

<details>
<summary><strong>How is Fira Player related to Lekis Music?</strong></summary>

**[Lekis Music](https://github.com/aoxzh/lekis-music)** (*月兔音乐*) is Fira Player's sister project for local & NAS Hi-Fi audio. Both share the same zero-server Rust VFS, HLC multi-device sync architecture, MPL-2.0 open-source philosophy, and zero-telemetry privacy guarantee.

</details>

---

## Sister Project, Documentation & License

- **Sister Project:** **[Lekis Music (月兔音乐)](https://github.com/aoxzh/lekis-music)** — Open-Source Zero-Server Local & NAS Hi-Fi Music Player
- **Docs & References:** [Official Website](https://fira.aoxzh.org/) · [`fira-node` Docker Guide](docker/README.md) · [`docker-compose.yml`](docker/docker-compose.yml) · [Design Tokens](design/tokens.json) · [Third-Party Notices](THIRD_PARTY_NOTICES.md) · [GitHub Metadata & Release Notes](docs/GITHUB_METADATA.md)
- Licensed under the **[Mozilla Public License 2.0 (MPL-2.0)](LICENSE)**; `libmpv`, `libbluray`, and `FFmpeg` comply strictly with LGPLv2.1+ dynamic linking / process isolation.
