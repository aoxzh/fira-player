# Changelog

All notable changes to **Fira Player (焰狮影院)** are documented in this file.

## [0.3.9] - 2026-12-27

### Added & Improved
- **Android Native & Media3 System Polish**:
  - Upgraded background media playback to **AndroidX Media3 `MediaSessionService`** + `SimpleBasePlayer` + `DefaultMediaNotificationProvider` with a pure monochrome notification icon (`ic_stat_fira_player`), async SSRF/size-guarded artwork loading, `AudioFocusRequest`, and `ACTION_AUDIO_BECOMING_NOISY` auto-pause.
  - Enabled modern **edge-to-edge**, **display cutout** (`LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS` / `SHORT_EDGES`), and immersive fullscreen sticky behavior with clean orientation lock.
  - Added **RAM-aware Media3 `DefaultLoadControl`** tiers for low-RAM TV boxes vs phones/tablets, `SurfaceHolder.Callback` resume recovery, video-surface-only AFR targeting (`FiraFrameRateController`), **Android TV Leanback launcher + automatic `UiProfile.tv` detection**, and D-Pad seekbar scrubbing.
  - Upgraded **Android Picture-in-Picture** with `setSourceRectHint`, API 31+ `setAutoEnterEnabled` / `setSeamlessResizeEnabled`, Media3 play/pause synchronization, and reliable pause on PiP dismiss.
- **Mobile Player Touch & HUD UX**:
  - Split right-edge vertical volume gestures into real **system `AudioManager` volume** (`0–100%`) plus software boost (`>100%`), paired with system brightness gestures.
  - Added **cumulative double-tap `±10s` seeking with haptic feedback**, **`PopScope` screen-lock back guard**, live **clock & battery status** in fullscreen top bar, and `≥48dp` mobile touch targets.
- **Android NSFW SurfSave Parity**:
  - Added interactive mobile embedded WebView via `webview_flutter` sharing current-page-only scoping, size-descending sorting, origin-scoped cookies, JS sniffer injection, and tab-hide teardown.
  - Upgraded native `WebViewSniffer` with multi-candidate `sniffCandidates` (settle window + `<video>` duration + origin-safe cookies) and automatic native fallback when HTTP HTML yields only `< 10s` ad clips.
- **macOS & Linux Client Polish**:
  - **macOS**: Transparent full-size titlebar with traffic-light sidebar clearance, async SSRF-guarded `MPNowPlayingInfoCenter` artwork, and `Info.plist` media file / `fira://` URL associations (`application(_:open:)`).
  - **Linux**: Proper `"Fira Player"` window title, MPRIS2 `mpris:artUrl` cover art, and runtime Wayland-safe PiP drag/positioning guards.
- **GitHub Release Pipeline Hardening**:
  - Switched default macOS runner to `macos-14` (single unified runner for app + `fira-node`), decoupled `publish-release` from macOS queue waits, and added an idempotent `attach-macos-release` job with `macos_only` 1-click backfill dispatch.

## [0.3.8] - 2026-12-27

### Added
- **Remote NAS `.iso` Direct Streaming (Zero Full Download)**:
  - Implemented pure-Rust read-only **UDF 2.50+ & ISO-9660/Joliet VFS** over random-access HTTP Range / SMB / WebDAV / SFTP / OpenList / local readers, streaming Blu-ray `.iso` (`BDMV/STREAM/*.m2ts`) and DVD `.iso` (`VIDEO_TS/VTS_*.VOB`) directly via the loopback concat proxy with full seek support.
- **Desktop Platform Parity (AFR, OS Media Controls & Aspect-Locked PiP)**:
  - Added **Windows (`ChangeDisplaySettingsExW`)** and **macOS (`CGDisplaySetDisplayMode`)** Automatic Frame Rate (AFR) switching with safe restore on stop/exit.
  - Added **macOS Now Playing / Remote Command Center** (`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`) and **Linux MPRIS2 D-Bus** (`org.mpris.MediaPlayer2`) system media integration.
  - Added **aspect-ratio-locked Desktop Mini Window / Picture-in-Picture** with clean fullscreen exit coordination on macOS and Linux.
- **Batch Full-Season Online Subtitle Download**:
  - Added one-click **Batch Download Season Subtitles** in TV series detail pages with live per-episode progress, cancellation, and summary feedback.

### Improved
- **Windows Startup Memory & Thread Footprint Optimization**:
  - Disabled default Windows Impeller (`flutter::ImpellerSwitch::Disabled` → Skia) to eliminate persistent GPU write-combine slab bloat; bounded `ImageCache` with lifecycle trimming, removed redundant Home/Sidebar `BackdropFilter` and `FiraEntrance` `saveLayer`s, and tuned scroll cache extents & `cacheWidth`.
  - Deferred `BlurayRuntimeManager.bootstrapBeforeMediaKit()` and `MediaKit.ensureInitialized()` into an idempotent lazy initializer so `libmpv-2.dll` is no longer loaded before video playback.
  - Capped desktop Tokio and `flutter_rust_bridge` worker thread pools, enabled `mimalloc` as the Windows global allocator in `fira-bridge`, trimmed SQLite connection pool/page caches (`mmap_size=0` on Windows), and lazy-loaded Kazumi/IPTV hubs on first access.
  - **Live-measured Windows x64 startup impact** (1,667-item library, `t=10s` steady state):
    - **Debug**: Working Set `981 MB → 586 MB` (**-40.3%**), Private `870 MB → 488 MB` (**-43.9%**), GPU Shared `485 MB → 118 MB` (**-75.7%**), Threads `117 → 67` (**-42.7%**).
    - **Release**: **`306 MB` Working Set**, **`324 MB` Private**, **`124 MB` GPU Shared**, **`70` Threads**, with **`libmpv-2.dll` not loaded** and **zero `msedgewebview2.exe` child processes** at startup.
- **NSFW SurfSave Sniffer UX & Memory Hygiene**:
  - Scoped SurfSave detected video trays strictly to the **current active page** (resetting stale candidates on navigation and bounding session history).
  - Sorted detected videos by **file size descending** and filtered out short `< 10s` ad/bumper clips automatically.
  - Released/suspended Windows `WebView2` when leaving the SurfSave tab (with safe dispose/init locking, redirect cookie scrubbing, and cookie merging) and downscaled blurred-thumbnail textures (`cacheWidth` + lighter blur radius) for lower GPU overhead.

## [0.3.7] - 2026-12-26

### Added
- **Android Hardware Capability Probing & Media3 Full Parity**:
  - Real-time Android display HDR (`Dolby Vision`, `HDR10+`, `HDR10`, `HLG`), `MediaCodec` hardware decoder (`DV`/`HEVC`/`AV1`/`VP9` 10-bit), and HDMI/eARC audio passthrough capability probing with manual SDR/HDR/DV display override.
  - Full Android Media3 backend parity: aspect ratio presets, audio boost/DRC/delay, live external & online subtitle mounting, MediaSession/AFR/skip-intro routing, and configurable `SimpleCache` disk read-ahead caching.
  - Explicit **Dolby Vision Profile (`P5`/`P7`/`P8.1`/`P8.4`/`P10`) & Output Path (`Native DV`/`HDR10`/`HLG`/`Tone-Mapped SDR`)** badges in player HUD and format info.
  - Runtime `libmpv` `hwdec-current` **HW→SW decode fallback** observer with non-intrusive toast notification.
- **Adaptive Disk Read-Ahead Cache & Mobile Cellular Data Guard**:
  - Wired configurable disk read-ahead caching into both `libmpv` (`cache-on-disk`) and Android Media3 (`SimpleCache`) with live cache size metrics and 1-click cleanup.
  - Added opt-in **Mobile Cellular Streaming Data Guard** (`playback.cellular_warn_enabled`, default enabled) with a touch/TV-DPAD confirmation prompt before streaming remote media over non-Wi-Fi mobile networks and a Settings toggle.
- **Subtitle Ergonomics, Dual Subtitles & Remote NAS Subtitle Browser**:
  - Dual subtitle external track pre-registration (`sub-add`) with independent **secondary subtitle vertical position (`secondary-sub-pos`)** and **timing delay (`secondary-sub-delay`)** controls (with automatic Media3 guard).
  - In-player **NAS/remote source subtitle browser** to pick and mount sidecar subtitles directly from saved sources, plus cached downloaded subtitle deletion with confirmation.
  - **Live visual subtitle preview with horizontal baseline guide**, **HDR/DV subtitle luminance dimming**, **bitmap/PGS/VobSub/DVB format guard notice**, and 1-click Reset in both the style sheet and player drawer.
- **Library 16:9 Backdrop Wall, Expanded Filter Facets, Smart Collections & Shimmer Skeletons**:
  - Added **16:9 Horizontal Backdrop Wall** view mode with density controls, responsive grid sizing, DPAD focus, and updated A-Z jump offsets.
  - Expanded real-metadata filter facets (**Resolution**, **Dynamic Range**, **Video Codec**, **Audio Specs**, **Match Status**, **Watch Status**, **Min Rating**, **Genre**, **Year**) with removable active filter chips and 1-tap Reset.
  - Added **Smart Collection Rule Builder** (create, edit, apply, delete) with persisted rules and quick-access pill strip.
  - Added **long-series episode range grid**, **federated local + Direct Mode search**, **6×6 TV DPAD Pinyin keyboard**, and **reduced-motion-aware shimmer loading skeletons** for Library and Media Detail pages.
- **Family Profiles & Parental Controls**:
  - Exposed end-to-end Family Profiles CRUD, active profile routing across Home/Continue Watching/Library, Kids Mode, max content rating ceilings, salted SHA-256 4-digit PIN protection (with target-profile PIN gate & Owner protection), TV-DPAD profile switcher, and Settings management card.
- **Trakt.tv Bidirectional Playback Progress & Continue Watching Actions**:
  - Added `Trakt.tv /sync/playback` bidirectional progress sync (startup/resume/periodic auto-sync + manual sync trigger with status feedback).
  - Added **Remove from Continue Watching** (`clear_watch_progress`, preserving watched state) and **Play from Start** quick actions across Home cards, multi-copy sheets, and context menus.
- **Opt-In Self-Signed TLS & Documentation**:
  - Added explicit opt-in **Self-Signed TLS Certificate (`allow_insecure_tls`, strictly off by default)** with a confirmation dialog when encountering TLS certificate errors in network and media server source dialogs.
  - Refreshed English and Simplified Chinese READMEs and added `docs/GITHUB_METADATA.md`.

### Fixed
- **Core Networking, Streaming & Disc Parsing**:
  - Fixed WebDAV Digest authentication nonce rotation (`stale=true` challenge refresh & retry).
  - Fixed HLS loopback proxy FIFO/EOF handling and BDMV playlist bounds checks.
- **Player & Platform Stability**:
  - Fixed TV Double-Back-to-Exit handling (`PopScope`), ASS kernel switch track preference persistence, Media3 `SimpleCache` teardown ordering and extensionless subtitle handling, Blu-ray disc menu auto-exit behavior, and thumbnail/memory cleanup.
  - Hardened SurfSave redirect handling, HLS parsing, cookie isolation, vault clear, and download cleanup.
  - Fixed compact desktop sidebar rail width transition overflow on `ActiveProfilePill` and guarded `AutoSyncController` / `LibrarySmartCollectionsNotifier` async lifecycles against disposed refs.

## [0.3.6] - 2026-12-26

- Fixed Blu-ray BD-J/HDMV disc menu OSD obstruction.
- Added NSFW SurfSave zero-rule web sniffer & downloader tab.
- Fixed macOS Metal EDR rendering.

## [0.3.5] - 2026-12-25

- Added Android Media3 hardware Dolby Vision / HDR engine and desktop `gpu-next` 10-bit HDR rendering.

## [0.3.4] - 2026-12-25

- Fixed Android Dolby Vision Profile 5 color mapping and HDR tone-mapping polish.

## [0.3.0] - 2026-12-24

- Pure Local/NAS Rust core, Jellyfin/Emby/Plex Direct Mode, AFR/SMTC, Tablet/Foldable Liquid Glass UX, smart metadata matching, Hansub subtitles, and modular official plugins.
