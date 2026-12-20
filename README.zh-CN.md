# 焰狮影院 · Fira Player

**开源跨平台本地 / NAS 影音播放器与个人海报墙 · 无需部署服务端，开箱即看**

> **焰狮影院（Fira Player）** 是一款隐私优先、开源免费（MPL-2.0）的跨平台全能视频播放器，由 **Rust 影音与媒体库核心** + **Flutter 跨平台界面** + **LGPL `libmpv` 播放内核** 驱动。与姐妹产品 [月兔音乐（Lekis Music）](https://github.com/aoxzh/lekis-music) 共享同一套高可靠 Rust 基础设施，免服务端即可直连本机和 **SMB / WebDAV（OpenList / Alist）/ NFS / SFTP** 自动建立海报墙与多端进度同步，同时原生兼容接入 **Jellyfin / Emby / Plex**。

## 核心愿景

- **免服务端优先 + 可选同源无头节点**：零配置自动发现局域网 NAS，本地 NFO 优先 + TMDB / Bangumi 刮削 + `.fira/index` 共享索引 + `.fira/sync` HLC 无服务器多端进度同步；进阶用户可按需部署同源 Rust 无头节点 `fira-node` 获得外网硬解转码。
- **发烧级客户端直解**：全平台统一 LGPL `libmpv` + `libass` + `libplacebo`，经由本机 `127.0.0.1` Rust 回环 HTTP Range 代理实现高流畅度 4K HDR / Dolby Vision 映射、完整 ASS 特效字幕与 Anime4K 超分，告别无脑服务端转码。
- **中文与番剧体验**：原生番剧字幕组文件名识别、本地/在线字幕、复用 HY-MT / LLM 的 AI 双语字幕翻译、弹幕与片头片尾跳过。
- **开放插件与声明式规则平台**：QuickJS 池 + `wasmi` WASM + 声明式 JSON 规则（域名白名单 + Ed25519 验签，官方绝不内置任何侵权片源）。

## 相关文件

- [English README](README.md)
- [设计 Token 规范](design/tokens.json)
- [第三方组件声明](THIRD_PARTY_NOTICES.md)

## 开源协议

本项目核心代码与客户端采用 [Mozilla Public License 2.0 (MPL-2.0)](LICENSE) 开源协议。
