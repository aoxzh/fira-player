# Third-Party Notices

Fira Player (焰狮影院) is licensed under the Mozilla Public License 2.0 (MPL-2.0).

## Internal / Sister Project Reuse

- **Lekis Music (`moonmusic`)** — MPL-2.0  
  Reusable infrastructure crates (`vfs`, `sync`, `plugin-host`, credential encryption, LAN discovery, design tokens & Flutter responsive shell architecture) adapted into `fira-*`.

## Core Rust Dependencies

All Rust workspace dependencies are audited via `core/deny.toml` and restricted to permissive / MPL-2.0 licenses (MIT, Apache-2.0, BSD-2-Clause, BSD-3-Clause, ISC, Zlib, MPL-2.0, CC0-1.0, Unlicense).

## Dynamic LGPL Libraries (Video Playback)

- **libmpv** — LGPLv2.1+ (built with `-Dgpl=false`, dynamically linked)
- **FFmpeg** — LGPLv2.1+ (built with `--disable-gpl`, dynamically linked)
- **libplacebo** — LGPLv2.1+
- **libass** — ISC
- **media_kit / media_kit_video** — MIT
- **Anime4K** (planned Phase 2 shaders) — MIT
