// Desktop-friendly horizontal cinema shelf with hover left/right glass scroll
// paddles, smooth mouse/trackpad/wheel gliding, and optional "See All" sheet.

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../library/poster_card.dart';

class _HomeShelfScrollBehavior extends MaterialScrollBehavior {
  const _HomeShelfScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };
}

/// Horizontal poster/still shelf with desktop hover left/right scroll paddles,
/// edge fade scrims, mouse-drag support, and Shift+wheel horizontal gliding.
class HomeHorizontalShelf extends StatefulWidget {
  const HomeHorizontalShelf({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    required this.horizontalPadding,
    this.itemSpacing = FiraSpacing.md + 4,
    this.bottomPadding = FiraSpacing.md,
    this.chevronKeyPrefix,
  });

  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double horizontalPadding;
  final double itemSpacing;
  final double bottomPadding;
  final String? chevronKeyPrefix;

  @override
  State<HomeHorizontalShelf> createState() => _HomeHorizontalShelfState();
}

class _HomeHorizontalShelfState extends State<HomeHorizontalShelf> {
  final ScrollController _controller = ScrollController();
  final ValueNotifier<({bool left, bool right, bool hovered})> _paddleState =
      ValueNotifier((left: false, right: false, hovered: false));

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncScrollHints);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollHints());
  }

  @override
  void didUpdateWidget(covariant HomeHorizontalShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollHints());
    }
  }

  void _syncScrollHints() {
    if (!mounted || _controller.positions.length != 1) return;
    final pos = _controller.position;
    final left = pos.pixels > 6;
    final right =
        pos.maxScrollExtent > 6 && pos.pixels < pos.maxScrollExtent - 6;
    final cur = _paddleState.value;
    if (left != cur.left || right != cur.right) {
      _paddleState.value = (left: left, right: right, hovered: cur.hovered);
    }
  }

  void _setHovered(bool hovered) {
    final cur = _paddleState.value;
    if (cur.hovered != hovered) {
      _paddleState.value = (left: cur.left, right: cur.right, hovered: hovered);
    }
  }

  Future<void> _scrollBy(double direction) async {
    if (_controller.positions.length != 1) return;
    final pos = _controller.position;
    final delta = (pos.viewportDimension * 0.75).clamp(240.0, 820.0);
    final target = (pos.pixels + direction * delta).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    final reduce = FiraMotion.reduceMotionOf(context);
    if (reduce) {
      _controller.jumpTo(target);
    } else {
      await _controller.animateTo(
        target,
        duration: FiraDurations.slow,
        curve: FiraCurves.cinema,
      );
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _controller.positions.length != 1) return;
    final dx = event.scrollDelta.dx;
    final dy = event.scrollDelta.dy;
    final shiftHeld = HardwareKeyboard.instance.isShiftPressed;
    final horizontalDelta = dx.abs() > 0.5
        ? dx
        : (shiftHeld && dy.abs() > 0.5 ? dy : 0.0);
    if (horizontalDelta == 0.0) return;
    final pos = _controller.position;
    final next = (pos.pixels + horizontalDelta).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((next - pos.pixels).abs() > 0.5) {
      _controller.jumpTo(next);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncScrollHints);
    _controller.dispose();
    _paddleState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = FiraMotion.isDesktopPlatform(context);
    final reduce = FiraMotion.reduceMotionOf(context);
    final canvasBg = Theme.of(context).scaffoldBackgroundColor;
    final prefix = widget.chevronKeyPrefix;
    final locale = Localizations.localeOf(context);
    final scrollLeftTooltip = deepLinkLocalized(
      locale,
      en: 'Scroll left',
      zhHans: '向左滚动',
      zhHant: '向左捲動',
      ja: '左にスクロール',
    );
    final scrollRightTooltip = deepLinkLocalized(
      locale,
      en: 'Scroll right',
      zhHans: '向右滚动',
      zhHant: '向右捲動',
      ja: '右にスクロール',
    );

    final listChild = Listener(
      onPointerSignal: isDesktop ? _handlePointerSignal : null,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _syncScrollHints();
          return false;
        },
        child: ScrollConfiguration(
          behavior: const _HomeShelfScrollBehavior(),
          child: ListView.separated(
            controller: _controller,
            scrollCacheExtent: const ScrollCacheExtent.pixels(420),
            padding: EdgeInsets.fromLTRB(
              widget.horizontalPadding,
              6,
              widget.horizontalPadding,
              widget.bottomPadding,
            ),
            scrollDirection: Axis.horizontal,
            itemCount: widget.itemCount,
            separatorBuilder: (_, _) => SizedBox(width: widget.itemSpacing),
            itemBuilder: widget.itemBuilder,
          ),
        ),
      ),
    );

    final shelf = SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          listChild,
          if (isDesktop)
            Positioned.fill(
              child: ValueListenableBuilder<
                ({bool left, bool right, bool hovered})
              >(
                valueListenable: _paddleState,
                builder: (context, ps, _) => Stack(
                  fit: StackFit.expand,
                  children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: widget.bottomPadding + 24,
                    width: 56,
                    child: IgnorePointer(
                      ignoring: !ps.left,
                      child: AnimatedOpacity(
                        opacity: ps.left ? (ps.hovered ? 1.0 : 0.72) : 0.0,
                        duration: reduce ? Duration.zero : FiraDurations.fast,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                canvasBg.withValues(
                                  alpha: ps.hovered ? 0.78 : 0.32,
                                ),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                left: FiraSpacing.sm,
                              ),
                              child: _ShelfPaddleButton(
                                key: prefix != null
                                    ? Key('${prefix}_scroll_left')
                                    : null,
                                icon: Icons.chevron_left_rounded,
                                tooltip: scrollLeftTooltip,
                                onTap: () => _scrollBy(-1),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: widget.bottomPadding + 24,
                    width: 56,
                    child: IgnorePointer(
                      ignoring: !ps.right,
                      child: AnimatedOpacity(
                        opacity: ps.right ? (ps.hovered ? 1.0 : 0.72) : 0.0,
                        duration: reduce ? Duration.zero : FiraDurations.fast,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerRight,
                              end: Alignment.centerLeft,
                              colors: [
                                canvasBg.withValues(
                                  alpha: ps.hovered ? 0.78 : 0.32,
                                ),
                                Colors.transparent,
                              ],
                            ),
                          ),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                right: FiraSpacing.sm,
                              ),
                              child: _ShelfPaddleButton(
                                key: prefix != null
                                    ? Key('${prefix}_scroll_right')
                                    : null,
                                icon: Icons.chevron_right_rounded,
                                tooltip: scrollRightTooltip,
                                onTap: () => _scrollBy(1),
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
      ),
    );

    if (!isDesktop) return RepaintBoundary(child: shelf);
    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: shelf,
      ),
    );
  }
}

class _ShelfPaddleButton extends StatelessWidget {
  const _ShelfPaddleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Tooltip(
      message: tooltip,
      child: FiraPressScale(
        onTap: onTap,
        pressedScale: 0.92,
        hoverScale: 1.06,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        showHoverGlow: true,
        child: FiraGlassSurface(
          tier: FiraGlassTier.pill,
          enableDesktopBlur: false,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          child: SizedBox(
            width: 38,
            height: 56,
            child: Icon(icon, size: 24, color: colors.onSurface),
          ),
        ),
      ),
    );
  }
}

/// Concise trailing "See All" affordance for horizontal home shelves.
class HomeShelfSeeAllButton extends StatelessWidget {
  const HomeShelfSeeAllButton({
    super.key,
    required this.onPressed,
  });

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: colors.onSurfaceVariant,
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.sm,
          vertical: FiraSpacing.xs,
        ),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            deepLinkLocalized(
              locale,
              en: 'See All',
              zhHans: '查看全部',
              zhHant: '查看全部',
              ja: 'すべて表示',
            ),
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 2),
          const Icon(Icons.chevron_right_rounded, size: 16),
        ],
      ),
    );
  }
}

/// 首页顶部右侧紧凑悬浮胶囊（快速播放菜单 + 自定义栏目按钮）。
class HomeTopActionsCapsule extends StatelessWidget {
  const HomeTopActionsCapsule({
    super.key,
    required this.forceCollapsed,
    required this.onOpenUrl,
    required this.onOpenDisc,
    required this.onOpenFile,
    required this.onCustomize,
    this.overBackdrop = true,
  });

  final bool forceCollapsed;
  final VoidCallback onOpenUrl;
  final VoidCallback onOpenDisc;
  final VoidCallback onOpenFile;
  final VoidCallback onCustomize;
  final bool overBackdrop;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final fg = colors.onSurface;
    final quickPlayLabel = deepLinkLocalized(
      locale,
      en: 'Quick Play',
      zhHans: '快速播放',
      zhHant: '快速播放',
      ja: 'クイック再生',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final collapsed = forceCollapsed || constraints.maxWidth < 740;
        return FiraGlassSurface(
          key: const Key('home_top_actions_capsule'),
          tier: FiraGlassTier.pill,
          enableDesktopBlur: false,
          showShadow: overBackdrop,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? FiraSpacing.xs : FiraSpacing.sm,
            vertical: FiraSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopupMenuButton<String>(
                key: const Key('home_quick_play_btn'),
                tooltip: quickPlayLabel,
                onSelected: (action) {
                  switch (action) {
                    case 'open_url':
                      onOpenUrl();
                    case 'open_disc':
                      onOpenDisc();
                    case 'open_file':
                      onOpenFile();
                  }
                },
                itemBuilder: (_) => [
                  _quickMenuItem(
                    const Key('home_hero_open_url_btn'),
                    'open_url',
                    Icons.link_rounded,
                    l10n.homeOpenUrlShort,
                  ),
                  _quickMenuItem(
                    const Key('home_hero_open_disc_btn'),
                    'open_disc',
                    Icons.album_outlined,
                    l10n.homeOpenDiscShort,
                  ),
                  _quickMenuItem(
                    const Key('home_hero_open_file_btn'),
                    'open_file',
                    Icons.folder_open_rounded,
                    l10n.actionOpenLocalFile,
                  ),
                ],
                child: collapsed
                    ? Builder(
                        builder: (ctx) {
                          final platform = Theme.of(ctx).platform;
                          final isTouch =
                              platform == TargetPlatform.android ||
                              platform == TargetPlatform.iOS;
                          final hitDim =
                              isTouch ? FiraSizes.touchTargetMin : 40.0;
                          return SizedBox(
                            width: hitDim,
                            height: hitDim,
                            child: Icon(
                              Icons.add_circle_outline_rounded,
                              size: 19,
                              color: fg,
                            ),
                          );
                        },
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_circle_outline_rounded,
                              size: 16,
                              color: fg,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              quickPlayLabel,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: fg,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              Container(
                width: 1,
                height: 18,
                margin: const EdgeInsets.symmetric(horizontal: FiraSpacing.xs),
                color: colors.hairlineBorder,
              ),
              _HomeTopActionPill(
                buttonKey: const Key('home_customize_shelves_btn'),
                compact: collapsed,
                icon: Icons.tune_rounded,
                label: l10n.homeCustomize,
                foregroundColor: fg,
                onPressed: onCustomize,
              ),
            ],
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _quickMenuItem(
    Key key,
    String value,
    IconData icon,
    String label,
  ) => PopupMenuItem<String>(
    key: key,
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: FiraSpacing.sm),
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

class _HomeTopActionPill extends StatelessWidget {
  const _HomeTopActionPill({
    this.buttonKey,
    required this.compact,
    required this.icon,
    required this.label,
    required this.foregroundColor,
    required this.onPressed,
  });

  final Key? buttonKey;
  final bool compact;
  final IconData icon;
  final String label;
  final Color foregroundColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      final platform = Theme.of(context).platform;
      final isTouch =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      final hitDim = isTouch ? FiraSizes.touchTargetMin : 40.0;
      return Tooltip(
        message: label,
        child: FiraPressScale(
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          child: IconButton(
            key: buttonKey,
            onPressed: onPressed,
            visualDensity: isTouch
                ? VisualDensity.standard
                : VisualDensity.compact,
            constraints: BoxConstraints(minWidth: hitDim, minHeight: hitDim),
            padding: const EdgeInsets.all(6),
            style: IconButton.styleFrom(
              foregroundColor: foregroundColor,
              tapTargetSize: isTouch
                  ? MaterialTapTargetSize.padded
                  : MaterialTapTargetSize.shrinkWrap,
            ),
            icon: Icon(icon, size: 18),
          ),
        ),
      );
    }
    return FiraPressScale(
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: TextButton.icon(
        key: buttonKey,
        style: TextButton.styleFrom(
          foregroundColor: foregroundColor,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// 构造带标题与单栏错误隔离卡片的一组 Sliver。
List<Widget> buildHomeErrorShelfSlivers({
  required double gutter,
  required String title,
  required String shelfKey,
  required Object error,
  required VoidCallback onRetry,
}) => [
  SliverPadding(
    padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.sm),
    sliver: SliverToBoxAdapter(child: FiraSectionHeader(title: title)),
  ),
  SliverPadding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.md),
    sliver: SliverToBoxAdapter(
      child: HomeShelfErrorCard(
        shelfKey: shelfKey,
        error: error,
        onRetry: onRetry,
      ),
    ),
  ),
];

/// 首页单栏目错误隔离卡片（Streamyfin 风格：单个货架数据源异常时就地优雅降级并提供重试，不拖垮整个首页）。
class HomeShelfErrorCard extends StatelessWidget {
  const HomeShelfErrorCard({
    super.key,
    required this.shelfKey,
    required this.error,
    required this.onRetry,
  });

  final String shelfKey;
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final textTheme = Theme.of(context).textTheme;
    final detailText = error.toString().trim();

    return FiraSurfaceCard(
      key: Key('home_shelf_error_$shelfKey'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.lg,
        vertical: FiraSpacing.md,
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 22,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  deepLinkLocalized(
                    locale,
                    en: 'This shelf could not be loaded',
                    zhHans: '该栏目暂时无法加载',
                    zhHant: '此欄目暫時無法載入',
                    ja: 'このセクションを読み込めませんでした',
                  ),
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detailText.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detailText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: FiraSpacing.md),
          OutlinedButton.icon(
            key: Key('home_shelf_retry_$shelfKey'),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(
              deepLinkLocalized(
                locale,
                en: 'Retry',
                zhHans: '重试',
                zhHant: '重試',
                ja: '再試行',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Adaptive sheet displaying all items from a horizontal shelf in a crisp grid.
Future<void> showHomeShelfSeeAllSheet({
  required BuildContext context,
  required String title,
  required List<FiraMediaItem> items,
  required ValueChanged<FiraMediaItem> onSelectItem,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: '$title (${items.length})',
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * 0.72,
      child: GridView.builder(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 168,
          childAspectRatio: 0.56,
          mainAxisSpacing: FiraSpacing.lg,
          crossAxisSpacing: FiraSpacing.md,
        ),
        itemCount: items.length,
        itemBuilder: (_, idx) {
          final item = items[idx];
          return PosterCard(
            item: item,
            onTap: () {
              Navigator.of(ctx).pop();
              onSelectItem(item);
            },
          );
        },
      ),
    ),
  );
}
