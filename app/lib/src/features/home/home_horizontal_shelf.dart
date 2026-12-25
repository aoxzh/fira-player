// Desktop-friendly horizontal cinema shelf with hover left/right glass scroll
// paddles, smooth mouse/trackpad/wheel gliding, and optional "See All" sheet.

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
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
  bool _canScrollLeft = false;
  bool _canScrollRight = false;
  bool _hovered = false;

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
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final left = pos.pixels > 6;
    final right =
        pos.maxScrollExtent > 6 && pos.pixels < pos.maxScrollExtent - 6;
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  Future<void> _scrollBy(double direction) async {
    if (!_controller.hasClients) return;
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
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = FiraMotion.isDesktopPlatform(context);
    final reduce = FiraMotion.reduceMotionOf(context);
    final canvasBg = Theme.of(context).scaffoldBackgroundColor;
    final showLeft = isDesktop && _canScrollLeft;
    final showRight = isDesktop && _canScrollRight;
    final prefix = widget.chevronKeyPrefix;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');

    final shelf = SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          Listener(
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
                  padding: EdgeInsets.fromLTRB(
                    widget.horizontalPadding,
                    6,
                    widget.horizontalPadding,
                    widget.bottomPadding,
                  ),
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.itemCount,
                  separatorBuilder: (_, _) =>
                      SizedBox(width: widget.itemSpacing),
                  itemBuilder: widget.itemBuilder,
                ),
              ),
            ),
          ),
          if (isDesktop) ...[
            // Subtle left edge fade scrim + glass paddle
            Positioned(
              left: 0,
              top: 0,
              bottom: widget.bottomPadding + 24,
              width: 56,
              child: IgnorePointer(
                ignoring: !showLeft,
                child: AnimatedOpacity(
                  opacity: showLeft ? (_hovered ? 1.0 : 0.72) : 0.0,
                  duration: reduce ? Duration.zero : FiraDurations.fast,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          canvasBg.withValues(alpha: _hovered ? 0.78 : 0.32),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: FiraSpacing.sm),
                        child: _ShelfPaddleButton(
                          key: prefix != null
                              ? Key('${prefix}_scroll_left')
                              : null,
                          icon: Icons.chevron_left_rounded,
                          tooltip: zh ? '向左滚动' : 'Scroll left',
                          onTap: () => _scrollBy(-1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Subtle right edge fade scrim + glass paddle
            Positioned(
              right: 0,
              top: 0,
              bottom: widget.bottomPadding + 24,
              width: 56,
              child: IgnorePointer(
                ignoring: !showRight,
                child: AnimatedOpacity(
                  opacity: showRight ? (_hovered ? 1.0 : 0.72) : 0.0,
                  duration: reduce ? Duration.zero : FiraDurations.fast,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerRight,
                        end: Alignment.centerLeft,
                        colors: [
                          canvasBg.withValues(alpha: _hovered ? 0.78 : 0.32),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: FiraSpacing.sm),
                        child: _ShelfPaddleButton(
                          key: prefix != null
                              ? Key('${prefix}_scroll_right')
                              : null,
                          icon: Icons.chevron_right_rounded,
                          tooltip: zh ? '向右滚动' : 'Scroll right',
                          onTap: () => _scrollBy(1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (!isDesktop) return RepaintBoundary(child: shelf);
    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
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
          enableDesktopBlur: true,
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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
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
            zh ? '查看全部' : 'See All',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 2),
          const Icon(Icons.chevron_right_rounded, size: 16),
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
