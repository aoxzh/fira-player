// 2026 Apple Liquid Glass + Material 3 Expressive 紧凑手机悬浮导航外壳：
// - 悬浮磨砂胶囊导航栏（hovering above edge-to-edge content）+ 独立圆形 Search 玻璃球；
// - 响应垂直滚动自动紧凑化（向下滚动收起标签与高度、向上滚动/回顶弹簧展开）；
// - 次级目的地（搜索/媒体源）采用轻量悬浮玻璃顶栏，主标签页零固定顶栏遮挡。

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../widgets/fira_motion.dart';
import 'glass_sidebar.dart';

/// 紧凑悬浮导航栏目的地描述。
@immutable
class FiraFloatingNavDestination {
  const FiraFloatingNavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.itemKey,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Key? itemKey;
}

/// iOS 26 Liquid Glass + M3E 悬浮胶囊底栏 + 独立圆形 Search 按钮。
class FiraFloatingNavBar extends StatelessWidget {
  const FiraFloatingNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.isBarDestinationActive,
    required this.onDestinationSelected,
    required this.onOpenSearch,
    required this.searchLabel,
    required this.isSearchActive,
    this.collapsed = false,
  });

  final List<FiraFloatingNavDestination> destinations;
  final int selectedIndex;
  final bool isBarDestinationActive;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onOpenSearch;
  final String searchLabel;
  final bool isSearchActive;
  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.normal);
    final safeSelectedIndex = destinations.isEmpty
        ? 0
        : selectedIndex.clamp(0, destinations.length - 1);
    final barHeight = collapsed
        ? FiraSizes.floatingNavCollapsedHeight
        : FiraSizes.floatingNavHeight;
    final pillDiameter = collapsed
        ? FiraSizes.floatingNavCollapsedHeight
        : FiraSizes.floatingNavHeight - 2;
    final activePillColor = isDark
        ? colors.accentSoft
        : colors.accent.withValues(alpha: 0.13);

    return Stack(
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: FiraScrollEdgeScrim(
            edge: VerticalDirection.down,
            height: barHeight + 34,
            maxOpacity: 0.78,
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSizes.floatingNavMargin,
              FiraSpacing.xs,
              FiraSizes.floatingNavMargin,
              FiraSpacing.sm + 2,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    key: const Key('fira_floating_nav_capsule'),
                    duration: dur,
                    curve: FiraSprings.defaultSpatialCurve,
                    height: barHeight,
                    child: FiraGlassSurface(
                      tier: FiraGlassTier.bar,
                      enableDesktopBlur: true,
                      showShadow: true,
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      child: destinations.length <= 5
                          ? NavigationBarTheme(
                              data: NavigationBarThemeData(
                                height: barHeight,
                                backgroundColor: Colors.transparent,
                                surfaceTintColor: Colors.transparent,
                                elevation: 0,
                                indicatorColor: isBarDestinationActive
                                    ? activePillColor
                                    : Colors.transparent,
                                indicatorShape: const StadiumBorder(),
                                labelBehavior: collapsed
                                    ? NavigationDestinationLabelBehavior
                                          .alwaysHide
                                    : NavigationDestinationLabelBehavior
                                          .alwaysShow,
                                labelTextStyle: WidgetStateProperty.resolveWith(
                                  (states) {
                                    final selected =
                                        isBarDestinationActive &&
                                        states.contains(WidgetState.selected);
                                    return Theme.of(
                                      context,
                                    ).textTheme.labelSmall?.copyWith(
                                      fontSize: 10.5,
                                      height: 1.1,
                                      color: selected
                                          ? colors.onSurface
                                          : colors.onSurfaceVariant,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    );
                                  },
                                ),
                              ),
                              child: NavigationBar(
                                key: const Key('mobile_bottom_nav_bar'),
                                height: barHeight,
                                backgroundColor: Colors.transparent,
                                surfaceTintColor: Colors.transparent,
                                elevation: 0,
                                indicatorColor: isBarDestinationActive
                                    ? activePillColor
                                    : Colors.transparent,
                                indicatorShape: const StadiumBorder(),
                                labelBehavior: collapsed
                                    ? NavigationDestinationLabelBehavior
                                          .alwaysHide
                                    : NavigationDestinationLabelBehavior
                                          .alwaysShow,
                                animationDuration: dur,
                                selectedIndex: safeSelectedIndex,
                                onDestinationSelected: onDestinationSelected,
                                destinations: [
                                  for (final d in destinations)
                                    NavigationDestination(
                                      key: d.itemKey,
                                      icon: Icon(
                                        d.icon,
                                        size: collapsed ? 21 : 20,
                                        color: colors.onSurfaceVariant,
                                      ),
                                      selectedIcon: Icon(
                                        isBarDestinationActive
                                            ? d.selectedIcon
                                            : d.icon,
                                        size: collapsed ? 21 : 20,
                                        color: isBarDestinationActive
                                            ? colors.accent
                                            : colors.onSurfaceVariant,
                                      ),
                                      label: d.label,
                                    ),
                                ],
                              ),
                            )
                          : _AdaptiveCompactNavStrip(
                              key: const Key('mobile_bottom_nav_bar'),
                              destinations: destinations,
                              selectedIndex: safeSelectedIndex,
                              isBarDestinationActive: isBarDestinationActive,
                              collapsed: collapsed,
                              duration: dur,
                              onDestinationSelected: onDestinationSelected,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                // iOS 26 独立圆形 Search 液态玻璃按钮
                Tooltip(
                  message: searchLabel,
                  child: FiraPressScale(
                    pressedScale: 0.92,
                    hoverScale: 1.05,
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    child: AnimatedContainer(
                      duration: dur,
                      curve: FiraSprings.defaultSpatialCurve,
                      width: pillDiameter,
                      height: pillDiameter,
                      child: FiraGlassSurface(
                        tier: FiraGlassTier.pill,
                        enableDesktopBlur: true,
                        showShadow: true,
                        tintColor: isSearchActive
                            ? Color.alphaBlend(
                                colors.accent.withValues(
                                  alpha: isDark ? 0.22 : 0.15,
                                ),
                                colors.surfaceElevated,
                              )
                            : null,
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            key: const Key('mobile_nav_search_btn'),
                            onTap: onOpenSearch,
                            customBorder: const CircleBorder(),
                            child: Center(
                              child: Icon(
                                Icons.search_rounded,
                                size: collapsed ? 21 : 22,
                                color: isSearchActive
                                    ? colors.accent
                                    : colors.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 紧凑端次级目的地（Search / Sources）悬浮玻璃返回栏：仅在离开主底栏标签时展示。
class FiraMobileSubDestBar extends StatelessWidget {
  const FiraMobileSubDestBar({
    super.key,
    required this.activeIndex,
    required this.title,
    required this.sourcesLabel,
    required this.onBack,
    required this.onOpenSources,
  });

  final int activeIndex;
  final String title;
  final String sourcesLabel;
  final VoidCallback onBack;
  final VoidCallback onOpenSources;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isSources = activeIndex == FiraNavDestination.sourcesIndex;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FiraSizes.floatingNavMargin,
        FiraSpacing.xs + 2,
        FiraSizes.floatingNavMargin,
        FiraSpacing.xs,
      ),
      child: FiraGlassSurface(
        key: const Key('mobile_cinema_top_bar'),
        tier: FiraGlassTier.bar,
        enableDesktopBlur: true,
        showShadow: true,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.xs + 2,
          vertical: FiraSpacing.xxs,
        ),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              IconButton(
                key: const Key('mobile_sub_dest_back_btn'),
                visualDensity: VisualDensity.compact,
                onPressed: onBack,
                icon: Icon(
                  Icons.arrow_back_rounded,
                  size: 20,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              Expanded(
                child: Text(
                  title,
                  key: const Key('mobile_sub_dest_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.15,
                  ),
                ),
              ),
              Tooltip(
                message: sourcesLabel,
                child: IconButton(
                  key: const Key('mobile_nav_sources_btn'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onOpenSources,
                  style: isSources
                      ? IconButton.styleFrom(
                          backgroundColor: colors.accentSoft,
                        )
                      : null,
                  icon: Icon(
                    isSources ? Icons.dns_rounded : Icons.dns_outlined,
                    size: 19,
                    color: isSources
                        ? colors.accent
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact overflow-proof floating pill bar used when 6+ destinations are active
/// (e.g. Home + Library + Anime + IPTV + NSFW + Settings on narrow phones).
///
/// Automatically distributes evenly when width permits (`>= 52dp` per item), or
/// scrolls horizontally inside the glass capsule on very narrow screens with
/// zero horizontal overflow or label clipping.
class _AdaptiveCompactNavStrip extends StatelessWidget {
  const _AdaptiveCompactNavStrip({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.isBarDestinationActive,
    required this.collapsed,
    required this.duration,
    required this.onDestinationSelected,
  });

  final List<FiraFloatingNavDestination> destinations;
  final int selectedIndex;
  final bool isBarDestinationActive;
  final bool collapsed;
  final Duration duration;
  final ValueChanged<int> onDestinationSelected;

  static const double _minItemWidth = 52;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    Widget buildItem(int index, {required bool expand}) {
      final d = destinations[index];
      final selected = isBarDestinationActive && index == selectedIndex;
      final tile = Tooltip(
        message: d.label,
        child: Material(
          key: d.itemKey,
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => onDestinationSelected(index),
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            child: AnimatedContainer(
              duration: duration,
              curve: FiraSprings.fastSpatialCurve,
              margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              decoration: BoxDecoration(
                color: selected
                    ? (Theme.of(context).brightness == Brightness.dark
                          ? colors.accentSoft
                          : colors.accent.withValues(alpha: 0.13))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                border: selected
                    ? Border.all(
                        color: colors.accent.withValues(alpha: 0.28),
                        width: 0.75,
                      )
                    : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? d.selectedIcon : d.icon,
                    size: collapsed ? 20 : 19,
                    color: selected ? colors.accent : colors.onSurfaceVariant,
                  ),
                  if (!collapsed) ...[
                    const SizedBox(height: 2),
                    Text(
                      d.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 9.5,
                        height: 1.05,
                        color: selected
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
      if (expand) return Expanded(child: tile);
      return SizedBox(width: _minItemWidth, child: tile);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final needed = destinations.length * _minItemWidth + 8;
        final fitsWithoutScroll = constraints.maxWidth >= needed;
        if (fitsWithoutScroll) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                for (var i = 0; i < destinations.length; i++)
                  buildItem(i, expand: true),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          key: const Key('mobile_bottom_nav_scroll'),
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              for (var i = 0; i < destinations.length; i++)
                buildItem(i, expand: false),
            ],
          ),
        );
      },
    );
  }
}
