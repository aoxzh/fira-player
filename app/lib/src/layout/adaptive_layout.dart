// Android 16 / iPadOS 26 大屏与折叠屏自适应布局引擎：
// - 读取 MediaQuery.displayFeatures（DisplayFeatureType.hinge / fold 与 postureHalfOpened / postureFlat）；
// - 精准识别 flat / tabletop / book / spannedVertical / spannedHorizontal 五种物理姿态；
// - 提供铰链安全水平/垂直分割计算与可复用 FiraTwoPane 双栏容器。

import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';
import 'fira_pane_resize_handle.dart';
import 'window_size.dart';

export 'fira_pane_resize_handle.dart';
export 'window_size.dart';

/// 折叠屏与大屏设备物理姿态。
enum FoldablePosture {
  /// 普通直板机、平板、桌面窗口或无物理铰链分割。
  flat,

  /// 桌面支架 / Flex 模式（水平铰链/折痕处于半折叠状态，上半屏观影、下半屏操控）。
  tabletop,

  /// 书本姿态（垂直铰链/折痕处于半折叠状态，左右双栏）。
  book,

  /// 垂直铰链完全展平跨屏（如大折叠内屏双栏）。
  spannedVertical,

  /// 水平铰链完全展平跨屏（上下双屏）。
  spannedHorizontal,
}

/// 窗口断点、折叠姿态与铰链安全分栏快照。
@immutable
class FiraAdaptiveInfo {
  const FiraAdaptiveInfo({
    required this.size,
    required this.widthClass,
    required this.heightClass,
    required this.posture,
    this.hingeBounds,
    this.leftPaneWidth,
    this.rightPaneWidth,
    this.topPaneHeight,
    this.bottomPaneHeight,
  });

  /// 从 [BuildContext] 的 [MediaQuery] 同步解析窗口分级与折叠屏特征。
  factory FiraAdaptiveInfo.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final features = MediaQuery.displayFeaturesOf(context);
    return FiraAdaptiveInfo.fromMedia(size: size, displayFeatures: features);
  }

  /// 纯函数工厂（便于单元测试与脱离上下文的布局推算）。
  factory FiraAdaptiveInfo.fromMedia({
    required Size size,
    List<DisplayFeature> displayFeatures = const [],
  }) {
    final widthClass = WindowWidthClass.fromWidth(size.width);
    final heightClass = WindowHeightClass.fromHeight(size.height);

    DisplayFeature? separatingFeature;
    for (final feature in displayFeatures) {
      final isFoldOrHinge =
          feature.type == DisplayFeatureType.hinge ||
          feature.type == DisplayFeatureType.fold;
      if (!isFoldOrHinge) continue;
      final b = feature.bounds;
      // 注意：零宽垂直折痕（width == 0, height > 0）或零高水平折痕（width > 0, height == 0）
      // 在 dart:ui 中 bounds.isEmpty 为 true，因此必须按边长检测！
      if (b.width <= 0 && b.height <= 0) continue;
      final splitsVertically =
          b.height >= b.width && b.left > 0 && b.right < size.width;
      final splitsHorizontally =
          b.width > b.height && b.top > 0 && b.bottom < size.height;
      if (splitsVertically || splitsHorizontally) {
        separatingFeature = feature;
        break;
      }
    }

    if (separatingFeature == null) {
      return FiraAdaptiveInfo(
        size: size,
        widthClass: widthClass,
        heightClass: heightClass,
        posture: FoldablePosture.flat,
      );
    }

    final bounds = separatingFeature.bounds;
    final isHalfOpened =
        separatingFeature.state == DisplayFeatureState.postureHalfOpened;
    final isVerticalHinge = bounds.height >= bounds.width;

    if (isVerticalHinge) {
      final leftWidth = bounds.left.clamp(0.0, size.width);
      final rightWidth = (size.width - bounds.right).clamp(0.0, size.width);
      return FiraAdaptiveInfo(
        size: size,
        widthClass: widthClass,
        heightClass: heightClass,
        posture: isHalfOpened
            ? FoldablePosture.book
            : FoldablePosture.spannedVertical,
        hingeBounds: bounds,
        leftPaneWidth: leftWidth,
        rightPaneWidth: rightWidth,
      );
    }

    final topHeight = bounds.top.clamp(0.0, size.height);
    final bottomHeight = (size.height - bounds.bottom).clamp(0.0, size.height);
    return FiraAdaptiveInfo(
      size: size,
      widthClass: widthClass,
      heightClass: heightClass,
      posture: isHalfOpened
          ? FoldablePosture.tabletop
          : FoldablePosture.spannedHorizontal,
      hingeBounds: bounds,
      topPaneHeight: topHeight,
      bottomPaneHeight: bottomHeight,
    );
  }

  final Size size;
  final WindowWidthClass widthClass;
  final WindowHeightClass heightClass;
  final FoldablePosture posture;
  final Rect? hingeBounds;
  final double? leftPaneWidth;
  final double? rightPaneWidth;
  final double? topPaneHeight;
  final double? bottomPaneHeight;

  bool get hasHinge => hingeBounds != null;

  bool get hasVerticalHinge =>
      posture == FoldablePosture.book ||
      posture == FoldablePosture.spannedVertical;

  bool get hasHorizontalHinge =>
      posture == FoldablePosture.tabletop ||
      posture == FoldablePosture.spannedHorizontal;

  bool get isCompact => widthClass == WindowWidthClass.compact;
  bool get isMedium => widthClass == WindowWidthClass.medium;
  bool get isExpandedOrLarger => widthClass >= WindowWidthClass.expanded;

  bool get isTabletOrFoldable =>
      widthClass >= WindowWidthClass.medium || hasHinge;

  bool get isTabletop => posture == FoldablePosture.tabletop;
  bool get isBookPosture => posture == FoldablePosture.book;
  bool get isSpannedVertical => posture == FoldablePosture.spannedVertical;
  bool get isSpannedHorizontal => posture == FoldablePosture.spannedHorizontal;

  /// 是否推荐启用左右双栏布局（大屏 >= 840dp 或垂直铰链折叠屏）。
  bool get shouldUseTwoPane =>
      widthClass >= WindowWidthClass.expanded ||
      isBookPosture ||
      isSpannedVertical;

  /// 响应式页面水平安全边距。
  double get horizontalGutter => switch (widthClass) {
    WindowWidthClass.compact => FiraSpacing.lg,
    WindowWidthClass.medium => FiraSpacing.xl,
    WindowWidthClass.expanded => FiraSpacing.xl + 4,
    WindowWidthClass.large ||
    WindowWidthClass.extraLarge => FiraSpacing.pageGutterDesktop,
  };

  /// 顶层 Shell 页面底部统一留白（不含系统底部安全区）：
  /// - Compact 手机模式预留悬浮底栏高度 + 双倍外边距 + 呼吸留白；
  /// - Medium / Desktop 模式使用标准 `FiraSpacing.xxl`。
  double get shellBottomClearance => isCompact
      ? FiraSizes.floatingNavHeight +
            FiraSizes.floatingNavMargin * 2 +
            FiraSpacing.lg
      : FiraSpacing.xxl;

  /// 顶层 Shell 页面底部统一清障距离（含 `MediaQuery.paddingOf(context).bottom`）。
  double shellBottomClearanceFor(BuildContext context) =>
      shellBottomClearance + MediaQuery.paddingOf(context).bottom;

  /// 计算铰链安全的水平双栏宽度分布 `(leftWidth, gapWidth, rightWidth)`。
  ///
  /// - 当存在垂直铰链且铰链落在当前容器有效区间内时，精准对齐物理铰链并保证至少 [minGap] 间距；
  /// - 否则按 [defaultRatio] 进行比例分配。
  (double, double, double) hingeSafeHorizontalSplit(
    double totalWidth, {
    double defaultRatio = 0.40,
    double minGap = 16.0,
    double paneOffsetX = 0.0,
  }) {
    if (totalWidth <= 0) return (0.0, 0.0, 0.0);
    final safeGap = math.min(minGap, totalWidth * 0.25);

    if (hasVerticalHinge && hingeBounds != null) {
      final localLeft = hingeBounds!.left - paneOffsetX;
      final localRight = hingeBounds!.right - paneOffsetX;
      final minPane = math.min(180.0, totalWidth * 0.25);
      if (localLeft >= minPane && localRight <= totalWidth - minPane) {
        final rawGap = localRight - localLeft;
        final gap = math.max(rawGap, safeGap);
        final mid = (localLeft + localRight) / 2.0;
        final left = (mid - gap / 2.0).clamp(0.0, totalWidth - gap);
        final right = (totalWidth - left - gap).clamp(0.0, totalWidth);
        return (left, gap, right);
      }
    }

    final available = math.max(0.0, totalWidth - safeGap);
    final clampedRatio = defaultRatio.clamp(0.20, 0.80);
    final left = available * clampedRatio;
    final right = available - left;
    return (left, safeGap, right);
  }

  /// 计算铰链安全的垂直双栏高度分布 `(topHeight, gapHeight, bottomHeight)`（用于 Tabletop 桌面观影模式）。
  (double, double, double) hingeSafeVerticalSplit(
    double totalHeight, {
    double defaultRatio = 0.50,
    double minGap = 12.0,
    double paneOffsetY = 0.0,
  }) {
    if (totalHeight <= 0) return (0.0, 0.0, 0.0);
    final safeGap = math.min(minGap, totalHeight * 0.25);

    if (hasHorizontalHinge && hingeBounds != null) {
      final localTop = hingeBounds!.top - paneOffsetY;
      final localBottom = hingeBounds!.bottom - paneOffsetY;
      final minPane = math.min(140.0, totalHeight * 0.22);
      if (localTop >= minPane && localBottom <= totalHeight - minPane) {
        final rawGap = localBottom - localTop;
        final gap = math.max(rawGap, safeGap);
        final mid = (localTop + localBottom) / 2.0;
        final top = (mid - gap / 2.0).clamp(0.0, totalHeight - gap);
        final bottom = (totalHeight - top - gap).clamp(0.0, totalHeight);
        return (top, gap, bottom);
      }
    }

    final available = math.max(0.0, totalHeight - safeGap);
    final clampedRatio = defaultRatio.clamp(0.25, 0.75);
    final top = available * clampedRatio;
    final bottom = available - top;
    return (top, safeGap, bottom);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraAdaptiveInfo &&
          size == other.size &&
          widthClass == other.widthClass &&
          heightClass == other.heightClass &&
          posture == other.posture &&
          hingeBounds == other.hingeBounds &&
          leftPaneWidth == other.leftPaneWidth &&
          rightPaneWidth == other.rightPaneWidth &&
          topPaneHeight == other.topPaneHeight &&
          bottomPaneHeight == other.bottomPaneHeight;

  @override
  int get hashCode => Object.hash(
    size,
    widthClass,
    heightClass,
    posture,
    hingeBounds,
    leftPaneWidth,
    rightPaneWidth,
    topPaneHeight,
    bottomPaneHeight,
  );
}

extension FiraAdaptiveContext on BuildContext {
  FiraAdaptiveInfo get adaptiveInfo => FiraAdaptiveInfo.of(this);
}

/// 顶层 Shell 页面底部清障便捷函数（等价于 `FiraAdaptiveInfo.of(context).shellBottomClearanceFor(context)`）。
double shellBottomClearance(BuildContext context) =>
    FiraAdaptiveInfo.of(context).shellBottomClearanceFor(context);

/// 当 [FiraTwoPane] 折叠为单栏且未提供 `compactBuilder` 时的默认展示策略。
enum FiraTwoPaneCompactMode {
  /// 仅展示主起始栏（如列表/主内容），常用于 Master-Detail。
  startOnly,

  /// 仅展示次栏（如详情聚焦态）。
  endOnly,
}

/// 铰链感知自适应双栏布局容器：
/// - 垂直铰链折叠屏（Book / SpannedVertical）自动沿物理铰链分栏并避开折痕盲区；
/// - 展平大屏平板/桌面按 [proportion] 优雅分栏；
/// - 紧凑窄屏自动折叠为单栏（优先使用 [compactBuilder]）。
class FiraTwoPane extends StatefulWidget {
  const FiraTwoPane({
    super.key,
    required this.startPane,
    required this.endPane,
    this.compactBuilder,
    this.compactMode = FiraTwoPaneCompactMode.startOnly,
    this.proportion = 0.40,
    this.minTwoPaneWidth = 840.0,
    this.paneGap = 16.0,
    this.divider,
    this.forceTwoPaneOnVerticalHinge = true,
    this.padding = EdgeInsets.zero,
    this.resizable = false,
    this.minPrimaryWidth = 200.0,
    this.maxPrimaryWidth = 600.0,
    this.minSecondaryWidth = 260.0,
    this.initialPrimaryWidth,
    this.onPrimaryWidthChanged,
    this.onResetPrimaryWidth,
    this.dividerKey,
    this.dividerSemanticLabel,
  });

  final Widget startPane;
  final Widget endPane;
  final Widget Function(
    BuildContext context,
    Widget startPane,
    Widget endPane,
  )? compactBuilder;
  final FiraTwoPaneCompactMode compactMode;
  final double proportion;
  final double minTwoPaneWidth;
  final double paneGap;
  final Widget? divider;
  final bool forceTwoPaneOnVerticalHinge;
  final EdgeInsetsGeometry padding;

  /// Enables drag resizing on non-hinge wide splits (vertical hinges stay locked).
  final bool resizable;
  final double minPrimaryWidth;
  final double maxPrimaryWidth;
  final double minSecondaryWidth;
  final double? initialPrimaryWidth;
  final ValueChanged<double>? onPrimaryWidthChanged;
  final VoidCallback? onResetPrimaryWidth;
  final Key? dividerKey;
  final String? dividerSemanticLabel;

  @override
  State<FiraTwoPane> createState() => _FiraTwoPaneState();
}

class _FiraTwoPaneState extends State<FiraTwoPane> {
  double? _customPrimaryWidth;

  @override
  void initState() {
    super.initState();
    _customPrimaryWidth = widget.initialPrimaryWidth;
  }

  @override
  void didUpdateWidget(FiraTwoPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPrimaryWidth != oldWidget.initialPrimaryWidth) {
      _customPrimaryWidth = widget.initialPrimaryWidth;
    }
  }

  double _clampPrimary(double value, double usableWidth, double gapWidth) {
    final available = math.max(0.0, usableWidth - gapWidth);
    final minP = math.min(widget.minPrimaryWidth, available / 2.0);
    final maxBySecondary = math.max(minP, available - widget.minSecondaryWidth);
    final upper = math.max(minP, math.min(widget.maxPrimaryWidth, maxBySecondary));
    return value.clamp(minP, upper).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final resolvedPadding = widget.padding.resolve(Directionality.of(context));

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : adaptive.size.width;
        final usableWidth = math.max(
          0.0,
          maxWidth - resolvedPadding.horizontal,
        );

        final useTwoPane =
            (widget.forceTwoPaneOnVerticalHinge &&
                adaptive.hasVerticalHinge &&
                usableWidth >= 480) ||
            maxWidth >= widget.minTwoPaneWidth;

        if (!useTwoPane) {
          final compactChild = widget.compactBuilder != null
              ? widget.compactBuilder!(
                  context,
                  widget.startPane,
                  widget.endPane,
                )
              : (widget.compactMode == FiraTwoPaneCompactMode.endOnly
                    ? widget.endPane
                    : widget.startPane);
          if (resolvedPadding == EdgeInsets.zero) return compactChild;
          return Padding(padding: resolvedPadding, child: compactChild);
        }

        // 推断当前容器在屏幕坐标系中的左侧偏移（例如左侧存在导航侧栏或导航轨时）。
        final inferredOffsetX =
            math.max(0.0, adaptive.size.width - maxWidth) +
            resolvedPadding.left;
        final (hingeLeft, gapWidth, hingeRight) = adaptive
            .hingeSafeHorizontalSplit(
              usableWidth,
              defaultRatio: widget.proportion,
              minGap: widget.paneGap,
              paneOffsetX: inferredOffsetX,
            );

        final allowResize = widget.resizable && !adaptive.hasVerticalHinge;
        final double leftWidth;
        final double rightWidth;
        if (allowResize) {
          final desired = _customPrimaryWidth ?? hingeLeft;
          leftWidth = _clampPrimary(desired, usableWidth, gapWidth);
          rightWidth = math.max(0.0, usableWidth - gapWidth - leftWidth);
        } else {
          leftWidth = hingeLeft;
          rightWidth = hingeRight;
        }

        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: leftWidth, child: widget.startPane),
            SizedBox(
              width: gapWidth,
              child: widget.divider ?? const SizedBox.shrink(),
            ),
            SizedBox(width: rightWidth, child: widget.endPane),
          ],
        );

        Widget content = allowResize
            ? Stack(
                children: [
                  Positioned.fill(child: row),
                  PositionedDirectional(
                    top: 0,
                    bottom: 0,
                    start:
                        leftWidth +
                        (gapWidth / 2.0) -
                        (FiraPaneResizeHandle.hitWidth / 2.0),
                    width: FiraPaneResizeHandle.hitWidth,
                    child: FiraPaneResizeHandle(
                      key: widget.dividerKey,
                      currentExtent: leftWidth,
                      minExtent: widget.minPrimaryWidth,
                      maxExtent: widget.maxPrimaryWidth,
                      semanticLabel: widget.dividerSemanticLabel,
                      onExtentChanged: (next) {
                        final clamped = _clampPrimary(
                          next,
                          usableWidth,
                          gapWidth,
                        );
                        if (clamped != _customPrimaryWidth) {
                          setState(() => _customPrimaryWidth = clamped);
                        }
                        widget.onPrimaryWidthChanged?.call(clamped);
                      },
                      onReset: () {
                        setState(
                          () => _customPrimaryWidth =
                              widget.initialPrimaryWidth,
                        );
                        widget.onResetPrimaryWidth?.call();
                      },
                    ),
                  ),
                ],
              )
            : row;

        if (resolvedPadding != EdgeInsets.zero) {
          content = Padding(padding: resolvedPadding, child: content);
        }
        return content;
      },
    );
  }
}
