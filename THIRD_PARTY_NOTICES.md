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

- **libmpv** — LGPLv2.1+ (built with `-Dgpl=false -Dlibbluray=enabled`, dynamically linked in client bundles; verified by `tools/check-lgpl-mpv.ps1`)
- **libbluray / libudfread / libbluray-j2se** — LGPLv2.1+ (VideoLAN; native HDMV & BD-J full Blu-ray disc menu navigation and UDF ISO reading)
- **FFmpeg** — LGPLv2.1+ (built with `--disable-gpl`, dynamically linked in client playback; invoked strictly as an external host subprocess by optional `fira-node` HLS transcoding)
- **libplacebo** — LGPLv2.1+
- **libass** — ISC

## Flutter & Shaders

- **Flutter / Riverpod / flutter_rust_bridge** — BSD-3-Clause / MIT
- **media_kit / media_kit_video** — MIT
- **window_manager** (desktop mini-window & always-on-top controls) — MIT
- **Anime4K** (GLSL real-time upscaling shaders) — MIT
