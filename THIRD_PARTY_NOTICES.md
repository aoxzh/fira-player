# Third-Party Notices

Fira Player (焰狮影院) is licensed under the Mozilla Public License 2.0 (MPL-2.0).

## Internal / Sister Project Reuse

- **Lekis Music (`moonmusic`)** — MPL-2.0  
  Reusable infrastructure crates (`vfs`, `sync`, `plugin-host`, credential encryption, LAN discovery, design tokens & Flutter responsive shell architecture) adapted into `fira-*`.

## Core Rust Dependencies

All Rust workspace and `fira-node` dependencies are audited via `core/deny.toml` and restricted to permissive / MPL-2.0 licenses (MIT, Apache-2.0, BSD-2-Clause, BSD-3-Clause, ISC, Zlib, MPL-2.0, CC0-1.0, Unlicense). Notable crates include:

- **axum / tokio / tower / reqwest / rustls / ring** — MIT / Apache-2.0 / ISC
- **subtle** (constant-time Bearer token comparison in `fira-node`) — BSD-3-Clause
- **rusqlite** (bundled SQLite WAL + FTS5) — MIT / Public Domain
- **rquickjs** (QuickJS plugin runtime) — MIT
- **wasmi** (WASM plugin sandbox) — MIT / Apache-2.0
- **smb2 / nfs3_client / russh / russh-sftp** — MIT / Apache-2.0 / Unlicense
- **matroska-demuxer / mp4parse / mpeg2ts-reader** — MIT / Apache-2.0 / MPL-2.0
- **ciborium / zstd** — Apache-2.0 / BSD-3-Clause

## Dynamic LGPL Libraries & External Tools (Video Playback & Transcoding)

- **libmpv** — LGPLv2.1+ (built with `-Dgpl=false`, dynamically linked in client bundles; verified by `tools/check-lgpl-mpv.ps1` with zero GPL `libx264`/`libx265`/`libxvid`/`libdvdnav` markers). Windows bundles an LGPL `libmpv-2.dll` built with `-Dlibbluray=enabled` (`libbluray 1.5.2` + `libudfread 1.3.0`). Android `arm64-v8a` release builds dynamically link LGPLv2.1+/LGPLv3 `libmpv.so` (`-Dgpl=false`, FFmpeg `--disable-gpl --enable-version3`) built by `tools/build-android-lgpl-mpv.sh`, statically linking LGPLv2.1+ `libbluray 1.5.1` + `libudfread 1.2.0` (with Android compatibility fixes for `aarch64` JVM discovery, HDMV `INSN_BC`, angle bounds, and BD-J image decode) and MIT `libdovi 3.5.0`, verified for zero GPL markers and DoVi RPU symbols.
- **libbluray / libudfread / libbluray-j2se / libbluray-awt-j2se** — LGPLv2.1+ (VideoLAN; native HDMV & BD-J full Blu-ray disc menu navigation and UDF ISO reading; JARs bundled under `bdj/` on desktop and rebuilt from patched LGPL sources for Android BD-J).
- **FFmpeg** — LGPLv2.1+ (built with `--disable-gpl`, dynamically linked in client playback; invoked strictly as an external host subprocess by optional `fira-node` HLS transcoding).
- **libplacebo** — LGPLv2.1+
- **libdovi** (`quietvoid/dovi_tool`, crate `dolby_vision` `3.5.0`, commit `c0de503453dc05ad6de34052c227e9dd5d6391a0`) — MIT (Dolby Vision RPU parsing library statically linked into Android `arm64-v8a` LGPL `libmpv.so` via `libplacebo` `-Ddovi=enabled -Dlibdovi=enabled`).
- **libass** — ISC

## Isolated BD-J Java Runtime (Separate Directory)

- **OpenJDK 21 LTS (`jlink` minimal JRE, Azul Zulu / Eclipse Temurin)** — GNU General Public License, version 2, with the Classpath Exception (GPLv2+CE)  
  Desktop release bundles include a minimal `jlink`-assembled OpenJDK 21 LTS runtime (`java.base,java.desktop,java.logging,java.xml,java.datatransfer,java.naming,java.prefs`, built from Azul Zulu or Eclipse Temurin OpenJDK 21 LTS) installed inside an isolated `bdj/jre/` directory alongside its unmodified `legal/` notices. It is strictly isolated from Fira Player's MPL-2.0 binaries (never statically linked) and is dynamically loaded by LGPL `libbluray` solely for BD-J interactive Blu-ray disc menus. Java 21 LTS is pinned because Java 24+ removes `SecurityManager` (JEP 486), which `libbluray` BD-J Xlet sandboxing requires.

  - **Windows x64**: Full zero-setup HDMV & BD-J out of the box (`libmpv-2.dll` with `libbluray 1.5.2` + `bdj/` JARs + `bdj/jre/`).
  - **Linux x64 & macOS arm64**: Pre-bundled `bdj/` JARs + `bdj/jre/` (`usr/share/bdj/` in AppImage, `bdj/` in Linux tarball, `Contents/Resources/bdj/` in macOS `.app`). Upstream `Predidit/media-kit` Linux (`-Dlibbluray=disabled`) and macOS `Mpv.xcframework` builds do not currently include `libbluray`; full HDMV/BD-J activates automatically when paired with an LGPL `libbluray`-enabled `libmpv` override.
  - **Android arm64-v8a**: Base APKs do not bundle a JRE; users may optionally install a separate Android bionic ARM64 OpenJDK JRE (GPLv2+CE) and LGPLv2.1+ BD-J JARs into internal app storage (`filesDir/bluray_runtime/`), strictly isolated from Fira Player's MPL-2.0 binaries and dynamically loaded at runtime via `dlopen` only for BD-J interactive Blu-ray disc menus.

## Flutter & Shaders

- **Flutter / Riverpod / flutter_rust_bridge** — BSD-3-Clause / MIT
- **media_kit / media_kit_video** — MIT
- **window_manager** (desktop mini-window & always-on-top controls) — MIT
- **Anime4K** (GLSL real-time upscaling shaders) — MIT

## Vendored Platform Protocols

- **wayland-protocols (`color-management-v1` / `wp_color_management_v1`)** — MIT (Freedesktop `wayland-protocols`, `staging/color-management/color-management-v1.xml`; pre-generated C client protocol bindings vendored at `app/linux/runner/protocols/color-management-v1-client-protocol.h` and `app/linux/runner/protocols/color-management-v1-client-protocol.c` for Linux Wayland native HDR10 output, retaining the verbatim upstream copyright and MIT permission notice).
