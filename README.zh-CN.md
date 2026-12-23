# 焰狮影院 · Fira Player

**开源跨平台本地 / NAS 影音播放器与个人海报墙 · 无需部署服务端，开箱即看**

> **焰狮影院（Fira Player）** 是一款隐私优先、开源免费（MPL-2.0）的跨平台全能视频播放器，由 **Rust 影音与媒体库核心** + **Flutter 跨平台界面** + **LGPL 动态链接 `libmpv` 播放内核** 驱动。与姐妹产品 [月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music) 共享高可靠 Rust 基础设施，免服务端即可直连本机与 **SMB 2/3 / WebDAV（OpenList / Alist）/ NFS v3 / SFTP / DLNA MediaServer** 自动建立海报墙与无服务器多端进度同步，同时原生聚合 **Jellyfin / Emby / Plex**，并可按需部署同源轻量无头节点 **`fira-node`**。

[English README](README.md) · [下载发布版 (Releases)](https://github.com/aoxzh/fira-player/releases) · [`fira-node` Docker 部署指南](docker/README.md) · [设计 Token 规范](design/tokens.json) · [第三方组件声明](THIRD_PARTY_NOTICES.md)

## 核心特性

### 免服务端多源聚合与影视资料库
- **全协议直连**：本机文件夹、SMB 2/3、WebDAV（OpenList / Alist / Nextcloud）、NFS v3、SFTP、家庭/外出多地址故障转移，以及 **DLNA / UPnP `ContentDirectory:1`** 局域网媒体浏览。
- **主流媒体服务器兼容**：原生支持 Jellyfin / Emby（`PlaybackInfo` 直连与转码协商 + `MediaSegments` 片头片尾拉取）与 Plex（观影进度与完播回写）。
- **影院级海报墙与多版本管理**：纯 Rust 轻读头尾容器探测（MKV/MP4/TS）、Kodi/Jellyfin/TMM NFO 解析与可选原子 NFO 回写、TMDB / Bangumi 刮削、演职员作品墙（`PersonDetailPage`）、多维筛选（电影 / 剧集 / 番剧 / 类型 / 年份 / 4K / HDR / 已看状态），以及跨本机、NAS、服务器的智能多版本选择。
- **无服务器同步与离线缓存**：基于 HLC + LWW 的 `.fira/sync/` 与 `fira-node` HTTP 中枢多端进度同步；支持 `.part` HTTP/VFS Range 真断点续传、外挂字幕随带打包及已看自动清理。

### 发烧级播放体验与字幕 / 弹幕
- **LGPL `libmpv` 高流畅直解**：内置仅监听 `127.0.0.1` 的一次性 Token Rust 回环 Range 预读代理，零凭据泄露，支持 4K HDR / Dolby Vision 色调映射（`libplacebo`）、完整 ASS 特效字幕（`libass`）与 Anime4K 超分。
- **专业播控套件**：A-B 循环复读、画面旋转与镜像翻转、软件音频增益与夜间模式（DRC）、进度条章节刻度、**BIF / WebVTT Trickplay** 缩略图预览支持、片头/片尾自动跳过（章节识别 + Jellyfin 同步 + 手动标记与整季传播）、桌面置顶迷你小窗，以及**外部播放器启动器**（mpv / IINA / PotPlayer / VLC / MX Player）。
- **在线字幕、AI 双语翻译与弹幕**：支持 OpenSubtitles 在线搜刮（头尾 64 KiB 哈希免全文件下载）、**AI 双语字幕翻译**（SRT / WebVTT / ASS 无损保留特效标签、播放焦点优先调度、SQLite 缓存，兼容 OpenAI / DeepSeek / Ollama / HY-MT），以及 B 站 XML / JSON 与弹弹 play 弹幕（经 `Vfs::read_range` 计算前 16 MiB MD5）。

### 四语界面、TV 大屏模式与开放插件平台
- **四语本地化与 TV 10-Foot 模式**：完整支持 **简体中文 / 繁體中文 / English / 日本語**，自适应手机/平板/桌面布局，内置遥控器 D-Pad 焦点导轨的 **TV 大屏模式**。
- **沙箱插件平台（Fira Plugin API 1.0）**：QuickJS 工作池 + `wasmi` WASM 沙箱 + 声明式 JSON 规则引擎 + Ed25519 签名 + 域名白名单；内置应用商店合规渠道过滤（商店版隐藏 `source`/`rule` 目录分类，保留 `metadata`/`subtitle`/`danmaku`/`scrobbler`/`theme`/`shader`）。仅随包提供合规的 Internet Archive（`archive.org`）公版经典电影规则示例，绝不内置或托管任何侵权片源。

### 可选无头节点 `fira-node`
进阶用户可将同源 Rust 编写的 `fira-node`（单二进制 / `amd64` & `arm64` 多架构 Docker 镜像）部署至群晖 DSM / 飞牛 fnOS / Unraid / TrueNAS：
- **远程同步中枢**：`/api/sync/v1/*`，与 `fira-sync::HttpSyncChannel` 100% 协议兼容。
- **7×24 后台扫描与资料库 API**：定时扫库并提供 `/api/v1/{info,library/summary,items,genres,people,scan}` 及多版本、片头片尾区间接口。
- **外网硬件转码 HLS**：调用宿主机 FFmpeg（VAAPI / Intel QSV / NVIDIA NVENC / Apple VideoToolbox / 软件回退）实时输出自适应 HLS，具备空闲会话自动回收与路径穿越防护。

部署方式详见 [docker/README.md](docker/README.md) 与 [docker/docker-compose.yml](docker/docker-compose.yml)。

## 开发与验证

```bash
# Rust 核心工作区
cargo clippy --manifest-path core/Cargo.toml --workspace --all-targets -- -D warnings
cargo test --manifest-path core/Cargo.toml --workspace

# 可选无头节点 fira-node
cargo clippy --manifest-path core/bins/fira-node/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path core/bins/fira-node/Cargo.toml

# Flutter 客户端
cd app && flutter analyze && flutter test
```

## 开源协议

核心 Rust 代码、`fira-node` 与 Flutter 客户端均采用 [Mozilla Public License 2.0 (MPL-2.0)](LICENSE) 开源协议；`libmpv` 与 `FFmpeg` 严格遵循 LGPLv2.1+ 动态链接 / 外部进程隔离红线，并由 CI 自动校验。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
