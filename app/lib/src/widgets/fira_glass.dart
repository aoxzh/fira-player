// 2026 Apple Liquid Glass 表面原语：
// - 三档光学层级（pill / bar / panel）+ 镜面顶缘折射描边（Specular Rim）+ 柔和景深阴影；
// - Android 与滚动列表内严禁 BackdropFilter（避免 Mali/Adreno 全屏离屏 Blit 掉帧），
//   仅在桌面端与 iOS 静态悬浮层按需启用高斯模糊；
// - 提供零开销 FiraScrollEdgeScrim 边缘渐隐保护层与同心圆角辅助方法。

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Liquid Glass 表面光学档位。
enum FiraGlassTier {
  /// 悬浮胶囊按钮、独立圆形搜索球、轻量 OSD 标签。
  pill,

  /// 悬浮导航胶囊、中屏悬浮导航轨、播放器底部控制甲板。
  bar,

  /// 内嵌式悬浮玻璃侧边栏、自适应侧边抽屉、模态对话框。
  panel;

  double get defaultBlurSigma => switch (this) {
    FiraGlassTier.pill => FiraGlassTokens.pillBlurSigma,
    FiraGlassTier.bar => FiraGlassTokens.barBlurSigma,
    FiraGlassTier.panel => FiraGlassTokens.panelBlurSigma,
  };

  double get defaultRadius => switch (this) {
    FiraGlassTier.pill => FiraRadius.pill,
    FiraGlassTier.bar => FiraRadius.xl,
    FiraGlassTier.panel => FiraRadius.panel,
  };

  double get shadowBlur => switch (this) {
    FiraGlassTier.pill => 14.0,
    FiraGlassTier.bar => 22.0,
    FiraGlassTier.panel => 28.0,
  };

  double get shadowOffsetY => switch (this) {
    FiraGlassTier.pill => 6.0,
    FiraGlassTier.bar => 10.0,
    FiraGlassTier.panel => 12.0,
  };
}

/// 平台感知 2026 Liquid Glass 容器（向后兼容旧版 `FiraGlassSurface` 构造参数）。
class FiraGlassSurface extends StatelessWidget {
  const FiraGlassSurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.padding,
    this.margin,
    this.enableDesktopBlur = false,
    this.blurSigma,
    this.opacity,
    this.tier = FiraGlassTier.panel,
    this.showSpecularRim = true,
    this.showShadow = false,
    this.tintColor,
    this.rimWidth = 0.75,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool enableDesktopBlur;
  final double? blurSigma;
  final double? opacity;
  final FiraGlassTier tier;
  final bool showSpecularRim;
  final bool showShadow;
  final Color? tintColor;
  final double rimWidth;

  /// 计算嵌套子元素的同心圆角，确保内外曲率协调。
  static BorderRadius concentricInnerRadius(
    double outerRadius,
    double inset, {
    double minRadius = FiraRadius.concentricMin,
  }) => FiraRadius.concentricBorderRadius(
    outerRadius,
    inset,
    minRadius: minRadius,
  );

  /// 平台 GPU 模糊预算守卫：
  /// - Android / Fuchsia 始终禁用 BackdropFilter，防止移动端掉帧；
  /// - Desktop 与 iOS（默认）在静态悬浮层按需开启。
  static bool shouldUseBlur({
    required bool enableDesktopBlur,
    required TargetPlatform platform,
    bool allowIosBlur = true,
  }) =>
      enableDesktopBlur &&
      platform != TargetPlatform.android &&
      platform != TargetPlatform.fuchsia &&
      (allowIosBlur || platform != TargetPlatform.iOS);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.firaColors;
    final isDark = theme.brightness == Brightness.dark;
    final isOled = isDark && theme.scaffoldBackgroundColor == Colors.black;

    final resolvedRadius =
        borderRadius ?? BorderRadius.circular(tier.defaultRadius);
    final useBlur = shouldUseBlur(
      enableDesktopBlur: enableDesktopBlur,
      platform: theme.platform,
    );
    final effectiveSigma = blurSigma ?? tier.defaultBlurSigma;
    final defaultAlpha = isOled
        ? FiraGlassTokens.oledOpacity
        : (isDark
              ? FiraGlassTokens.darkOpacity
              : FiraGlassTokens.lightOpacity);
    // 开启真实 BackdropFilter 时适当降低底色不透明度，透出底层景深。
    final effectiveOpacity =
        opacity ?? (useBlur ? (defaultAlpha - 0.14).clamp(0.55, 0.95) : defaultAlpha);

    final baseColor = (tintColor ?? colors.surfaceElevated).withValues(
      alpha: effectiveOpacity,
    );
    final lightBottomTint = tintColor == null
        ? Color.alphaBlend(
            FiraPalette.lightBackground.withValues(alpha: 0.42),
            baseColor,
          )
        : baseColor;
    final gradientTop = isDark
        ? Color.alphaBlend(colors.glassSheen, baseColor)
        : Color.alphaBlend(Colors.white.withValues(alpha: 0.55), baseColor);
    final gradientBottom = isDark ? baseColor : lightBottomTint;

    Widget content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: baseColor,
        borderRadius: resolvedRadius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [gradientTop, gradientBottom],
        ),
        border: showSpecularRim
            ? null
            : Border.all(
                color: colors.hairlineBorder,
                width: isDark ? 0.75 : 0.9,
              ),
      ),
      child: child,
    );

    if (showSpecularRim) {
      final rimTop = isDark
          ? Colors.white.withValues(
              alpha: isOled
                  ? FiraGlassTokens.darkRimTopAlpha + 0.04
                  : FiraGlassTokens.darkRimTopAlpha,
            )
          : colors.glassSpecularTop;
      final rimBottom = isDark
          ? Colors.white.withValues(alpha: FiraGlassTokens.darkRimBottomAlpha)
          : colors.glassSpecularBottom;
      content = CustomPaint(
        foregroundPainter: FiraSpecularRimPainter(
          borderRadius: resolvedRadius,
          topColor: rimTop,
          middleColor: colors.hairlineBorder,
          bottomColor: rimBottom,
          strokeWidth: isDark ? rimWidth : (rimWidth < 1.0 ? 1.0 : rimWidth),
        ),
        child: content,
      );
    }

    if (useBlur) {
      content = ClipRRect(
        borderRadius: resolvedRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: effectiveSigma,
            sigmaY: effectiveSigma,
          ),
          child: content,
        ),
      );
    } else {
      content = ClipRRect(borderRadius: resolvedRadius, child: content);
    }

    if (showShadow) {
      content = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: resolvedRadius,
          boxShadow: [
            BoxShadow(
              color: colors.glassShadow.withValues(
                alpha: isOled ? 0.42 : (isDark ? 0.30 : 0.09),
              ),
              blurRadius: isDark ? tier.shadowBlur : tier.shadowBlur * 0.9,
              spreadRadius: isDark ? -4 : -3,
              offset: Offset(0, isDark ? tier.shadowOffsetY : tier.shadowOffsetY * 0.75),
            ),
            BoxShadow(
              color: colors.glassShadow.withValues(
                alpha: isDark ? 0.16 : 0.055,
              ),
              blurRadius: isDark ? 6 : 5,
              offset: const Offset(0, 1.5),
            ),
          ],
        ),
        child: content,
      );
    }

    if (margin != null) {
      content = Padding(padding: margin!, child: content);
    }
    return content;
  }
}

/// 镜面顶缘折射描边画笔：顶部高光更亮，底部微弱收束，营造 Liquid Glass 光学边缘。
class FiraSpecularRimPainter extends CustomPainter {
  const FiraSpecularRimPainter({
    required this.borderRadius,
    required this.topColor,
    required this.middleColor,
    required this.bottomColor,
    this.strokeWidth = 0.9,
  });

  final BorderRadius borderRadius;
  final Color topColor;
  final Color middleColor;
  final Color bottomColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final half = strokeWidth / 2;
    final rect = Rect.fromLTWH(
      half,
      half,
      (size.width - strokeWidth).clamp(0.0, double.infinity),
      (size.height - strokeWidth).clamp(0.0, double.infinity),
    );
    final rrect = borderRadius.toRRect(rect);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.42, 1.0],
        colors: [topColor, middleColor, bottomColor],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant FiraSpecularRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.topColor != topColor ||
      oldDelegate.middleColor != middleColor ||
      oldDelegate.bottomColor != bottomColor ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// 零运行时着色器开销的滚动边缘柔和遮罩（放置于悬浮导航栏/顶部栏之下）。
class FiraScrollEdgeScrim extends StatelessWidget {
  const FiraScrollEdgeScrim({
    super.key,
    this.edge = VerticalDirection.down,
    this.height = 88,
    this.maxOpacity = 0.72,
    this.color,
  });

  /// [VerticalDirection.down] 表示底部向上渐隐；[VerticalDirection.up] 表示顶部向下渐隐。
  final VerticalDirection edge;
  final double height;
  final double maxOpacity;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final base = color ?? Theme.of(context).scaffoldBackgroundColor;
    final isBottom = edge == VerticalDirection.down;
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: isBottom ? Alignment.bottomCenter : Alignment.topCenter,
              end: isBottom ? Alignment.topCenter : Alignment.bottomCenter,
              stops: const [0.0, 0.55, 1.0],
              colors: [
                base.withValues(alpha: maxOpacity),
                base.withValues(alpha: maxOpacity * 0.35),
                base.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
