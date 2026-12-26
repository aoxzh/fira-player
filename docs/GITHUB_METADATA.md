# GitHub Repository Metadata & v0.3.7 Release Notes

This document contains the recommended GitHub **About** metadata (SEO + GEO optimized) and bilingual **v0.3.7** release notes for **Fira Player (焰狮影院)**.

---

## 1. GitHub Repository Description (About)

> Limit: 350 characters. Recommended copy below is **281 characters**.

```text
Open-source cross-platform NAS & local media player and 4K HDR poster wall (Infuse alternative) built with Rust & Flutter. Direct SMB/WebDAV/NFS/SFTP/Alist + Jellyfin/Emby/Plex, dual libmpv & Android Media3 Dolby Vision, Blu-ray menus, dual subtitles, Trakt sync & Family Profiles.
```

---

## 2. GitHub Topics (20 Tags)

GitHub allows up to 20 lowercase hyphenated topics:

```text
video-player, media-player, poster-wall, nas, webdav, smb, jellyfin, emby, plex, libmpv, media3, dolby-vision, bluray, android-tv, flutter, rust, trakt, infuse-alternative, cross-platform, home-theater
```

---

## 3. Recommended `v0.3.7` GitHub Release Notes (Bilingual EN + 简体中文)

### English

**Fira Player v0.3.7** delivers a major playback, subtitle, library, and family-living-room upgrade across Windows, Android & Android TV, Linux, and macOS.

#### Highlights
- **Dual-Engine HDR / Dolby Vision & Hardware Probing**: Real-time Android display HDR, `MediaCodec` (DV/HEVC/AV1/VP9 10-bit), and HDMI/eARC audio passthrough probing with manual SDR/HDR/DV display override; full Media3 parity (aspect ratio presets, audio boost/DRC/delay, live external/online subtitle mounting, MediaSession/AFR/skip-intro routing); explicit **Dolby Vision Profile (`P5`/`P7`/`P8.1`/`P8.4`/`P10`) & Output Path** badges; runtime `libmpv` **HW→SW decode fallback** notification.
- **Adaptive Disk Read-Ahead Cache & Cellular Data Guard**: Wired configurable playback disk caching into both `libmpv` (`cache-on-disk`) and Android Media3 (`SimpleCache`) with real storage metrics & cleanup, plus an opt-in **Mobile Cellular Streaming Data Guard** (`playback.cellular_warn_enabled`).
- **Dual Subtitles, Remote NAS Subtitle Browser & HDR Subtitle Dimming**: Pair embedded+external or dual external subtitles with independent **secondary position & timing delay**; browse & load subtitles directly from NAS/remote sources inside the player; delete cached downloaded subtitles; enjoy a **live visual subtitle baseline preview**, **HDR/DV subtitle luminance dimming**, **PGS/bitmap format guard**, and 1-click Reset.
- **16:9 Backdrop Wall, Expanded Filter Facets & Smart Collections**: Added a **16:9 Horizontal Backdrop Wall** view mode, expanded Library filters (Resolution, Dynamic Range, Audio Spec, Video Codec, Match Status, Watch Status, Min Rating, Genre, Year), a custom **Smart Collection Rule Builder**, **long-series episode range grid**, **federated local + Direct Mode search**, **6×6 TV DPAD Pinyin keyboard**, and **reduced-motion-aware shimmer skeletons**.
- **Family Profiles, Trakt Bidirectional Progress & Continue Watching Polish**: Exposed full **Family Profiles & Parental Controls** (isolated per-profile progress, Kids Mode, content rating ceilings, salted SHA-256 PINs, TV-DPAD profile switcher), **Trakt.tv `/sync/playback` bidirectional progress sync** (auto + manual), and Continue Watching **"Remove from Continue Watching"** & **"Play from Start"** actions.
- **Core Networking, TLS & Stability Hardening**: Fixed WebDAV Digest nonce rotation, HLS loopback proxy FIFO/EOF handling, BDMV playlist bounds, and SurfSave redirect/cookie/download cleanup; added explicit opt-in **Self-Signed TLS Certificate confirmation** (strictly off by default) and **TV Double-Back-to-Exit** guard.

---

### 简体中文

**焰狮影院（Fira Player）v0.3.7** 为 Windows、Android 与 Android TV、Linux 及 macOS 带来播放内核、字幕体验、海报墙筛选与家庭大屏体验的全面升级。

#### 本次更新亮点
- **双内核杜比视界 / HDR 硬件探测与角标升级**：新增 Android 屏幕 HDR、视频编解码器与 HDMI/eARC 音频直通硬件能力自动探测（支持手动切换 SDR/HDR/DV）；补齐 Media3 画面比例、音频增益/DRC/延迟、在线/外挂字幕即时挂载及 MediaSession/AFR/跳过片头联动；新增**杜比视界 Profile（`P5`/`P7`/`P8.1`/`P8.4`/`P10`）与实际输出路径角标**及 `libmpv` 运行时 **硬解回退软解提示**。
- **磁盘预读缓存与移动流量保护**：正式打通 `libmpv`（`cache-on-disk`）与 Android Media3（`SimpleCache`）可配置磁盘预读缓存及真实空间统计清理；移动端新增**非 Wi-Fi 移动数据播放提醒保护**，防止误耗大流量。
- **双字幕进阶、远程 NAS 字幕浏览与 HDR 字幕降亮**：支持内封+外挂与双外挂组合，新增**副字幕高度与时间延迟独立调节**；支持在播放器内直接浏览并挂载 NAS/远程目录字幕、清理已下载字幕缓存；新增**实时可视化字幕基线预览**、**HDR/DV 字幕亮度衰减**、**PGS 图形字幕保护提示**与一键重置样式。
- **16:9 横版背景墙、多维筛选与智能合集**：新增 **16:9 横版背景墙**视图、多维度筛选（分辨率、动态范围、音频规格、视频编码、匹配状态、观看状态、评分、类型、年份）、自定义**智能合集规则生成器**、**超长剧集分段选集网格**、**本地库 + 直连服务器联合搜索**、**6×6 TV 方向键拼音首字母键盘**及**遵循无障碍减弱动态的骨架屏**。
- **家庭多用户、Trakt 双向进度同步与继续观看增强**：上线完整的**家庭多用户与家长控制**（成员独立进度、儿童模式、内容分级上限、加盐 SHA-256 PIN 锁与 TV 遥控切换）、**Trakt.tv `/sync/playback` 双向播放进度自动/手动同步**，以及继续观看**“从继续观看移除”**与**“从头播放”**快捷操作。
- **底层网络、TLS 安全与稳定性加固**：修复 WebDAV Digest 鉴权轮换、HLS 回环代理 FIFO/EOF、BDMV 播放列表边界与 SurfSave 重定向/Cookie/下载清理问题；新增默认严格关闭的**自签名 TLS 证书显式确认**机制及 **TV 双击返回防误退**保护。
