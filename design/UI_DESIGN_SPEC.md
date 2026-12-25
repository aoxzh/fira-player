# Fira Player（焰狮影院）UI/UX 设计规范与竞品差距蓝图
# UI/UX Design Specification & Competitive Gap Matrix

> **文档状态 / Status**: Authoritative Design Contract（Phase B UI 重构与功能补齐的唯一可执行规范）  
> **适用范围 / Scope**: `app/lib/src/**`（Desktop / Tablet / Foldable / Mobile / TV 10-Foot）  
> **设计语言 / Aesthetic**: **Obsidian Cinema × 2026 Liquid Glass × Material 3 Expressive**  
> **Token 唯一来源 / Single Source of Truth**: [`design/tokens.json`](./tokens.json) ↔ [`app/lib/src/theme/tokens.dart`](../app/lib/src/theme/tokens.dart)  
> **对标参考 / Benchmarks**: **FNTV 1.5.2（飞牛 TV）**、**Plezy (`edde746/plezy`)**、Infuse 8 / Apple TV+

---

## 0. 核心诊断：为什么当前 UI 显得“无章法且凌乱”？

在对全部 11 个核心页面代码进行逐行审计后，当前界面混乱并非缺少基础组件（`FiraPageHeader`、`FiraSurfaceCard`、`FiraMetaTag`、`FiraGroupedList` 均已存在），而是**页面层面的克制纪律缺失与控件语法不统一**：

1. **同一卡片/顶栏重复堆叠同类按钮**：如 `SourcesPage` 的 `_buildAddSourcePanel` 在一张卡片内同时塞入 `•••` 下拉菜单（6 项）+ 4 个大按钮 + 分隔线下方再塞 5 个 `TextButton.icon`，同一功能出现两次；`LibraryPage` 桌面宽屏在标题下额外平铺 7–8 个 `TextButton` + 筛选条，顶部工具区高达 3–4 行。
2. **页面头部形态分裂**：`PluginsPage` 用原生 `AppBar`，`HomePage` 悬浮 4 键胶囊，`LibraryPage` 中屏手写 `Row(Text + SegmentedButton + 自定义Container下拉)`，`OnlineAnimePage` / `IptvPage` 窄屏把操作按钮折行到标题下方独立横滑条，`SearchPage` 没有 `FiraPageHeader` 直接放搜索框。
3. **按钮视觉权重与形状混用**：`MediaDetailActionBar` 将圆角矩形 `OutlinedButton`（`radius=10`）与圆形玻璃胶囊 `FiraGlassSurface`（`radius=999`）并排混用；同一操作栏塞入 5 个显式按钮 + 下方 3 个 `ActionChip`；`SourcesPage` 单张媒体源卡片同时挂载多达 6 个徽章 + 底部 5 个图标按钮。
4. **徽章与筹码（Chip/Badge）过载**：`MediaDetailTechBadges` 可无上限平铺 8–10 个徽章；`SourceItemCard` 单行堆叠 5–6 个标签（协议 + 状态 + 扫描模式下拉 + 路径 + 线路数）；`IptvPage` 顶部多达 5 层控件堆叠（Header → 按钮行 → 订阅源 `InputChip` 行 → 搜索+收藏行 → 分组 `FilterChip` 行）。
5. **玻璃材质与静态卡片边界模糊**：局部页面将 `FiraGlassSurface` 用在非悬浮内容区，或在卡片内再套高对比边框/彩色图标方框，导致视觉噪声叠加。

**本规范的唯一目标**：把所有页面的「层级、顶栏、按钮预算、徽章上限、间距、导航与竞品体验差距」全部量化为**可机械执行、可 Code Review 验收的硬性规则**。

---

## Section 1: 视觉系统与表面层级（Visual System & Surface Hierarchy）

### 1.1 三套主题对比度与色彩规范（Dark / OLED / Warm Ivory Light）

所有界面代码**严禁硬编码十六进制色值**（如 `Color(0xFF...)`），必须通过 `context.firaColors`、`Theme.of(context).colorScheme` 或 `FiraPalette`（仅限暗房播放层/海报暗角）获取。

| 语义角色 / Semantic Role | Obsidian Dark（默认影院暗） | OLED Pure Black（纯黑观影） | Warm Ivory Light（暖象牙浅） | 对比度与使用约束 |
|---|---|---|---|---|
| **L0 画布 / Canvas** (`background`) | `#07070A` | `#000000` | `#FAF8F5` | 全局页面基底，保持大面积呼吸留白 |
| **L1 静态卡片 / Card** (`surfaceElevated`) | `#14141A` + `1px` `hairlineBorder` (`#12FFFFFF`) | `#0D0D12` + `1px` `hairlineBorder` (`#14FFFFFF`) | `#FFFFFF` + `1px` `hairlineBorder` (`#1F141418`) + 极轻暖影 | 所有内容卡、设置分组、源卡片统一使用 `FiraSurfaceCard` / `FiraGroupedList` |
| **L1 嵌套槽 / Control Fill** (`surfaceVariant`) | `#181820` | `#121217` | `#F2EFEA` | 输入框、非选中 Chip、次级按钮底色、内嵌分组槽 |
| **主文字 / Primary Ink** (`onSurface`) | `#F5F5F7` | `#F5F5F7` | `#141418` | 正文与标题对比度 >= **12:1**（AAA） |
| **次级文字 / Secondary Ink** (`onSurfaceVariant`) | `#9E9EA8` | `#9E9EA8` | `#63636B` | 元数据、副标题、辅助说明对比度 >= **5.2:1**（AA+） |
| **品牌强调 / Accent** (`accent`) | `#FF6B1A` | `#FF6B1A` | `#D94E0A` | 仅用于主 CTA、激活态、进度条（详参 Section 3.5） |
| **影院白主按钮 / Cinema CTA** (`cinemaWhiteButton`) | `#F5F5F7`（墨色 `#07070A`） | `#F5F5F7`（墨色 `#07070A`） | `#141418`（墨色 `#FFFFFF`） | 仅用于 Hero / 详情页「播放 / 继续观看」焦点主按钮，不与海报色相打架 |

### 1.2 四层海拔模型（4-Layer Elevation Hierarchy）

| 层级 | 组件原语 | 典型用途 | 允许效果 |
|---|---|---|---|
| **L0 — Canvas（画布层）** | `Scaffold` / `CustomScrollView` | 页面背景、海报墙网格、Hero 剧照底层 | 纯色基底或 Hero 顶部无边框暗角渐变 |
| **L1 — Content Surface（静态内容层）** | `FiraSurfaceCard`、`FiraGroupedList`、`PosterCard` | 设置项、媒体源卡、插件卡、演职员卡、剧集卡 | `FiraRadius.card (14dp)` + `1px` 极细中性描边；Dark/OLED 无阴影，Light 用极轻暖影 |
| **L2 — Floating Liquid Glass（悬浮玻璃交互层）** | `FiraGlassSurface`（`pill` / `bar` / `panel`） | 悬浮侧边栏、中屏导航轨、底部悬浮导航胶囊、搜索胶囊、播放器 OSD 顶/底控制栏、Hero 悬浮操作胶囊 | 仅桌面与 iOS 静态浮层开启 `BackdropFilter`；Android 强制降级为高质感半透磨砂 + Specular Rim，**零模糊掉帧** |
| **L3 — Overlay & Modal（模态遮罩层）** | `FiraAdaptiveSheet`、`FiraAdaptiveDialog`、`PopupMenu`、`Tooltip`、`SnackBar` | 播放器抽屉、筛选弹窗、编辑/匹配对话框、`•••` 溢出菜单 | `scrim` 遮罩 + `FiraRadius.panel (24dp)` / `card (14dp)` / `md (12dp)` |

### 1.3 Liquid Glass 分级决策矩阵（何时用 Glass vs SurfaceCard vs Canvas）

| 场景 | 正确选型 | 理由 |
|---|---|---|
| 侧边栏 (`FiraGlassSidebar`)、自适应侧边抽屉 (`FiraAdaptiveSheet`) | `FiraGlassSurface(tier: panel, radius: 20–24)` | 悬浮在内容画布之上的全局导航/工具层 |
| 手机悬浮底栏 (`FiraFloatingNavBar`)、播放器底部控制甲板 | `FiraGlassSurface(tier: bar, radius: 24/pill)` | 悬浮于滚动内容或视频画面之上的操控条 |
| 独立搜索胶囊、Hero 顶部悬浮按钮组、播放器顶栏胶囊、海报角标 | `FiraGlassSurface(tier: pill, radius: pill)` | 悬浮在剧照/海报之上的高对比微浮层 |
| 媒体源卡、设置卡片、插件列表项、空状态引导、剧集卡片、频道卡片 | **`FiraSurfaceCard` 或 `FiraGroupedList`** | 静态列表/滚动内容，需要清晰阅读对比，不需要玻璃透射 |
| 海报墙网格、水平货架标题与内容区 | **Flat Canvas（无外框容器）** | 无边框影院美学（Apple TV+ / Infuse），让海报本身成为主角 |

### 1.4 表面层级硬性禁令（Hard Anti-Patterns）

- ❌ **禁止玻璃套玻璃（NEVER nest `FiraGlassSurface` inside `FiraGlassSurface`）**：例如 `FiraGlassSurface` 顶栏内严禁再嵌玻璃按钮；内部子控件只允许透明底 + hover/pressed tint 或同心实色胶囊。
- ❌ **禁止在滚动列表中开启 `BackdropFilter`**：滚动项（如 `PosterCard`、`SourceItemCard`、`IptvChannelCard`）中 `enableDesktopBlur` 必须为 `false`，或改用 `FiraSurfaceCard` / 纯色半透 `DecoratedBox`。
- ❌ **禁止彩色方框图标盒（No Colored Icon Boxes）**：除 `SourcesPage` 协议标识允许极淡单色徽记外，列表行、设置卡片、插件卡片统一使用**裸单色图标**（`20dp`, `onSurfaceVariant`），遵循 `FiraListRow` / `SettingsIconBadge`。
- ✅ **强制同心圆角（Concentric Radii）**：任何嵌套在圆角容器内的子元素必须使用 `FiraRadius.concentric(outerRadius, inset)`（最小 `4dp`）。

---

## Section 2: 页面顶栏与操作预算纪律（Page Header & Action Discipline）

### 2.1 唯一统一的页面顶栏解剖结构（Unified `FiraPageHeader` Anatomy）

所有顶层 Tab 页面（除全幅沉浸 Hero 首页外）与内容型二级页面，必须采用唯一标准的 `FiraPageHeader` 结构：

```text
┌────────────────────────────────────────────────────────────────────────────┐
│ [Leading Back?]  Title (headlineMedium, w700, 1 line)    [Sec] [Primary] [•••] │
│                  Subtitle? (bodySmall, onSurfaceVariant, 1 line, optional) │
└────────────────────────────────────────────────────────────────────────────┘
```

- **标题区**：仅允许 **1 行主标题** + 可选 **1 行简短副标题**（如条目计数或状态摘要）。严禁在标题上方添加 Eyebrow 眉标、彩色图标方框或彩色计数胶囊。
- **操作区（右对齐，固定顺序）**：从左到右按权重递增排列：`[次要操作 1..2 个]` → `[唯一主操作 Primary CTA]` → `[••• 溢出菜单]`。
  - 在窄屏（`< 600dp`）下，主操作可保留紧凑按钮或收敛为单图标，次要操作自动并入 `•••` 溢出菜单；**禁止在标题下方额外拆出一整行“孤儿按钮条”**（除非该行是标准的模式切换 `SegmentedButton`）。

### 2.2 严格操作预算（Strict Action Budget）

在**任意一个页面顶栏或卡片工具栏**中：

| 控件层级 | 允许上限 | 指定 Flutter 组件 | 使用条件 |
|---|---|---|---|
| **主操作（Primary CTA）** | **最多 1 个** | `FilledButton` / `FilledButton.icon` | 当前页面最核心、最高频的单一行动（如：播放、添加媒体源、导入订阅） |
| **次要操作（Secondary）** | **最多 1–2 个** | `OutlinedButton` 或 `FilledButton.tonal`（同一组内不可混用两种风格） | 高频且用户需要一眼可见的辅助行动（如：刷新 EPG、管理规则、标记已看） |
| **溢出菜单（Overflow）** | **1 个（按需）** | `PopupMenuButton`（统一图标 `Icons.more_horiz_rounded`） | **第 4 个及之后的所有操作全部收进 `•••`**，并在菜单项中使用统一 `18dp` 图标 + `8dp` 间距 + 单行文本 |

> **机械审查红线**：如果任意页面顶栏/面板出现 `>= 2` 个 `FilledButton`，或平铺 `>= 4` 个独立按钮，**直接视为不合规，必须折叠进 `•••` 菜单或合并为模态选择器**。

### 2.3 `AppBar` 与 `FiraPageHeader` 互斥规则

- ❌ **绝对禁止同一页面同时出现 `AppBar` 与 `FiraPageHeader`**。
- **顶层 Shell Tab 页面**（Home / Library / Online Anime / IPTV / Search / Sources / Settings / NSFW Tab）：**无 `AppBar`**，统一在滚动内容或列顶部渲染 `FiraPageHeader`（Home 在 Hero 启用时用悬浮顶角操作组，Hero 关闭时回退到 `FiraPageHeader`）。
- **独立 Push 二级页面**（`PluginsPage`、`CollectionsPage`、`DownloadsPage`、`LibraryHealthPage`、`MatchWorkbenchPage`、`ViewingStatsPage`、独立打开的 `NsfwVaultPage`）：统一使用 `SafeArea` + `FiraPageHeader(leading: IconButton(Icons.arrow_back_rounded))`，**废除原生 `AppBar`**（或仅在纯模态编辑表单页使用精简 `AppBar`），彻底消除“有的页面是 Material AppBar、有的页面是 FiraPageHeader”的割裂感。

### 2.4 全局页面安全边距与阅读最大宽度（Gutters & Reading Containers）

| 断点 / 场景 | 水平 Gutter | 顶部间距（无 Hero） | 内容最大宽度（Max-Width） |
|---|---|---|---|
| **Compact (`< 600dp`)** | `16dp` (`FiraSpacing.lg`) | `16dp` (`FiraSpacing.lg`) | 全宽 |
| **Medium (`600–839dp`)** | `24dp` (`FiraSpacing.xl`) | `20dp` | 表单/设置 `760dp`，媒体网格全宽 |
| **Expanded (`840–1199dp`)** | `28dp` (`FiraSpacing.xl + 4`) | `24dp` (`FiraSpacing.xl`) | 设置详栏 `760dp`，插件/管理列表 `920dp`，搜索框 `680dp` |
| **Large+ (`>= 1200dp`)** | `36dp` (`FiraSpacing.pageGutterDesktop`) | `24dp` (`FiraSpacing.xl`) | 同上；海报墙与频道网格全宽自适应列数 |
| **TV 10-Foot** | `48dp` (`FiraSpacing.xxxl`) | `28dp` | 全宽 10-foot 舞台 |

---

## Section 3: 按钮、筛选芯片与徽章语法（Button, Chip & Badge Grammar）

### 3.1 四级按钮语法与尺寸规范（4-Tier Button System）

| 层级 | 组件 | 标准高度 | 紧凑高度（工具栏/卡片内） | 水平内边距 | 圆角 | 图标尺寸 |
|---|---|---|---|---|---|---|
| **Tier 1 主按钮** | `FilledButton` / `.icon` | `40dp` (`FiraSizes.buttonHeight`) | `36dp` | `18dp`（紧凑 `14dp`） | `FiraRadius.control (10dp)` | `18dp` |
| **Tier 2 次按钮** | `OutlinedButton` / `FilledButton.tonal` | `40dp` | `36dp` | `16dp`（紧凑 `12dp`） | `FiraRadius.control (10dp)` | `17dp` |
| **Tier 3 轻文本按钮** | `TextButton` / `.icon` | `36dp` (`FiraSizes.segmentedHeight`) | `32dp` | `12dp`（紧凑 `8dp`） | `FiraRadius.control (10dp)` | `16dp` |
| **Tier 4 图标按钮** | `IconButton` / 悬浮圆形玻璃键 | 触控区 `>= 40dp`（移动端 `>= 48dp`） | `36dp`（桌面卡片内） | `8dp` | 卡片/栏内 `10dp`；视频/剧照悬浮 `pill (999dp)` | `20dp` |

**严格对齐规则**：
- 同一水平行（`Row` / `Wrap`）内的所有按钮必须保持**相同高度**与**相同圆角家族**。
  - 例外清理：修复 `MediaDetailActionBar` 中圆角矩形 `OutlinedButton(r=10)` 与圆形胶囊 `FiraGlassSurface(r=999)` 混排的问题——统一为 `OutlinedButton` 风格的 `40dp` 方形圆角图标按钮（`r=10`）或全行统一 `StadiumBorder (pill)`，不可半圆半方混搭。
  - 修复 `LibraryPage` 中 `_buildToolsOverflowMenu` 手写 `Container` 冒充按钮的问题——统一改用 `OutlinedButton.icon` 或标准 `IconButton` 风格。
- **Icon-only vs Label 规则**：
  - 仅在「高识别度通用图标」（返回、关闭、搜索、更多 `•••`、收藏、静音、全屏、锁屏、编辑、删除、刷新）或空间受限（`< 600dp`）时使用纯图标按钮，且**必须附带 `tooltip` / `semanticLabel`**。
  - 业务专有操作（如「添加媒体源」「管理规则」「导入 M3U」「刮削元数据」）在宽屏必须带简洁文字标签（2–4 个汉字 / 1–2 个英文词），避免用户猜图标。

### 3.2 筛选行与标签切换规范（Filter Chips & Segmented Controls）

- **顶部控制带总行数上限：最多 2 行**（第 1 行：`FiraPageHeader`；第 2 行：模式切换或筛选/排序条）。
- **语义组件分工**：
  - **互斥视图/大类切换（2–4 项）**：使用 `SegmentedButton`（如 Library 的「全部 / 电影 / 剧集 / 番剧」，NSFW 的「在线 / 私密金库」，Plugins 的「开源渠道 / 商店渠道」），禁止用 `ChoiceChip` 与 `SegmentedButton` 随性混用。
  - **多选布尔筛选（4K / HDR / 隐藏已看 / 仅收藏）**：使用 `FilterChip`，单行横向滚动（`SingleChildScrollView(Axis.horizontal)`），**严禁在窄屏多行换行成“芯片瀑布”**。
  - **超过 5 个筛选项或含复杂条件（类型 / 年份 / 地区 / 分辨率 / 排序）**：参考 FNTV `dialog_filter_sort` 与 Plezy `filters_bottom_sheet`，在筛选条末尾提供单个 `筛选 (N)` 入口打开 `FiraAdaptiveSheet`，而非把所有下拉 `PopupMenuButton` 全堆在页面顶部。

### 3.3 严格徽章预算（Strict Badge Budget）

> **核心铁律：每张卡片最多 2–3 个徽章（Max 2–3 Badges per Card）；严禁“徽章汤（Badge Soup）”。**

| 卡片 / 视图类型 | 允许徽章上限 | 允许内容（按优先级） | 禁止堆叠的内容（迁移去向） |
|---|---|---|---|
| **2:3 海报卡 (`PosterCard`)** | **最多 2 个角标** | 左上：已看勾 / 未看集数；右上：**仅 1 个**最高阶规格（`DV` > `HDR` > `4K`） | 禁止在海报上同时贴分辨率 + HDR + 编码 + 评分 + 来源；底部进度条不计入徽章 |
| **16:9 继续观看 / 下一集卡** | **最多 2 个** | 左上：集数 `S01E04` 或剩余时间；右上：可选单个 `HDR/4K` | 禁止加协议/编码标签 |
| **媒体源卡片 (`SourceItemCard`)** | **最多 2 个徽章** | `FiraProtocolBadge`（如 `SMB` / `Jellyfin`）+ `FiraMetaTag` 状态（如 `已就绪` / `扫描异常`） | 扫描模式、根路径、多线路数量**降级为副标题元数据行**（`直连 · /movies · 2 线路`）或放进卡片 `•••` 菜单 |
| **插件卡片 (`OfficialPluginsHubCard` / `_PluginItemCard`)** | **最多 2 个徽章** | 来源/类型（`官方` / `JSON` / `WASM`）+ 仅异常或特殊限制态（`18+`）；**已有 `Switch` 开关的行严禁再贴“已开启/已关闭”文字徽章**（视觉冗余！） | 版本号写入副标题 |
| **详情页规格栏 (`MediaDetailTechBadges`)** | **最多 5 个精选徽章** | 优先级：`光盘类型` → `分辨率(4K)` → `动态范围(DV/HDR)` → `视频编码(HEVC)` → `顶级音轨(ATMOS/TRUEHD/5.1)` | 容器格式、文件体积、全部音轨/字幕编码移至文本元数据行与「媒体信息 (`MediaInfoSheet`)」 |
| **频道卡 (`IptvChannelCard`)** | **最多 2 个** | 仅清晰度/分组 或 `LIVE` 状态点 | 禁止把协议、码率、多路标签全贴在卡片标题旁 |

### 3.4 语义配色纪律（Semantic Color Discipline）

- **Accent (`#FF6B1A` / `#D94E0A`)**：**仅限 4 处使用** — ① 页面唯一主 CTA（非 Hero 场景）；② 当前激活的导航项/Tab/选中 Chip 指示器；③ 播放器进度条与播放图标；④ 焦点输入边框与 TV 焦点环。**严禁用来给装饰图标、次要徽章或分组标题上色。**
- **Danger (`#FF4D6D` / `#C41E3A`)**：仅限错误提示、扫描失败边框、收藏红心、删除/卸载确认按钮。
- **Success (`#34C759` / `#1B8A3E`)**：仅限连接成功、已就绪、在线状态。
- **FlameGold (`#FFC14D` / `#A36200`)**：仅限星级评分 (`★ 8.6`) 与高阶 TV 焦点环。
- **Neutral (`FiraMetaTagTone.neutral`)**：所有技术规格徽章（`4K`、`HDR`、`HEVC`、`ATMOS`、`ASS`）默认使用冷静的单色黑曜石中性标签，告别彩虹色块。

---

## Section 4: 导航架构与响应式断点（Navigation & Responsive Breakpoints）

### 4.1 窗口分级与外壳映射（Adaptive Shell Matrix）

严格对齐 [`window_size.dart`](../app/lib/src/layout/window_size.dart) 与 [`adaptive_layout.dart`](../app/lib/src/layout/adaptive_layout.dart)：

| 窗口分级 (`WindowWidthClass`) | 宽度范围 | 导航外壳组件 | 宽度 / 高度 | 典型布局形态 |
|---|---|---|---|---|
| **Compact（手机）** | `< 600dp` | `FiraFloatingNavBar`（悬浮玻璃胶囊底栏 + 独立 Search 球，滚动自动紧凑化） | 展开 `58dp` / 折叠 `46dp` + `12dp` 底边距 | 单列流、3 列海报墙、底部抽屉 (`BottomSheet`) |
| **Medium（折叠屏 / 竖屏平板）** | `600–839dp` | `FiraMediumGlassRail`（左侧纤细悬浮玻璃轨） | `72dp` 宽，纵向可滚动防溢出 | 单列或铰链双栏、4–5 列海报墙、右侧自适应抽屉 (`400dp`) |
| **Expanded（平板 / 小窗桌面）** | `840–1199dp` | `FiraGlassSidebar`（内嵌悬浮玻璃侧栏，可折叠） | 展开 `212dp` / 折叠 `68dp` | `FiraTwoPane` 双栏（Detail / Settings / Sources）、5–6 列海报墙 |
| **Large / ExtraLarge（桌面大屏）** | `1200–1599dp` / `>= 1600dp` | `FiraGlassSidebar`（默认展开 `212dp`） | `212dp` | 双栏 + 7–8+ 列海报墙、最大宽度阅读容器 |
| **Foldable 特殊姿态** | `book` / `spannedVertical` / `tabletop` | `FiraTwoPane` 铰链安全分栏 / 播放器 `PlayerTabletopDeck` | 避开 `hingeBounds` | 详情/设置/源自动跨屏左右分栏；播放器半折上半屏播片下半屏操控 |

### 4.2 Compact 底部悬浮栏清障规则（Mandatory Bottom Clearance）

所有位于 `FiraAppShell` 内的顶层 Tab 页面，在 `adaptive.isCompact == true` 时，滚动视图底部**必须**统一使用公共辅助方法计算 `bottomClearance`（建议提取为 `adaptive.shellBottomClearance(context)`）：

```dart
final bottomClearance = (adaptive.isCompact
    ? FiraSizes.floatingNavHeight + FiraSizes.floatingNavMargin * 2 + FiraSpacing.lg
    : FiraSpacing.xxxl) + MediaQuery.paddingOf(context).bottom;
```

- 禁止各页面各自写死不同魔术数字（当前 `nsfw_vault_page.dart` 用 `floatingNavHeight + xl + md`、`library_page.dart` 用 `floatingNavHeight + margin * 2 + lg`、`settings_page.dart` 又用另一套公式）。
- 手机底栏目的地数量硬上限为 **5 个（含搜索球另计）**；当全部官方插件（Online Anime + IPTV + NSFW）同时启用导致超出 5 项时，底栏优先保留核心 4 项 + `更多` 抽屉，避免底栏图标拥挤裁切。

### 4.3 TV 10-Foot 焦点与遥控器规则（TV 10-Foot Focus Rules）

参考 **FNTV 1.5.2** 与 **Plezy TV Spotlight**：
1. **导航**：左侧 `TvNavRail` 固定图标+展开文字，方向键 `Left` 从内容区无阻返回导航轨，`Right` 回到上次获焦卡片（焦点记忆）。
2. **焦点视觉**：所有可交互卡片/按钮必须包裹 `TvFocusableCard` 或带显式 `Focus` 边框——获焦时 `1.06×` 弹簧缩放 + `2px` `accent`/`flameGold` 发光描边 + `Scrollable.ensureVisible(alignment: 0.5)` 自动居中。
3. **零悬停依赖**：桌面端 `hover` 才显示的控件（如货架左右翻页箭头、卡片快捷播放按钮）在 TV 模式不依赖鼠标悬停；按 `Enter / Select / GameButtonA` 直接进入详情或播放，长按/菜单键呼出上下文操作菜单。
4. **顶部安全区与焦点背景**：TV 首页/片库支持 Plezy 风格的「Spotlight Corner Backdrop」（焦点切换时顶部 35% 区域平滑渐显当前聚焦影片的剧照、标题、年份、评分与 1 行简介），消除 TV 端纯密集海报网格的视觉疲劳。

---

## Section 5: 逐页重构蓝图（Screen-by-Screen Blueprint）

以下全部 11 个核心页面均基于真实代码审计结果，列出**现状凌乱点（精确到文件/控件）**与**Phase B 机械可执行改造清单**。

### 5.1 首页 — `HomePage` (`app/lib/src/features/home/home_page.dart`, `home_hero_banner.dart`)

- **现状痛点 / Current Clutter**：
  1. `_buildTopActions` 在 Hero 右上角悬浮胶囊里直接塞入 **4 个按钮**（打开链接 / 打开光盘 / 打开本地文件 / 自定义栏目），在宽屏占去近一半顶部宽度，与下方 Hero 剧照标题争夺视线。
  2. `HomeQuickStartHero` 空状态页也有多组并行入口，与媒体源引导存在重叠。
  3. 每个水平货架右侧同时有 `查看全部` 按钮与悬停左右玻璃箭头，视觉密度略高。
- **目标改造 / Target Cleanup**：
  1. **收敛顶部悬浮胶囊至最多 2 键**：合并「打开链接 / 打开光盘 / 打开本地文件」为单个 **`+ 快速播放` 菜单键（`PopupMenuButton`）** + 旁置 **`自定义` 图标/短按钮**（总宽缩减 60%）。
  2. Hero 舞台底部操作严格限制为 **1 主按钮**（`cinemaWhiteButton`「播放 / 继续观看」）+ **1 次要玻璃键**（「查看详情」）；轮播指示器保持低噪圆点。
  3. 货架标题严格使用 `FiraSectionHeader(title, count, trailing: TextButton('全部'))`，仅当 `items.length > 6` 时显示「全部」。
  4. 支持 Plezy 风格的 **Continue Watching 跨源/多版本聚合去重**（同一影片多源仅显示 1 张卡）。

### 5.2 片库 — `LibraryPage` (`app/lib/src/features/library/library_page.dart`, `library_filter_bar.dart`, `poster_card.dart`)

- **现状痛点 / Current Clutter**：
  1. **桌面宽屏（>= 960dp）严重工具栏泛滥**：`FiraPageHeader` 放了 `SegmentedButton`，紧接着下面又平铺一整行 `Wrap`（合集 / 离线下载 / 片库健康 / 匹配工作台 / 观影统计 / 私密金库 / 批量刮削 / 待审核计数 = **多达 8 个按钮**），下面再接 `LibraryFilterBar`（4 个 `FilterChip` + 类型下拉 + 年份下拉 + 排序 + 升降序 + 视图切换 + 密度切换 = **10 个控件**）——顶部非内容区占据 **3 行共 18 个交互控件**！
  2. **三套断点顶栏写法分裂**：`< 600dp` 用 `FiraPageHeader` + 折行 `SegmentedButton`；`600–959dp` 手写 `Row(Text + FittedBox(SegmentedButton) + 手写Container按钮)`；`>= 960dp` 又换回 `FiraPageHeader` + 8 键 `Wrap`。
  3. `_buildToolsOverflowMenu` 手写 `Container` 装饰，与全局 `OutlinedButton` 样式不一致。
- **目标改造 / Target Cleanup**：
  1. **全断点统一为清晰 2 层结构（最多 2 行）**：
     - **Row 1 (`FiraPageHeader`)**：左侧标题「片库」；右侧仅放 `SegmentedButton`（全部 / 电影 / 剧集 / 番剧）+ **1 个待审核提示（仅 `pendingCount > 0` 时显示 `FilledButton.tonal`）** + **1 个标准 `•••` 溢出菜单**（收拢：合集、离线下载、片库健康、匹配工作台、观影统计、随机播放、批量刮削；宽屏不再平铺 8 个 `TextButton`！）。窄屏 `< 600dp` 仅将 `SegmentedButton` 放在第 2 行左端。
     - **Row 2 (`LibraryFilterBar`)**：左侧保留 **最多 3 个高频快捷筛选 Chip**（`4K/HDR` 或 `未看` / `仅收藏`）+ **1 个 `筛选` 按钮**（点击弹出 `FiraAdaptiveSheet` 统一选择类型、年份、分辨率、HDR，选中有数量角标 `筛选 · 2`）；右侧固定紧凑视图控制组（`排序` + `网格/列表` + `密度`）。
  2. 彻底删除手写 `Container` 下拉框，统一使用 `OutlinedButton` / `IconButton` 语法。
  3. `PosterCard` 保持现有克制（左上已看/集数 + 右上最多 1 个规格角标），符合 2-badge 上限。

### 5.3 影视详情页 — `MediaDetailPage` (`media_detail_hero.dart`, `media_detail_split_layout.dart`, `media_detail_sections.dart`)

- **现状痛点 / Current Clutter**：
  1. `MediaDetailActionBar` 同一行最多平铺 **5 个按钮**（主播放 + 从头播放 + 收藏 + 标记已看 + 外部播放器 + `•••`），且前 4 个是 `radius=10` 矩形 `OutlinedButton`，最后 `•••` 却是 `radius=999` 圆形 `FiraGlassSurface`，形状与高度不统一；下方又紧贴一行 3 个 `ActionChip`（版本 / 音轨 / 字幕）。
  2. **收藏按钮重复**：顶部右上角悬浮玻璃圆键已经是「收藏」，下方 `MediaDetailActionBar` 里又放了一个带文字的「收藏」`OutlinedButton`！
  3. `MediaDetailTechBadges` 无上限平铺：光盘 + 分辨率 + HDR + 视频编码 + 容器 + 文件大小 + ATMOS + TRUEHD + 7.1 + ASS + PGS，最多同时渲染 **9–11 个徽章**，变成“徽章墙”。
- **目标改造 / Target Cleanup**：
  1. **消除重复收藏按钮**：移除顶部右上角悬浮收藏圆键（顶栏仅留左侧返回键），或仅在窄屏保留顶栏返回 + `•••`，将主操作区精简为：**1 主按钮**（`cinemaWhiteButton`「播放 / 继续 S01E03」）+ **2 次要按钮**（`收藏`、`已看` — 均为同高度图标/短标签 `OutlinedButton`）+ **1 个同圆角同高度的 `•••` 按钮**（将「从头播放」「外部播放器」「投屏」「离线下载」「加入合集」「修复匹配」「编辑元数据」「媒体信息」「写 NFO」全部归入分组 `•••` 菜单）。
  2. **徽章严格封顶 5 个**：`MediaDetailTechBadges` 仅保留最高优先级 5 项（如 `4K` / `DV` / `HEVC` / `ATMOS` / `5.1`）；容器格式（`MKV`）与文件体积（`24.8 GB`）合并进标题下方纯文本元信息行（`2024 · 2h 18m · MKV · 24.8 GB`），完整流清单在底部/弹窗 `MediaInfoSheet` 查看。
  3. **开播前预选条**（版本 / 音轨 / 字幕）合并为单行横向不换行紧凑条，使用统一 `FiraRadius.control` 外观，与操作栏拉出清晰 `12dp` 层级间距。

### 5.4 播放器 OSD 与抽屉 — `VideoPlayerOsd` (`video_player_osd.dart`, `player_cinema_drawers.dart`, `video_player_osd_controls.dart`)

- **现状痛点 / Current Clutter**：
  1. **顶栏与底栏功能入口存在交叉与重复**：顶栏右侧胶囊放了 `QuickTracks (音轨/字幕)`、`Video/Shaders`、`Lock`、`•••`（11 项菜单），底栏右侧又分别放了 `线路`、`清晰度`、`倍速`、`音轨`、`字幕`、`画面比例`、`全屏`，音轨/字幕在顶栏和底栏重复出现，且底栏右侧在窄屏需横向滚动才能触达全屏/画面比例。
  2. **底栏元信息行拥挤**：进度条上方 `OsdBottomMetaRow` 同时塞入实时规格条 + 章节按钮，与 Seekbar 拖动预览浮窗易形成视觉堆叠。
  3. **抽屉风格需进一步对齐 FNTV/Plezy 深度体验**：缺少 FNTV 式的「片头/片尾时长设置」「实时字幕偏移/位置/字号滑块」与 Plezy 式的「50–200% 缩放/音频延迟/声道增强」快捷面板分组。
- **目标改造 / Target Cleanup**：
  1. **顶栏严格 3+1 极简结构**：左侧玻璃胶囊（返回 + 标题/副标题 + 最多 1 个状态微标如 `HDR` 或 `AFR`）；右侧玻璃胶囊固定 **3 个图标 + `•••`**（仅放：`投屏/PiP`、`锁屏`、`设置抽屉`、`•••`），**移除顶栏重复的 QuickTracks 按钮**（音轨/字幕专归底栏）。
  2. **底栏严格分区不横滑**：
     - 左区：上一集（仅剧集且非窄屏）、播放/暂停、下一集、音量（桌面）。
     - 右区：固定最多 **4 个高频控件**（`倍速`、`音轨`、`字幕`、`全屏/画面比例`；剧集/番剧可合并「选集/线路」为 1 键），其余低频功能（清晰度、弹幕、章节、截图、定时关闭、SyncPlay、Pro 色彩/滤镜、统计 HUD、快捷键、片头片尾跳过设置）统一收纳进**右滑双栏/标签式影院设置抽屉**（参考 FNTV `fragment_play_setting` 左侧分组 tab：连播与片头片尾 / 画面与缩放 / 解码与音频 / 高级与滤镜）。
  3. 保持全 OSD 仅使用 `FiraGlassSurface(tier: pill/bar)`，绝不嵌套双层玻璃。

### 5.5 媒体源管理 — `SourcesPage` (`app/lib/src/features/sources/sources_page.dart`)

- **现状痛点 / Current Clutter（全 App 按钮最凌乱的重灾区！）**：
  1. **`_buildAddSourcePanel` 严重重复与按钮爆炸**：一张卡片里同时放了：① 右上角 `•••` 菜单（6 项）；② 4 个大按钮（`FilledButton` 媒体服务器 + 3 个 `OutlinedButton` 网络共享/本地文件夹/自动扫描本地）；③ 分隔线下方再放 **5 个 `TextButton.icon`**（打开链接 / 打开蓝光 / 浏览 DLNA / 局域网发现 / 全部扫描）——**同一张卡片里堆了 10 个按钮 + 6 项重复菜单，毫无主次**！
  2. **`_SourceItemCard` 徽章与按钮双过载**：标题行 `Wrap` 里同时塞入 **5–6 个彩色/中性徽章**（协议徽章 + 状态徽章 + 扫描模式下拉徽章 + 根路径徽章 + 多线路徽章），卡片底部再塞入 **5 个操作控件**（直连浏览/浏览播放 + 测速 + 编辑 + 扫描 + 删除），卡片高且拥挤。
  3. 页面顶部 `FiraPageHeader` 几乎是空的（只在自动刮削时显示小菊花），却把核心操作全塞进下方卡片里。
- **目标改造 / Target Cleanup**：
  1. **操作回归 `FiraPageHeader`，彻底删除冗余的 `_buildAddSourcePanel` 10 键大杂烩**：
     - `FiraPageHeader` 动作严格遵守预算：**1 个主按钮** `+ 添加媒体源`（点击弹出结构化 3 分类向导 Sheet：媒体服务器 Jellyfin/Emby/Plex、网络共享 SMB/WebDAV/NFS/SFTP/OpenList、本地目录/自动扫描）+ **1 个次要按钮** `全部扫描`（有源时显示）+ **1 个 `•••` 溢出菜单**（局域网发现、浏览 DLNA、打开直链、打开蓝光光盘、网络容灾设置）。
     - 仅当 `sources.isEmpty` 时在页面中央 `FiraEmptyState` 展示 2 个引导按钮（`添加媒体源` + `扫描本地视频`）。
  2. **重构 `_SourceItemCard` 为干净 3 行卡片**：
     - 头部：协议淡色图标（`32dp`）+ 源名称 + **最多 2 个徽章**（`FiraProtocolBadge` + `状态 FiraMetaTag`）。
     - 元数据行（纯文本 `bodySmall`, `onSurfaceVariant`）：`地址 · 扫描模式 · /rootPath · N 线路` + 末次扫描时间（错误时显示 1 行 `danger` 文本）。
     - 底部操作行：左侧 **1 个主入口**（`直连浏览` 或 `浏览文件` `FilledButton.tonal`），右侧仅保留 **1 个高频图标**（`立即扫描`）+ **1 个 `•••` 溢出菜单**（切换扫描模式、测速、编辑、删除）——从 5 按钮 + 6 徽章瘦身为 **2 按钮 + `•••` + 2 徽章**！

### 5.6 全局搜索 — `SearchPage` (`app/lib/src/features/search/search_page.dart`)

- **现状痛点 / Current Clutter**：
  1. 缺少统一顶部标题节奏（直接放悬浮胶囊搜索框），桌面大屏与其它页面顶部基准线不齐。
  2. 搜索框嵌套了两层装饰：`AnimatedContainer(border: accent)` 外包 `FiraGlassSurface(tier: pill)`，聚焦时双边框叠加感明显。
  3. 搜索结果筛选条把 5 个过滤 Chip + 结果数汇总标签全部居中堆在搜索框下方，窄屏容易显得散乱。
- **目标改造 / Target Cleanup**：
  1. 顶部保留极简居中/左对齐 Liquid Glass 搜索胶囊（`maxWidth: 680dp`），将聚焦高亮直接整合到 `FiraGlassSurface` 的 `tintColor` / 单层焦点描边，去掉外层冗余 `AnimatedContainer` 双重边框。
  2. 筛选条与结果计数整合为**单行**：左侧横向 `ChoiceChip`（全部 / 电影 / 剧集 / 演职员 / 4K·HDR），右侧末端静音显示 `tabularFigures` 结果计数（如 `24 条`），不另起一行。
  3. 空态展示最近搜索 `InputChip`（可单删 + 右上角 1 个 `清空` 文本键），保持呼吸留白；Phase B 同步支持跨直连媒体服务器远程搜索结果分组。

### 5.7 设置页 — `SettingsPage` (`app/lib/src/features/settings/settings_page.dart`)

- **现状痛点 / Current Clutter**：
  1. 单个 `settings_page.dart` 承载 13 个设置区块，且桌面端 `FiraTwoPane` 左侧分类导航只是“滚到锚点”还是“切换分区”语义不够明确（过滤搜索时左侧仍保留，清空搜索后跳动）。
  2. 不同子卡片内按钮风格不一（有的用 `FilledButton.tonal`、有的用 `OutlinedButton`、有的把多个测试/保存/清空按钮直接平铺在卡片底部）。
  3. 窄屏下顶部同时出现：`FiraPageHeader` + 搜索框 + 5 个横向 `ChoiceChip` 分类条，再往下每个设置大块又自带 `FiraSectionHeader` + `SettingsCardHeader`，标题层级重复偏多。
- **目标改造 / Target Cleanup**：
  1. 统一全部设置卡片基于 `FiraGroupedList` + `FiraListRow` 语法，每个独立设置卡严格只保留 **1 个标题**（`FiraSectionHeader` 在卡片外部，内部不再重复 `SettingsCardHeader`）。
  2. 卡片底部操作按钮遵循 **最多 1 主 + 1 次**，危险/重置类操作（清空缓存、重置凭据）使用 `TextButton(danger)` 或放进二次确认弹窗。
  3. 窄屏使用 `FiraPageHeader` + 搜索框 + 紧凑分组列表（点击一级分类进入子页，或保留轻量 `ChoiceChip` 跳锚但不重复渲染双标题）；桌面端固定左分类轨（`220dp`）+ 右侧单分类或平滑锚点滚动内容（`maxWidth: 760dp`）。
  4. 在「播放与引擎」及「存储与缓存」分组预留 Plezy/FNTV 差距项入口（首选音轨/字幕语言、播放缓存上限与清理、自定义快捷键、配置导入/导出）。

### 5.8 插件中心 — `PluginsPage` (`app/lib/src/features/plugins/plugins_page.dart`, `official_plugins_hub_card.dart`)

- **现状痛点 / Current Clutter**：
  1. **顶栏不统一**：全 App 唯一仍在使用原生 `AppBar` 的主管理页，宽屏在 `AppBar.actions` 塞了 3 个 `TextButton.icon`（管理番剧规则 / 导入规则 / 从目录安装），窄屏则拆成 `IconButton` + `PopupMenuButton`。
  2. **官方插件徽章冗余**：`OfficialPluginsHubCard` 每一行右侧已有 `Switch` 开关，左侧标题下却还要贴 `官方` + `已开启/已关闭`（NSFW 行甚至贴了 `18+` + `官方` + `已开启` **3 个徽章**）！
  3. 社区插件说明卡片里同时混排 `SegmentedButton`（渠道切换）+ `FilledButton.tonalIcon`（安装公版示例），语义上“筛选渠道”与“执行安装动作”混在一起。
- **目标改造 / Target Cleanup**：
  1. **替换为统一 `FiraPageHeader`**（`leading: BackButton`），右侧严格执行预算：**1 个主按钮** `导入规则`（`FilledButton.icon`）+ **1 个 `•••` 菜单**（从本地文件夹安装、管理番剧规则、安装公版示例）。
  2. **清理官方插件行冗余徽章**：移除与 `Switch` 重复的 `已开启/已关闭` 徽章；官方插件区标题本身已标明「官方模块化插件」，单行无需再重复贴 `官方` 徽章——仅 NSFW 行保留 1 个 `18+` 标识，视觉瞬间清爽 70%。
  3. 渠道切换 `SegmentedButton` 放在「社区插件」分组标题右侧（或紧贴分组标题下方单独控件），移除内嵌在卡片里的说明+混合按钮堆叠。

### 5.9 在线追番 — `OnlineAnimePage` (`app/lib/src/features/anime/online_anime_page.dart`)

- **现状痛点 / Current Clutter**：
  1. 顶栏操作区包含 2 个按钮（`立即同步社区源` + `管理规则 (N)`），在 `< 740dp` 时被整体折行到标题下方独立横滑条；紧接着下面又是搜索框 + 独立 `44dp` 高的 `FilledButton(搜索)`；再往下又是 4 标签发现栏 `_DiscoveryTabBar`；再往下如果是每日放送还有 7 天星期条——**首屏顶部高达 4–5 层控件堆叠**！
  2. 搜索按钮手写 `SizedBox(height: 44, child: FilledButton(...))`，与全局 `FiraSizes.buttonHeight = 40dp` 不一致。
- **目标改造 / Target Cleanup**：
  1. **`FiraPageHeader` 精简为单行**：右侧仅放 **1 个次要按钮** `规则 (N)`（`OutlinedButton.icon`）+ **1 个 `•••` 菜单**（同步社区源、规则设置）；窄屏下不再折行拆出独立按钮行。
  2. **合并搜索触发到输入框内部**：移除输入框右侧独立 `44dp` 蓝色/橙色大按钮，改为在 `TextField` 内 `suffixIcon` 放紧凑提交/清空图标（与 `SearchPage` / `SettingsPage` 保持完全一致的搜索框语法）。
  3. 4 标签发现栏统一使用 `SegmentedButton`（每日放送 / 热门 / 追番 / 历史），每日放送的星期选择使用极简无边框下划线/轻量药丸条，将首屏内容区上移至少 `72dp`。

### 5.10 电视直播 — `IptvPage` (`app/lib/src/features/iptv/iptv_page.dart`)

- **现状痛点 / Current Clutter（顶部堆叠层数最多！）**：
  1. 首屏内容出现前竟然叠了 **5 层控件**：① `FiraPageHeader`；②（`< 860dp` 时）折行 3 按钮横滑条（导入 M3U / 刷新 EPG / 同步社区源）；③ 订阅源 `InputChip` 删除条；④ 搜索框 + 仅收藏切换按钮；⑤ 频道分组 `FilterChip` 横滑条。
  2. 频道列表卡片上同时展示台标、频道名、分组、收藏心、当前节目、进度条与下个节目，在窄屏易拥挤。
- **目标改造 / Target Cleanup**：
  1. **`FiraPageHeader` 严格 1+1+1**：主按钮 `导入订阅`（`FilledButton.icon`）+ 次要图标/短按钮 `刷新 EPG` + `•••` 溢出菜单（管理订阅源列表/删除源、同步社区源）。**彻底移除常驻在页面顶部的订阅源 `InputChip` 删除条**（管理订阅源收进 `管理订阅` 弹窗 Sheet，释放整整一行高噪删除芯片！）。
  2. **搜索 + 分组压缩为紧凑 2 行**：搜索框右侧保留 1 个紧凑 `仅收藏` `FilterChip`；下方 1 行横向可滚动分组条（`全部` + 各分组）。顶部从 5 层骤减为 **3 层（Header + 搜索 + 分组）**。
  3. 播放页支持 FNTV 风格的 **多线路切换（同一频道多源一键切线路）** 与 **频道列表侧滑抽屉**。

### 5.11 私密空间 / NSFW Hub — `NsfwVaultPage` (`app/lib/src/features/library/nsfw_vault_page.dart`)

- **现状痛点 / Current Clutter**：
  1. 顶栏操作区塞了 3 个风格各异的控件：`OutlinedButton.icon`（隐私模糊开关）+ `IconButton`（PIN 设置）+ `FilledButton.tonalIcon`（锁定金库），窄屏极易挤压标题。
  2. 模式切换（在线 NSFW / 私密金库）用的是两个 `ChoiceChip`，而 `LibraryPage` / `PluginsPage` 用的是 `SegmentedButton`，组件语法不统一。
  3. 私密金库模式下筛选条多（搜索 + 演员 + 厂牌 + 系列 + 字幕 + 无码 + 分类 + 排序），很容易溢出或产生多层 Chip。
- **目标改造 / Target Cleanup**：
  1. **`FiraPageHeader` 精简为 1+1+1**：右侧保留 **1 个快捷图标按钮** `模糊/清晰`（`IconButton` + `Tooltip`）+ **1 个主要操作** `锁定`（`FilledButton.tonalIcon`）+ **1 个 `•••`**（设置/修改 PIN、配置 NSFW 源与刮削规则）。
  2. 模式切换统一改用 **`SegmentedButton<NsfwHubMode>`**（在线 / 私密金库），与全 App 语法一致。
  3. 私密金库筛选栏遵循 Library 同款规范：搜索框 + 最多 2 个高频开关（`中文字幕`、`无码`）+ 1 个 `筛选与排序` 按钮（弹窗选择演员/厂牌/系列/排序），禁止顶部平铺 6+ 筛选下拉。

---

## Section 6: 竞品功能差距矩阵（Feature Parity Gap Matrix vs Plezy & FNTV 1.5.2）

基于对 **FNTV 1.5.2**（本地逆向工程模块/布局清单）与 **Plezy (`edde746/plezy`)**（完整 README 与 Flutter 源码结构）的对比，提炼出 Fira Player 在 Phase B 最具用户价值、应优先落地的 **Top 10 功能差距**（按用户影响力排序并按模块分组）：

| 优先级 | ID | 功能项 / Feature | 对标来源 | Fira 现状 | 目标模块 | Phase B 落地范围 |
|---|---|---|---|---|---|---|
| **P0** | **GAP-01** | **单剧自定义片头/片尾跳过时长 & 自动连播设置** | **FNTV 1.5.2** (`dialog_title_trailer_setting`, `fragment_play_setting`) & **Plezy** | 仅有硬编码 `+85s` 快捷按钮与自动检测浮层，无法按剧集自定义片头/片尾秒数 | `core/db` + `app/player` | 播放器设置抽屉新增「连播与片头片尾」分区：支持按剧集持久化 `intro_duration_ms` / `outro_duration_ms`（防超出总时长校验 + 一键重置），到点自动跳过并弹出轻提示 |
| **P0** | **GAP-02** | **播放器统一分栏设置抽屉（含字幕实时偏移/位置/字号 + 画面缩放 50–200% + 音频延迟）** | **FNTV 1.5.2** (`dialog_subtitle_adjust_*`, `fragment_play_setting`) & **Plezy** (`video_controls/sheets`) | 功能分散在 `ProControls` / `SubtitleStyleSheet` / `EngineSettings` / `•••` 多个零碎弹窗中 | `app/player` | 收敛为统一 `PlayerSettingsDrawer`（左导航右内容，4 Tab：连播与跳过 / 画面与缩放 50–200% / 音频与同步偏移 / 字幕样式与实时位置偏移），手机端为紧凑底部标签页 |
| **P0** | **GAP-03** | **跨源/多版本“继续观看”智能去重与副本选择器** | **Plezy** (`Continue Watching` dedup) | 同一影片若同时存在于本地 + SMB + Jellyfin，会在首页重复出现多张卡片 | `core/library` + `app/home` | 首页 Continue Watching 按 `tmdb_id` / `imdb_id` / 规范标题聚合去重；存在多副本时点击弹出轻量版本/源选择器（显示分辨率、HDR、来源名） |
| **P1** | **GAP-04** | **片库直接文件夹浏览与播放模式（Folder View）** | **FNTV 1.5.2** (`activity_folder_list`, `fragment_file_list`) & **Plezy** (`folder_tree_view`) | 仅在媒体源页可单次浏览，片库主视图缺乏「按目录树浏览」模式（家庭录像/未刮削番剧痛点） | `core/library` + `app/library` | `LibraryPage` 视图切换新增 `Grid / List / Folder` 三态，支持按源目录树层级浏览与一键连播目录内视频 |
| **P1** | **GAP-05** | **全局播放偏好：首选音轨/字幕语言 & 单片记忆** | **FNTV 1.5.2** (`fragment_setting_play`) & **Plezy** | 开播前仅支持单次点选芯片，缺少全局首选语言（如中文简体 > 繁体 > 英文，原声优先）及按剧集记忆 | `core/db` + `app/settings` + `app/player` | 设置页新增「首选音轨语言」「首选字幕语言」「单剧记忆音轨/字幕」；`VideoPlayerPage` 起播自动按偏好匹配轨道 |
| **P1** | **GAP-06** | **播放缓存管理（启用开关 / 容量上限 GB / 实时占用与一键清理）** | **FNTV 1.5.2** (`fragment_setting_playback_cache`) | 缺少透明的本地播放缓存与封面缓存配额管理界面 | `core/cache` + `app/settings` | 设置页「存储与缓存」卡片：展示实时磁盘占用、播放缓存开关、上限选择（1/2/5/10 GB）与带确认弹窗的一键清理 |
| **P1** | **GAP-07** | **桌面自定义快捷键录制器 & 配置导入/导出（JSON 备份）** | **Plezy** (`keyboard_shortcuts_screen`, `hotkey_recorder`, settings import/export) | 仅有只读快捷键速查表（`player_shortcuts_sheet`），无法改键，设置也无法一键备份迁移 | `app/settings` + `app/player` | 桌面端提供可视化按键录制器（冲突检测 + 恢复默认）；设置页支持一键导出/导入外观、播放、规则、快捷键配置（不含明文密钥） |
| **P1** | **GAP-08** | **音频进阶输出控制（直通开关 / 5.1→2.0 声道限幅 / 人声增强 / 响度均衡）** | **FNTV 1.5.2** (`audio_passthrough`, `audio_channels`) & **Plezy** (`Playback`) | 仅有基础音量与静音，夜间看大片人声小爆炸声大的痛点未解 | `app/player` (mpv/ExoPlayer audio options) | 播放器音频面板集成：音频直通（Passthrough）、声道限制（自动 / 5.1 / 立体声）、中置人声增强、响度标准化（`lavfi=[loudnorm]`） |
| **P2** | **GAP-09** | **片库/合集随机播放（Shuffle）与 IPTV 同频道多线路热切换** | **Plezy** (Shuffle library) & **FNTV 1.5.2** (`fragment_iptv_line`) | 片库/合集无一键随机播放；IPTV 同名多线路频道展示为多条重复记录 | `app/library` + `app/iptv` + `app/player` | 片库 `•••` 菜单与合集页增加「随机播放」；IPTV 按频道名/tvg-id 合并多线路，播放器内一键切线路（当前线路不可用自动切备用线路） |
| **P2** | **GAP-10** | **TV 10-Foot 焦点聚光灯舞台（Spotlight Backdrop）+ `fira://` 深度链接与二维码分享** | **Plezy** (`tv_spotlight_scaffold`, `plezy://` deep links) | TV 模式仍沿用普通海报墙；缺少外部唤起播放/自动化联动能力 | `app/layout` + `app/home` + `app/library` | TV 首页/片库支持顶部焦点聚光灯剧照与简介；详情页 `•••` 新增「复制链接 / 二维码」（`fira://play?tmdb=...`），适配快捷指令与 Home Assistant |

---

## Section 7: Phase B 执行验收检查表（Enforcement Checklist for Workers）

所有参与 Phase B UI 重构与功能实现的 Agent 在提交 PR / Commit 前必须逐项自检：

- [ ] **零硬编码颜色**：新增/修改代码中无 `Color(0x...)`（除 `tokens.dart` 外）。
- [ ] **零嵌套玻璃**：没有任何 `FiraGlassSurface` 包裹另一个 `FiraGlassSurface`，且滚动列表项中 `enableDesktopBlur: false`。
- [ ] **唯一顶栏规范**：没有同时存在 `AppBar` 和 `FiraPageHeader`；所有主页面顶栏严格满足 `<= 1` 个 `FilledButton` + `<= 2` 个次要按钮 + `•••` 溢出菜单。
- [ ] **按钮形状与高度对齐**：同一操作行内所有按钮高度一致、圆角一致，无手写 `Container` 伪按钮。
- [ ] **徽章上限达标**：`PosterCard <= 2`、`SourceItemCard <= 2`、`PluginRow <= 2`（无与 `Switch` 重复的开关文字徽章）、`MediaDetailTechBadges <= 5`。
- [ ] **顶部控制带 `<= 2` 行**：无 3–5 层按钮/Chip 堆叠（重点验收 `LibraryPage`、`SourcesPage`、`IptvPage`、`OnlineAnimePage`）。
- [ ] **Compact 底部悬浮栏清障**：所有顶层 Tab 页面在 `< 600dp` 滚到底部时，最后一行卡片完全高于 `FiraFloatingNavBar`，无任何遮挡。
- [ ] **三主题 + 断点验证**：在 Dark / OLED / Warm Ivory Light 以及 Compact (`390×844`) / Medium (`720×900`) / Desktop (`1440×900`) 下无溢出（Zero `RenderFlex overflow`）。
