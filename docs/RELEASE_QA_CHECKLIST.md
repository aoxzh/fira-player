# Fira Player Pre-Release QA Checklist

Use this checklist before cutting any tag (`v*`) or publishing an Android / desktop release.
Every automated gate and physical Android device verification item below must pass and be signed off before release promotion.

---

## 1. Automated Cross-Module Release Gate & P95 Latency Budgets

Run the full automated cross-module release gate locally (and confirm the **`Cross-Module Release Gate & P95 Telemetry`** CI job is green on the target commit):

```sh
# Linux / macOS
sh tools/run-release-gate.sh --release-bench --with-flutter --json-out p95-telemetry.json

# Windows (PowerShell)
pwsh -NoProfile -File tools/run-release-gate.ps1 -ReleaseBench -WithFlutter -JsonOut p95-telemetry.json
```

### Automated Scenarios Verified by CI
- [ ] **Dual temporary SQLite DBs**: sync-then-scan pending replay, collection rename-vs-delete tombstone LWW conflict, multi-profile watch progress & resume isolation (`fira-library`, `fira-sync`, `fira-core`, `fira-node`).
- [ ] **Loopback HTTP media server**: Jellyfin/Emby HLS transcode first `.ts` segment delivery, short/chunked upstream `206 Partial Content` continuation, 720p transcode quality re-negotiation, extensionless nested HLS sub-playlists, >8,192-segment VOD playlists, and local VFS Range proxy (`fira-core`).
- [ ] **201-movie pagination sample**: cross-page consistency with zero duplicates/gaps across AV1 filter, HDR/resolution filters, and `RatingAsc` / `AddedAsc` / `TitleAsc` sorting.
- [ ] **Flutter static analysis & test suite**: `flutter analyze` (0 issues) and `flutter test` (100% pass, including `perf_telemetry_test.dart`).
- [ ] **Compliance**: `tools/check-privacy.{sh,ps1} --tree`, `cargo deny check`, and LGPL dynamic-linking check.

### P95 Latency Budgets (Release Binary, 2,048+ Items)

Download `p95-telemetry.json` from the GitHub Actions **`release-gate`** artifact (or generate via `tools/bench-p95.{sh,ps1} --release --json-out p95-telemetry.json`) and verify against release budgets and the prior release baseline:

| Metric (`bench_p95` / `FiraPerfTelemetry`) | Release Target p95 | CI Hard Ceiling p95 | Regression Rule |
| --- | ---: | ---: | --- |
| `large_library_first_screen` (2,048+ items: page 1 + continue watching + genres) | **<= 80 ms** | <= 600 ms | Investigate if > +25% vs previous tag |
| `playback_startup` (`resolve_playback` + loopback proxy first 4 KiB read) | **<= 50 ms** | <= 400 ms | Investigate if > +25% vs previous tag |
| `seek_recovery` (cross-chunk 64 KiB `206` Range seek over loopback proxy) | **<= 30 ms** | <= 300 ms | Investigate if > +25% vs previous tag |

---

## 2. Real Android Device — Metered / Cellular Network Switching ("Wi-Fi Only")

**Test Hardware**: Physical Android phone/tablet with active Wi-Fi AND cellular SIM (4G/5G) or a Wi-Fi network explicitly marked **Metered** in Android Wi-Fi settings.

### 2A. Offline Downloads (`offline.wifi_only` + `network.metered`)
1. Open **Settings -> Downloads / Offline Cache** and confirm **Wi-Fi Only (`offline.wifi_only`)** is **ON**.
2. Connected to unmetered Wi-Fi, enqueue a large remote video (> 200 MiB) from NAS / Jellyfin / WebDAV.
3. Wait until download progress reaches ~5–15% and verify **Used** and **Reserved** storage space both display accurately.
4. While download is active, **turn off Wi-Fi** so the device switches to cellular data (or switch to a Wi-Fi hotspot marked **Treat as metered** in Android network settings).
   - [ ] Active download pauses promptly without crashing or leaving a corrupted final file.
   - [ ] UI indicates paused due to metered network / Wi-Fi-only policy (`wifi_only_metered`).
   - [ ] Attempting to enqueue a new offline download while on cellular/metered network is blocked with a clear Wi-Fi-only message.
5. Re-enable unmetered Wi-Fi.
   - [ ] Resuming the paused task continues from the existing `.part` offset (does not restart from 0% unless the remote source file changed).
   - [ ] Completing the download converts **Reserved** bytes to **Used** bytes cleanly.
6. Toggle **Wi-Fi Only** to **OFF**, switch back to cellular/metered network, and enqueue/resume a small file.
   - [ ] Download proceeds normally over metered network.

### 2B. Remote Streaming Cellular Data Guard (`playback.cellular_warn_enabled`)
1. Confirm **Settings -> Playback -> Mobile Cellular Warning** (`playback.cellular_warn_enabled`) is **ON**.
2. Switch Android device to cellular data (Wi-Fi OFF) and start playing a **remote** (NAS / Jellyfin / WebDAV) video.
   - [ ] Cellular data warning dialog appears before streaming consumes data.
   - [ ] Selecting **Exit** aborts playback cleanly without background network reads.
   - [ ] Selecting **Continue** starts playback and suppresses repeat prompts for the same session.
3. Play a **local on-device / offline cached** video while on cellular data.
   - [ ] No cellular warning dialog is shown.

---

## 3. Real Android Device — Dual-Backend (`libmpv` <-> `Media3`) Pause Preservation

**Test Fixtures**: One SDR 1080p MKV and one 10-bit HDR10 or Dolby Vision MKV/MP4 with duration > 10 minutes.

1. Start playback using **`libmpv`** (`FiraActivePlaybackKernel.libmpvTexture`), seek to ~02:00, and tap **Pause**.
   - [ ] Video freezes cleanly; play/pause icon shows paused state.
2. Open the playback backend selector and switch from **`libmpv` -> `Media3`** (`FiraActivePlaybackKernel.androidMedia3`) **while paused**.
   - [ ] Media3 initializes on the HDR/DV `SurfaceView` near ~02:00.
   - [ ] Playback **remains paused** (does NOT auto-resume audio or advance the timeline on its own).
   - [ ] Tapping **Play** resumes smoothly with synced audio/video.
3. Seek to ~04:00 on **`Media3`**, tap **Pause**, and switch **`Media3` -> `libmpv`** **while paused**.
   - [ ] `libmpv` opens near ~04:00 and **remains paused** (no accidental auto-play).
   - [ ] Tapping **Play** resumes cleanly without audio stutter or black screen.
4. Repeat a pause check across **screen lock / app background -> foreground** and **Picture-in-Picture** on both `libmpv` and `Media3`.
   - [ ] Paused state is never lost on lifecycle resume; active playback pauses cleanly on audio-focus loss (e.g. incoming call / alarm).

---

## 4. Real Android Device — Pre-Selected Embedded Audio/Subtitle & Subtitle-Off on Media3

**Test Fixture**: Multi-track MKV/MP4 containing >= 2 embedded audio tracks (e.g. Japanese + English/Chinese) and >= 2 embedded subtitle tracks (e.g. Chinese + English SRT/ASS/PGS), plus an optional external `.srt` sidecar.

### 4A. Pre-Selected Embedded Audio & Subtitle Entry into Media3
1. Before entering Media3 (from media detail track selector or while playing on `libmpv`), pre-select a **non-default** embedded audio track (e.g. Track #2) and a **non-default** embedded subtitle track (e.g. Track #2).
2. Start playback on **`Media3`** (or switch from `libmpv` -> `Media3`).
   - [ ] Audio immediately outputs the pre-selected Track #2 (verify by ear AND in the track drawer active checkmark).
   - [ ] Subtitle immediately renders the pre-selected Track #2 (verify on screen AND in the track drawer).
3. Switch embedded audio tracks live inside Media3 (Track #2 -> Track #1 -> Track #2).
   - [ ] Audio switches within ~1 s without stalling video or desyncing A/V.

### 4B. Explicit Subtitle-Off Persistence on Media3
1. While an embedded subtitle is actively rendering on **`Media3`**, open the subtitle menu and select **Off (关闭字幕)**.
   - [ ] On-screen subtitle clears immediately (no frozen lingering cue).
   - [ ] Seek forward +30 s and backward -15 s: subtitles **remain off** (do NOT snap back to default or forced track).
   - [ ] Pause and resume playback: subtitles **remain off**.
   - [ ] Switch `Media3` -> `libmpv` -> `Media3` (if applicable) or exit and resume the same item: subtitle-off preference is respected.
2. Re-enable an embedded subtitle track, then mount an **external sidecar / online subtitle** on Media3.
   - [ ] External UTF-8/GB18030 Chinese subtitle renders cleanly without garbled characters.
   - [ ] Selecting **Off** again clears the external subtitle cleanly.

---

## 5. Cross-Module UI Spot Checks (Quick Smoke)

- [ ] **Sync UI**: Settings -> Sync displays **Applied** and **Pending Match** counts separately; **Retry after scan** button resolves pending items once media is scanned.
- [ ] **Profiles**: Switching between two profiles reloads home/detail/search/resume progress independently for the same movie.
- [ ] **Player Stream Info HUD**: Shows actual file version label, Direct Play vs Transcode mode, and requested vs actual bitrate; switching Jellyfin/Emby quality (e.g. Original <-> 720p) updates HUD and stream smoothly.
- [ ] **Offline Source Replacement**: Modifying/replacing the upstream file triggers a clear **Re-download** prompt rather than silent corruption.

---

## 6. Release Sign-Off Record

| Field | Value |
| --- | --- |
| Release Tag / Commit SHA | `v0.4.1` / `<commit-sha>` |
| Android Test Device & OS | `<Model, Android API level>` |
| CI `release-gate` Run URL | `<GitHub Actions URL>` |
| `large_library_first_screen` p95 | `<XX.X ms>` |
| `playback_startup` p95 | `<XX.X ms>` |
| `seek_recovery` p95 | `<XX.X ms>` |
| QA Sign-Off | `<Name / Date>` |
