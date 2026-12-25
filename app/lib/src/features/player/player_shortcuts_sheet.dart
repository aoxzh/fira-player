// 影院播放器内嵌 Liquid Glass 快捷键一览浮层（`?` / `F1` 或顶栏 `•••` 菜单唤起）。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

/// 单条快捷键说明项。
@immutable
class PlayerShortcutEntry {
  const PlayerShortcutEntry({
    required this.keys,
    required this.labelZh,
    required this.labelEn,
  });

  final List<String> keys;
  final String labelZh;
  final String labelEn;

  String label(bool zh) => zh ? labelZh : labelEn;
}

/// 快捷键分类分组。
@immutable
class PlayerShortcutGroup {
  const PlayerShortcutGroup({
    required this.titleZh,
    required this.titleEn,
    required this.icon,
    required this.accentColor,
    required this.entries,
  });

  final String titleZh;
  final String titleEn;
  final IconData icon;
  final Color accentColor;
  final List<PlayerShortcutEntry> entries;

  String title(bool zh) => zh ? titleZh : titleEn;
}

/// 播放器全量桌面/遥控快捷键清单（与 `dispatchPlayerKeyShortcut` 严格对齐）。
const List<PlayerShortcutGroup> kPlayerShortcutGroups = [
  PlayerShortcutGroup(
    titleZh: '播放控制',
    titleEn: 'Playback',
    icon: Icons.play_circle_outline_rounded,
    accentColor: FiraPalette.darkAccent,
    entries: [
      PlayerShortcutEntry(
        keys: ['Space', 'Enter'],
        labelZh: '播放 / 暂停',
        labelEn: 'Play / Pause',
      ),
      PlayerShortcutEntry(
        keys: [',', '.'],
        labelZh: '上一帧 / 下一帧步进',
        labelEn: 'Step Back / Forward 1 Frame',
      ),
      PlayerShortcutEntry(
        keys: ['N', 'P'],
        labelZh: '下一集 / 上一集',
        labelEn: 'Next / Previous Episode',
      ),
      PlayerShortcutEntry(
        keys: ['PgUp', 'PgDn'],
        labelZh: '切换上一 / 下一频道',
        labelEn: 'Previous / Next Channel',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '进度与章节',
    titleEn: 'Seeking & Chapters',
    icon: Icons.bookmarks_outlined,
    accentColor: FiraPalette.darkCinemaCyan,
    entries: [
      PlayerShortcutEntry(
        keys: ['←', '→'],
        labelZh: '快退 / 快进 10 秒',
        labelEn: 'Seek -10s / +10s',
      ),
      PlayerShortcutEntry(
        keys: ['S'],
        labelZh: '跳过片头/片尾（无段落时截图）',
        labelEn: 'Skip Intro / Outro (or Shot)',
      ),
      PlayerShortcutEntry(
        keys: ['C'],
        labelZh: '打开章节导航',
        labelEn: 'Open Chapters Drawer',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '音量与倍速',
    titleEn: 'Volume & Speed',
    icon: Icons.speed_rounded,
    accentColor: FiraPalette.darkFlameGold,
    entries: [
      PlayerShortcutEntry(
        keys: ['↑', '↓'],
        labelZh: '音量 +5% / -5%（滚轮同效）',
        labelEn: 'Volume +5% / -5% (or Wheel)',
      ),
      PlayerShortcutEntry(
        keys: ['M'],
        labelZh: '静音 / 取消静音',
        labelEn: 'Mute / Unmute',
      ),
      PlayerShortcutEntry(
        keys: ['[', ']'],
        labelZh: '降低 / 提高播放倍速',
        labelEn: 'Decrease / Increase Speed',
      ),
      PlayerShortcutEntry(
        keys: ['Backspace'],
        labelZh: '重置为 1.0× 原速',
        labelEn: 'Reset Speed to 1.0×',
      ),
      PlayerShortcutEntry(
        keys: ['Hold'],
        labelZh: '长按画面临时 2.0× 倍速',
        labelEn: 'Hold Screen for 2.0× Boost',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '音轨、字幕与滤镜',
    titleEn: 'Audio, Subtitles & Shaders',
    icon: Icons.subtitles_outlined,
    accentColor: FiraPalette.darkCinemaCyan,
    entries: [
      PlayerShortcutEntry(
        keys: ['A'],
        labelZh: '快速切换下一音轨',
        labelEn: 'Cycle Audio Track',
      ),
      PlayerShortcutEntry(
        keys: ['J'],
        labelZh: '快速切换下一字幕 / 关闭',
        labelEn: 'Cycle Subtitle Track / Off',
      ),
      PlayerShortcutEntry(
        keys: ['Z', 'X'],
        labelZh: '字幕偏移 -100ms / +100ms',
        labelEn: 'Subtitle Delay -100ms / +100ms',
      ),
      PlayerShortcutEntry(
        keys: ['D'],
        labelZh: '显示 / 隐藏弹幕',
        labelEn: 'Toggle Danmaku',
      ),
      PlayerShortcutEntry(
        keys: ['Ctrl+0..3'],
        labelZh: 'Anime4K / 着色器快速档位',
        labelEn: 'Anime4K / Shader Quick Slots',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '窗口、统计与实用工具',
    titleEn: 'Window, HUD & Tools',
    icon: Icons.tune_rounded,
    accentColor: FiraPalette.darkFlameGold,
    entries: [
      PlayerShortcutEntry(
        keys: ['F', 'F11'],
        labelZh: '进入 / 退出全屏（双击同效）',
        labelEn: 'Toggle Fullscreen (or Dbl-Click)',
      ),
      PlayerShortcutEntry(
        keys: ['F12'],
        labelZh: '截取当前画面并保存 PNG',
        labelEn: 'Capture Screenshot (PNG)',
      ),
      PlayerShortcutEntry(
        keys: ['I', 'Tab'],
        labelZh: '开关媒体实时统计 HUD',
        labelEn: 'Toggle Media Stats HUD',
      ),
      PlayerShortcutEntry(
        keys: ['L'],
        labelZh: '锁定 / 解锁屏幕防误触',
        labelEn: 'Lock / Unlock Screen',
      ),
      PlayerShortcutEntry(
        keys: ['?', 'F1'],
        labelZh: '打开快捷键一览',
        labelEn: 'Open Keyboard Shortcuts',
      ),
      PlayerShortcutEntry(
        keys: ['Esc'],
        labelZh: '退出全屏或关闭播放器',
        labelEn: 'Exit Fullscreen / Player',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '蓝光 / DVD 菜单与小窗',
    titleEn: 'Disc Menu & Mini-Window',
    icon: Icons.album_outlined,
    accentColor: FiraPalette.darkAccent,
    entries: [
      PlayerShortcutEntry(
        keys: ['Ctrl+M', 'Home'],
        labelZh: '打开蓝光 / DVD 主菜单',
        labelEn: 'Open Disc Top Menu',
      ),
      PlayerShortcutEntry(
        keys: ['Ctrl+Shift+M'],
        labelZh: '打开蓝光弹出菜单',
        labelEn: 'Open Blu-ray Popup Menu',
      ),
      PlayerShortcutEntry(
        keys: ['•••'],
        labelZh: '置顶小窗 / 睡眠定时 / 一起看',
        labelEn: 'Mini-Window / Sleep / SyncPlay',
      ),
    ],
  ),
];

/// 以居中 Liquid Glass 模态对话框展示快捷键一览。
Future<void> showPlayerShortcutsDialog(BuildContext context) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: FiraPalette.oledBackground.withValues(alpha: 0.62),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : FiraDurations.fast,
    pageBuilder: (ctx, _, _) => SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: PlayerShortcutsSheet(
            onClose: () => Navigator.of(ctx).maybePop(),
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) {
      if (MediaQuery.disableAnimationsOf(ctx)) return child;
      final scale = Tween<double>(begin: 0.94, end: 1.0).animate(
        CurvedAnimation(parent: anim, curve: FiraSprings.fastSpatialCurve),
      );
      return FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: scale, child: child),
      );
    },
  );
}

/// 影院播放器 Liquid Glass 快捷键一览卡片主体（桌面双列网格 / 紧凑单列自适应）。
class PlayerShortcutsSheet extends StatelessWidget {
  const PlayerShortcutsSheet({
    super.key,
    this.onClose,
    this.groups = kPlayerShortcutGroups,
  });

  final VoidCallback? onClose;
  final List<PlayerShortcutGroup> groups;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenSize = MediaQuery.sizeOf(context);
    final maxW = (screenSize.width - FiraSpacing.xl).clamp(280.0, 820.0);
    final maxH = (screenSize.height * 0.84).clamp(320.0, 680.0);

    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        key: const Key('player_shortcuts_sheet'),
        constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
        child: FiraGlassSurface(
          tier: FiraGlassTier.panel,
          enableDesktopBlur: true,
          showSpecularRim: true,
          showShadow: true,
          tintColor: isDark
              ? FiraPalette.darkSurfaceElevated
              : colors.surfaceElevated,
          opacity: isDark ? 0.86 : 0.94,
          borderRadius: BorderRadius.circular(FiraRadius.xl),
          padding: EdgeInsets.all(
            screenSize.width < 520 ? FiraSpacing.md : FiraSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ShortcutsHeader(zh: zh, onClose: onClose),
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: LayoutBuilder(
                  builder: (ctx, constraints) {
                    final twoColumn = constraints.maxWidth >= 600;
                    if (!twoColumn) {
                      return SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < groups.length; i++) ...[
                              if (i > 0) const SizedBox(height: FiraSpacing.sm),
                              _ShortcutGroupCard(group: groups[i], zh: zh),
                            ],
                          ],
                        ),
                      );
                    }
                    final leftGroups = <PlayerShortcutGroup>[];
                    final rightGroups = <PlayerShortcutGroup>[];
                    for (var i = 0; i < groups.length; i++) {
                      if (i.isEven) {
                        leftGroups.add(groups[i]);
                      } else {
                        rightGroups.add(groups[i]);
                      }
                    }
                    return SingleChildScrollView(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < leftGroups.length; i++) ...[
                                  if (i > 0)
                                    const SizedBox(height: FiraSpacing.sm),
                                  _ShortcutGroupCard(
                                    group: leftGroups[i],
                                    zh: zh,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: FiraSpacing.md),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < rightGroups.length; i++) ...[
                                  if (i > 0)
                                    const SizedBox(height: FiraSpacing.sm),
                                  _ShortcutGroupCard(
                                    group: rightGroups[i],
                                    zh: zh,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              _ShortcutsFooterHint(zh: zh),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortcutsHeader extends StatelessWidget {
  const _ShortcutsHeader({required this.zh, this.onClose});

  final bool zh;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.cinemaCyan.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(
              color: colors.cinemaCyan.withValues(alpha: 0.30),
              width: 0.75,
            ),
          ),
          child: Icon(
            Icons.keyboard_rounded,
            size: 18,
            color: colors.cinemaCyan,
          ),
        ),
        const SizedBox(width: FiraSpacing.sm + 2),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                zh ? '播放器快捷键一览' : 'Keyboard Shortcuts',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                zh
                    ? '影院控制 · 音字幕 · 画质滤镜 · 蓝光导航'
                    : 'Cinema playback, tracks, shaders & disc navigation',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: FiraSpacing.xs),
        const _KeycapBadge(label: '?'),
        const SizedBox(width: 4),
        const _KeycapBadge(label: 'F1'),
        if (onClose != null) ...[
          const SizedBox(width: FiraSpacing.xs),
          IconButton(
            key: const Key('shortcuts_sheet_close_btn'),
            visualDensity: VisualDensity.compact,
            tooltip: zh ? '关闭' : 'Close',
            onPressed: onClose,
            icon: Icon(Icons.close_rounded, color: colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

class _ShortcutGroupCard extends StatelessWidget {
  const _ShortcutGroupCard({required this.group, required this.zh});

  final PlayerShortcutGroup group;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(FiraSpacing.md),
      decoration: BoxDecoration(
        color: (isDark ? FiraPalette.darkSurface : colors.surfaceVariant)
            .withValues(alpha: isDark ? 0.56 : 0.72),
        borderRadius: BorderRadius.circular(FiraRadius.card),
        border: Border.all(
          color: colors.hairlineBorder.withValues(alpha: isDark ? 0.85 : 0.9),
          width: 0.75,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(group.icon, size: 15, color: group.accentColor),
              const SizedBox(width: FiraSpacing.xs + 2),
              Expanded(
                child: Text(
                  group.title(zh),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: onSurface,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          for (var i = 0; i < group.entries.length; i++) ...[
            if (i > 0)
              Divider(
                height: FiraSpacing.sm + 4,
                thickness: 0.6,
                color: colors.hairlineBorder.withValues(alpha: 0.55),
              ),
            _ShortcutRow(entry: group.entries[i], zh: zh),
          ],
        ],
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.entry, required this.zh});

  final PlayerShortcutEntry entry;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            entry.label(zh),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              height: 1.25,
            ),
          ),
        ),
        const SizedBox(width: FiraSpacing.sm),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          alignment: WrapAlignment.end,
          children: [
            for (final k in entry.keys) _KeycapBadge(label: k),
          ],
        ),
      ],
    );
  }
}

class _KeycapBadge extends StatelessWidget {
  const _KeycapBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.10)
            : colors.surfaceElevated,
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.22)
              : colors.outline.withValues(alpha: 0.45),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.glassShadow.withValues(alpha: isDark ? 0.25 : 0.08),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: onSurface,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _ShortcutsFooterHint extends StatelessWidget {
  const _ShortcutsFooterHint({required this.zh});

  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Row(
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 13.5,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(width: FiraSpacing.xs + 2),
        Expanded(
          child: Text(
            zh
                ? '提示：点击进度条右侧总时长可切换剩余时间；按 Esc 或点击空白处关闭。'
                : 'Tip: Tap the right-hand duration label to toggle remaining time. Press Esc to close.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }
}
