// 2026 Fira Player 影院动效与微交互系统（Apple TV / Infuse 风格）：
// - 所有动效均严格有限（finite），严禁无界 repeat()，确保 pumpAndSettle() 瞬间收敛；
// - 全局遵守 MediaQuery.disableAnimationsOf(context) 减少动态效果无障碍设置；
// - 全部色值引用 tokens.dart，零硬编码十六进制色值。

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

export '../theme/tokens.dart' show FiraSpringCurve, FiraSprings;

/// 影院动效全局辅助方法。
abstract final class FiraMotion {
  /// 是否应遵循系统“减弱动态效果”设置。
  static bool reduceMotionOf(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  /// 在“减弱动态效果”开启时返回 [Duration.zero]，否则返回原始时长。
  static Duration resolveDuration(BuildContext context, Duration duration) =>
      reduceMotionOf(context) ? Duration.zero : duration;

  /// 判断当前平台是否为桌面/指针优先平台。
  static bool isDesktopPlatform(BuildContext context) {
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux;
  }
}

/// 滚动驱动悬浮导航栏紧凑化控制器（iOS 26 / M3E Scroll-Edge Morphing）：
/// - 仅响应垂直滚动（忽略横向海报货架滑动）；
/// - 向下滚动超过 [collapseThreshold] 时优雅收起，向上滚动超过 [expandThreshold] 或回到顶部时展开。
class FiraScrollCollapseController extends ChangeNotifier {
  FiraScrollCollapseController({
    this.collapseThreshold = 28.0,
    this.expandThreshold = 14.0,
    this.topExpandPixels = 16.0,
  });

  final double collapseThreshold;
  final double expandThreshold;
  final double topExpandPixels;

  bool _collapsed = false;
  double _accumulatedDelta = 0.0;

  bool get isCollapsed => _collapsed;

  void expand() => _setCollapsed(false);

  void collapse() => _setCollapsed(true);

  void reset() {
    _accumulatedDelta = 0.0;
    _setCollapsed(false);
  }

  /// 供 `NotificationListener<ScrollNotification>` 直接调用；始终返回 `false` 不吞噬事件。
  bool handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;

    if (notification.metrics.pixels <= topExpandPixels) {
      _accumulatedDelta = 0.0;
      _setCollapsed(false);
      return false;
    }

    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0.0;
      if (delta == 0.0) return false;
      if ((delta > 0 && _accumulatedDelta < 0) ||
          (delta < 0 && _accumulatedDelta > 0)) {
        _accumulatedDelta = 0.0;
      }
      _accumulatedDelta += delta;
      if (!_collapsed && _accumulatedDelta >= collapseThreshold) {
        _accumulatedDelta = 0.0;
        _setCollapsed(true);
      } else if (_collapsed && _accumulatedDelta <= -expandThreshold) {
        _accumulatedDelta = 0.0;
        _setCollapsed(false);
      }
    }
    return false;
  }

  void _setCollapsed(bool value) {
    if (_collapsed == value) return;
    _collapsed = value;
    notifyListeners();
  }
}

/// 有限单次入场动效（柔和淡入 + 轻盈上浮 + 微缩放到位）。
///
/// 使用单枚有限 `AnimationController` 配合 `Interval` 实现交错延迟，
/// 零 `Timer`、零 `repeat()`，可安全在测试中通过 `pumpAndSettle()` 收敛。
class FiraEntrance extends StatefulWidget {
  const FiraEntrance({
    super.key,
    required this.child,
    this.duration = FiraDurations.normal,
    this.delay,
    this.staggerIndex = 0,
    this.curve = FiraCurves.cinema,
    this.offset = const Offset(0, 14),
    this.beginScale = 0.985,
  });

  final Widget child;
  final Duration duration;
  final Duration? delay;
  final int staggerIndex;
  final Curve curve;
  final Offset offset;
  final double beginScale;

  @override
  State<FiraEntrance> createState() => _FiraEntranceState();
}

class _FiraEntranceState extends State<FiraEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _curved;
  bool _initialized = false;
  bool _reduceMotion = false;

  Duration get _effectiveDelay =>
      widget.delay ?? FiraDurations.stagger(widget.staggerIndex);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = FiraMotion.reduceMotionOf(context);
    if (!_initialized) {
      _initialized = true;
      _reduceMotion = reduce;
      if (!reduce) {
        _initControllerAndPlay();
      }
    } else if (reduce && !_reduceMotion) {
      _reduceMotion = true;
      _controller?.value = 1.0;
    } else if (!reduce && _reduceMotion) {
      _reduceMotion = false;
      if (_controller == null) {
        _initControllerAndPlay(completed: true);
      }
    }
  }

  void _initControllerAndPlay({bool completed = false}) {
    final delay = _effectiveDelay;
    final totalMs = (delay + widget.duration).inMilliseconds.clamp(1, 5000);
    final startFrac = (delay.inMilliseconds / totalMs).clamp(0.0, 0.85);
    final controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: totalMs),
      value: completed ? 1.0 : 0.0,
    );
    _controller = controller;
    _curved = CurvedAnimation(
      parent: controller,
      curve: Interval(startFrac, 1.0, curve: widget.curve),
    );
    if (!completed) {
      controller.forward();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_reduceMotion || _curved == null) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _curved!,
      child: widget.child,
      builder: (context, child) {
        final t = _curved!.value.clamp(0.0, 1.0);
        final inv = 1.0 - t;
        final scale = widget.beginScale + (1.0 - widget.beginScale) * t;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(widget.offset.dx * inv, widget.offset.dy * inv),
            child: widget.beginScale == 1.0
                ? child
                : Transform.scale(scale: scale, child: child),
          ),
        );
      },
    );
  }
}

/// 影院级触感按压缩放 + 悬停微浮 / 镜面高光描边容器。
///
/// - 当 [onTap] 为 `null` 时作为“透明监听器”包裹现有按钮（如 `FilledButton`），
///   通过 `Listener` 捕获按压态且不抢占手势竞技场；
/// - 当提供 [onTap] 时，同时提供点击、鼠标手型指针与键盘 Enter/Space 聚焦激活。
class FiraPressScale extends StatefulWidget {
  const FiraPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.97,
    this.hoverScale = 1.015,
    this.borderRadius,
    this.glowColor,
    this.showHoverGlow = false,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final double hoverScale;
  final BorderRadius? borderRadius;
  final Color? glowColor;
  final bool showHoverGlow;
  final bool enabled;

  @override
  State<FiraPressScale> createState() => _FiraPressScaleState();
}

class _FiraPressScaleState extends State<FiraPressScale> {
  bool _pressed = false;
  bool _hovered = false;
  bool _focused = false;

  void _setPressed(bool value) {
    if (!widget.enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  void _setHovered(bool value) {
    if (!widget.enabled || _hovered == value) return;
    setState(() => _hovered = value);
  }

  void _setFocused(bool value) {
    if (_focused == value) return;
    setState(() => _focused = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = FiraMotion.reduceMotionOf(context);
    final colors = context.firaColors;
    final isDesktop = FiraMotion.isDesktopPlatform(context);
    final radius =
        widget.borderRadius ?? BorderRadius.circular(FiraRadius.md);
    final highlighted = widget.enabled && ((isDesktop && _hovered) || _focused);
    final glow = widget.glowColor ?? colors.accent;

    final double targetScale;
    if (!widget.enabled || reduce) {
      targetScale = 1.0;
    } else if (_pressed) {
      targetScale = widget.pressedScale;
    } else if (highlighted) {
      targetScale = widget.hoverScale;
    } else {
      targetScale = 1.0;
    }

    Widget content = widget.child;

    if (widget.showHoverGlow) {
      content = AnimatedContainer(
        duration: reduce ? Duration.zero : FiraDurations.fast,
        curve: FiraCurves.standard,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: highlighted
                ? glow.withValues(alpha: _focused ? 0.72 : 0.36)
                : Colors.transparent,
            width: _focused ? 1.5 : 1.0,
          ),
          boxShadow: highlighted
              ? [
                  BoxShadow(
                    color: glow.withValues(alpha: _focused ? 0.22 : 0.14),
                    blurRadius: 18,
                    spreadRadius: -4,
                    offset: const Offset(0, 6),
                  ),
                ]
              : const [],
        ),
        child: content,
      );
    }

    content = AnimatedScale(
      scale: targetScale,
      duration: reduce
          ? Duration.zero
          : (_pressed ? FiraDurations.micro : FiraDurations.normal),
      curve: _pressed ? FiraSprings.fastEffectsCurve : FiraSprings.fastSpatialCurve,
      child: content,
    );

    content = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: content,
    );

    if (widget.onTap != null) {
      content = Focus(
        onFocusChange: _setFocused,
        onKeyEvent: (_, event) {
          if (widget.enabled &&
              event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.space ||
                  event.logicalKey == LogicalKeyboardKey.select)) {
            widget.onTap?.call();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          child: content,
        ),
      );
    }

    if (isDesktop) {
      content = MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) {
          _setHovered(false);
          _setPressed(false);
        },
        cursor: widget.onTap != null && widget.enabled
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        child: content,
      );
    }

    return content;
  }
}

/// 影院级平滑页面路由（Fade-Through + 轻柔 0.975→1.0 缩放 + 细微垂直位移）。
class FiraCinemaPageRoute<T> extends PageRouteBuilder<T> {
  FiraCinemaPageRoute({
    required WidgetBuilder builder,
    super.settings,
    super.fullscreenDialog,
    super.maintainState = true,
  }) : super(
         transitionDuration: FiraDurations.normal,
         reverseTransitionDuration: FiraDurations.fast,
         pageBuilder: (context, animation, secondaryAnimation) =>
             builder(context),
         transitionsBuilder: (context, animation, secondaryAnimation, child) {
           if (FiraMotion.reduceMotionOf(context)) {
             return child;
           }
           final curved = CurvedAnimation(
             parent: animation,
             curve: FiraCurves.cinema,
             reverseCurve: FiraCurves.exit,
           );
           final fade = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
           final scale = Tween<double>(begin: 0.975, end: 1.0).animate(curved);
           final slide = Tween<Offset>(
             begin: const Offset(0, 0.018),
             end: Offset.zero,
           ).animate(curved);
           return FadeTransition(
             opacity: fade,
             child: SlideTransition(
               position: slide,
               child: ScaleTransition(scale: scale, child: child),
             ),
           );
         },
       );
}

/// 影院级内容状态交叉淡入 + 轻滑动切换器（适用于搜索态、Hero 文本、空状态等）。
class FiraAnimatedSwitch extends StatelessWidget {
  const FiraAnimatedSwitch({
    super.key,
    required this.child,
    this.duration = FiraDurations.normal,
    this.reverseDuration = FiraDurations.fast,
    this.slideOffset = const Offset(0, 0.025),
    this.curve = FiraCurves.cinema,
    this.alignment = Alignment.center,
  });

  final Widget child;
  final Duration duration;
  final Duration reverseDuration;
  final Offset slideOffset;
  final Curve curve;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final reduce = FiraMotion.reduceMotionOf(context);
    if (reduce) return child;
    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: reverseDuration,
      switchInCurve: curve,
      switchOutCurve: FiraCurves.exit,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: alignment,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) {
        final slide = Tween<Offset>(
          begin: slideOffset,
          end: Offset.zero,
        ).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(position: slide, child: child),
        );
      },
      child: child,
    );
  }
}

/// 影院分栏标题栏：左侧焰橙精炼竖条 + 影院标题 + 可选数量徽章与右侧操作。
class FiraSectionHeader extends StatelessWidget {
  const FiraSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final int? count;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 3.5,
          height: 18,
          decoration: BoxDecoration(
            color: colors.accent,
            borderRadius: BorderRadius.circular(FiraRadius.pill),
          ),
        ),
        const SizedBox(width: FiraSpacing.sm + 2),
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: FiraSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    border: Border.all(
                      color: colors.hairlineBorder,
                      width: 0.75,
                    ),
                  ),
                  child: Text(
                    '$count',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(width: FiraSpacing.sm),
                Flexible(
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// 带桌面端左右悬浮玻璃翻页箭头的影院横向货架容器。
class FiraHorizontalShelf extends StatefulWidget {
  const FiraHorizontalShelf({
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
  State<FiraHorizontalShelf> createState() => _FiraHorizontalShelfState();
}

class _FiraHorizontalShelfState extends State<FiraHorizontalShelf> {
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
  void didUpdateWidget(covariant FiraHorizontalShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemCount != widget.itemCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncScrollHints());
    }
  }

  void _syncScrollHints() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final left = pos.pixels > 6;
    final right = pos.maxScrollExtent > 6 && pos.pixels < pos.maxScrollExtent - 6;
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
    final delta = (pos.viewportDimension * 0.72).clamp(240.0, 760.0);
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
    final showLeft = isDesktop && _canScrollLeft;
    final showRight = isDesktop && _canScrollRight;
    final prefix = widget.chevronKeyPrefix;

    final shelf = SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          NotificationListener<ScrollMetricsNotification>(
            onNotification: (_) {
              _syncScrollHints();
              return false;
            },
            child: ListView.separated(
              controller: _controller,
              padding: EdgeInsets.fromLTRB(
                widget.horizontalPadding,
                4,
                widget.horizontalPadding,
                widget.bottomPadding,
              ),
              scrollDirection: Axis.horizontal,
              itemCount: widget.itemCount,
              separatorBuilder: (_, _) => SizedBox(width: widget.itemSpacing),
              itemBuilder: widget.itemBuilder,
            ),
          ),
          if (isDesktop) ...[
            Positioned(
              left: FiraSpacing.sm,
              top: 0,
              bottom: widget.bottomPadding + 24,
              child: Center(
                child: IgnorePointer(
                  ignoring: !showLeft,
                  child: AnimatedOpacity(
                    opacity: showLeft ? (_hovered ? 1.0 : 0.72) : 0.0,
                    duration: reduce ? Duration.zero : FiraDurations.fast,
                    child: _ShelfChevronButton(
                      key: prefix != null ? Key('${prefix}_scroll_left') : null,
                      icon: Icons.chevron_left_rounded,
                      tooltip: 'Scroll left',
                      onTap: () => _scrollBy(-1),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: FiraSpacing.sm,
              top: 0,
              bottom: widget.bottomPadding + 24,
              child: Center(
                child: IgnorePointer(
                  ignoring: !showRight,
                  child: AnimatedOpacity(
                    opacity: showRight ? (_hovered ? 1.0 : 0.72) : 0.0,
                    duration: reduce ? Duration.zero : FiraDurations.fast,
                    child: _ShelfChevronButton(
                      key:
                          prefix != null ? Key('${prefix}_scroll_right') : null,
                      icon: Icons.chevron_right_rounded,
                      tooltip: 'Scroll right',
                      onTap: () => _scrollBy(1),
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

class _ShelfChevronButton extends StatelessWidget {
  const _ShelfChevronButton({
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
        hoverScale: 1.08,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        showHoverGlow: true,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: colors.surfaceElevated.withValues(alpha: 0.9),
            shape: BoxShape.circle,
            border: Border.all(color: colors.hairlineBorder, width: 0.9),
            boxShadow: [
              BoxShadow(
                color: colors.scrim.withValues(alpha: 0.35),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Icon(icon, size: 24, color: colors.onSurface),
        ),
      ),
    );
  }
}

/// 保留 `IndexedStack` 页面状态的同时，为目的地切换提供柔和淡入与方向微滑过渡。
class FiraDestinationStage extends StatefulWidget {
  const FiraDestinationStage({
    super.key,
    required this.index,
    required this.horizontal,
    required this.child,
  });

  final int index;
  final bool horizontal;
  final Widget child;

  @override
  State<FiraDestinationStage> createState() => _FiraDestinationStageState();
}

class _FiraDestinationStageState extends State<FiraDestinationStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: FiraDurations.fast,
    value: 1.0,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: FiraCurves.cinema,
  );
  int _direction = 1;

  @override
  void didUpdateWidget(covariant FiraDestinationStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _direction = widget.index >= oldWidget.index ? 1 : -1;
      if (FiraMotion.reduceMotionOf(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (FiraMotion.reduceMotionOf(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (context, child) {
        final t = _curved.value.clamp(0.0, 1.0);
        final inv = 1.0 - t;
        final shift = 10.0 * _direction * inv;
        return Opacity(
          opacity: 0.25 + 0.75 * t,
          child: Transform.translate(
            offset: widget.horizontal ? Offset(shift, 0) : Offset(0, shift),
            child: child,
          ),
        );
      },
    );
  }
}
