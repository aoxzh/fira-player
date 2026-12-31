# Changelog

All notable changes to **Fira Player (焰狮影院)** are documented in this file.

## [0.7.0] - 2026-12-31

### Infuse 8 Cinema Player, Downloads & Discovery Upgrades
- **Movie Post-Play Recommendation Summary Card & Visual Chapter Thumbnail Strip**: Added `MoviePostPlayOverlay` (Favorite, Mark Watched, and Similar Recommendations with async artwork, WCAG AA contrast, sensitive-vault isolation, and safe fallback to `PlayerEndOverlay` on episodic/locked/live EOF) alongside `PlayerChaptersStripSheet` with lazy thumbnail fetching and single-shot pending deduplication.
- **Series-Grouped Offline Downloads & Android Progress Notifications**: Grouped episodic offline downloads by series under collapsible `SeriesDownloadGroupCard` sections (expanded by default, preserving collapse state across sorting, with unknown-total indeterminate bars and multi-source section headers), paired with Android `FiraDownloadNotificationPlugin` (`fira_offline_downloads` channel, throttled/deduplicated ongoing progress, cold-start stale-alert suppression, and destroy cleanup).
- **Multi-Person Search & Discover Hero Spotlight**: Added end-to-end multi-person search backed by Rust SQLite (`PersonSearchItem`, OpenCC `norm_key`, `original_name`, literal `LIKE` escaping, exact > prefix > substring ranking, and full profile-restriction parity for Kids / `max_rating` / `blocked_source_ids` / non-NSFW) plus `DiscoverHeroSpotlight` carousel and 9 quick genre filter chips.

### `lekis-music` Tier 2 UI & Tier 3 Native Platform Parity
- **Resizable Split Panes, Adaptive Action Menu, Plugin Workbench & Diagnostics Reporter**: Ported `FiraPaneResizeHandle` (desktop split resizing in Settings and Media Detail), `FiraActionMenu` (adaptive pointer menu / mobile sheet), Plugin Live Tester / Rule Editor / SemVer Update Checker (with SSRF-hardened HTTPS catalog validation, manual redirects, and 2 MiB caps), `SettingsReveal` search highlight pulse, and `ReportProblem` redacted diagnostics + prefilled GitHub Issue URL + pure-Dart PKZIP bundle exporter.
- **Linux WebView Sniffer & Frameless CSD Chrome**: Added `desktop_webview_window` WebKitGTK sniffing on Linux (`libwebkit2gtk-4.1-dev` + `libsoup-3.0-dev` in CI/Release; Windows retains `webview_windows`) and frameless CSD window chrome with tiling-WM auto opt-out (`FIRA_NATIVE_TITLEBAR=1` / `FIRA_LINUX_CSD=0`), `.fira-hdr-transparent` Wayland HDR preservation, and WCAG AA close-button hover contrast.
- **Windows Taskbar Toolbar, Android LAN `MulticastLock`, Desktop Global Hotkeys & Mini-Mode**: Added in-process Windows `ITaskbarList3` thumbnail media toolbar (`TaskbarButtonCreated` recovery on `explorer.exe` restart, `ole32.lib`/`propsys.lib`) and dark caption sync, reference-counted Android `WifiManager.MulticastLock` (`FiraLanDiscoveryLockPlugin`), cross-platform desktop global hotkeys in `fira-bridge` (Win32 `windows-sys`, macOS Carbon `b"FIRA"`, Linux runtime `dlopen` X11 + gio portal, Android/iOS no-op stub, persisted `"desktop.global_hotkeys"`), and always-on-top `DesktopMiniModeController` with work-area clamping and dispose-safe restoration.

### FNTV 1.5.2 Cross-Session Persistent Disk Block Cache & Cellular Cap
- **Self-Validating 1 MiB `FPB1` Block Cache (`DiskBlockCache`)**: Upgraded `LoopbackStreamProxy` with a cross-session persistent disk block cache using `FPB1` headers and `ring` SHA-256 `hash64` verification, crash-safe atomic temp+rename (Windows retry + `.tmp` cleanup on `open()`), active playback window pinning (`[cursor-1..=cursor+5]` + head/tail edges), LRU eviction to a 95% watermark + ENOSPC emergency trim, `watch`-channel singleflight deduplication, bounded `bytes_stream()` HTTP reads, and disk-scoped cross-session cache keys (excluding HLS / live / `.strm` / `size == 0`).
- **Metered / Cellular Prefetch Cap & Live Storage Telemetry UI**: Added configurable cellular prefetch budgeting (default `50 MiB`, options `[0, 50, 250, 500, 1024, 2048] MB`) and capacity presets (`[1, 2, 5, 10, 20] GB`) with sliding open-ended `Range: bytes=0-` lookahead, pipeline clamping to 1 slot once capped without interrupting on-demand playback reads, Zero-FRB `playback:cache_*` RPCs, SQLite live sync, and upgraded `StorageCacheCard` + `FiraStorageOverviewBar` telemetry.

## [0.6.0] - 2026-12-31

### Shared Offline Web Video Sniffer & Download Queue Upgrades
- **Web Video Sniffer Extracted into General Offline Downloads**: Decoupled the embedded web video sniffer (`WebSnifferWorkspace`, `WebVideoSnifferEngine`, `WebHlsDownloader`, `WebVideoProber`, `WebSsrfGuard`, `WebSnifferWebViewBridge`) from the NSFW module into a shared `features/downloads/` subsystem with strict storage and privacy isolation (`fira_offline_web/` + `webdl:` + `offlineWebOriginCookieJarProvider` completely separated from `fira_nsfw_online/`, `surfsave:`, `nsfw_offline:`, and `nsfwOriginCookieJarProvider`), while preserving zero-regression compatibility shims for NSFW SurfSave.
- **Unified Tabbed Downloads & Queue Power-User UX**: Upgraded `DownloadsPage` with compact header tabs (`Queue`, `Web Sniffer`, and conditional `yt-download`), unified Library + Web + `yt-download` queue cards, live search (auto-shown at 8+ items or toggleable), multi-mode sorting (`Default`, `Title`, `Newest`, `Largest`), a `Failed` filter chip with live counts, confirmed delete dialogs, and context/overflow item actions (`Copy file path`, `Show in folder`, `Open with default app`, `Delete`).

### Optional Built-In `yt-download` (`yt-dlp`) Modular Plugin
- **Default-OFF Rust Backend & Zero-FRB JSON RPC (`YtDownloadHub`)**: Added `dev.fira.plugin.official-yt-download` (`plugins.official_yt_download_enabled`, strictly OFF by default and blocked/hidden on App Store builds) backed by a new Rust `yt_download` engine featuring SSRF-hardened URL validation, shell-free `yt-dlp` subprocess execution with `--` option terminators, `SHA2-256SUMS` (`ring::digest::SHA256`) verified official GitHub Release binary installation, `ffmpeg` auto-detection, live progress & post-process parsing, generation-guarded concurrent cancellation/retry, and atomic `tasks.json` persistence with full cleanup on app data reset.
- **Quality, Audio & Subtitle Picker + Graceful Mobile Fallback**: Added `YtDownloadPanel` and `YtDownloadConfigSheet` with URL probing, curated quality/audio presets (with `ffmpeg`-aware format fallback), expandable all-formats inspection, multi-language subtitle selection & embed toggle, 1-click desktop binary management, and graceful mobile sandbox fallback handing the URL straight into **Open in Web Sniffer**.

### FNTV & Infuse Cinema UI/UX Elevation
- **Live Poster Card Customizer, Clean Poster Wall & Hover Quick-Play**: Added `PosterCardAppearanceCard` in Settings → Appearance with live preview and persisted toggles for rating badge, watched indicator, format tags, and subtitle metadata (strictly enforcing `<= 2` corner badges), alongside a clean 16:9 `BackdropWallCard` and clickable desktop hover quick-play.
- **Home Hero Elevation & Continue Watching Remaining Time**: Added `ClearLogo` hero titles, `HomeHeroResumeProgressStrip`, 1-tap Hero quick-favorite CTA, smooth animated indicator pills, desktop Continue Watching hover Quick Info, and 4-locale remaining playback time formatting (`en`, `zh`, `zh_Hant`, `ja`).
- **Media Detail Rich NFO Metadata, Pre-Play Track Picker Sheets & Portrait Cast Shelf**: Surfaced NFO `contentRating`, `tagline`, `studios`, `setName`, `premiered`, and `tags` (even when plot overview is empty), upgraded multi-track selection (`3+` tracks) to structured `showPreplayAudioPickerSheet` / `showPreplaySubtitlePickerSheet` / unified track picker sheets, introduced a 72dp circular portrait Cast shelf (`MediaDetailPortraitCastShelf`), switched detail/person navigation to `FiraCinemaPageRoute`, and added Player OSD active speed accent highlighting plus prev/next chapter chevrons.

### Sister-Project `lekis-music` UI Kit, Stability & Accessibility Upgrades
- **100% Windows AXTree Crash-Safe `FiraSlider` & Platform Polish**: Migrated all 32/32 `Slider` call sites across the app to `FiraSlider` (guarded by `semantics_tree_test.dart`) with `SliderOverlayHost` AXTree mirror protection; added CJK-aware `FiraSystemFonts`, Android 14+ predictive-back `FiraPageTransitionsBuilder`, and fixed Warm Ivory Light-Mode accent contrast (`#B83E00`, WCAG AA `>= 4.5:1` across Light/Dark/OLED).
- **Zero-Dep Release Notes Markdown, Visual Storage Bar & Motion Primitives**: Added `ReleaseNotesMarkdown` for GitHub release dialogs, `FiraStorageOverviewBar` with 1-tap **Clear All Caches** in Settings, and ported `FiraMarqueeText`, `FiraLoadingSwitcher`, `FiraListMotion` (`FiraListRowCollapse`), and `showFiraProgressPanel`.

## [0.5.10] - 2026-12-30

### Seamless Windows Auto-HDR Switching
- **Windows `auto` Kernel Routing for HDR10 / HLG / All Dolby Vision Profiles**: Extended `FiraPlaybackBackendResolver` and `playback_backend_escalation.dart` so Windows `auto` mode automatically routes any HDR10, HLG, or Dolby Vision stream (not only Profile 5) to the native D3D11 `vo=gpu-next` HDR surface (`pcNativeHdrMpv`) whenever Windows HDR is active or `autoWindowsHdr` is enabled on an HDR-capable monitor, while keeping SDR streams on `libmpvTexture`; enabled post-open Windows HDR/DV auto-escalation for untagged streams with stream-scoped liveness guards that prevent rollback during live kernel escalation.
- **Post-Open Attachment & D3D11 Swapchain Synchronization**: Updated `PcNativeHdrSurfaceController.ensureEnabledForHdrPlayback()` to keep `_attachment` (`hdrDisplayActive`, `sdrWhiteNits`, `maxLuminanceNits`), `_hdrOutputVerified`, telemetry badges, HDR subtitle luminance, and D3D11 swapchain properties (`d3d11-output-csp=auto`, `target-colorspace-hint=yes`, respecting Reinhard `hdrEnabled: false`) synchronized when Windows HDR activates after initial surface attach.
- **Same-Session HDR ↔ SDR Switching & Re-Toggle Reliability**: Added ownership-safe `restoreForSdrPlayback()` so switching from HDR to SDR episodes, routes, Blu-ray playlists, or transcoded SDR quality presets within the same session automatically restores Windows HDR back to OFF (only when enabled by FirePlayer), serializes native surface teardown ahead of `pushReplacement`, and cleanly re-enables/re-escalates when switching back to HDR or toggling `autoWindowsHdr` OFF → ON in Settings.

### 4K HDR Playback Memory Optimization
- **Bounded Demuxer Cache, Low-Disk Guard, D3D11 Zero-Copy & Thread Caps**: Tightened desktop RAM demuxer defaults (`128 MiB` forward / `42 MiB` back / `30s` readahead, aligned Max Hardware Quality thresholds across Settings and player drawers, and capped `PlayerConfiguration.bufferSize` startup allocation at `128 MiB`); capped disk-cache demuxer ceilings (`384/128 MiB`, `60s` desktop; `256/64 MiB`, `60s` Android; disabled on low-RAM tiers) with Win32 `GetDiskFreeSpaceExW` / POSIX `df` free-space (`>= 2 GiB`) and writability guards so full disks cleanly fall back to bounded RAM caching; enabled `d3d11va-zero-copy=yes` on Windows D3D11 (`auto`/`gpuDirect`) and bounded `vd-lavc-threads` (`8` desktop / `6` Android / `4` low-RAM) to prevent software-fallback 4K DPB spikes.
- **Idle Teardown for Live Seekbar Thumbnail Worker**: Updated `LiveThumbnailPreviewController` and `MpvLiveThumbnailExtractor` to automatically tear down the isolated background software-decoding `libmpv` worker Isolate after `20s` of scrub inactivity while preserving its lightweight BMP LRU cache (default `32` entries) and transparently reopening on the next uncached hover, paired with `vd-lavc-threads=1`, `demuxer-max-back-bytes=0`, and exception/non-releasable extractor guards.
- **Desktop `ImageCache` Cap Fix & Playback-Entry Eviction**: Prevented `FiraDeviceProfileClient.applyImageCacheBudget()` from overwriting desktop `FiraMemoryBudget` (`44 MiB / 180 entries`) back up to `150 MiB / 500 entries` on startup, and invoked `FiraMemoryBudget.trimForVideoPlayback()` when entering `VideoPlayerPage` to evict background poster wall bitmaps during 4K playback.

## [0.5.9] - 2026-12-30

### Playback Architecture Convergence, Media3 Lifecycle & Surface Coordination
- **Playback Session & Unified Backend Contract**: Added `PlaybackSession` / `PlaybackSessionController` with monotonic generation guards across open, reopen, kernel handoff, quality switch, episode switch, direct-link refresh, and recovery; introduced a unified `PlaybackBackend` contract (`LibmpvPlaybackBackend`, `Media3PlaybackBackend`, `PlaybackBackendCoordinator`); bound `ExternalSubtitleRegistry` to the `libmpv` `Player` instance lifecycle so kernel switches never skip `sub-add`.
- **Media3 Explicit Lifecycle, Selection Confirmation & Unified Android Surface Coordinator**: Replaced silent track-selection returns with structured `SelectionResult` (`selected` / `track_not_found` / `unsupported` / `backend_rejected`) plus confirmation events; added explicit `Media3BackendLifecycleState` (`created` → `opening` → `prepared` → `first_frame` → `playing` / `failed` / `disposing`) so readiness waits for first frame; introduced `StableTrackIdentity` deterministic matching (index strictly last fallback) and `FiraVideoSurfaceCoordinator` (decomposing `MainActivity.kt` and `FiraMedia3Controller.kt`).
- **Player Lifecycle & Track Restore Polish**: Fixed dual-kernel handoff race conditions, audio/subtitle track restore across switches, and desktop tray/deep-link edge cases.

### Full Dolby Vision Profile 5 Pipeline, Granular Capability Verification & MIT `libdovi 3.5.0`
- **Android LGPL `libmpv` + `libdovi 3.5.0` (MIT) & Manifest v2 Build Gate**: Upgraded the Android LGPL `libmpv` build pipeline (NDK r30 / Meson 1.7.0) to cross-compile `libdovi 3.5.0` (`quietvoid/dovi_tool`, MIT) via `cargo-c` into `libplacebo` for real frame-level Dolby Vision Profile 5 RPU reshaping (`pl_hdr_metadata_from_dovi_rpu` / `pl_shader_dovi_reshape`), backed by a cryptographically verified `fira-dovi-capability-manifest.json` (Manifest v2) bundled into the APK/AAB and enforced by `tools/probe-libmpv-dovi.py` (with ELF, PE, and Mach-O `_`-prefixed symbol support) and strict LGPL redline checks.
- **Honest Granular DoVi Capability, 3-Tier Routing & Android P5 Gate**: Split DoVi capability verification into 8 granular build/runtime/output fields (`build_supports_dovi`, `build_has_libdovi_symbols`, `rpu_parser_available`, `rpu_runtime_parsed`, `rpu_applied`, `reshaping_verified`, `pixel_output_verified`, `hdr_output_verified`); refined 3-tier HDR/Dolby Vision routing across `PlaybackBackendResolver`, `MpvDoviBuildCapability`, and `DoviP5MpvApplier` (Tier 3 verified hardware DV Media3 SurfaceView, Tier 2 native HDR10 `libmpv` surfaces, Tier 1 RPU-reshaped `libmpv`), gating Android DoVi P5 → `androidMpvHdr10` routing on `hasBuildTimeLibdoviPath`; distinguished `DoviP5MitigationTier` (platform native vs `libplacebo` + `libdovi` vs experimental static IPT-PQ-C2 shader) across applier, logs, Profile/Output Path badges, and the self-check wizard, with automatic rollback of temporary mpv properties on teardown/track-switch.
- **Built-In Synthetic Dolby Vision Profile 5 + RPU Self-Check Wizard**: Added an interactive Settings → Playback Engine diagnostic wizard shipping a 15.5 KiB synthetic Dolby Vision Profile 5 + RPU color card clip (`assets/diagnostics/dovi_p5_color_card.mp4`, generated with MIT `dolby_vision` + BSD `kvazaar` via `tools/dovi-p5-card-gen/`). Probes real device capabilities, renders live color swatches against verified reference targets, evaluates a 7-verdict diagnostic matrix with 1-tap remediation actions, exports privacy-clean JSON reports, and ships full 5-locale l10n (`en`, `zh`, `zh_Hant`, `zh_TW`, `ja`).

### Cross-Platform Tier 2 Native HDR10 Surfaces (Android, Windows, macOS & Linux)
- **Android & Windows Native HDR10 Surfaces**: Hardened `FiraMpvHdrSurfaceController` (`SurfaceView` `wid` surface lifecycle & HDR10/EDR reporting), `FiraMedia3Controller`, `FiraDisplayCapabilityProbe`, and Windows Win32 D3D11 `hdr_surface_controller` / `WindowsHdrChromeSync` (synchronized Flutter overlay chrome, multi-monitor Auto-HDR restore, and teardown guards).
- **macOS EDR 16-Bit Float `CAOpenGLLayer` (`MacosHdrSurfaceController.swift`)**: Added native Tier 2 HDR10 output on macOS using an IINA-aligned 16-bit float `CAOpenGLLayer` with `wantsExtendedDynamicRangeContent = true`, `NSScreen.maximumExtendedDynamicRangeColorComponentValue` monitoring, and `mpv_render_context` OpenGL rendering.
- **Linux Wayland `wp_color_management_v1` HDR10 (`wayland_hdr_surface_controller.cc`)**: Added native Tier 2 HDR10 output on Linux Wayland compositors supporting `wp_color_management_v1` (`BT.2020` + `ST2084_PQ` image description) via 10-bit/FP16 `wl_egl_window` + subsurface attachment + `mpv_render_context`.

### Rust Core Modularization, Container DV Probe, VFS Failover & Direct Mode
- **Direct Mode `PlaybackDeliveryContext`, Configurable VFS Failover & Rust Core Modularization**: Preserved `PlaybackDeliveryContext` (`deliveryMode`, `playSessionId`, `mediaSourceId`, `canTranscode`) through `FiraDirectPlaybackSession.toPlaybackTarget()` and `PlayerQualityController` without relying on URI guessing; separated `FailoverErrorClass` (`NotFound` vs `Unreachable`) with configurable `FailoverPolicy` (`for_scan()` vs `for_playback()`); added centralized typed `rpc_registry.rs`; modularized `fira-core/src/lib.rs`, `stream_proxy/`, and `fira-bridge/src/api/` while keeping all 340 FRB symbols 100% compatible.
- **Pure-Rust Container DV Probing & Migration 19 Backfill**: Extended `fira-media-probe` (MP4/MOV `dvcC`/`dvvC`/`dvwC` boxes, MKV/Matroska `BlockAdditionalMapping`, and MPEG-TS descriptors), SQLite Migration 19 (`dv_profile`, `dv_bl_compat_id`), and `fira-scanner` incremental backfill for pre-v0.5.9 library entries while preserving full profile-level ACL and NSFW isolation across `fira-library` and `fira-core`.
- **Stream Proxy & Blu-ray Hardening**: Improved `fira-core` loopback Range proxy concurrency, error recovery, and Blu-ray title/stream resolution reliability.

### Build & CI Consolidation
- **Modular Android LGPL `libmpv` Pipeline & Reusable Workflows**: Modularized `tools/build-android-lgpl-mpv.sh` into focused `tools/android-mpv/*.sh` stages and consolidated duplicated Android LGPL `libmpv` CI & release steps into `.github/workflows/reusable-android-lgpl-mpv.yml` + `tools/android-mpv/verify-apk-bundle.sh`, alongside `release.yml` atomic Android `libmpv` input/var resolution, `app/android/app/build.gradle.kts` explicit manifest path validation, and updated JDK 21 Android build documentation.

## [0.5.8] - 2026-12-29

### Linux & macOS Desktop Feature Parity
- **Cross-Platform System Tray & Close-to-Tray**: Extended System Tray & Close-to-Tray support across Windows, macOS, and Linux with startup preference hydration, unified `960x620` desktop minimum window size, and native macOS Dock icon reopen handling.
- **Native macOS & Linux Playback Wakelock**: Added native macOS IOKit (`IOPMAssertionCreateWithName`) and Linux GDBus (`org.freedesktop.ScreenSaver` / `org.gnome.SessionManager`) playback wakelock implementations so screens stay awake reliably during playback.
- **macOS `WKWebView` Integration & Offscreen Kazumi Sniffer**: Enabled `webview_flutter_wkwebview` on macOS for Online Anime / NSFW Cloudflare verification and SurfSave browsing, paired with a native macOS offscreen `WKWebView` Kazumi stream sniffer.
- **Linux X11 XRandR AFR & `fira://` Deep Links**: Implemented Linux X11 XRandR Automatic Frame Rate (AFR) switching with clean Wayland fallback, added Linux `fira://` deep-link MethodChannel delivery and `.desktop` `MimeType=x-scheme-handler/fira;`, and added CI Linux/macOS native build verification jobs.

### Windows Automatic System HDR Activation
- **Win32 CCD DisplayConfig Per-Monitor Auto-HDR**: Implemented opt-in (`autoWindowsHdr`) automatic Windows HDR activation via Win32 CCD `DisplayConfig` per-monitor query, toggle, and guaranteed exit/teardown restore — supporting Win11 24H2 `DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO_2` / `SET_HDR_STATE` (separating HDR from Automatic Color Management) with automatic Windows 10 fallback.
- **Subtitle Luminance & SDR Colorspace Safety**: Added `SDR_WHITE_LEVEL`-aware subtitle luminance scaling during HDR playback and enforced a safe `target-colorspace-hint=no` guard for SDR playback so SDR titles never trigger unintended HDR output.

### High-Speed Multi-Source Scraping, Artwork Coverage & Privacy/ACL
- **6-Slot Artwork Pipeline & Single-Round-Trip TMDB Scraper**: Expanded `ArtworkKind` to 6 slots with lossy JPEG Q84 photographic caching and lossless alpha `ClearLogo` preservation; consolidated TMDB detail fetching into a single round trip with Bayesian slot-specific language ranking, China domain failover (`api.tmdb.org` / `media.themoviedb.org`), pooled HTTP clients, and an actor avatar proxy fix.
- **Multi-Provider Enrichment & Explicit Filename ID Tags**: Added optional BYOK providers for Fanart.tv v3, TheTVDB v4, and OMDb alongside a zero-key Wikidata provider, and added explicit filename ID tag recognition (`{tmdb-...}`, `{imdb-...}`, `{tvdb-...}`, `{bgm-...}`) plus a library `recognition_status` filter and `0.5x..1.5x` aspect-safe poster rendering.
- **Profile Source ACL, Kids Mode Persistence & NSFW Zero-Leakage**: Added SQLite Migration 18 per-profile `blocked_source_ids` Source ACL, persisted TMDB `adult` and `content_rating` fields for Kids Mode enforcement, and guaranteed NSFW playback zero-leakage across Windows SMTC, macOS Now Playing, Linux MPRIS2, Android MediaSession, and external scrobblers.

### Player Stability
- **Explicit Backend Handoff Auto-Play Resolution**: Retained explicit `resolveBackendSwitchAutoPlay` call in native backend handoff (`f4f984e`) for predictable play/pause continuity across dual-kernel switches.

## [0.5.7] - 2026-12-29

### Rust Core, Subtitles, Family Profiles, Blu-ray & LAN Sync
- **Unified Strict Sidecar Subtitle Matching**: Replaced prefix `starts_with` matching in `fira-scanner` directory and single-file sidecar scans with a canonical delimiter-aware matcher (`sidecar_subtitle_matches_stem` / `sidecar_subtitle_matches_video`) shared across `fira-scanner`, `fira-core` live playback discovery, and `fira-node` local subtitle discovery. Enforces exact-stem or standard delimiter boundaries (`.`, `_`, `-`, space, `(`, `[`), case-insensitive matching, and longest-stem sibling disambiguation so `Movie2.srt`, `MovieExtra.srt`, and `Movie.2024.zh.srt` never bleed into `Movie.mkv`; fixed `detect_subtitle_language` compound BCP-47 tag parsing (`zh-Hans`, `zh-CN`, `zh-Hant`, `zh-TW`) and case-insensitive prefix stripping.
- **Consistent Family Profile Enforcement Across Person, Versions & Blu-ray Entrypoints**: Added `list_item_versions_for_profile` and `select_best_version_for_profile` in `fira-library` and wired active/explicit profile gating into `fira-core` (`list_item_versions`, `select_best_version`, `resolve_playback_for_file_and_profile`, offline download target resolution) and `fira-node` (`GET /api/v1/people/{id}` via `X-Fira-Profile` → `get_person_detail_for_profile`, and `GET /api/v1/items/{id}/versions`).
- **Blu-ray Playback Family Profile Context Preservation**: Added `resolve_playback_for_bluray_title_for_profile` and shared `resolve_bluray_playback_with_detail` so BDMV main-feature playback, title switching, and multi-version selection all retain active/requested family profile restrictions and per-profile resume progress.
- **Cross-Platform LAN Sync & SSDP UDP Port Sharing**: Added `SO_REUSEPORT` alongside `SO_REUSEADDR` on Unix/macOS in `lan_sync::bind_udp_reuse` and `dlna_receiver::bind_ssdp_socket` (fixing macOS UDP port-sharing failure in `udp_reuse_bind_allows_port_sharing_and_status_surfaces_warning`), clarified ephemeral fallback-port warnings with outbound-beacon discovery verification, and surfaced `LanSyncStatus.warning` as a dedicated warning banner in `LanSyncCard`.

### Companion Server (`fira-node`) & Player Backend Hardening
- **`fira-node` Proxy Stream MIME Fallback**: Fixed `content_type_for_video_path` and added `content_type_for_video_ext` / `content_type_for_playback_target` to resolve bare container strings (`mkv`, `mp4`, `m2ts`, `webm`, `mov`, ffprobe multi-format names) and URI extensions; updated loopback proxy relay to fall back cleanly to inferred `video/*` MIME types whenever an upstream Range response omits `Content-Type` or sends generic `application/octet-stream`.
- **Android Dual-Kernel (`libmpv` ↔ `Media3`) Handoff & Teardown Guards**: Added `FiraKernelHandoffPlan` and `matchAudioTrackAfterKernelSwitch` to preserve explicit "Subtitles Off" (`SubtitleTrack.no()`), external subtitle URIs, active embedded subtitle/audio tracks, and paused state across live `libmpv` ↔ `Media3` transitions and fallbacks; guarded position, error, completion, and live-progress listeners against stale Media3 instances, active kernel handoffs, and episode replacements.
- **Documentation Accuracy**: Refined Blu-ray menu wording in `README.md`, `README.zh-CN.md`, `llms.txt`, and `website/index.html` to accurately reflect `libbluray`-based HDMV/BD-J implementation scope.

## [0.5.6] - 2026-12-29

### Rust Core, Media Servers, VFS, Security & Cast
- **Media Server Direct Mode, Proxy Isolation & Transcode Cleanup**: Split `LoopbackStreamProxy` into stream `tokens` (64 cap) and `image_tokens` (4096 LRU cap, `/img/{token}/{*filename}`); passed `allow_insecure_tls` directly in `direct_mode.rs` eliminating N+1 SQLite `get_source` lookups; wired indexed watched, season-watched, and favorite sync-back (`fira-bridge::set_favorite`) to Jellyfin/Emby and Plex; preserved and proxied Plex external subtitles on indexed scan and playback; tracked Jellyfin/Emby transcode sessions (`PlaySessionId`, `POST /Sessions/Playing`, `X-Emby-Authorization`, `DELETE /Videos/ActiveEncodings` via `__fira_cmd__:playback:stop_session`) on stop and quality renegotiation.
- **VFS Protocols, Shared SSRF Protection & Plugin Sandbox Hardening**: Rejected unverified `PublicKeyOrCertificate::Certificate` in `sftp.rs`; fixed `nfs.rs::write_all` short-write advancement; fixed `openlist.rs` pagination when `total` is `0`/`None`; added RFC 7616 SHA-256 / SHA-512-256 WebDAV Digest auth, 2xx `<propstat>` gating, and nested `<href>` guards in `webdav.rs`; added shared `ssrf.rs` outbound and manual-redirect validation across plugins, NSFW plugin, Kazumi, DLNA Receiver `SetAVTransportURI`, and Fira Connect media relay; enforced `DistributionChannel::AppStore` gating in `nsfw_plugin.rs`; improved DLNA LAN IPv4 selection (`SO_REUSEADDR` SSDP bind and `/device.xml` fallback); added outer `tokio::time::timeout` and binary-safe `host.http.bytes()` in `JsRuntime`.
- **Offline Downloads, Cooperative Cancellation, Diagnostics, NFO, Trickplay, Scrobblers & Cast**: Added cooperative scan/enrich cancellation (`__fira_cmd__:scan:cancel`, `__fira_cmd__:enrich:cancel`) and structured source diagnostics (`__fira_query__:source:diagnose:<json>`); forced DirectPlay and rejected `.m3u8` (including `.strm` → `.m3u8`) in offline downloads with boot-time `reconcile_interrupted_downloads()`, `Semaphore(2)` concurrency bounds, and `auto_clean_watched_downloads()`; added `profile.active_id`, `network.`, `offline.`, and `lan_sync.` to local-only sync prefixes and eliminated N+1 SQLite in `lan_sync.rs`; updated NFO export for flat-directory `<stem>-poster.jpg`/`<stem>-fanart.jpg`, `season.nfo`, and local cache path stripping; added Direct-Mode Jellyfin 10.9+ and local/VFS `.trickplay/` lookup (`__fira_query__:trickplay:direct:<json>`) with cached BIF handles, lazy chapter intro detection, Bangumi watching / Simkl history sync RPCs (`__fira_query__:scrobbler:bangumi_watching`, `__fira_cmd__:scrobbler:simkl_sync`) with cached Bangumi episode ID resolution, external ID lookup (`__fira_query__:media:external_ids:<id>`), Chromecast/DLNA cast subtitle tracks + 5s `PING`/`PONG` heartbeat, and Fira Connect direct-URI handoff (`__fira_cmd__:connect:play_direct`).

### Companion Server (`fira-node`) & Native Platform Runners
- **`fira-node` HLS Auth, Transcode Reliability, Security & Companion APIs**: Added constant-time, session-scoped signed HLS tokens strictly bound to read-only `GET/HEAD /api/v1/transcode/{session_id}/*` with rewritten `master.m3u8`/`index.m3u8` `?token=` propagation; hardened FFmpeg transcode startup (5s `index.m3u8` readiness poll, bounded 8 KiB async stderr drain, automatic HW→SW fallback, zombie session reaping, NVENC `-pix_fmt yuv420p`, optional `fmp4` mode, and `Drop`-safe proxy token release); added zero-CDN WebUI HLS playback (`/web/vendor/hls.min.js` + built-in MSE fMP4 fallback) with accurate HLS start-offset progress reporting; added per-IP sliding-window PIN rate limiting (`429` + `Retry-After`), 32 MiB bounded `sync_hub` zstd decode, SyncPlay room/participant caps and host-only guards, loopback-relayed remote direct streaming, and profile-guarded item, subtitle, artwork, and `trickplay.bif` endpoints.
- **Android, macOS, Windows & Linux Native Runners**: Wired Android external player intent launcher (`fira_player/external_player` with scheme allowlist, `FileProvider`, and `ClipData` subtitle grants), `fira://` deep links (`dev.fira.player/deep_link`), off-UI-thread `content://` sidecar copy, clean channel teardown, and Media3 runtime passthrough / 5.1–7.1 surround `DynamicsProcessing` channel preservation; added macOS `com.apple.security.network.client` debug entitlement and decoupled file-drop from deep-link delivery; fixed Windows SMTC partial-update metadata clobbering, added SSRF-guarded SMTC thumbnails, DPI-scaled minimum window size, and corrected window title to `Fira Player`; implemented Linux MPRIS2 `Seeked` signal emission, interpolated `Position`, real `Volume`/`CanSeek`, and real `Quit` handling.

### Player Engine, Audio EQ, Cast, Trickplay & SyncPlay
- **MPV Pitch/Passthrough Fix & 5-Band Audio Equalizer**: Fixed `MpvProControls.composeMpvAudioFilter()` to omit `scaletempo2` when `audioPitchCorrection == false` and return `af: ''` whenever HDMI/eARC passthrough is active (skipping software DSP/EQ/channel-pan so bitstream output stays intact), with a 4-locale passthrough DSP notice pill; added a persisted 5-band Audio Equalizer (`60Hz` / `230Hz` / `910Hz` / `3.6kHz` / `14kHz`, `-12..+12 dB`) with 5 presets (`Flat`, `Cinema`, `Dialogue`, `Music`, `Bass Boost`) and live drawer UI.
- **Direct Connect Handoff, Sidecar Save, Trickplay, SyncPlay & Auto-Clean**: Wired Fira Connect direct-URI handoff (`connectPlayDirect`) for Direct-Mode items in `CastDeviceSheet`; wired online subtitle sidecar persistence (`saveSubtitleSidecar`) with 4-locale sidecar-vs-cache toast feedback; forwarded HTTP headers into trickplay preview bubbles and sprite crops, refreshed live thumbnail controllers on quality preset changes, added Direct-Mode trickplay lookup, and rendered compact preview bubbles during mobile horizontal swipe-to-seek; persisted SyncPlay server URLs with copy-room toast and bounded exponential-backoff auto-reconnect; triggered automatic watched-download cleanup upon playback completion or crossing the 92% threshold; removed static global `PlayerDrawerSkipMarkBinding.active` in favor of explicit callbacks and modularized player drawer tabs.

### Flutter App UX, Downloads, Diagnostics, Scrobblers & 5-Locale L10n
- **Downloads L10n Fix & Bulk Queue Controls**: Replaced the mismatched subtitle-off string in the Auto-Download dropdown and binary `isZh` ternaries with dedicated 5-locale ARB keys (`1,566` keys at 100% parity across `en`, `zh`, `zh_Hant`, `zh_TW`, `ja`), added bulk queue controls (**Pause All**, **Resume All**, **Retry Failed**, **Clear Completed**), and converted `DownloadsPage` to an overflow-free `CustomScrollView`.
- **Scan/Enrich Cancel, Source Diagnostics, Metadata NFO & Scrobblers**: Added in-progress Cancel buttons and failed-state Retry / View Error actions on task progress banners and active scanning source cards; upgraded connection testing and added saved-source **Diagnose** modals showing latency, stage, entry count, writability, server info, and TLS/auth details; prefilled TMDB / IMDb / Bangumi IDs in `EditMetadataDialog` with optional **Write `.nfo` file on save**; added Bangumi **Sync Watching** and Simkl **Sync History** actions; wired `FiraPerfTelemetry` first-screen load timing into `LibraryPage` and `CrashDiagnosticsSheet`, deduplicated storage maintenance actions, migrated anime source diagnostics to 4-locale `FiraLocaleText`, and modularized oversized feature files.

## [0.5.5] - 2026-12-29

### Rust Core, VFS, P95 Performance & Security Hardening
- **SQLite First-Screen, Playback Startup & Seek Recovery P95 Acceleration**: Added SQLite Migration 17 deterministic partial sort indexes (`WHERE is_nsfw = 0 AND parent_id IS NULL`) eliminating `TEMP B-TREE FOR ORDER BY`, SQL `LIMIT`/`OFFSET` pushdown, batched `populate_episode_counts`, skipped unfiltered `overlay_json` reads, and `prepare_cached` hot statements; fused 8 sequential `spawn_blocking` hops in `resolve_playback*` into `load_playback_resolution_bundle`, direct-PK `get_source`, single-hop `get_active_profile` / local sidecar subtitle `read_dir` / `LocalVfs::read_range`; replaced eager VFS chunk plans with O(1)-memory `VfsChunkIter` and added a zero-spawn synchronous `try_serve_cached_range` fast path for cached ranges `<= 2 MiB`.
- **OpenList / Local VFS & OfflineHub Concurrency Hardening**: Replaced unbounded `200 OK` fallback reads in `OpenListVfs` with capped streaming (`read_openlist_body_capped`), rejected `/`/`\`/`\0` traversal entry names in `list_entries`, errored on inverted ranges, refreshed direct links on `410 Gone`, bounded `direct_cache` eviction, and tuned HTTP keep-alive pooling; switched `LocalVfs` atomic temp writes to unique `<name>.<pid>.<seq>.fira-tmp` with watcher filtering and stripped `.`/`..` segments in `join_local_path`; added monotonic `generation: u64` guards in `OfflineHub` preventing stale download tasks from evicting restarted downloads.
- **StreamProxy, DLNA, Artwork, Secret Redaction & `fira-node` Parental Gate**: Blocked non-`http(s)` URI schemes in HLS manifest rewriting, stripped sensitive auth headers on cross-origin HLS segment fetches, and clamped `Direct` VFS reads; hardened DLNA Receiver SOAP parsing (256 KiB cap, overflow-safe `parse_hms_ms`, sanitized XML response tags); streamed `fira-enrich` artwork downloads with `http(s)` + size caps; redacted credentials in `Debug` impls (`JellyfinClient`, `PlexClient`, `HttpSyncChannel` + `without_url()`) with pooled HTTP clients; eliminated the remaining 4 non-test `.expect()` calls in `fira-scanner`; enforced `X-Fira-Profile` parental controls on `fira-node` `/stream`, `/genres`, and `/transcode/sessions` with `ReaderStream` HLS streaming and error-path proxy token cleanup.

### Player Engine, 60fps Fluidity & OSD Ergonomics
- **Playback Lifecycle, Backend State Preservation & SyncPlay/Cast Safety**: Added `_teardown.isDisposed` guards across `_backend*` actions and preserved playback speed, volume, A-V delays, audio enhancement, shaders, dual-subtitle state, hwdec watcher, external subtitle pre-registration, and video zoom across live Android Media3 ↔ `libmpv` backend switches (`video_player_page_backend_sync.dart`); prevented OSD hover & desktop cursor auto-hide from sticking after lock/Esc/PiP/disc menu; cancelled active long-press speed boost and trackpad scrub debounce when gestures are locked/disabled; unified `_commitUserSeek` and buffering-aware play/pause toggle parity (`resolvePlayStateAfterToggle`) across OSD, keyboard, double-tap, and tabletop controls to keep SyncPlay & SMTC/MediaSession in sync; added disposal & race guards to `SyncPlayClient` and `CastDeviceSheet`.
- **60fps Playback Rendering & Zero-Rebuild Zoom/OSD**: Introduced bounded LRU `DanmakuTextPainterCache` (160 entries with deterministic `.dispose()`), offstaged hidden `OsdAnimatedChrome` after fade-out to remove hidden `BackdropFilter` GPU cost, wired `zoomScaleVN` into both `VideoPlayerAuxOverlays` and `VideoPlayerGestureLayer` to eliminate 60Hz full-page rebuilds during pinch/pan/Ctrl+wheel zoom, cached `ChapterSeekbarTrack` listenables, stabilized transient feedback pill keys to prevent double-blur flashing, and added `RepaintBoundary` isolation across HUD/seekbar/volume/badge overlays.
- **Liquid Glass OSD & Accessible Touch Targets**: Upgraded error recovery, playback end, screen unlock, and buffering overlays to high-contrast Liquid Glass surfaces honoring `disableAnimations`, added dynamic volume/boost tint icons in `OsdDesktopVolumeRow`, and enforced `>=44–48dp` touch targets across OSD buttons, unlock pill, skip capsule, stats HUD close button, and drawer stepper controls.

### Cinema UI Aesthetics, Fluidity, Profile Safety & 5-Locale L10n
- **CommandPalette, Family Profile & Library/Search Resilience**: Fixed post-`pop()` disposed-`WidgetRef` crashes in `CommandPalette` (`dispatchFiraDeepLinkInContainer`, nullable `WidgetRef?` in `showProfileSwitcherSheet`), enforced `classifySearchProfileScope` in CommandPalette search so Kids/max-rating profiles cannot bypass parental controls, and invalidated profile providers prior to library invalidation on profile switch; fixed `LibraryMediaScrollView` multi-attach assertions, preserved previous items during Riverpod 3 `AsyncLoading(isRefreshing: true)` refreshes, invalidated errored pagination pages on retry, added explicit Retry CTAs on Library/Search errors, fixed TV rail mid-animation `RenderFlex` overflow, and aligned `DiscoverPage`/`PodcastsPage` mobile bottom clearance.
- **Light/Dark/OLED Contrast, Accessible Cards & 60fps UI Rendering**: Fixed Search bar focused tint blending, added zero-overhead `FiraCinemaOverlayBadge` eliminating Light-Mode artwork badge halos, adopted theme-aware `colors.flameGold`, melted `MediaDetailHero` vignettes into `#000000` OLED `scaffoldBg`, fixed Dark/OLED shimmer highlight contrast, and upgraded episode watched toggles (`>=48dp` touch / `>=36dp` desktop) with reserved grid footer height; isolated TV spotlight, Settings scroll category, and `HomeHorizontalShelf` paddles via `ValueNotifier`s, added `RepaintBoundary` & bounded `cacheWidth` + `gaplessPlayback` across uncached artwork surfaces, fixed Japanese CN leakage in `discover_page.dart`, and synced `homeRemovedFromContinueWatching` across all 5 locales (1,530 keys, 100% parity).

## [0.5.4] - 2026-12-28

### Core Engine, VFS, Scanner & Sync Hardening
- **Artwork-Only Incremental Scan & Sync Outbox Cleanup**: Hashed directory, video, and single-file sidecar artwork (`emby_metadata_images`, `extrafanart`/`backdrops`, and 3-level ancestor artwork) into NFO fingerprints (`NFO_METADATA_PARSER_VERSION = 3`); excluded `scanner.*` local settings from sync outbox replication and deleted `scanner.nfo_fingerprints.<id>` on source removal.
- **Manual Metadata Override Protection**: Persisted `manual_overwrite` and `manual_fields` in `overlay_json` with sync replication, treated explicit empty `original_title` as clear-to-`None`, and preserved manually edited/cleared fields across incremental rescans and auto-enrichment.
- **Local Actor Thumbs, `.actors/` & Media Overlay Query**: Resolved local and remote VFS `<actor><thumb>` paths and `.actors/<Name_With_Underscores>.*` via `ArtworkCache` (dropping unresolvable paths), and added active-profile-gated `__fira_query__:media:overlay:<item_id>` JSON queries for rich local metadata.
- **NAS / VFS Resilience & Rescan Error Reporting**: Added 30s `NFS_OP_TIMEOUT` with `fh_cache` eviction and single reconnect retry in `NfsVfs`; wired `allow_insecure_tls` and 30s read timeouts into `OpenListVfs`; persisted SFTP `ssh_known_hosts` under `data_dir`; and reported per-source `failed_sources`/`errors` in `RescanAllReport`.
- **Series Playback Selection & Multi-Season Bangumi UIDs**: Unified `pick_series_playback_episode` across cached and uncached resolvers to filter `Episode` items and prioritize regular seasons (in-progress → next unwatched → first regular → Season 0 fallback) without auto-playing `Other` extras; added season-aware `MediaUid::from_bangumi_episode` (`bangumi:<id>:s<season>:e<ep>` for non-S01/specials) with sync lookup support.
- **Continue Watching / Next Up Parent Art & Profile Isolation**: Added parent `poster_path`/`backdrop_path` `COALESCE` fallback in Continue Watching and Next Up, aligned owner profile progress merges in Next Up, and routed `fira_bridge::api::list_continue_watching` through active-profile `FiraCore::list_continue_watching`.

### Flutter UI, Player Ergonomics & Sources UX
- **Desktop Player OSD, Cursor Auto-Hide & Arrow Keys**: Restricted arrow-key OSD focus traversal to TV profiles so desktop arrow keys continue seeking and adjusting volume; added OSD hover guard, unobscured-playback cursor auto-hide (`SystemMouseCursors.none`), and popup menu lifecycle tracking (`osd_top_more_menu_btn`, `osd_speed_btn`); fixed Unified Cinema Drawer async subtitle checkmark updates and live `player.stream.track`/`tracks` stream refresh.
- **Poster Wall & Search Infinite-Scroll Stability**: Stabilized `AnimatedSwitcher` `ValueKey`s in `library_page.dart` and `search_page.dart` (removing item-count suffixes) and guarded `_scrollController` pagination callbacks to eliminate scroll flicker and duplicate-controller assertions.
- **Sources Force Rescan, Full Error Dialog & NAS Credential Reuse**: Added single-source Force Rescan (`force: true`), a selectable full scan error dialog with Copy & Force Rescan actions, and normalized WebDAV/OpenList/SFTP host-origin matching with automatic reused-credential clearing when editing the username.
- **Local NFO / Emby Rich Metadata UI & Shell Refactor**: Rendered local NFO clearlogo titles, `<lockdata>` badges and edit notices, and per-season poster/title/overview cards in media details via `__fira_query__:media:overlay:`; extracted shell navigation helpers (`app_shell.dart` 1,054 → 962 lines) and synchronized new L10n keys across all 5 locales.

### Release Infrastructure
- **CI macOS Runner**: Switched `.github/workflows/release.yml` default `macos_runner` to `macos-26` (with `macos-26` / `macos-15` / `macos-14` / `macos-latest` options).

## [0.5.3] - 2026-12-28

### Local `.nfo` & Emby Metadata Strict Priority
- **Full Emby NFO & Classic Emby XML Parsing**: Extended `fira-scanner/src/nfo.rs` to parse Emby-specific `<art>` blocks (`<poster>`, `<fanart>`, `<backdrop>`, `<landscape>`, `<clearlogo>`, `<banner>`, `<thumb>`), `<imdb_id>` (underscore form), `<bangumiid>`/`<bgmid>`, `<writer>`, `<showtitle>`, `<lockdata>`, `<customrating>`, and `<collectionnumber>`/`<tmdbcollectionid>`, plus classic Emby XML metadata (`movie.xml` `<Title>`, `series.xml` `<Series>`, `season.xml` `<Season>`, `metadata/<stem>.xml` `<Item>`, and `<Persons><Person>`), with case-insensitive deduplication.
- **Emby Auxiliary Directory & Authoritative Kind Overrides**: Updated `fira-scanner/src/lib.rs` (both directory and Selected single-file scans) to read `metadata/` episode thumbs & `.xml`, `extrafanart/`/`backdrops/` fallback fanart, and `primary.*` posters while excluding Emby auxiliary directories from video traversal; enforced `apply_nfo_kind_override` so `<episodedetails>`, `<movie>`, and `tvshow.nfo`/`series.xml` override filename/extra heuristics; bumped `NFO_METADATA_PARSER_VERSION = 2` and invalidated legacy un-fingerprinted `.fira/index` shards so incremental rescans automatically refresh local metadata without re-probing videos.
- **Cross-Machine Emby `<art>` Resolution & Seamless UID Upgrades**: Updated `fira-core/src/lib.rs` and `fira-library/src/lib.rs` to resolve cross-machine/Docker `<art>` absolute paths via basename fallback in the media directory or `metadata/`/`extrafanart/`/`backdrops/` on both local and remote VFS sources, prevent unresolvable raw paths from being stored as episode thumbs, migrate `watch_progress`, `profile_watch_progress`, and `collection_item` cleanly when local NFO external IDs upgrade `h:...` UIDs (without duplicate cards), and refresh non-manual credits/genres from local NFOs.
- **Online Enrich Local-First & `<lockdata>` Guards**: Updated `fira-core/src/enrich.rs` and `fira-library/src/enrich.rs` across single-item, library, episode, and batch auto-scrape paths to download local NFO HTTP `<thumb>`/`<fanart>` URLs before contacting TMDB/Bangumi, honor `<lockdata>true</lockdata>` with zero online calls, pass persisted local NFO `tmdb_id`/`imdb_id`/`bangumi_id` directly into `EnrichQuery` for exact-ID gap-filling, and stop re-scraping local-NFO series solely because episodes lack a separate `backdrop_path`.

## [0.5.2] - 2026-12-28

### Player OSD & UX
- **Faster Auto-Hide & ~50% Translucent Glass OSD**: Shortened `FiraDurations.osdAutoHide` (`design/tokens.json` & `tokens.dart`) from `3000ms` to `1500ms` with crisp exit motion, 250ms desktop `MouseRegion.onExit` quick-hide, playback-resume auto-hide rescheduling, and popup/sheet active-route guards; introduced `FiraGlassTokens.osdOpacity = 0.50` without interior shadow darkening and lighter top/bottom edge scrims (`0.14` / `0.03`).
- **Player Teardown Safety**: Fixed a `_teardown` `LateInitializationError` race in `video_player_page.dart` by ordering session initialization after teardown wiring.

### NAS / SMB Reliability & Credential Reuse
- **SMB Scan Hang Protection & Error Visibility**: Added `30s` operation timeouts (`SMB_OP_TIMEOUT`) around SMB VFS session operations and `read_at` calls in `fira-vfs/src/smb.rs` with automatic session reset & reader eviction on stall, tuned `suggested_concurrency` from `8` to `4`, and fixed `fira-core/src/lib.rs` so real missing-path `ErrorCode::NotFound` SMB errors are no longer silently swallowed as deleted sources.
- **One-Tap Same-NAS Host & Keychain Credential Reuse**: Added `SavedNasHostChipsBar` (`saved_nas_preset_helper.dart`) inside `network_source_dialog.dart` and an **"Add another folder on this host"** menu action in `sources_page.dart` so users adding multiple folders from the same NAS reuse the saved host, share, username, and OS keychain `credentialRef` without re-entering IP or password; automatically clears reused credentials if the host or protocol is changed, and protects shared `credentialRef` entries in `FiraCoreService.updateSource` when editing sibling folder sources.

### Optional SurfSave Downloader (Default-OFF Plugin)
- **Encrypted & Protected HLS/MP4 Reliability**: Added pure-Dart FIPS-197 AES-128-CBC HLS segment decryption (`nsfw_hls_crypto.dart`) supporting `#EXT-X-KEY`, `#EXT-X-MAP`, `#EXT-X-BYTERANGE`, `#EXT-X-MEDIA-SEQUENCE`, and inline `data:` keys (still rejecting DRM), disguised image-header prefix stripping before MPEG-TS sync, 6-worker concurrent segment downloads with bounded in-order flush & retries (`nsfw_surfsave_hls.dart`), live WebView session cookie/User-Agent extraction, automatic HTTP 403 `Referer`/`Origin` header fallback, Range 416/403 recovery, HTML-interstitial rejection, and surfaced failure reasons on download cards.

### Stability & Artwork Decode
- **Desktop Startup & Multi-Tab Scrollbar Fixes**: Scoped the Android-only `dev.fira.player/network` `EventChannel` subscription in `network_environment_monitor.dart` so desktop hosts no longer log unhandled `MissingPluginException` on boot, and wrapped `FiraAppShell`'s `IndexedStack` with `PrimaryScrollController.none` (`app_shell.dart`) to eliminate desktop `Scrollbar` `Bad state: Too many elements` errors when switching tabs.
- **High-Resolution Poster Decode Headroom**: Increased artwork decoder `max_alloc` in `fira-enrich/src/artwork.rs` from `64 MiB` to `128 MiB` (preserving the `8192×8192` dimension cap) so large high-resolution posters transcode cleanly without `Memory limit exceeded`.

## [0.5.1] - 2026-12-28

### Security & Privacy
- **SSRF IP-Pinning & DNS-Rebinding Elimination**: Added `createPinnedConnectionTask` with pre-resolved `InternetAddress` `connectionFactory` pinning, `DIRECT` proxy bypass, and fail-closed post-connect peer verification across `community_source_http.dart` and `podcast_service.dart`; validated podcast enclosures, OPML feeds, and community poster image fetches (`getBytes` + `Image.memory`) against obfuscated IPs, IPv6 zone IDs, and metadata/private ranges.
- **Kids Mode, Family Profile & App Store Channel Isolation**: Enforced Kids Mode and `maxRating` profile scoping across `fira_deep_link.dart`, `lan_push_payload_router.dart`, `discover_page.dart` / `discover_detail_sheet.dart`, and `plugins_page.dart`; blocked `fira://rule/` imports and IPTV LAN push payloads on App Store channel builds (`kFiraIsAppStoreBuild || communityAppStoreChannelProvider`).
- **LAN Sync Hardening**: Bounded remote HLC future drift to `LAN_SYNC_MAX_DRIFT_MS` (5 min) via `HlcClock::observe_bounded`, added sliding-window per-IP rate limiting (`IpRateLimiter`, 30 req/60s, max 256 tracked IPs → `429`), broke the `FiraCore` ↔ `LanSyncManager` `Arc` cycle using `Weak<LanSyncManager>` + `LanSyncRuntimeHandle`, and guaranteed HTTP listener teardown in `RunningServer::drop`.

### Core & Playback
- **LAN Sync Tombstones, LAN Push & DLNA Cast**: Wired local soft-delete tombstones across owner history removal, `clear_watch_progress`, and batch `ClearProgress` (`batch_actions.rs`, `stats_rpc.rs`, `lan_sync.rs`); hardened `lan_push.rs` with `community_source` payload parity and expiry metadata; wired Rust `CastPlaybackState.delivery_mode` end-to-end via `__fira_query__:cast:status` into `cast_device_sheet.dart` and `CastDeliveryModeBadge`, and hardened `dlna.rs` / `dlna_probe.rs`.
- **Dolby Vision Profile 5 Shader Lifecycle & Preservation**: Extracted `DoviP5MpvApplier` (`dovi_p5_mpv_applier.dart`) to avoid stacking the portable IPT-PQ-c2 shader during async Android `vo=gpu-next` switches, clean stale `fira_dovi_p5_*` shaders and restore `gpu-dumb-mode` on non-P5/disabled playback, and preserve active DoVi P5 shaders ahead of user Anime4K/CAS/custom shaders in `FiraShaderManager.mergeWithPreservedSystemShaders` (`anime4k_shaders.dart`).
- **Playback Resilience & Low-RAM Safeguards**: Consolidated playback error resilience into `video_player_page_resilience.dart`, hardened `device_memory_profile.dart` and subtitle/quality controllers, and added regression tests (`mpv_error_resilience_test.dart`, `device_memory_profile_test.dart`, `dovi_p5_fallback_shader_test.dart`).

### Native & Crash Blackbox
- **False-Positive Dirty-Exit Elimination & Full Log Wipe**: Updated `app.dart` and `crash_blackbox.dart` to synchronously disarm `fira_session_active.flag` on `paused` and re-arm on `resumed` (preventing false abnormal-exit banners on mobile/TV background reclaim), clear `fira-core.log` & rotated logs with Windows open-handle truncation fallback, and expanded `CrashBlackboxSanitizer` & Android `FiraCrashBlackboxPlugin.kt` redaction patterns.

### UI/UX & 5-Locale L10n
- **V10 QR Capacity, 4-Module Quiet Zone & Live Expiry**: Upgraded pure-Dart `FiraQrEncoder` (`media_share_sheet.dart`) to ISO/IEC 18004 Versions 1–10 (up to 271 UTF-8 bytes, fail-closed `FiraQrCapacityException` without silent truncation, 4-module pure `#FFFFFF` quiet zone) and added live 1-second expiry countdown & auto-stop to `LanPushQrDialog`.
- **TV D-Pad Focus, Settings & Surface Polish**: Made `SettingsInteractiveRow` (`settings_card_primitives.dart`) focusable on TV (`TvFocusableCard`) and desktop/keyboard (`InkWell` focus ring), collapsed advanced playback engine controls, refined `CinemaStageBackdrop`, `WideTitleEpisodeCard`, `PinyinSuggestionBar` active-chip scoping, and `settings_search_index.dart` keywords.
- **5-Locale L10n Parity (1,521 Keys)**: Unified 53 new keys across `en`, `zh`, `zh_Hant`, `zh_TW`, and `ja` (**1,521 keys/locale**, 0 `TODO(l10n)` remaining in `app/lib/`, refined Japanese & Traditional Chinese terminology, and unified `Fira Player` branding).

## [0.5.0] - 2026-12-28

### Added & Improved
- **Playback Resilience, Portable DoVi P5 GLSL Shader & Low-RAM TV Profiler**:
  - **Self-Healing `libmpv` Stream Error Guard**: Added `MpvStreamErrorSelfHealState` (`mpv_error_resilience.dart`) and `stream_resilience_guard.dart` wired into `video_player_page.dart` / `video_player_page_native_backend.dart` with seek-start and buffering lifecycle notifications.
  - **Portable Dolby Vision Profile 5 Fallback Shader**: Added `dovi_p5_fallback_shader.dart` in `player_engine_mpv.dart` to handle DoVi P5 color conversion on portable renderers, disabling `gpu-dumb-mode` when active and deduplicating `glsl-shaders` appends.
  - **Low-RAM TV Profiler & PGS Subtitle Probe**: Added native Android `FiraDeviceProfilePlugin.kt` + `device_memory_profile.dart` to apply dynamic Flutter `imageCache` budgets safely on boot, plus `subtitle_pgs_probe.dart` for PGS bitmap subtitle inspection and playback engine settings integration (`playback_engine_card.dart`).
- **Zero-Config P2P LAN Watch-Progress Sync**:
  - Added peer-to-peer local-network watch-progress sync (`core/crates/fira-core/src/lan_sync.rs`, wired in `core/crates/fira-core/src/lib.rs`) requiring zero external servers or accounts.
  - Added `LanSyncCard` (`lan_sync_card.dart`) and `lan_sync_controller.dart` in `settings_page.dart`, debounced playback-exit sync in `video_player_page.dart`, and responsive mobile `_PrivacyPill` truncation preventing 360px overflow.
- **Ephemeral 192-bit QR LAN Phone Push & Local Privacy Crash Diagnostics Blackbox**:
  - **Ephemeral QR LAN Phone Push**: Added `core/crates/fira-core/src/lan_push.rs` (authenticated with `ring::hmac::verify`), `lan_push_qr_dialog.dart`, and `lan_push_payload_router.dart` (`LanPushSettingsEntryCard` in `settings_page.dart`) with stream scheme validation, App Store `!kFiraIsAppStoreBuild` gating for `iptv_url`/`iptv_text`, subtitle filename sanitization, `server_url` copy, and `tmdb_key` persistence.
  - **Local Crash Diagnostics Blackbox**: Added native `FiraCrashBlackboxPlugin.kt` (`UncaughtExceptionHandler` + `MethodChannel` wired in `MainActivity.kt`), `crash_blackbox.dart`, `crash_diagnostics_sheet.dart`, `player_render_snapshot.dart` (first-frame render snapshot), and `about_brand_gallery.dart` integration with guarded boot session start, clean `detached` shutdown, and TV QR diagnostics export.
- **Smart DLNA Probe/Handback, Zero-Network Pinyin Capsules, Adaptive Episodes & 3-Way Feathered Cinema Stage**:
  - **Smart DLNA Manual IP Probe & Local Resume Handback**: Added `core/crates/fira-core/src/cast/dlna_probe.rs` (stream-capped DLNA XML reads, `QUERY_CAST_PROBE_DLNA_PREFIX` dispatch), Direct-vs-Relay delivery controls (`cast_delivery_controls.dart`), and `onResumeLocally` handback in `cast_device_sheet.dart` / `video_player_page.dart`.
  - **Zero-Network Pinyin Suggestion Capsules**: Added local `PinyinSuggestionBar` (`pinyin_suggestion_bar.dart`) mounted on `search_page.dart` operating strictly on the active filtered result set.
  - **Adaptive Long-Title Episodes & 3-Way Feathered Cinema Stage**: Added `episode_layout_heuristic.dart` (1–3 column cap for wide titles with `Sxx · Exx` prefix preserved in `WideTitleEpisodeCard`) and `CinemaStageBackdrop` (`cinema_stage_backdrop.dart`) integrated into `tv_spotlight_header.dart`.
- **Neutral Default-OFF Community Source Bridge Plugin & 5-Locale L10n Parity**:
  - **Neutral Clean-Room Parser & Hardened SSRF**: Added `community_vod_feed_parser.dart` (generic JSON/XML VOD feeds & subscription manifests, bounded to 200 sources/manifest, 500 items/page, 2,000 episodes/route, `http`/`https`-only playback URLs) and `community_source_http.dart` (blocks loopback, RFC1918, `169.254.0.0/16`, CGNAT, IPv4-mapped IPv6, ULA, link-local, zone IDs, obfuscated IPv4, embedded credentials; per-hop redirect SSRF re-validation up to 5 hops, 10s deadline timeout, streaming 4 MiB body cap, DNS-rebinding peer IP re-check, zero cookie/Authorization forwarding).
  - **Default-OFF Compliance, Unofficial Disclaimers & Gating**: Added `community_source_service.dart`, `community_source_disclaimer_dialog.dart`, `community_source_browser_page.dart`, `community_source_browser_widgets.dart`, and `community_source_entry_card.dart` in `plugins_page.dart` — strictly zero bundled sources, mandatory informed-consent modal with revocable clear-all, persistent unofficial badges, hidden on App Store builds (`kFiraIsAppStoreBuild` / channel override) and Kids Mode, `allowIptv: false` QR import, and `maxDepth = 3` external payload recursion cap.
  - **5-Locale 1,468-Key L10n Parity & Hygiene**: Unified 83 new keys across `en`, `zh`, `zh_Hant`, `zh_TW`, and `ja` (**1,468 keys/locale**, 100% parity, zero `TODO(l10n)` remaining in `app/lib/`, pure Traditional Chinese in `zh_Hant`/`zh_TW`), refreshed `podcast_service.dart` User-Agent to `FiraPlayer/0.5.0`, and applied `cargo fmt` across the Rust workspace.

## [0.4.3] - 2026-12-28

### Added & Improved
- **Core, Playback Engine, Native Platform, Cast, VFS, `fira-node` Hardening & C1 Diagnostics**:
  - **Android `ACTION_VIEW` & Native Lifecycle**: Wired `intent.data`/`clipData`/`EXTRA_STREAM` in `MainActivity.kt` (`getInitialFiles` buffering, zero-copy `content://` video URIs, small sidecar/playlist cache copy) and enabled `FileDropListener` on Android; cleaned up Linux `hdr_channel` and guarded macOS `performDragOperation` with `launchChannelsReady`.
  - **Direct Cast SSRF, Loopback Relay & Profile Pickup**: Relayed loopback direct-cast URLs (`127.0.0.0/8`, `localhost`, `::1`, IPv4-mapped loopback) through `LanStreamHub`; replaced per-request clients with shared pooled timeout clients + per-hop redirect SSRF validation; resolved episode pickup via active-profile `get_media_detail`.
  - **Playback & Android Media3 Parity**: Fixed `MpvStreamRecorder` dispose crash and surfaced recorder failure toasts; fixed `FiraAudioDelayProcessor` double-shift with reused 8 KiB scratch buffer; replaced unsynchronized channel mixing with thread-safe `FiraLiveChannelMixingAudioProcessor`; reset `SeekParameters.DEFAULT` on seek, indexed external subtitle cues on initial load, shut down lazy executors on dispose; routed frame-step to Media3 `stepFrame`, clamped `Z`/`X` subtitle delay to `[-10, 10]`, forwarded `channelMode` & `alwaysOnTopController`, reset video pan on zoom reset/crop toggle, and resolved active `profileId` for in-player bookmarks.
  - **VFS Failover, HLS Detection, M3U8 Export & `fira-node`**: Added 8s connect/mount/handshake timeouts for SMB/NFS/SFTP (`russh` keepalive/inactivity) and `Vfs::active_failover_index()`; detected local HLS `.m3u8` manifests and added `serialize_m3u8_playlist` (`__fira_query__:playlist:export:`); added atomic concurrent transcode session cap (`DEFAULT_MAX_CONCURRENT_SESSIONS = 4` → `429 RateLimited`) and async exit cleanup in `fira-node`, plus `HEAD` `?token=` auth with RFC 3986 percent-decoding.
  - **C1 Unified Hot-Block Cache, Bounded Proxy Tokens & Live Diagnostics**: Shared `moka` 256 KiB aligned hot-block cache inside `concat_vfs_body` across Blu-ray/segment boundaries (removing redundant per-segment proxy tokens), bounded LRU `TokenTable` (`MAX_PROXY_TOKENS = 64`) with `release_stream_url`, lock-free `ProxyMetrics` (`playback_diagnostics.rs`), and a live `Proxy` diagnostics row in `VideoPlayerStatsHud`.
- **Plugin Host 1.4 Security & 4 New Default-OFF Compliant Plugins**:
  - **Plugin Host 1.4 Hardening**: Bumped `PLUGIN_API_VERSION = (1, 4)` with `Capability::{Subtitle, Danmaku, Metadata}`, shader manifest declarations, pinned official pubkey registry + `ManifestTrustLevel::{Official, SelfSigned, Unsigned}`, symlink rejection, rollback on rule load error, persisted `storage.json`/`settings.json`/OS keychain secrets/`process_grants`, live provider fan-out, and runtime locale (replacing hardcoded `zh-CN`).
  - **SSRF & Secret Hygiene**: Hardened Rust `Permissions::allows_url` and Dart SSRF guards (Podcasts, IPTV, Kazumi) to block cloud metadata, unspecified, link-local, userinfo, and IPv4-mapped IPv6 bypasses (with zone ID stripping); enforced cross-origin header stripping on anime redirects and bounded 64 MiB gzip decoding in IPTV; eliminated plaintext `source_secrets.json` in favor of Rust OS keychain + non-plaintext fallback; locked App Store channel builds and added `fira://rule/<base64url>` confirmation preview + active `profileId` deep-link propagation.
  - **4 New Compliant Plugins (strictly default-OFF / opt-in, zero bundled streams/feeds)**:
    - **Video Podcasts & RSS/OPML** (`dev.fira.plugin.official-podcasts`): RSS 2.0/Atom/MediaRSS, OPML 2.0 import/export, SSRF-guarded fetch with opt-in LAN toggle, resume & queue.
    - **Cinema Discovery & Trailers Hub** (`dev.fira.plugin.official-discover`): TMDB trending/upcoming/videos (`include_adult=false` + defensive adult filter) with local library cross-matching and Watchlist.
    - **Custom GLSL Shader Studio** (`dev.fira.plugin.official-shader-studio`): Interactive `.glsl` header parser and live custom shader chain manager preserving sub-4K bypass guards.
    - **First-Party Utility Gallery, Settings/Trust & Browser** (opt-in, not pre-installed): `omdb-metadata`, `custom-subtitle`, `custom-danmaku` (Store+OSS) and `internet-archive`, `wikimedia-commons`, `ytdlp-companion` (OSS-only), capability-aware Sandbox Tester, and opt-in desktop `yt-dlp` resolver hook.
- **Profile / Kids Isolation (H1) & F1–F4 Library/Analytics/Playlist Features**:
  - **H1 Profile Isolation, Parental Controls & Backup**: Added SQL profile-aware filtering (`list_items_filtered_for_profile`, `list_genres_for_profile`, `get_person_detail_for_profile`) eliminating the 200-item client cap for non-owner/Kids profiles; enforced `is_nsfw = 0`, rating ceilings, and `profile_watch_progress` across collections, Next Up, More Like This, filmography, stats, offline downloads, and raw NAS folder browsing; deleted `video_bookmark` rows on profile deletion; cleared Trakt refresh/expiry tokens on disconnect and awaited `ensureHydrated()` before startup sync; fixed Fix Match item `kind` in Library Health; expanded `SettingsBackupService` for v0.4.1–v0.4.2 keys with rollback deletion.
  - **F1 Batch Multi-Select Library Management**: Added `LibraryBatchController`, `LibrarySelectableOverlay`, and `LibraryBatchActionBar` backed by Rust `__fira_cmd__:library:batch_action` (`mark_watched`/`mark_unwatched`, `set_favorite`/`unset_favorite`, `add_to_collection`/`remove_from_collection`, `clear_progress`, `export_nfo`) with active-profile rating guards.
  - **F2 Global Video Bookmarks Hub & Detail Scene Strip**: Added `BookmarksHubPage` and `media_detail_bookmarks_section` backed by profile/rating-guarded `list_all_video_bookmarks` with search, Movies/Series filters, 1-tap timestamp jump, edit/delete, and Markdown/JSON export.
  - **F3 Watch History Timeline & Viewing Analytics**: Added 2-tab Analytics + Watch History dashboard (`viewing_stats_detailed`, `remove_watch_history_entry`) featuring a 12-week activity heatmap, monthly bar chart, Top Genres/Decades/Codecs/HDR cards, and searchable history with Resume/Rewatch/Remove.
  - **F4 Playlist & Queue Studio + Editable Collections**: Added `local_playlist_opener.dart` (`.m3u/.m3u8/.xspf/.pls` picker + queue builder + M3U8 export), in-player queue Remove/Add/Save-as-Collection/Export-M3U8, `direct:` URI queue playback fallback, editable manual/smart collections, and one-click smart-filter import.
- **UI/UX Polish (U1–U5), Stage 1/2 Integration & 5-Locale L10n Parity**:
  - **U1–U5 Polish**: Fixed TV D-Pad Left double-jump, added `onLongPress` + `contextMenu`/`info` handling on Home/Library cards, restored full-bleed mobile Home Hero with glass `ActiveProfilePill`, capped compact mobile floating nav at 5 slots (`4 + More`), enforced Kids Mode NSFW shell guards; hardened narrow `<420dp` player OSD and stacked `PlayerUnifiedDrawer` tabs; moved Library headers/filters into scrollable slivers reclaiming ~140dp+ viewport height, fixed Light-mode `PosterCard` scrim contrast, and added reduced-motion `HomeLoadingSkeleton`; fixed `SettingsPage` scroll-spy/`_jumpTo` and strict OLED Dark-mode guard; fixed `CommandPaletteDialog` disposed-`WidgetRef` access and Library A–Z jump header offset; synced `design/tokens.json` ↔ `tokens.dart` and enforced `>=48dp` touch targets.
  - **Navigation, Wiring & L10n**: Extracted `FiraNavDestination` (`podcastsIndex = 8`, `discoverIndex = 9`), wired Shader Studio, Batch Select, Bookmarks Hub, Local Playlist Opener, and Queue Studio into shell/drawer/command palette; kept all source files within the `<=1000`-line architecture guard; achieved full 5-locale ARB parity (`en`, `zh`, `zh_Hant`, `zh_TW`, `ja` — zero Simplified-only chars in `zh_Hant`/`zh_TW`) with 1044/1044 Flutter tests, 538/538 Rust workspace tests, and 32/32 `fira-node` tests passing.

## [0.4.2] - 2026-12-28

### Added & Improved
- **Video DSP, Geometry, Lossless Clip Capture & Media3 Screenshot Parity**:
  - Added native cross-kernel video rotation (`0°`/`90°`/`180°`/`270°`) and horizontal/vertical mirror flip across `libmpv`, PC Native HDR (`gpu-next`), and Android Media3.
  - Added 2D pan (`video-pan-x`/`y`) with direct drag-to-pan when zoomed in, plus LGPL-safe video crop presets (`Original`, `16:9`, `16:10`, `4:3`, `2.35:1`, `2.39:1`, `1:1`).
  - Added Color EQ presets (`Standard`, `Cinema`, `Vivid`, `Night`, `Warm`, `Cool`, `Reset`) with cross-session persistence alongside GPU sharpen (`sharpen`) and deinterlace (`auto`/`yes`/`no`) quick controls in the Video Drawer.
  - Added Android Media3 API 24+ `PixelCopy` screenshot capture parity and lossless `stream-record` clip recording with live indicator and toast output path.
- **Video Bookmarks, Seekbar A-B Markers, MKV Editions & Standalone Always-on-Top**:
  - Added SQLite Migration 16 (`video_bookmark`) with per-profile bookmark CRUD (`list`/`add`/`delete`/`rename`) and an in-player Bookmarks sheet for instant jump-to-timestamp navigation.
  - Added gold A-B loop markers and cyan bookmark pins directly on the player seekbar, backed by native `libmpv` `ab-loop-a`/`ab-loop-b` properties.
  - Added MKV multi-edition switcher (`edition-list` / `edition`) for theatrical vs. director's cut Matroska files.
  - Added standalone desktop Always-on-Top window pin mode (`off` / `always` / `whilePlaying`).
- **Subtitle Line Navigation, Encoding Override & Dual-Subtitle Polish**:
  - Added previous / repeat / next subtitle line seeking via `libmpv` `sub-seek` and Android Media3 cue index navigation.
  - Added manual subtitle character-encoding override (`sub-codepage` + instant reload) for legacy non-UTF-8 subtitle files.
  - Added `secondary-sub-ass-override` styling control and a 1-tap Android Media3 → `libmpv` dual-subtitle switch banner when enabling a secondary subtitle.
- **Video-Essential Audio Routing & Stereo Channel Fix**:
  - Added live desktop audio output device switcher via `libmpv` `audio-device-list` / `audio-device`.
  - Added stereo channel routing modes (`stereo` / `mono` / `leftOnly` / `rightOnly` / `reverseStereo`) via LGPL-safe `libmpv` `pan` filter and Android Media3 `ChannelMixingAudioProcessor`.
  - Added playback-speed pitch-correction toggle (`audio-pitch-correction` / Media3 pitch preservation).
- **Local Video Playlists, Cross-Platform Drag-Drop, Open-With, Mouse Bindings & Direct Casting**:
  - Added pure-Rust `M3U`/`M3U8`/`XSPF`/`PLS` local video playlist parser with queue playback integration.
  - Added macOS/Linux desktop drag-and-drop, in-player external subtitle drop loading, Windows/Linux CLI argument open-with, and Android `ACTION_VIEW` video/subtitle intent handling.
  - Added configurable desktop mouse wheel (`volume` / `seek` / `speed`) and middle-click (`playPause` / `fullscreen` / `mute` / `none`) bindings, Open URL Cookie & custom HTTP headers, and 14 new rebindable keyboard hotkeys.
  - Added direct URL and unindexed local file DLNA / Chromecast casting through the authenticated loopback header proxy.
- **Website & About Page**:
  - Launched the bilingual Liquid Glass GitHub Pages site at [`fira.aoxzh.org`](https://fira.aoxzh.org/) and added Follow Author (`@aoxzh`) & official website links (with clipboard fallback) in Settings → About.

## [0.4.1] - 2026-12-28

### Added & Improved
- **Cross-Module Release Gate, P95 Telemetry & Android QA**:
  - Added automated cross-module regression release gate (`tools/run-release-gate.{sh,ps1}` and GitHub Actions `release-gate` job in `.github/workflows/ci.yml`) exercising dual-DB sync-then-scan & rename-vs-delete convergence, loopback Jellyfin/Emby HLS + short-206 Range + quality renegotiation + extensionless sub-playlists + >8192 VOD segments, and 201-item pagination/AV1/ASC sort consistency.
  - Added `bench_p95` (`tools/bench-p95.{sh,ps1}`) and Flutter `PerfTelemetryTracker` (`app/lib/src/shared/perf_telemetry.dart`) reporting p50/p95/p99 latency for large-library first screen, playback startup, and seek recovery with explicit regression budgets.
  - Added `docs/RELEASE_QA_CHECKLIST.md` documenting real-device Android/Android TV verification steps (Media3 Dolby Vision / HDR, initial track selection, paused backend switches, Wi-Fi-only offline gating, and quality renegotiation).
- **Playback, Sync & Offline UI Transparency**:
  - **Player HUD & Quality Drawer**: Displays active version badge, delivery mode (`Direct Play` / `HLS Transcode` / `Proxy` / `Local`), and actual stream bitrate alongside real server-side quality renegotiation (`Original` / `1080p` / `720p` / `480p`) with atomic rollback on error.
  - **Sync Settings Card**: Displays applied vs. pending-match counts with one-tap **"Replay Pending"** action after scanning new sources.
  - **Downloads Page**: Shows exact used vs. reserved quota breakdown, explicit source-changed redownload affordance, and version-specific (`file_id`) offline enqueueing.

### Fixed
- **Profiles, Parental Controls & Playback Rules (#1, #2, #6, #15, #16)**:
  - Enforced Kids Mode / `max_rating` ceiling in both SQL search (`search_media_for_profile` before `LIMIT`) and media detail/playback resolution (`get_media_detail_for_profile`), preventing R/NC-17/unrated leaks.
  - Isolated per-profile watch progress (`profile_watch_progress`) with session-captured `profile_id` preserved across exits, profile switches, and native backend switches so member playback never pollutes Owner progress or writes back to Jellyfin/Emby/Plex.
  - Unified multi-version playback and offline download targeting via explicit `file_id`, standardized the **92%** auto-watched threshold across Rust and Flutter, and reset `resume_position_ms = 0` for watched items across online, ISO, and offline playback.
- **Cross-Device Sync Reliability (#4, #5)**:
  - Persisted unresolvable sync updates in `sync_pending_field` (Migration 14) and automatically replayed them after scans/restarts so **sync-before-scan** never drops watch progress, favorites, or collection items.
  - Added `sync_collection_tombstone` LWW-Element-Set delete tombstones so offline renames never resurrect deleted collections across any delivery order or duplicate replay.
- **Offline Download Integrity & Live Network Gating (#3, #10, #11)**:
  - Bound offline downloads to `file_id` and `source_fingerprint` (Migration 15) so partial resume verifies upstream identity and cleanly flags source-changed redownloads instead of corrupting files.
  - Made quota reservation atomic (`reserved_bytes`) against concurrent enqueues and disk usage accounting.
  - Wired live Android `ConnectivityManager` / `NetworkEnvironmentMonitor` state into Rust `fira-core` so Wi-Fi-only gating pauses active downloads immediately when switching to cellular.
- **Stream Proxy & Media Server Transcoding (#7, #8, #9, #17, #18)**:
  - Fixed Jellyfin/Emby HLS transcoding (rewriting `.m3u8` master/media playlists through loopback proxy so TS/fMP4 segments serve properly instead of raw `.m3u8`), short `206 Partial Content` Range continuation loops, server-side quality renegotiation, extensionless sub-playlists, and VOD playlists exceeding 8,192 segments.
- **Library Scanner, Facets & Pagination (#12, #13, #14)**:
  - Added NFO fingerprint tracking in incremental scans so NFO-only edits refresh plots/metadata while reusing existing video probe data.
  - Pushed multi-dimensional facets (codec/AV1, HDR, resolution, genre, year, status) into SQL before `LIMIT`/`OFFSET` and fixed `AddedAsc` / `RatingAsc` deterministic pagination across standard and custom libraries.
- **Android Media3 & Player Session Polish (#9, #19, #20)**:
  - Preserved paused state across Media3 ↔ `libmpv` / PC Native HDR backend switches (`_desiredPlaying` + `profileId`/`fileId` retention).
  - Applied `initialAudioIndex` / `initialSubtitleIndex` deterministically once Media3 tracks load (`Media3InitialTrackApplier`) without overriding manual user selection.

## [0.4.0] - 2026-12-27

### Added
- **Custom Media Libraries (自定义分类影库)**:
  - Create unlimited custom category libraries (Movies, TV, Anime, Mixed, Home Videos) bound to one or more folders across Local, SMB, WebDAV, NFS, SFTP, and OpenList sources.
  - Added the Home **"My Media" 2×2 collage shelf**, Library switcher bar, single-library incremental rescan, and per-profile / Kids Mode visibility controls.
- **4K REMUX Streaming & Large-Library Performance**:
  - Added `moka` TTL handle/filehandle/302-redirect caches for SMB, NFS, and WebDAV, **8-deep pipelined SFTP reads**, and **4-way pipelined `stream_proxy` prefetch + edge block caching** for smooth 4K REMUX playback and fast seeking.
  - Upgraded the scanner to concurrent incremental `(size, mtime)` traversal, added SQLite covering partial indexes plus `watch_progress`-first Next Up and SQL Similar Items queries, eliminated hidden player overlay rebuilds, and added speculative next-episode pre-fetching.
- **Android Media3 Parity & CJK Subtitle Detection**:
  - Upgraded Android Media3 with `OkHttpDataSource` (HTTP/2 connection pooling), HDMI/eARC audio passthrough, API 28+ `DynamicsProcessing` (Night Mode DRC & Dialogue Boost), real-time audio/subtitle sync delay, exact frame-step, 1 Hz live Stats HUD telemetry, and Media3 chapters / Skip Intro support.
  - Integrated Mozilla `chardetng` + `encoding_rs` automatic CJK/legacy subtitle encoding detection and UTF-8 transcoding.
- **Strict Local NFO / Emby Metadata Priority**:
  - Added `season.nfo` parsing, extended Emby/Kodi XML tags (`sorttitle`, `tagline`, `credits`, `runtime`, `releasedate`, bare `set`, typed `thumb` aspects), UTF-16 BOM decoding, `.fira/index` NFO mtime cache invalidation, and deterministic Emby/Kodi local artwork ranking.
  - Enforced a strict local-first, never-overwrite metadata policy across all automatic scans and enrichment paths, with an explicit opt-in **"Overwrite local NFO & artwork"** toggle (off by default) in Fix Match.
- **NSFW Vault Local/NAS Sources & Online Cloudflare Interactive Verification**:
  - Added direct linking of local or NAS folders and library items into the PIN-locked NSFW Vault (`setSourceNsfw` applied strictly prior to scanning so private media never leaks into normal libraries).
  - Added user-completed visible built-in browser Cloudflare verification (capturing native `HttpOnly` `cf_clearance` cookies across Windows and mobile WebViews) paired with clear upstream site/source error attribution for both Online Anime and NSFW playback.

### Fixed
- **Subtitle Folder Persistence & Blu-ray / HDR Subtitle Black-Screen Fixes**:
  - Downloaded subtitles now persist directly alongside movie, TV episode, and Blu-ray BDMV/VIDEO_TS disc-root folders with immediate SQLite `media_stream` upsert, live same-directory sidecar discovery on reopen, deterministic FNV-1a cache fallback for read-only sources, duplicate `sub-add` suppression, and gated Play/Start Over track selection so embedded subtitle `#0` is never forced over downloaded sidecars.
  - Eliminated black screens when selecting subtitles on Blu-ray/HDR content: fixed Android Media3→`libmpv` `wid=0` surface teardown, replaced `MergingMediaSource` with `MediaItem.SubtitleConfiguration` + zero-reload external subtitle switching + safe `SurfaceView` recovery, bypassed `SimpleCache` for loopback proxy streams, kept Blu-ray M2TS/ISO/BDMV targets on `libmpv`, guarded Dolby Vision Profile 5 re-probing to initial video load only, and kept desktop 8-bit `vo=libmpv` `target-colorspace-hint=no` unless in passthrough mode.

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
