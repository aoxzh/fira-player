// 2026 iPadOS 26 / macOS Tahoe 悬浮玻璃侧栏 + Android 16 中屏折叠屏玻璃导航轨：
// - FiraGlassSidebar（>= 840dp）：内嵌式悬浮玻璃面板（10dp 悬空边距 + 20dp 外圆角 + 同心子项圆角），
//   结构化双分区布局（Primary Navigation + Manage & Tools），支持 212dp / 68dp 弹簧折叠且短窗口平滑滚动不溢出；
// - FiraMediumGlassRail（600–839dp）：72dp 纤细悬浮玻璃导航轨，竖向可滚动永不溢出短折叠屏，
//   底部工具区对齐一致，内置 Liquid-Glass 风格工具弹窗菜单。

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
    this.profileWidget,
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
  final Widget? profileWidget;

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
                    // Top Header: Brand mark + Title + Compact Collapse toggle
                    _SidebarBrandHeader(
                      appTitle: appTitle,
                      compact: showCompact,
                      collapseTooltip: l10n.navCompactRail,
                      expandTooltip: l10n.navExpandRail,
                      onToggleCompact: onToggleCompact,
                    ),
                    if (profileWidget != null)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          showCompact ? FiraSpacing.xs : FiraSpacing.sm + 2,
                          0,
                          showCompact ? FiraSpacing.xs : FiraSpacing.sm + 2,
                          FiraSpacing.sm,
                        ),
                        child: showCompact
                            ? Center(child: profileWidget!)
                            : profileWidget!,
                      ),

                    // Scrollable dual-group body: anchors Group 2 to bottom on tall
                    // windows and scrolls seamlessly on short (600px) windows with zero overflow.
                    Expanded(
                      child: CustomScrollView(
                        key: const Key('fira_glass_sidebar_scroll'),
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              key: const Key('sidebar_primary_group'),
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
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Column(
                              key: const Key('sidebar_manage_group'),
                              mainAxisAlignment: MainAxisAlignment.end,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SizedBox(height: FiraSpacing.sm),
                                Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: showCompact
                                        ? FiraSpacing.sm
                                        : FiraSpacing.md,
                                    vertical: FiraSpacing.xs + 2,
                                  ),
                                  child: Divider(
                                    height: 1,
                                    thickness: 0.75,
                                    color: colors.hairlineBorder,
                                  ),
                                ),
                                _GlassSidebarItem(
                                  key: const Key('nav_dest_sources'),
                                  icon: Icons.dns_outlined,
                                  selectedIcon: Icons.dns_rounded,
                                  label: sourcesLabel,
                                  selected: selectedIndex == FiraNavDestination.sourcesIndex,
                                  compact: showCompact,
                                  quiet: true,
                                  borderRadius: itemRadius,
                                  onTap: () => onSelectDestination(FiraNavDestination.sourcesIndex),
                                ),
                                _GlassSidebarItem(
                                  key: const Key('nav_dest_downloads'),
                                  icon: Icons.download_for_offline_outlined,
                                  selectedIcon: Icons.download_for_offline_rounded,
                                  label: downloadsLabel,
                                  selected: false,
                                  compact: showCompact,
                                  quiet: true,
                                  borderRadius: itemRadius,
                                  onTap: onOpenDownloads,
                                ),
                                _GlassSidebarItem(
                                  key: const Key('nav_dest_plugins'),
                                  icon: Icons.extension_outlined,
                                  selectedIcon: Icons.extension_rounded,
                                  label: pluginsLabel,
                                  selected: false,
                                  compact: showCompact,
                                  quiet: true,
                                  borderRadius: itemRadius,
                                  onTap: onOpenPlugins,
                                ),
                                _GlassSidebarItem(
                                  key: const Key('nav_dest_open_url'),
                                  icon: Icons.link_rounded,
                                  selectedIcon: Icons.link_rounded,
                                  label: l10n.sourcesOpenUrlBtn,
                                  tooltipOverride: l10n.navOpenUrlShortcut,
                                  selected: false,
                                  compact: showCompact,
                                  quiet: true,
                                  borderRadius: itemRadius,
                                  onTap: onOpenUrl,
                                ),
                                _GlassSidebarItem(
                                  key: const Key('nav_dest_settings'),
                                  icon: Icons.settings_outlined,
                                  selectedIcon: Icons.settings_rounded,
                                  label: settingsLabel,
                                  selected: selectedIndex == FiraNavDestination.settingsIndex,
                                  compact: showCompact,
                                  quiet: true,
                                  borderRadius: itemRadius,
                                  onTap: () => onSelectDestination(FiraNavDestination.settingsIndex),
                                ),
                                const SizedBox(height: FiraSpacing.sm),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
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

class _SidebarBrandHeader extends StatelessWidget {
  const _SidebarBrandHeader({
    required this.appTitle,
    required this.compact,
    required this.collapseTooltip,
    required this.expandTooltip,
    required this.onToggleCompact,
  });

  final String appTitle;
  final bool compact;
  final String collapseTooltip;
  final String expandTooltip;
  final VoidCallback onToggleCompact;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    if (compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.xs,
          FiraSpacing.md,
          FiraSpacing.xs,
          FiraSpacing.xs + 2,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const FiraBrandMark(size: 30),
            const SizedBox(height: FiraSpacing.xs + 2),
            SizedBox(
              width: 34,
              height: 28,
              child: IconButton(
                key: const Key('cinema_rail_expand_btn'),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                tooltip: expandTooltip,
                onPressed: onToggleCompact,
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                  ),
                ),
                icon: Icon(
                  Icons.keyboard_double_arrow_right_rounded,
                  size: 17,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.md + 2,
        FiraSpacing.md + 2,
        FiraSpacing.sm,
        FiraSpacing.md,
      ),
      child: Row(
        children: [
          const FiraBrandMark(size: 30),
          const SizedBox(width: FiraSpacing.sm + 2),
          Expanded(
            child: Text(
              appTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: IconButton(
              key: const Key('cinema_rail_collapse_btn'),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              tooltip: collapseTooltip,
              onPressed: onToggleCompact,
              style: IconButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(FiraRadius.sm),
                ),
              ),
              icon: Icon(
                Icons.keyboard_double_arrow_left_rounded,
                size: 17,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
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
    this.profileWidget,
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
  final Widget? profileWidget;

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
                if (profileWidget != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                    child: profileWidget!,
                  ),
                // Scrollable body anchoring utility buttons cleanly to bottom while
                // remaining 100% overflow-proof on short square foldables.
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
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
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: FiraSpacing.xs,
                                vertical: FiraSpacing.sm,
                              ),
                              child: Divider(
                                height: 1,
                                thickness: 0.75,
                                color: colors.hairlineBorder,
                              ),
                            ),
                            _MediumRailUtilityButton(
                              icon: selectedIndex == FiraNavDestination.sourcesIndex
                                  ? Icons.dns_rounded
                                  : Icons.dns_outlined,
                              tooltip: sourcesLabel,
                              selected: selectedIndex == FiraNavDestination.sourcesIndex,
                              borderRadius: itemRadius,
                              onTap: () => onSelectDestination(FiraNavDestination.sourcesIndex),
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            _MediumRailUtilityButton(
                              icon: selectedIndex == FiraNavDestination.settingsIndex
                                  ? Icons.settings_rounded
                                  : Icons.settings_outlined,
                              tooltip: settingsLabel,
                              selected: selectedIndex == FiraNavDestination.settingsIndex,
                              borderRadius: itemRadius,
                              onTap: () => onSelectDestination(FiraNavDestination.settingsIndex),
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            PopupMenuButton<String>(
                              key: const Key('medium_rail_tools_btn'),
                              tooltip: l10n.navToolsTooltip,
                              offset: const Offset(FiraSizes.mediumRailWidth - 4, 0),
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
                              itemBuilder: (menuCtx) => [
                                _buildMediumToolMenuItem(
                                  menuCtx,
                                  value: 'url',
                                  icon: Icons.link_rounded,
                                  label: l10n.sourcesOpenUrlBtn,
                                ),
                                _buildMediumToolMenuItem(
                                  menuCtx,
                                  value: 'downloads',
                                  icon: Icons.download_for_offline_outlined,
                                  label: downloadsLabel,
                                ),
                                _buildMediumToolMenuItem(
                                  menuCtx,
                                  value: 'plugins',
                                  icon: Icons.extension_outlined,
                                  label: pluginsLabel,
                                ),
                              ],
                              child: SizedBox(
                                width: 40,
                                height: 40,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(
                                      itemRadius,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.more_horiz_rounded,
                                    size: 20,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildMediumToolMenuItem(
    BuildContext context, {
    required String value,
    required IconData icon,
    required String label,
  }) {
    final colors = context.firaColors;
    return PopupMenuItem<String>(
      value: value,
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: colors.onSurfaceVariant),
          const SizedBox(width: FiraSpacing.sm + 2),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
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
                      size: 20,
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

class _MediumRailUtilityButton extends StatelessWidget {
  const _MediumRailUtilityButton({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.borderRadius,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final double borderRadius;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    final radius = BorderRadius.circular(borderRadius);
    final activeBg = Color.alphaBlend(
      colors.accent.withValues(alpha: isDark ? 0.16 : 0.12),
      isDark ? colors.surfaceVariant : Colors.white,
    );

    return Tooltip(
      message: tooltip,
      child: FiraPressScale(
        pressedScale: 0.94,
        hoverScale: 1.04,
        borderRadius: radius,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: AnimatedContainer(
              duration: FiraMotion.resolveDuration(context, FiraDurations.fast),
              curve: FiraSprings.fastEffectsCurve,
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: selected ? activeBg : Colors.transparent,
                borderRadius: radius,
                border: Border.all(
                  color: selected
                      ? colors.accent.withValues(alpha: isDark ? 0.38 : 0.30)
                      : Colors.transparent,
                  width: 0.85,
                ),
              ),
              child: Icon(
                icon,
                size: 19,
                color: selected ? colors.accent : colors.onSurfaceVariant,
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
    this.tooltipOverride,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final bool compact;
  final double borderRadius;
  final VoidCallback onTap;
  final bool quiet;
  final String? tooltipOverride;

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
              width: compact ? 40 : null,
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
                      left: 2.5,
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
                          size: quiet ? 19 : 20,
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

    final tooltipText = widget.tooltipOverride ?? widget.label;
    final wrapped = compact
        ? Center(
            child: Tooltip(message: tooltipText, child: content),
          )
        : (widget.tooltipOverride != null
              ? Tooltip(message: tooltipText, child: content)
              : content);

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.xs + 2 : FiraSpacing.sm,
        vertical: 2,
      ),
      child: wrapped,
    );
  }
}
