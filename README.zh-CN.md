<div align="center">

<img src="icon.webp" alt="焰狮影院 Logo" width="112" height="112" />

# 焰狮影院 · Fira Player

**开源跨平台 NAS / 本地全能 4K HDR 影音播放器与个人海报墙 · 无需部署服务端，开箱即看**

[![最新版本](https://img.shields.io/badge/Release-v0.5.10-FF6B1A.svg)](https://github.com/aoxzh/fira-player/releases)
[![CI 状态](https://img.shields.io/github/actions/workflow/status/aoxzh/fira-player/ci.yml?branch=main&label=CI&color=5CE1FF)](https://github.com/aoxzh/fira-player/actions/workflows/ci.yml)
[![开源协议: MPL-2.0](https://img.shields.io/badge/License-MPL--2.0-FFB838.svg)](LICENSE)
[![核心: Rust](https://img.shields.io/badge/Core-Rust-FF6B1A.svg)](core/)
[![界面: Flutter](https://img.shields.io/badge/UI-Flutter-02569B.svg)](app/)
[![支持平台](https://img.shields.io/badge/Platforms-Windows%20%7C%20Android%20%E4%B8%8E%20TV%20%7C%20Linux%20%7C%20macOS-0A080C.svg)](#安装与下载)

**[English](README.md)** · **简体中文** · **[🌐 官网主页](https://fira.aoxzh.org/)** · **[Releases 下载](https://github.com/aoxzh/fira-player/releases)** · **[Docker 部署指南](docker/README.md)** · **[设计 Token](design/tokens.json)** · **[第三方声明](THIRD_PARTY_NOTICES.md)**

</div>

> **焰狮影院（Fira Player）** 是一款完全免费、开源（**MPL-2.0**）、隐私优先的**跨平台本地 / NAS 影音播放器与个人海报墙**，由 **Rust 媒体库与 VFS 核心** + **Flutter 跨平台界面** + **双播放内核（LGPL 动态链接 `libmpv` + Android Media3 HDR10/HLG）** 驱动。原生面向 **Windows、Android、Android TV、Linux、macOS** 打造，同时也是 **[月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music)** 的影音姐妹项目，**无需在 NAS 上部署任何服务端**，即可直连本机目录与 **SMB 2/3、WebDAV、NFSv3、SFTP、OpenList / Alist、DLNA** 自动刮削 4K 海报墙，流畅播放 4K HDR / 杜比视界、特效番剧及交互式**蓝光 BDMV / DVD / ISO 原盘菜单**；并原生聚合 **Jellyfin / Emby / Plex 零扫库直连模式**、**Trakt.tv 双向进度同步**、**双外挂/双语字幕**、**家庭多用户与家长控制**，以及按需部署的同源无头 Docker 节点 **`fira-node`**。

---

## 核心特色

<table>
<tr>
<td width="50%" valign="top">

### 双内核 4K HDR / 杜比视界（`libmpv` + Android Media3）与蓝光原盘菜单
桌面端采用 LGPL 动态链接 **`libmpv`**（Windows / Linux 原生 `gpu-next` 10-bit HDR、macOS Metal EDR、`libplacebo` 色调映射、完整 `libass`、实时 **Anime4K** 超分）；Android 与 Android TV 搭载 **Media3（ExoPlayer）SurfaceView HDR10/HLG 内核**（`OkHttp` HTTP/2、HDMI/eARC 音频直通、API 28+ `DynamicsProcessing` 夜间 DRC 与人声增强、音画/字幕延迟、逐帧步进、1 Hz 实时统计浮层与章节/跳过片头）。Android 自动模式下，已探测支持的 HDR10 / HLG 影片路由至 Media3，杜比视界保守保留在 `libmpv`（Profile 5 优先尝试 `gpu-next`，并可选启用不含逐帧 RPU 元数据的实验性静态 GLSL 着色器回退；手动 Media3 DV 仍标为未验证）。内置**杜比视界 Profile 与输出路径角标**、**4 路流水线预取 `127.0.0.1` Rust Range 代理**（`moka` SMB/NFS/WebDAV 缓存 + 8 深度流水线 SFTP），以及**蓝光 BDMV / DVD / ISO 交互式原盘菜单**（基于 `libbluray` 的 HDMV / BD-J，支持远程 NAS BDMV 目录与纯 Rust UDF/ISO-9660 远程 `.iso` 原盘直连串流）。

</td>
<td width="50%" valign="top">

### 自定义分类影库、本地 NFO 严格优先与 16:9 横版背景墙
直连 **本地目录、SMB 2/3、OpenList / Alist 原生 REST API v3、WebDAV、NFSv3、SFTP、`.strm` 与 DLNA/UPnP**，搭载并发 `(size, mtime)` **增量扫库**、**无限自定义分类影库**（电影/剧集/番剧/混合/家庭视频，自由绑定多目录与首页 2×2 拼图媒体货架及儿童模式可见性）、家庭/外出故障转移、**自签名 TLS 显式确认**与**网络共享测速**。严格执行**本地 NFO / Emby 元数据优先、绝不自动覆写**（支持 `season.nfo`、扩展 Emby XML 与本地图片优先级排序，手动匹配时按需勾选覆写），搭配竖版海报墙、**16:9 横版背景墙**、多维筛选与**智能合集规则生成器**。

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 双字幕、字幕落盘持久化、CJK 自动编码与多源在线字幕
完整支持 **`libass`** ASS/SSA、SRT、WebVTT、PGS/SUP，支持**双字幕**（内封+外挂 / 双外挂 + 副字幕高度与延迟独立调节）与 **Mozilla `chardetng` + `encoding_rs` CJK 编码自动识别**。在线下载字幕**直接落盘至影片/剧集/蓝光原盘根目录**（实时写入 SQLite 并支持重开自动发现及只读源 FNV-1a 缓存兜底）。内置**播放器内远程 NAS 字幕浏览**、**多源在线字幕搜刮与整季批量下载**（**SubtitleCat / 迅雷 CID / 射手 MD5 / 可选 OpenSubtitles**）、**可视化基线预览**、**HDR/DV 字幕亮度衰减**、无损 **AI 双语字幕翻译**及 **B 站 / 弹弹 play 弹幕**。

</td>
<td width="50%" valign="top">

### Jellyfin / Emby / Plex 零扫库直连、Trakt 双向同步与家庭多用户
专为大型 **Jellyfin / Emby / Plex** 媒体库提供**零扫库直连模式**，免本地扫描秒开浏览，并支持**本地库 + 直连服务器联合搜索**与**双向**已看/进度/片头片段同步。集成 **Trakt.tv 双向播放进度同步（`/sync/playback`）、观影历史与实时 Scrobble**（及 **Bangumi.tv / Simkl**）、**家庭多用户与家长控制**（各成员独立“继续观看”与进度、**儿童模式**、内容分级上限、加盐 SHA-256 4 位 PIN 锁与 TV 遥控切换）、**自动 HLC + LWW** 跨端同步（`.fira/sync/` 或 `fira-node`）以及可暂停/恢复的 `.part` 断点续传离线下载。

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 专业影院播控、可配置磁盘预读缓存与 10-Foot TV 大屏体验
统一四标签影院控制抽屉，支持 **0.1× 精细倍速（`0.2×–4.0×`）**、**可配置播放磁盘预读缓存**（同时打通 `libmpv` 与 Media3 `SimpleCache`）、**移动数据流量提醒保护**、A-B 循环、画质 EQ、双指捏合缩放、旋转翻转、音频增益/夜间 DRC/响度均衡/人声增强/音画延迟、章节刻度条、BIF/WebVTT 与实时缩略图预览、片头片尾跳过（一键“标记此处为片头/片尾”）、继续观看**“从继续观看移除”与“从头播放”**、超长剧集分段选集网格、**TV 遥控双击返回防误退**、**6×6 TV 方向键拼音首字母键盘**、Android 后台音频 + `MediaSession` + 24p AFR、**Windows/macOS 桌面自动帧率匹配（AFR）**、**Windows SMTC / macOS 正在播放 / Linux MPRIS2** 系统媒体控制、**桌面无边框比例锁定画中画（PiP）小窗**、**Fira Connect 手机遥控器**与 `fira://` 深度链接。

</td>
<td width="50%" valign="top">

### 纯净本地核心 + 默认关闭的官方模块化插件与隐私零遥测
开箱即纯净本地与 NAS 影院体验，三大**官方模块化插件全部默认关闭**：**在线番剧（Kazumi JSON 规则）**、**IPTV 电视直播（M3U/M3U8 + XMLTV EPG + 多线路切换）**与 **NSFW 在线元数据 / SurfSave 嗅探与隐私片库**（支持本地/NAS 目录直连导入 PIN 隐私片库、退后台自动上锁、缩略图模糊、启用前强制 18+ 合规确认，商店渠道永久隐藏），并内置用户手动完成的**可视化内嵌浏览器验证**与清晰的第三方片源故障归因提示；同时支持 **Fira Plugin API 1.0**（QuickJS + `wasmi` WASM + Ed25519 验签）。**本体绝不内置任何第三方片源、频道或成人内容。** 采用 **Obsidian Cinema UI Kit**，支持 **简体中文、繁體中文、English、日本語**。

</td>
</tr>
</table>

---

## 界面预览

<table>
<tr>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-poster-wall.jpg" alt="焰狮影院桌面端首页与 4K NAS 海报墙" width="100%" />
<br /><sub><strong>桌面端首页与 4K NAS 海报墙</strong></sub>
</td>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-cinema-player.jpg" alt="焰狮影院影院播放 OSD、AI 双语字幕与 Anime4K 样式工作台" width="100%" />
<br /><sub><strong>影院播放 OSD、AI 双语字幕与 Anime4K / 字幕样式工作台</strong></sub>
</td>
</tr>
<tr>
<td width="50%" align="center">
<img src="docs/screenshots/mobile-showcase.jpg" alt="焰狮影院移动端首页、影片详情与可选零片源在线追番" width="100%" />
<br /><sub><strong>移动端首页、影片详情与零片源在线追番</strong></sub>
</td>
<td width="50%" align="center">
<img src="docs/screenshots/desktop-bluray-menu.jpg" alt="焰狮影院交互式蓝光 BDMV HDMV 与 BD-J 原盘菜单" width="100%" />
<br /><sub><strong>交互式蓝光原盘菜单（BDMV / HDMV / BD-J · libbluray）</strong></sub>
</td>
</tr>
</table>

---

## 能力对比矩阵

**焰狮影院（Fira Player）** 与 **Infuse**、**Nova Video Player**、**Kodi** 及 **Jellyfin / Emby** 客户端的核心差异：

| 核心能力 | **焰狮影院（Fira Player）** | **Infuse** | **Nova Video Player** | **Kodi** | **Jellyfin / Emby 客户端** |
|---|---|---|---|---|---|
| **开源免费（无订阅付费墙）** | **MPL-2.0**，完全免费 | 闭源 / Pro 订阅制 | Apache-2.0 免费 | GPL-2.0 免费 | 开源 / 部分付费 |
| **支持平台** | **Windows / Android 与 TV / Linux / macOS** | 仅限 Apple 生态 | 仅限 Android / TV | 跨平台 | 跨平台 |
| **免服务端直连 NAS（SMB / WebDAV / NFS / SFTP / Alist）** | 原生内置，零部署 | 原生内置 | 原生内置 | 原生内置 | 必须先搭建服务端 |
| **统一聚合 Jellyfin / Emby / Plex 直连模式** | 原生内置（零扫库 + 联合搜索） | 原生内置（仅 Apple） | 仅 DLNA/UPnP | 依赖插件 | 单一服务端生态 |
| **双内核（`libmpv` + Android Media3 HDR10/HLG）** | 原生内置 + 硬件能力探测（杜比视界保守走 `libmpv`） | 自研 Apple 引擎 | 自研 / MediaCodec | VideoPlayer (FFmpeg) | 依赖各端实现 |
| **交互式蓝光 BDMV / DVD / ISO 原盘菜单** | 原生 HDMV/BD-J（本地）+ 远程 BDMV 与 NAS `.iso` UDF/ISO-9660 直连串流 | 基础标题播放（无完整 BD-J） | 有限支持 | 支持（需额外配置） | 无原生 BD-J 菜单 |
| **完整 `libass` + 双字幕 + AI 双语翻译 + 弹幕** | 原生一体支持（含 HDR 字幕降亮） | ASS 有限 / 无 AI 与弹幕 | 基础 SRT/ASS | 依赖插件 | 依赖各端实现 |
| **Trakt 双向进度同步与家庭多用户家长控制** | 原生内置（`/sync/playback` + 儿童锁） | 需 Pro 订阅 / iCloud | 基础 Trakt / 无家庭账号 | 依赖插件 / 配置文件 | 由服务端管理账号 |
| **开箱即用现代 TV 10-Foot / 折叠屏 / 桌面 UI** | 统一 Obsidian Cinema 套件 | 原生 Apple 风格 | Android / TV 界面 | 依赖皮肤折腾 | 依赖各端实现 |

> [!NOTE]
> **零内置片源与合规说明** — 焰狮影院本体**不内置、不预装、不托管任何第三方影视/番剧规则、IPTV 频道或版权片源**。如需在线追番功能，用户可自行通过本地文件、自定义 URL 或剪贴板导入兼容 Kazumi 格式的 JSON 规则，或安装 Fira Plugin API 1.0 社区插件；应用商店渠道构建会自动隐藏 `source` / `rule` 目录分类及隐私片库。

---

## 快速上手

1. **下载安装** — 从下方 [安装与下载](#安装与下载) 获取对应系统的签名安装包、APK、AppImage 或 DMG。
2. **添加片源（零服务端门槛）** — 进入**媒体源**添加本机文件夹、NAS 共享（**SMB 2/3、WebDAV、NFSv3、SFTP、OpenList/Alist、DLNA**），或一键连接现有 **Jellyfin / Emby / Plex**（支持**零扫库直连模式**）。
3. **即刻观影** — 自动构建 4K 竖版海报墙与 16:9 横版背景墙，自动探测硬件输出 **杜比视界 / HDR10**，并可通过 **Trakt.tv**、NAS 共享 `.fira/sync/` 或可选 **`fira-node`** 在多设备间无缝续播。

---

<a id="安装与下载"></a>

## 安装与下载（v0.5.10）

所有安装包与便携包均由 GitHub Actions 自动构建，并附带可供校验的 [`SHA256SUMS.txt`](https://github.com/aoxzh/fira-player/releases)。

| 平台 | 当前版本 | 下载包与说明 |
|---|---|---|
| **Windows**（10/11 x64） | **v0.5.10** | [`fira-player-0.5.10-windows-x64-setup.exe`](https://github.com/aoxzh/fira-player/releases) *（免管理员安装器）* · [`fira-player-0.5.10-windows-x64.zip`](https://github.com/aoxzh/fira-player/releases) *（绿色便携 ZIP）* |
| **Android 与 Android TV**（8.0+ arm64 · 手机 / 平板 / 折叠屏 / 电视） | **v0.5.10** | [`fira-player-0.5.10-android-arm64.apk`](https://github.com/aoxzh/fira-player/releases) *（正式签名 APK，内置 SHA-256 校验自动更新；无需 Google 服务）* |
| **Linux**（x86_64） | **v0.5.10** | [`fira-player-0.5.10-linux-x64.AppImage`](https://github.com/aoxzh/fira-player/releases) *（AppImage 单文件）* · [`fira-player-0.5.10-linux-x64.tar.gz`](https://github.com/aoxzh/fira-player/releases) *（便携压缩包）* |
| **macOS**（Apple Silicon arm64） | **v0.5.10** | [`fira-player-0.5.10-macos-arm64.dmg`](https://github.com/aoxzh/fira-player/releases) *（DMG 安装镜像）* · [`fira-player-0.5.10-macos-arm64.tar.gz`](https://github.com/aoxzh/fira-player/releases) *（压缩归档）* |
| **`fira-node`**（可选无头 NAS 节点） | **v0.5.10** | [Linux / Windows / macOS 单二进制](https://github.com/aoxzh/fira-player/releases) · `ghcr.io/aoxzh/fira-node:latest`（`amd64` / `arm64`） |

### 可选：在 NAS 上一行部署 `fira-node`（Docker）

本地及局域网观影**完全无需部署服务端**。仅当你希望在 **群晖 DSM、飞牛 fnOS、Unraid 或 TrueNAS SCALE** 上获得外网 HLC 同步中枢、7×24 定时扫库或硬件 HLS 转码（VAAPI / Intel QSV / NVIDIA NVENC / VideoToolbox）时按需启用：

```bash
export FIRA_NODE_TOKEN="$(openssl rand -hex 32)"
docker compose -f docker/docker-compose.yml up -d
```

硬件直通配置与 HTTP API 详见 **[`fira-node` Docker 部署指南](docker/README.md)** 与 **[`docker-compose.yml`](docker/docker-compose.yml)**。

---

## 支持协议、格式与技术规格

| 类别 | 支持详情 |
|---|---|
| **视频、HDR/DV 与蓝光原盘** | MKV、MP4、M4V、MOV、TS / M2TS、WebM、AVI、FLV、**蓝光 BDMV 原盘（`index.bdmv` / `MovieObject.bdmv` / `*.mpls` / `STN_table`）**、本地与**远程 NAS 蓝光/DVD `.iso` 原盘直连串流**（纯 Rust UDF 1.02–2.60 / ISO-9660 `Vfs`，无需下载整盘）与 **`.strm`**；H.264、HEVC（H.265）、AV1、VP9；4K **HDR10+ / HDR10 / HLG / 杜比视界**（Android Media3 SurfaceView 自动路由已探测 HDR10/HLG，手动 DV 未验证；PC 原生 `gpu-next` 10-bit HDR、macOS Metal EDR 与 `libmpv` `gpu-next` / `libplacebo` 色调映射，以及可选实验性静态 DoVi P5 GLSL 回退，不处理逐帧 RPU 元数据）；基于 `libbluray` 的 HDMV / BD-J 交互式蓝光菜单与原生 `bd://` `discnav` 遥控 |
| **本地、NAS 与网络协议** | 本地目录、**SMB 2/3**、**OpenList / Alist 原生 REST API v3**、**WebDAV**（含 Digest 鉴权轮换）、**NFSv3**、**SFTP**、**DLNA/UPnP `ContentDirectory:1`**、家庭/外出地址自动故障转移、**自签名 / 非受信任 TLS 证书显式确认**（默认关闭）、**网络共享测速**、可选 **IPTV 电视直播**（Extended M3U/M3U8 + XMLTV EPG + 多线路切换，零内置源） |
| **媒体服务器与观影同步** | **Jellyfin / Emby / Plex** 原生接入，支持**零扫库直连模式**、联合搜索与**双向**已看/进度/`MediaSegments` 同步；**Trakt.tv 双向播放进度（`/sync/playback`）、历史与实时 Scrobble**（OAuth2 设备码 + 自动同步）、**Bangumi.tv** 与 **Simkl**（系统钥匙串加密） |
| **播放内核与专业播控** | 双内核 **LGPL `libmpv`** + **Android Media3**（硬件 HDR/解码/音频直通自动探测 + 手动 SDR/HDR/DV 切换）；`127.0.0.1` 一次性 Token Rust 回环 Range 代理；**可配置磁盘预读缓存**（`libmpv` + Media3 `SimpleCache`）；运行时 **HW→SW 硬解回退提示**；**移动网络流量保护弹窗**；**0.1× 精细倍速（`0.2×–4.0×`）**、Anime4K 超分、画质 EQ、双指捏合缩放、A-B 循环、旋转翻转、音频增益/夜间 DRC/响度均衡/人声增强/延迟、章节刻度条、BIF/WebVTT 与实时缩略图、片头片尾自动跳过（一键标记当前位置）、分类错误恢复与播放结束页、**TV 双击返回防误退**、Android 后台音频/`MediaSession`/24p AFR、**Windows/macOS 桌面 AFR**、**Windows SMTC / macOS 正在播放 / Linux MPRIS2**、**桌面无边框比例锁定 PiP 置顶小窗**、**Fira Connect 手机遥控器**、外部播放器启动器（`mpv` / `IINA` / `PotPlayer` / `VLC` / `MX Player`） |
| **字幕、双字幕、AI 与弹幕** | 完整 **`libass`** ASS/SSA、SRT、WebVTT、PGS/SUP；**双字幕**（内封+外挂 / 双外挂 + 副字幕高度与延迟独立调节）；**播放器内远程 NAS 字幕浏览挂载**；多源在线字幕搜刮与**整季批量在线字幕下载**（**SubtitleCat / 迅雷 CID / 射手 MD5 / 可选 OpenSubtitles**，并发限流、跳过已有字幕、`.zip`/`.gz` + CJK 自动解码，支持删除缓存字幕）；**实时可视化字幕基线预览**、**HDR/DV 字幕亮度衰减**、**PGS 图形字幕保护提示**、一键重置样式；无损保留特效标签的 **AI 双语字幕翻译**（OpenAI / DeepSeek / Ollama / HY-MT）；B 站 XML/JSON 与弹弹 play 弹幕（随倍速自适应） |
| **海报墙、筛选、家庭档案与同步** | 竖版海报墙、**16:9 横版背景墙**、列表与文件夹视图、A-Z 索引、超长剧集分段选集网格、继续观看去重与**“移除继续观看”/“从头播放”**、随机播放、**减弱动态无障碍骨架屏**；**多维筛选条件**（分辨率、动态范围、音频规格、视频编码、匹配状态、内容分级、出品方、类型、年份）+ **智能合集规则生成器**；**家庭多用户与家长控制**（儿童模式、分级上限、加盐 SHA-256 PIN 锁、独立进度）；**6×6 TV 方向键拼音首字母键盘**；Kodi/Jellyfin/TMM NFO 解析与原子导出、TMDB / Bangumi 刮削、媒体库体检报告、演职员作品墙；**自动 HLC + LWW** 无服务器同步（`.fira/sync/` 与 `fira-node`）、**可暂停/恢复 `.part` 断点续传离线下载**、JSON 配置备份与恢复 |
| **插件、多语与隐私合规** | 默认关闭的三大官方模块化插件（在线番剧 Kazumi JSON 规则、IPTV 直播电视、PIN 加密 NSFW 元数据 / SurfSave 与隐私片库）+ **Fira Plugin API 1.0**（QuickJS + `wasmi` WASM + Ed25519 验签 + 域名白名单）；**四语界面**（简体中文 / 繁體中文 / English / 日本語）；**10-Foot TV 大屏**与折叠屏双栏/悬停模式；100% 本地 SQLite + 系统钥匙串加密；零账号、零遥测、零广告 |

---

## 技术架构与源码构建

| 层级 | 技术栈 | 目录 |
|---|---|---|
| **影音、VFS 与资料库核心** | Rust 2021、tokio、SQLite（WAL + FTS5 + 拼音索引）、纯 Rust 容器探测、本地 Range 代理 | [`core/`](core/) |
| **FFI 桥接层** | `flutter_rust_bridge` v2 | [`core/crates/fira-bridge`](core/crates/fira-bridge) |
| **跨平台影院界面与播放** | Flutter + Riverpod + LGPL `libmpv`（`media_kit`）+ Android Media3（ExoPlayer）+ ARB 本地化 | [`app/`](app/) |
| **沙箱插件运行时** | QuickJS 工作池 + `wasmi` WASM + 声明式规则 + Ed25519 验签 | [`core/crates/fira-plugin-host`](core/crates/fira-plugin-host) |
| **可选无头 NAS 节点** | Axum 远程同步中枢、7×24 扫描器与 FFmpeg 硬件 HLS 转码（`fira-node`） | [`core/bins/fira-node`](core/bins/fira-node) |
| **设计系统 Token** | Flame Cinema 跨平台色彩、排版与动效规范 | [`design/tokens.json`](design/tokens.json) |

<details>
<summary><strong>目录结构与常用构建命令</strong></summary>

```text
core/                 Rust 工作区（fira-types / vfs / media-probe / library / scanner /
                      enrich / sync / plugin-host / core / bridge，以及可选 bins/fira-node）
app/                  Flutter 客户端（Windows / Android & TV / Linux / macOS，Cargokit 自动编 Rust）
docker/               多架构 fira-node Dockerfile、docker-compose.yml 与 NAS 部署文档
design/               Flame Cinema 设计 Token 规范
tools/                隐私与 LGPL 合规自动检查脚本
```

**开发环境**：Rust stable（[`core/rust-toolchain.toml`](core/rust-toolchain.toml)）、Flutter stable、JDK 21 + NDK `28.2.13676358`（Android）、Visual Studio C++ MSVC（Windows）。

```bash
# Rust 核心工作区：静态检查与测试
cargo clippy --manifest-path core/Cargo.toml --workspace --all-targets -- -D warnings
cargo test --manifest-path core/Cargo.toml --workspace

# 可选无头节点 fira-node
cargo clippy --manifest-path core/bins/fira-node/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path core/bins/fira-node/Cargo.toml

# Flutter 客户端：多语生成、静态分析与测试
cd app && flutter pub get && flutter gen-l10n && flutter analyze && flutter test

# 正式发布构建
cd app && flutter build apk --release --target-platform android-arm64
cd app && flutter build windows --release
cd app && flutter build linux --release
```

</details>

---

<a id="faq"></a>

## 常见问题（FAQ）

<details>
<summary><strong>焰狮影院（Fira Player）是什么？</strong></summary>

**焰狮影院（Fira Player）** 是一款完全免费、开源（**MPL-2.0**）的跨平台本地与 NAS 影音播放器及个人海报墙，采用 **Rust** 核心与 **Flutter** 界面构建。无需搭建服务端，即可直接播放本机、NAS（**SMB、WebDAV、NFSv3、SFTP、OpenList/Alist、DLNA**）或 **Jellyfin / Emby / Plex** 中的 4K HDR / 杜比视界影片、番剧和蓝光原盘菜单，零订阅付费、零账号体系、零遥测。

</details>

<details>
<summary><strong>焰狮影院与 Infuse、Nova Video Player、Kodi 相比有什么区别？</strong></summary>

- **对比 Infuse：** Infuse 仅限 Apple 生态，且杜比视界、Trakt 同步和 NAS 高级功能需要订阅 Pro。焰狮影院原生面向 **Windows、Android、Android TV、Linux、macOS** 提供免服务端 NAS 海报墙、Jellyfin/Emby/Plex 直连、HDR10/HLG 与保守杜比视界播放、家庭多用户与 Trakt 双向同步，且 100% 开源免费（MPL-2.0），并内置完整 `libass` 特效字幕、Anime4K、弹幕与交互式蓝光 BD-J 菜单。
- **对比 Nova Video Player：** Nova 仅支持 Android。焰狮影院覆盖桌面与 Android/TV 四大平台，具备 `libmpv` + Android Media3 双内核、Jellyfin/Emby/Plex 零扫库直连、16:9 横版背景墙、智能合集规则、双字幕与 AI 双语字幕翻译。
- **对比 Kodi：** Kodi 生态庞大但上手与皮肤配置门槛高；焰狮影院开箱即提供统一的现代影院界面（适配触控、键鼠、折叠屏与 10-Foot TV 遥控），并由内存安全的 Rust VFS 与 SQLite 核心驱动。

</details>

<details>
<summary><strong>目前支持哪些操作系统与设备？</strong></summary>

官方发布提供 **Windows 10/11（x64）**、**Android 8.0+（arm64，涵盖手机、平板、折叠屏与 Android TV）**、**Linux（x86_64 AppImage 与压缩包）** 以及 **macOS（Apple Silicon arm64）**。此外可按需在 Linux / Windows / macOS 或群晖 DSM、飞牛 fnOS、Unraid、TrueNAS SCALE 的 Docker 环境中部署可选无头节点 **`fira-node`**（`amd64` / `arm64`）。

</details>

<details>
<summary><strong>是否支持杜比视界（Dolby Vision）、HDR10 与蓝光 BDMV / DVD / ISO 导航菜单？</strong></summary>

**支持，Android 端对杜比视界采用保守策略。** 在 **Android / Android TV** 上，焰狮影院会自动探测屏幕 HDR、视频编解码器与 HDMI/eARC 音频直通能力，将已验证支持的 **HDR10 / HLG** 片源路由至原生 **Android Media3 SurfaceView**。由于 Android 杜比视界各 Profile 硬件能力尚未完成运行时验证，自动模式会将**杜比视界**保守留在 `libmpv`（Profile 5 会优先尝试 `gpu-next` / `libplacebo`，实际 RPU 能力取决于构建配置；并可选启用不含逐帧 RPU 元数据的**实验性静态 GLSL 着色器回退**；手动 Media3 DV 仍标为未验证）。输出角标会展示当前内核与输出路径。在 **Windows / Linux / macOS** 上通过 `libmpv` 原生 10-bit `gpu-next` / Metal EDR 输出 HDR。光盘方面支持基于 `libbluray` 的交互式 **HDMV 与 BD-J 蓝光 BDMV 菜单**、本地 **DVD / `.iso`** 导航（桌面端内置隔离精简 OpenJDK 21 LTS），以及远程 NAS **BDMV 目录**与基于纯 Rust UDF/ISO-9660 `Vfs` 的**远程 `.iso` 蓝光/DVD 原盘**直接串流播放（无需下载完整镜像）。

</details>

<details>
<summary><strong>使用焰狮影院必须先部署 Jellyfin / Emby / Plex 或 fira-node 吗？</strong></summary>

**完全不需要。** 你可以直接通过 **SMB 2/3、WebDAV、NFSv3、SFTP、OpenList / Alist 或 DLNA** 添加 NAS 共享目录或本机文件夹，焰狮影院会在客户端本地完成刮削、海报墙构建与 4K HDR 播放。如果你已经部署了 **Jellyfin、Emby 或 Plex**，也可以通过**零扫库直连模式**原生接入并统一搜索浏览。

</details>

<details>
<summary><strong>是否支持 Trakt.tv 进度同步和家庭多用户家长控制？</strong></summary>

**支持。** 内置 **Trakt.tv OAuth2 设备码**登录，支持**双向播放进度同步（`/sync/playback`）**、已看历史与实时 Scrobble（同时支持 **Bangumi.tv** 与 **Simkl**）。**家庭多用户与家长控制**为每位家庭成员隔离“继续观看”与观影进度，支持**儿童模式**、内容分级上限（G / PG / PG-13 / R / TV-MA）与加盐 SHA-256 4 位 PIN 密码保护，并适配电视遥控器快速切换。

</details>

<details>
<summary><strong>如何确保 libmpv、libbluray 与 FFmpeg 的 LGPL 开源协议合规？</strong></summary>

核心 Rust 代码、`fira-node` 与 Flutter 客户端采用 **MPL-2.0** 协议；`libmpv`、`libbluray` 与 `FFmpeg` 严格采用 **LGPLv2.1+ 动态链接** 或宿主机外部进程隔离调用（绝不静态合入冲突协议二进制），并由 CI 流程自动检查。桌面端 BD-J 运行时（`bdj/jre/`，OpenJDK 21 LTS GPLv2+CE）存放于独立隔离目录，仅在播放 BD-J 蓝光菜单时由 `libbluray` 动态加载。详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

</details>

<details>
<summary><strong>软件会内置任何第三方影视站、IPTV 直播源或成人内容吗？</strong></summary>

**绝不内置。** 焰狮影院仅提供纯本地/NAS 播放器与洁净室规则引擎，不预装也不托管任何第三方版权片源、IPTV 列表或成人内容。三大官方模块化插件（在线番剧、IPTV 直播、NSFW 元数据与隐私片库）全部**默认关闭**，商店渠道构建会自动隐藏 `source` / `rule` 目录与隐私片库。

</details>

<details>
<summary><strong>我的影视库数据与 NAS 账号密码保存在哪里？</strong></summary>

**100% 保存在你的本机设备上。** 媒体库数据存于本地 SQLite，NAS 密码、API Key 与服务器 Token 均通过操作系统钥匙串 / 安全存储加密，绝不上传任何第三方云端；播放流量仅经由本机 `127.0.0.1` 一次性 Token 回环代理传输，自签名 TLS 证书默认严格拒绝，仅在用户阅读风险提示并显式确认后按源启用。

</details>

<details>
<summary><strong>焰狮影院与月兔音乐（Lekis Music）是什么关系？</strong></summary>

**[月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music)** 是焰狮影院的姊妹项目，专注于本地与 NAS 无损 Hi-Fi 音乐播放。两者共享同一套免服务端 Rust VFS、HLC 跨端同步架构、MPL-2.0 开源理念与零遥测隐私承诺。

</details>

---

## 姐妹项目、文档与开源协议

- **姐妹项目：** **[月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music)** — 开源跨平台免服务端本地 / NAS 无损 Hi-Fi 音乐播放器
- **参考文档：** [官方网站](https://fira.aoxzh.org/) · [`fira-node` Docker 部署指南](docker/README.md) · [`docker-compose.yml`](docker/docker-compose.yml) · [设计 Token 规范](design/tokens.json) · [第三方组件声明](THIRD_PARTY_NOTICES.md) · [GitHub 元数据与发版说明](docs/GITHUB_METADATA.md)
- 本项目采用 **[Mozilla Public License 2.0 (MPL-2.0)](LICENSE)** 开源协议；`libmpv`、`libbluray` 与 `FFmpeg` 严格遵循 LGPLv2.1+ 动态链接与外部进程隔离规范。
