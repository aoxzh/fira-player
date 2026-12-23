<div align="center">

<img src="icon.webp" alt="焰狮影院 Logo" width="112" height="112" />

# 焰狮影院 · Fira Player

**开源跨平台本地 / NAS 全能影音播放器与个人海报墙 · 无需部署服务端，开箱即看**

[![最新版本](https://img.shields.io/badge/Release-v0.1.0--beta.1-FF6B1A.svg)](https://github.com/aoxzh/fira-player/releases/latest)
[![CI 状态](https://img.shields.io/github/actions/workflow/status/aoxzh/fira-player/ci.yml?branch=main&label=CI&color=5CE1FF)](https://github.com/aoxzh/fira-player/actions/workflows/ci.yml)
[![开源协议: MPL-2.0](https://img.shields.io/badge/License-MPL--2.0-FFB838.svg)](LICENSE)
[![核心: Rust](https://img.shields.io/badge/Core-Rust-FF6B1A.svg)](core/)
[![界面: Flutter](https://img.shields.io/badge/UI-Flutter-02569B.svg)](app/)
[![支持平台](https://img.shields.io/badge/Platforms-Windows%20%7C%20Android%20%E4%B8%8E%20TV%20%7C%20Linux%20%7C%20macOS-0A080C.svg)](#安装与下载)

**[English](README.md)** · **简体中文** · **[Releases 下载](https://github.com/aoxzh/fira-player/releases)** · **[Docker 部署指南](docker/README.md)** · **[设计 Token](design/tokens.json)** · **[第三方声明](THIRD_PARTY_NOTICES.md)**

</div>

> **焰狮影院（Fira Player）** 是一款隐私优先、开源免费（MPL-2.0）的跨平台影音播放器，由 **Rust 媒体库与 VFS 核心** + **Flutter 跨平台界面** + **LGPL 动态链接 `libmpv` 播放内核** 驱动。作为 **[月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music)** 的影音姐妹项目，**无需在 NAS 上部署任何服务端**，直连本机与 **SMB 2/3、WebDAV、NFSv3、SFTP、DLNA** 自动建立影院级海报墙并流畅播放 4K HDR / 杜比视界与特效番剧；同时原生聚合 **Jellyfin / Emby / Plex**，并可按需部署同源轻量无头节点 **`fira-node`** 实现 7×24 扫库与外网硬件转码。

---

## 核心特色

<table>
<tr>
<td width="50%" valign="top">

### 免服务端直连 NAS、OpenList v3、`.strm` 与自动海报墙
直连 **本地目录、SMB 2/3、OpenList / Alist 原生 REST API v3、WebDAV、NFSv3、SFTP、`.strm` 快捷源与 DLNA/UPnP `ContentDirectory:1`**，支持**家庭 / 外出地址自动故障转移**。纯 Rust 轻读头尾容器探测（MKV/MP4/TS）、Kodi/Jellyfin/TMM **NFO 解析与原子回写**、**TMDB / Bangumi** 刮削、演职员作品墙与多版本智能聚合，零服务端开箱即用。

</td>
<td width="50%" valign="top">

### LGPL `libmpv` 4K HDR / 杜比视界、蓝光原盘菜单与 Anime4K
严格遵循 LGPL 动态链接 **`libmpv`**，通过仅监听 **`127.0.0.1` 的一次性 Token Rust 回环 Range 代理**预读串流，零 NAS 凭据泄露。全面支持硬件解码、**4K HDR / Dolby Vision** 色调映射（`libplacebo`）、**Kodi 级蓝光 BDMV 原盘菜单**（HDMV / BD-J + 交互式正片/章节/花絮/PGS 选单与原生 `bd://` `discnav` 遥控）、完整 **`libass`** 特效字幕与实时 **Anime4K** 超分。

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 专业播控套件、AI 双语字幕翻译与弹幕引擎
内置 **A-B 循环复读**、画面旋转与镜像翻转、软件音频增益与夜间模式（DRC）、**进度条章节刻度**、**BIF / WebVTT Trickplay** 缩略图、**片头片尾自动跳过**、桌面置顶迷你小窗，以及**外部播放器逃生舱**（`mpv` / `IINA` / `PotPlayer` / `VLC` / `MX Player`）。支持 **OpenSubtitles** 哈希搜刮、无损保留特效的 **AI 双语字幕翻译**（OpenAI / DeepSeek / Ollama / HY-MT）及 **B 站 / 弹弹 play 弹幕**。

</td>
<td width="50%" valign="top">

### 零内置片源 IPTV 电视直播、Kazumi 规则与沙箱插件
内置 **IPTV 电视直播中心**（Extended M3U/M3U8 + XMLTV EPG 节目单与正在播出/下一档进度条）、纯 Dart 洁净室 **Kazumi JSON / XPath 追番规则引擎**，搭配 **Fira Plugin API 1.0**（QuickJS + `wasmi` WASM + Ed25519 验签 + 域名白名单 + 商店合规过滤）。**本体绝不内置任何第三方 IPTV 频道、影视源或侵权规则**，仅附带公版 `archive.org` 示例。

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 媒体服务器聚合、Trakt / Bangumi 同步与 `fira-node`
原生聚合 **Jellyfin / Emby**（`PlaybackInfo` + `MediaSegments`）与 **Plex**，并支持 **Trakt.tv / Bangumi.tv / Simkl** 观影进度自动同步（令牌仅存系统钥匙串）。通过 NAS 共享目录（`.fira/sync/`）或可选 **`fira-node`** Docker 节点实现跨端 **HLC + LWW** 进度同步，支持 `.part` 真断点续传离线缓存。

</td>
<td width="50%" valign="top">

### 四语暗夜影院界面、10-Foot TV 大屏与校验自动更新
采用 **Flame Cinema（焰影）** 视觉系统，完整支持 **简体中文、繁體中文、English、日本語** 四语界面；自适应手机 / 平板 / 桌面与遥控器 D-Pad 焦点导轨的 **10-Foot TV 大屏模式**，并内置 **GitHub Release + SHA-256 校验更新器** 与 Android 原生 APK 一键安装。

</td>
</tr>
</table>

---

## 品牌视觉与焰狮吉祥物

焰狮影院采用 **Flame Cinema** 暗夜影院色板（`#0A080C` 暗夜底色、`#FF6B1A` 焰橙主色、`#FFB838` 鎏金高亮、`#5CE1FF` 影院青光），并打造了 8 套姿态的 **焰狮吉祥物（FiraMascot）** 贯穿引导、扫库、播控与空状态反馈。

<table>
<tr>
<td width="50%" align="center">
<img src="app/assets/brand/alt_ready_to_play.webp" alt="焰狮影院 — 准备就绪" width="220" />
<br /><sub><strong>Ready to Play · 焰影影院视觉</strong></sub>
</td>
<td width="50%" align="center">
<img src="app/assets/brand/alt_headphones.webp" alt="焰狮影院 — 深夜沉浸观影" width="220" />
<br /><sub><strong>深夜沉浸观影与空间声效</strong></sub>
</td>
</tr>
</table>

<table>
<tr>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/happy.webp" alt="开心焰狮" width="96" />
<br /><sub><strong>Happy</strong><br />欢迎与初次引导</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/roaring.webp" alt="咆哮焰狮" width="96" />
<br /><sub><strong>Roaring</strong><br />4K HDR 与 Anime4K</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/flying.webp" alt="飞驰焰狮" width="96" />
<br /><sub><strong>Flying</strong><br />扫库与刮削中</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/thinking.webp" alt="思考焰狮" width="96" />
<br /><sub><strong>Thinking</strong><br />检索与匹配复核</sub>
</td>
</tr>
<tr>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/cheering.webp" alt="欢呼焰狮" width="96" />
<br /><sub><strong>Cheering</strong><br />入库完成与收藏</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/sleeping.webp" alt="睡眠焰狮" width="96" />
<br /><sub><strong>Sleeping</strong><br />定时休眠与待机</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/shocked.webp" alt="惊愕焰狮" width="96" />
<br /><sub><strong>Shocked</strong><br />网络或播放异常提示</sub>
</td>
<td width="25%" align="center">
<img src="app/assets/brand/mascot/sad.webp" alt="失落焰狮" width="96" />
<br /><sub><strong>Sad</strong><br />离线与空列表状态</sub>
</td>
</tr>
</table>

---

## 为什么选择焰狮影院？

| 核心能力 | **焰狮影院（Fira Player）** | Jellyfin / Emby 客户端 | Infuse |
|---|---|---|---|
| **免服务端直连 NAS（SMB / WebDAV / NFS / SFTP）** | 原生内置，零部署 | 必须先搭建服务端 | 原生内置 |
| **全平台覆盖（Windows / Android / TV / Linux / macOS）** | 四大系统 + TV 10-Foot | 跨平台 | 仅限 Apple 生态 |
| **完全开源免费（无订阅付费墙）** | **MPL-2.0**，完全免费 | 开源 / 部分付费 | Pro 订阅付费 |
| **原生 `libmpv` + 完整 `libass` + Anime4K + 弹幕** | 原生一体支持 | 依赖各端实现 | ASS 有限 / 无弹幕 |
| **AI 双语字幕翻译 & 零片源 Kazumi 规则兼容** | 原生支持（按需开启） | 依赖第三方插件 | 不支持 |
| **同时聚合本地 NAS + Jellyfin / Emby / Plex + `fira-node`** | 统一海报墙与多版本 | 单一服务端生态 | 聚合（仅 Apple） |

> [!NOTE]
> **零内置片源与合规说明** — 焰狮影院本体**不内置、不预装、不托管任何第三方影视/番剧规则或版权片源**。如需在线追番功能，用户可自行通过本地文件、自定义 URL 或剪贴板导入兼容 Kazumi 格式的 JSON 规则，或安装 Fira Plugin API 1.0 社区插件；应用商店渠道构建会自动隐藏 `source` / `rule` 目录分类。

---

<a id="安装与下载"></a>

## 安装与下载（v0.1.0-beta.1）

所有发布包均由 GitHub Actions 自动构建，并附带可供校验的 [`SHA256SUMS.txt`](https://github.com/aoxzh/fira-player/releases/latest)。

| 平台 | 当前版本 | 下载包与说明 |
|---|---|---|
| **Windows**（10/11 x64） | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-windows-x64.zip`](https://github.com/aoxzh/fira-player/releases/latest) *（绿色便携 ZIP）* |
| **Android**（8.0+ arm64 · 手机 / 平板 / 电视） | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-android-arm64.apk`](https://github.com/aoxzh/fira-player/releases/latest) *（正式签名 APK，内置 SHA-256 校验自动更新；无需 Google 服务）* |
| **Linux**（x86_64） | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-linux-x64.tar.gz`](https://github.com/aoxzh/fira-player/releases/latest) |
| **macOS**（Apple Silicon） | **v0.1.0-beta.1** | [`fira-player-0.1.0-beta.1-macos-arm64.tar.gz`](https://github.com/aoxzh/fira-player/releases/latest) |
| **`fira-node`**（可选无头 NAS 节点） | **v0.1.0-beta.1** | [Linux / Windows 单二进制](https://github.com/aoxzh/fira-player/releases/latest) · `ghcr.io/aoxzh/fira-node:latest`（`amd64` / `arm64`） |

### 可选：在 NAS 上一行部署 `fira-node`（Docker）

本地及局域网观影**完全无需部署服务端**。仅当你希望在 **群晖 DSM、飞牛 fnOS、Unraid 或 TrueNAS SCALE** 上获得外网 HLC 同步中枢、7×24 定时扫库或硬件 HLS 转码（VAAPI / Intel QSV / NVIDIA NVENC / VideoToolbox）时按需启用：

```bash
export FIRA_NODE_TOKEN="$(openssl rand -hex 32)"
docker compose -f docker/docker-compose.yml up -d
```

硬件直通配置与 HTTP API 详见 **[`fira-node` Docker 部署指南](docker/README.md)** 与 **[`docker-compose.yml`](docker/docker-compose.yml)**。

---

## 技术规格与格式支持

| 类别 | 支持详情 |
|---|---|
| **视频、HDR 与蓝光原盘** | MKV、MP4、M4V、MOV、TS / M2TS、WebM、AVI、FLV、**蓝光 BDMV 原盘（`index.bdmv` / `MovieObject.bdmv` / `*.mpls` / `STN_table`）与 `.strm`**；H.264、HEVC、AV1、VP9；4K HDR10 / HLG / Dolby Vision（`libplacebo`）、Kodi 级蓝光菜单与原生 `bd://` `discnav` 遥控 |
| **本地、NAS 与 IPTV** | 本地目录、SMB 2/3、**OpenList / Alist 原生 REST v3**、WebDAV、NFSv3、SFTP、DLNA/UPnP `ContentDirectory:1`、**IPTV 电视直播（Extended M3U/M3U8 + XMLTV EPG，零内置源）**、家庭/外出地址自动故障转移 |
| **媒体服务器与进度同步** | Jellyfin / Emby（`PlaybackInfo` + `MediaSegments`）、Plex（完播回写）、**Trakt.tv（OAuth2 设备码）/ Bangumi.tv / Simkl** 观影记录同步（系统钥匙串加密） |
| **播放内核与专业播控** | LGPL 动态链接 `libmpv` + `127.0.0.1` 一次性 Token Rust 回环 Range 代理、硬件解码、Anime4K 超分、A-B 循环、画面旋转/翻转、软件音频增益与夜间 DRC、章节刻度条、BIF / WebVTT Trickplay、片头片尾自动跳过与整季传播、桌面置顶迷你小窗、外部播放器启动器（`mpv` / `IINA` / `PotPlayer` / `VLC` / `MX Player`） |
| **字幕、AI 翻译与弹幕** | 完整 `libass` ASS/SSA、SRT、WebVTT、PGS/SUP；OpenSubtitles 头尾 64 KiB 哈希搜刮；无损保留特效标签的 **AI 双语字幕翻译**（OpenAI / DeepSeek / Ollama / HY-MT，播放焦点优先调度 + SQLite 缓存）；B 站 XML/JSON 与弹弹 play 弹幕（16 MiB VFS 分段 MD5） |
| **海报墙、同步与离线** | Kodi/Jellyfin/TMM NFO 解析与原子回写、TMDB / Bangumi 刮削、演职员作品墙（`PersonDetailPage`）、多版本智能选择、HLC + LWW 无服务器同步（`.fira/sync/` 与 `fira-node`）、`.part` Range 真断点续传离线下载与外挂字幕打包 |
| **插件、多语与隐私** | 零内置片源 Kazumi JSON/XPath 规则引擎 + Fira Plugin API 1.0（QuickJS + `wasmi` WASM + Ed25519 验签 + 域名白名单）；**四语界面**（简体中文 / 繁體中文 / English / 日本語）；**10-Foot TV 模式**；100% 本地 SQLite 与系统钥匙串加密；零账号、零遥测、零广告 |

---

## 技术架构与源码构建

| 层级 | 技术栈 | 目录 |
|---|---|---|
| **影音、VFS 与资料库核心** | Rust 2021、tokio、SQLite、纯 Rust 容器探测、本地 Range 代理 | [`core/`](core/) |
| **FFI 桥接层** | `flutter_rust_bridge` v2 | [`core/crates/fira-bridge`](core/crates/fira-bridge) |
| **跨平台影院界面** | Flutter + Riverpod + LGPL `libmpv`（`media_kit`）+ ARB 本地化 | [`app/`](app/) |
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

**开发环境**：Rust stable（[`core/rust-toolchain.toml`](core/rust-toolchain.toml)）、Flutter stable、JDK 17 + NDK `28.2.13676358`（Android）、Visual Studio C++ MSVC（Windows）。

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

## 常见问题

<details>
<summary><strong>使用焰狮影院必须先部署 Jellyfin / Emby / Plex 或 fira-node 吗？</strong></summary>

**完全不需要。** 你可以直接通过 **SMB、WebDAV、NFSv3、SFTP 或 DLNA** 添加 NAS 共享目录或本机文件夹，焰狮影院会在客户端本地完成刮削、海报墙构建与 4K HDR 播放。如果你已经部署了 Jellyfin、Emby 或 Plex，也可以原生接入并整合到同一套海报墙中。

</details>

<details>
<summary><strong>如何确保 libmpv 与 FFmpeg 的 LGPL 开源协议合规？</strong></summary>

核心 Rust 代码、`fira-node` 与 Flutter 客户端采用 **MPL-2.0** 协议；`libmpv` 与 `FFmpeg` 严格采用 **LGPLv2.1+ 动态链接** 或宿主机外部进程隔离调用（绝不静态合入闭源或冲突协议二进制），并由 CI 流程自动检查。详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。

</details>

<details>
<summary><strong>软件会内置任何第三方影视或追番网站源吗？</strong></summary>

**绝不内置。** 焰狮影院仅提供纯播放器与洁净室规则引擎，不预装也不托管任何第三方版权片源。用户可按需自行导入兼容 Kazumi 格式的 JSON 规则，或在域名白名单沙箱下安装社区插件。

</details>

<details>
<summary><strong>我的影视库数据与 NAS 账号密码保存在哪里？</strong></summary>

**100% 保存在你的本机设备上。** 媒体库数据存于本地 SQLite，NAS 密码、API Key 与服务器 Token 均通过操作系统钥匙串 / 安全存储加密，绝不上传任何第三方云端；播放流量仅经由本机 `127.0.0.1` 一次性 Token 回环代理传输。

</details>

<details>
<summary><strong>焰狮影院与月兔音乐（Lekis Music）是什么关系？</strong></summary>

**[月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music)** 是焰狮影院的姊妹项目，专注于本地与 NAS 无损 Hi-Fi 音乐播放。两者共享同一套免服务端 Rust VFS、HLC 跨端同步架构、MPL-2.0 开源理念与零遥测隐私承诺。

</details>

---

## 姐妹项目、文档与开源协议

- **姐妹项目：** **[月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music)** — 开源跨平台免服务端本地 / NAS 无损 Hi-Fi 音乐播放器
- **参考文档：** [`fira-node` Docker 部署指南](docker/README.md) · [`docker-compose.yml`](docker/docker-compose.yml) · [设计 Token 规范](design/tokens.json) · [第三方组件声明](THIRD_PARTY_NOTICES.md)
- 本项目采用 **[Mozilla Public License 2.0 (MPL-2.0)](LICENSE)** 开源协议；`libmpv` 与 `FFmpeg` 严格遵循 LGPLv2.1+ 动态链接与外部进程隔离规范。
