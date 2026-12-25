// 2026 iPadOS 26 / macOS Tahoe 悬浮玻璃侧栏 + Android 16 中屏折叠屏玻璃导航轨：
// - FiraGlassSidebar（>= 840dp）：内嵌式悬浮玻璃面板（10dp 悬空边距 + 20dp 外圆角 + 同心子项圆角），
//   支持 212dp / 68dp 弹簧折叠切换与底部低噪工具栏；
// - FiraMediumGlassRail（600–839dp）：72dp 纤细悬浮玻璃导航轨，竖向可滚动永不溢出短折叠屏，
//   内置快捷工具菜单提供 Downloads / Plugins / Open URL 入口。

import 'package:material_ui/material_ui.dart';

import '../l10n/generated/app_localizations.dart';
import '../theme/theme.dart';
import '../widgets/fira_mascot.dart';
import '../widgets/fira_motion.dart';

/// 侧栏与导航轨目的地项。
@immutable
class FiraNavDestination {
  const FiraNavDestination({
    required this.index,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.itemKey,
  });

  static const int homeIndex = 0;
  static const int libraryIndex = 1;
  static const int onlineAnimeIndex = 2;
  static const int iptvIndex = 3;
  static const int searchIndex = 4;
  static const int sourcesIndex = 5;
  static const int settingsIndex = 6;
  static const int nsfwIndex = 7;

  /// Optional Official Online Anime (Kazumi) plugin destination.
  factory FiraNavDestination.onlineAnime({required String label}) =>
      FiraNavDestination(
        index: onlineAnimeIndex,
        icon: Icons.live_tv_outlined,
        selectedIcon: Icons.live_tv_rounded,
        label: label,
        itemKey: const Key('nav_dest_online_anime'),
      );

  /// Optional Official IPTV Live TV plugin destination.
  factory FiraNavDestination.iptv({required String label}) =>
      FiraNavDestination(
        index: iptvIndex,
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv_rounded,
        label: label,
        itemKey: const Key('nav_dest_iptv'),
      );

  /// Optional Official NSFW Online & Private Vault plugin destination.
  factory FiraNavDestination.nsfw({required String label}) =>
      FiraNavDestination(
        index: nsfwIndex,
        icon: Icons.lock_outline_rounded,
        selectedIcon: Icons.lock_open_rounded,
        label: label,
        itemKey: const Key('nav_dest_nsfw'),
      );

  final int index;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Key? itemKey;
}

/// Expanded+（>= 840dp）内嵌悬浮 Liquid Glass 侧边栏。
class FiraGlassSidebar extends StatelessWidget {
  const FiraGlassSidebar({
    super.key,
    required this.appTitle,
    required this.primaryDestinations,
    required this.selectedIndex,
    required this.compact,
    required this.onToggleCompact,
    required this.onSelectDestination,
    required this.onOpenUrl,
    required this.onOpenDownloads,
    required this.onOpenPlugins,
    required this.downloadsLabel,
    required this.pluginsLabel,
    required this.sourcesLabel,
    required this.settingsLabel,
  });

  final String appTitle;
  final List<FiraNavDestination> primaryDestinations;
  final int selectedIndex;
  final bool compact;
  final VoidCallback onToggleCompact;
  final ValueChanged<int> onSelectDestination;
  final VoidCallback onOpenUrl;
  final VoidCallback onOpenDownloads;
  final VoidCallback onOpenPlugins;
  final String downloadsLabel;
  final String pluginsLabel;
  final String sourcesLabel;
  final String settingsLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final railWidth = compact
        ? FiraSizes.desktopSidebarCompactWidth
        : FiraSizes.desktopSidebarWidth;
    final outerRadius = FiraRadius.heroBackdrop;
    final itemRadius = FiraRadius.concentric(outerRadius, FiraSpacing.sm);

    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSizes.sidebarInsetMargin,
          FiraSizes.sidebarInsetMargin,
          FiraSpacing.xs,
          FiraSizes.sidebarInsetMargin,
        ),
        child: AnimatedContainer(
          key: const Key('fira_glass_sidebar'),
          duration: FiraMotion.resolveDuration(context, FiraDurations.normal),
          curve: FiraSprings.defaultSpatialCurve,
          width: railWidth,
          child: FiraGlassSurface(
            tier: FiraGlassTier.panel,
            enableDesktopBlur: true,
            showShadow: true,
            borderRadius: BorderRadius.circular(outerRadius),
            child: LayoutBuilder(
              builder: (ctx, railConstraints) {
                final showCompact = compact || railConstraints.maxWidth < 150;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 极简品牌标识 + 折叠开关
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        showCompact ? FiraSpacing.xs : FiraSpacing.md + 2,
                        FiraSpacing.md + 2,
                        showCompact ? FiraSpacing.xs : FiraSpacing.xs + 2,
                        FiraSpacing.md,
                      ),
                      child: Row(
                        mainAxisAlignment: showCompact
                            ? MainAxisAlignment.center
                            : MainAxisAlignment.start,
                        children: [
                          const FiraBrandMark(size: 30),
                          if (!showCompact) ...[
                            const SizedBox(width: FiraSpacing.sm + 2),
                            Expanded(
                              child: Text(
                                appTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                    ),
                              ),
                            ),
                            IconButton(
                              key: const Key('cinema_rail_collapse_btn'),
                              visualDensity: VisualDensity.compact,
                              tooltip: l10n.navCompactRail,
                              onPressed: onToggleCompact,
                              icon: Icon(
                                Icons.keyboard_double_arrow_left_rounded,
                                size: 17,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (showCompact)
                      Center(
                        child: IconButton(
                          key: const Key('cinema_rail_expand_btn'),
                          visualDensity: VisualDensity.compact,
                          tooltip: l10n.navExpandRail,
                          onPressed: onToggleCompact,
                          icon: Icon(
                            Icons.keyboard_double_arrow_right_rounded,
                            size: 17,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    const SizedBox(height: FiraSpacing.xs),

                    // 核心观影目的地（含已启用的官方扩展插件，短窗口下自动可滚动不溢出）
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.zero,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final d in primaryDestinations)
                              _GlassSidebarItem(
                                key: d.itemKey,
                                icon: d.icon,
                                selectedIcon: d.selectedIcon,
                                label: d.label,
                                selected: selectedIndex == d.index,
                                compact: showCompact,
                                borderRadius: itemRadius,
                                onTap: () => onSelectDestination(d.index),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // 底部低噪工具群（Open URL / Downloads / Plugins / Sources / Settings）
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: showCompact
                            ? FiraSpacing.xs
                            : FiraSpacing.md,
                        vertical: FiraSpacing.xs,
                      ),
                      child: Divider(height: 1, color: colors.hairlineBorder),
                    ),
                    if (showCompact) ...[
                      _SidebarUtilityIcon(
                        icon: Icons.link_rounded,
                        tooltip: l10n.navOpenUrlShortcut,
                        onTap: onOpenUrl,
                      ),
                      _SidebarUtilityIcon(
                        icon: Icons.download_for_offline_outlined,
                        tooltip: downloadsLabel,
                        onTap: onOpenDownloads,
                      ),
                      _SidebarUtilityIcon(
                        icon: Icons.extension_outlined,
                        tooltip: pluginsLabel,
                        onTap: onOpenPlugins,
                      ),
                      _SidebarUtilityIcon(
                        icon: Icons.dns_outlined,
                        tooltip: sourcesLabel,
                        selected: selectedIndex == FiraNavDestination.sourcesIndex,
                        onTap: () => onSelectDestination(
                          FiraNavDestination.sourcesIndex,
                        ),
                      ),
                      _SidebarUtilityIcon(
                        icon: Icons.settings_outlined,
                        tooltip: settingsLabel,
                        selected: selectedIndex == FiraNavDestination.settingsIndex,
                        onTap: () => onSelectDestination(
                          FiraNavDestination.settingsIndex,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                    ] else ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.sm,
                          FiraSpacing.xs,
                          FiraSpacing.sm,
                          FiraSpacing.xs,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _SidebarUtilityIcon(
                              icon: Icons.link_rounded,
                              tooltip: l10n.navOpenUrlShortcut,
                              onTap: onOpenUrl,
                            ),
                            _SidebarUtilityIcon(
                              icon: Icons.download_for_offline_outlined,
                              tooltip: downloadsLabel,
                              onTap: onOpenDownloads,
                            ),
                            _SidebarUtilityIcon(
                              icon: Icons.extension_outlined,
                              tooltip: pluginsLabel,
                              onTap: onOpenPlugins,
                            ),
                            _SidebarUtilityIcon(
                              icon: Icons.dns_outlined,
                              tooltip: sourcesLabel,
                              selected: selectedIndex == FiraNavDestination.sourcesIndex,
                              onTap: () => onSelectDestination(
                                FiraNavDestination.sourcesIndex,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _GlassSidebarItem(
                        icon: Icons.settings_outlined,
                        selectedIcon: Icons.settings_rounded,
                        label: settingsLabel,
                        selected: selectedIndex == FiraNavDestination.settingsIndex,
                        compact: false,
                        quiet: true,
                        borderRadius: itemRadius,
                        onTap: () => onSelectDestination(
                          FiraNavDestination.settingsIndex,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Medium（600–839dp 展开折叠屏 / 竖屏平板）72dp 悬浮 Liquid Glass 导航轨。
class FiraMediumGlassRail extends StatelessWidget {
  const FiraMediumGlassRail({
    super.key,
    required this.primaryDestinations,
    required this.selectedIndex,
    required this.onSelectDestination,
    required this.onOpenUrl,
    required this.onOpenDownloads,
    required this.onOpenPlugins,
    required this.downloadsLabel,
    required this.pluginsLabel,
    required this.sourcesLabel,
    required this.settingsLabel,
  });

  final List<FiraNavDestination> primaryDestinations;
  final int selectedIndex;
  final ValueChanged<int> onSelectDestination;
  final VoidCallback onOpenUrl;
  final VoidCallback onOpenDownloads;
  final VoidCallback onOpenPlugins;
  final String downloadsLabel;
  final String pluginsLabel;
  final String sourcesLabel;
  final String settingsLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    const outerRadius = 22.0;
    final itemRadius = FiraRadius.concentric(outerRadius, FiraSpacing.sm);

    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.sm,
          FiraSpacing.sm,
          FiraSpacing.xs,
          FiraSpacing.sm,
        ),
        child: SizedBox(
          key: const Key('fira_medium_glass_rail'),
          width: FiraSizes.mediumRailWidth,
          child: FiraGlassSurface(
            tier: FiraGlassTier.bar,
            enableDesktopBlur: true,
            showShadow: true,
            borderRadius: BorderRadius.circular(outerRadius),
            padding: const EdgeInsets.symmetric(
              vertical: FiraSpacing.sm + 2,
              horizontal: FiraSpacing.xs + 2,
            ),
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: FiraSpacing.sm),
                  child: FiraBrandMark(size: 28),
                ),
                // 可滚动中段，确保 480–650dp 矮折叠方屏永不纵向溢出
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final d in primaryDestinations)
                          _MediumRailTile(
                            key: d.itemKey,
                            icon: d.icon,
                            selectedIcon: d.selectedIcon,
                            label: d.label,
                            selected: selectedIndex == d.index,
                            borderRadius: itemRadius,
                            onTap: () => onSelectDestination(d.index),
                          ),
                      ],
                    ),
                  ),
                ),
                Divider(height: FiraSpacing.md, color: colors.hairlineBorder),
                // 底部快捷工具：Sources / Settings / 更多工具（Downloads / Plugins / Open URL）
                _SidebarUtilityIcon(
                  icon: selectedIndex == FiraNavDestination.sourcesIndex
                      ? Icons.dns_rounded
                      : Icons.dns_outlined,
                  tooltip: sourcesLabel,
                  selected: selectedIndex == FiraNavDestination.sourcesIndex,
                  onTap: () => onSelectDestination(
                    FiraNavDestination.sourcesIndex,
                  ),
                ),
                _SidebarUtilityIcon(
                  icon: selectedIndex == FiraNavDestination.settingsIndex
                      ? Icons.settings_rounded
                      : Icons.settings_outlined,
                  tooltip: settingsLabel,
                  selected: selectedIndex == FiraNavDestination.settingsIndex,
                  onTap: () => onSelectDestination(
                    FiraNavDestination.settingsIndex,
                  ),
                ),
                PopupMenuButton<String>(
                  key: const Key('medium_rail_tools_btn'),
                  tooltip: l10n.navToolsTooltip,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  onSelected: (value) {
                    switch (value) {
                      case 'url':
                        onOpenUrl();
                      case 'downloads':
                        onOpenDownloads();
                      case 'plugins':
                        onOpenPlugins();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem<String>(
                      value: 'url',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.link_rounded, size: 19),
                        title: Text(l10n.sourcesOpenUrlBtn),
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'downloads',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.download_for_offline_outlined,
                          size: 19,
                        ),
                        title: Text(downloadsLabel),
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'plugins',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.extension_outlined, size: 19),
                        title: Text(pluginsLabel),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MediumRailTile extends StatelessWidget {
  const _MediumRailTile({
    super.key,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.borderRadius,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final double borderRadius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isOled = isDark && theme.scaffoldBackgroundColor == Colors.black;
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    final activeBg = Color.alphaBlend(
      colors.accent.withValues(alpha: isDark ? 0.16 : 0.12),
      isDark ? colors.surfaceVariant : Colors.white,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Tooltip(
        message: label,
        child: FiraPressScale(
          pressedScale: 0.94,
          hoverScale: 1.03,
          borderRadius: BorderRadius.circular(borderRadius),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(borderRadius),
              child: AnimatedContainer(
                duration: dur,
                curve: FiraSprings.fastSpatialCurve,
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
                decoration: BoxDecoration(
                  color: selected ? activeBg : Colors.transparent,
                  borderRadius: BorderRadius.circular(borderRadius),
                  border: Border.all(
                    color: selected
                        ? colors.accent.withValues(
                            alpha: isOled ? 0.44 : (isDark ? 0.34 : 0.30),
                          )
                        : Colors.transparent,
                    width: 0.85,
                  ),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: (isDark ? colors.accent : colors.glassShadow)
                                .withValues(alpha: isDark ? 0.14 : 0.08),
                            blurRadius: 10,
                            spreadRadius: -2,
                            offset: isDark ? Offset.zero : const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      selected ? selectedIcon : icon,
                      size: 21,
                      color: selected ? colors.accent : colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        height: 1.1,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassSidebarItem extends StatefulWidget {
  const _GlassSidebarItem({
    super.key,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.borderRadius,
    required this.onTap,
    this.quiet = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final bool compact;
  final double borderRadius;
  final VoidCallback onTap;
  final bool quiet;

  @override
  State<_GlassSidebarItem> createState() => _GlassSidebarItemState();
}

class _GlassSidebarItemState extends State<_GlassSidebarItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isOled = isDark && theme.scaffoldBackgroundColor == Colors.black;
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    final selected = widget.selected;
    final compact = widget.compact;
    final quiet = widget.quiet;
    final radius = BorderRadius.circular(widget.borderRadius);

    final fg = selected
        ? theme.colorScheme.onSurface
        : (_hovered
              ? theme.colorScheme.onSurface.withValues(alpha: 0.92)
              : colors.onSurfaceVariant);

    final activeBase = Color.alphaBlend(
      colors.accent.withValues(alpha: isOled ? 0.16 : (isDark ? 0.13 : 0.10)),
      isDark ? colors.surfaceVariant : Colors.white,
    );
    final bg = selected
        ? activeBase
        : (_hovered
              ? colors.surfaceVariant.withValues(alpha: isDark ? 0.52 : 0.65)
              : Colors.transparent);
    final activeBorder = colors.accent.withValues(
      alpha: isOled ? 0.44 : (isDark ? 0.34 : 0.30),
    );

    final content = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: FiraPressScale(
        pressedScale: 0.975,
        hoverScale: 1.0,
        borderRadius: radius,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: radius,
            hoverColor: Colors.transparent,
            child: AnimatedContainer(
              duration: dur,
              curve: FiraSprings.fastEffectsCurve,
              height: 40,
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 0 : FiraSpacing.sm + 4,
              ),
              decoration: BoxDecoration(
                color: bg,
                gradient: selected
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color.alphaBlend(
                            Colors.white.withValues(alpha: isDark ? 0.06 : 0.5),
                            activeBase,
                          ),
                          activeBase,
                        ],
                      )
                    : null,
                borderRadius: radius,
                border: Border.all(
                  color: selected
                      ? activeBorder
                      : (_hovered
                            ? colors.hairlineBorder.withValues(alpha: 0.7)
                            : Colors.transparent),
                  width: selected ? 0.9 : 0.75,
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: (isDark ? colors.accent : colors.glassShadow)
                              .withValues(alpha: isDark ? 0.14 : 0.08),
                          blurRadius: isDark ? 12 : 8,
                          spreadRadius: isDark ? -3 : -1,
                          offset: isDark ? Offset.zero : const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (compact)
                    Positioned(
                      left: 3,
                      child: AnimatedContainer(
                        duration: dur,
                        curve: FiraSprings.fastSpatialCurve,
                        width: 3,
                        height: selected ? 18 : 0,
                        decoration: BoxDecoration(
                          color: colors.accent,
                          borderRadius: BorderRadius.circular(FiraRadius.pill),
                        ),
                      ),
                    ),
                  Row(
                    mainAxisAlignment: compact
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    children: [
                      if (!compact)
                        AnimatedContainer(
                          duration: dur,
                          curve: FiraSprings.fastSpatialCurve,
                          width: 3,
                          height: selected ? 18 : 0,
                          margin: const EdgeInsets.only(right: FiraSpacing.sm),
                          decoration: BoxDecoration(
                            color: colors.accent,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.pill,
                            ),
                            boxShadow: selected
                                ? [
                                    BoxShadow(
                                      color: colors.accent.withValues(
                                        alpha: 0.45,
                                      ),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : const [],
                          ),
                        ),
                      AnimatedScale(
                        scale: selected ? 1.06 : 1.0,
                        duration: dur,
                        curve: FiraSprings.fastSpatialCurve,
                        child: Icon(
                          selected ? widget.selectedIcon : widget.icon,
                          size: quiet ? 18 : 20,
                          color: selected ? colors.accent : fg,
                        ),
                      ),
                      if (!compact) ...[
                        const SizedBox(width: FiraSpacing.sm + 2),
                        Expanded(
                          child: AnimatedDefaultTextStyle(
                            duration: dur,
                            style:
                                (Theme.of(context).textTheme.bodyMedium ??
                                        const TextStyle())
                                    .copyWith(
                                      fontSize: quiet ? 13 : 13.5,
                                      fontWeight: selected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: fg,
                                    ),
                            child: Text(
                              widget.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.xs + 2 : FiraSpacing.sm,
        vertical: 2,
      ),
      child: compact ? Tooltip(message: widget.label, child: content) : content,
    );
  }
}

class _SidebarUtilityIcon extends StatelessWidget {
  const _SidebarUtilityIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    return Tooltip(
      message: tooltip,
      child: FiraPressScale(
        pressedScale: 0.93,
        hoverScale: 1.06,
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        child: IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: onTap,
          style: selected
              ? IconButton.styleFrom(
                  backgroundColor: Color.alphaBlend(
                    colors.accent.withValues(alpha: isDark ? 0.15 : 0.10),
                    isDark ? colors.surfaceVariant : Colors.white,
                  ),
                  side: BorderSide(
                    color: colors.accent.withValues(alpha: isDark ? 0.38 : 0.30),
                    width: 0.85,
                  ),
                )
              : null,
          icon: Icon(
            icon,
            size: 19,
            color: selected ? colors.accent : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
