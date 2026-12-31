// Fira Player（焰狮影院）2026 Liquid Glass + Material 3 Expressive 设计 Token。
// 唯一来源：design/tokens.json；保留全部公开标识符向后兼容。

import 'dart:math' as math;

import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:material_ui/material_ui.dart';

/// 间距标尺（逻辑像素）。
abstract final class FiraSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
  static const double pageGutter = 18;
  static const double pageGutterDesktop = 36;
}

/// 同心圆角计算辅助函数：`max(minRadius, outer - padding)`（Apple Liquid Glass 规范）。
double concentricRadius(
  double outer,
  double padding, {
  double minRadius = FiraRadius.concentricMin,
}) => FiraRadius.concentric(outer, padding, minRadius: minRadius);

/// 圆角标尺（逻辑像素）。
///
/// Obsidian Cinema 4 档统一圆角：`tag (6)`、`control (10)`、`card (14)`、`pill (999)`；
/// 保留历史常量别名向后兼容。
abstract final class FiraRadius {
  // 4-stop Obsidian Cinema radius scale
  static const double tag = 6;
  static const double control = 10;
  static const double card = 14;
  static const double pill = 999;

  // Legacy aliases (preserved for backward compatibility)
  static const double xs = 5;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double posterGrid = 10;
  static const double posterList = 8;
  static const double stillCard = 12;
  static const double heroBackdrop = 20;
  static const double button = 999;
  static const double panel = 24;
  static const double concentricMin = 4;

  /// 计算嵌套容器的同心圆角半径，确保内外视觉曲率一致。
  static double concentric(
    double outer,
    double inset, {
    double minRadius = concentricMin,
  }) => math.max(minRadius, outer - inset);

  /// 生成同心圆角 [BorderRadius]。
  static BorderRadius concentricBorderRadius(
    double outer,
    double inset, {
    double minRadius = concentricMin,
  }) => BorderRadius.circular(concentric(outer, inset, minRadius: minRadius));
}

/// 固定组件尺寸（逻辑像素）。
abstract final class FiraSizes {
  static const double posterGridMin = 156;
  static const double stillCardWidth = 304;
  static const double desktopSidebarWidth = 212;
  static const double desktopSidebarCompactWidth = 68;
  static const double mediumRailWidth = 72;
  static const double floatingNavHeight = 58;
  static const double floatingNavCollapsedHeight = 48;
  static const double floatingNavMargin = 12;
  static const double sidebarInsetMargin = 10;
  static const double adaptiveSideSheetWidth = 400;
  static const double playerDrawerWidth = 340;
  static const double touchTargetMin = 48;
  static const double buttonHeight = 40;
  static const double segmentedHeight = 36;
}

/// 2026 Liquid Glass 光学参数标尺（镜面顶缘、模糊半径、阴影与透明度）。
abstract final class FiraGlassTokens {
  static const double pillBlurSigma = 18.0;
  static const double barBlurSigma = 20.0;
  static const double panelBlurSigma = 22.0;

  static const double darkOpacity = 0.86;
  static const double oledOpacity = 0.90;
  static const double lightOpacity = 0.88;
  static const double osdOpacity = 0.50;

  static const double darkRimTopAlpha = 0.14;
  static const double darkRimBottomAlpha = 0.04;
  static const double lightRimTopAlpha = 0.50;
  static const double lightRimBottomAlpha = 0.12;

  static const double floatingElevation = 16.0;
}

/// 动效时长标尺。
abstract final class FiraDurations {
  static const Duration micro = Duration(milliseconds: 110);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 380);
  static const Duration cinema = Duration(milliseconds: 460);
  static const Duration staggerStep = Duration(milliseconds: 42);
  static const Duration osdAutoHide = Duration(milliseconds: 1500);

  /// 计算有界交错延迟，避免长列表排队过久或拖慢首屏响应。
  static Duration stagger(
    int index, {
    Duration step = staggerStep,
    int maxItems = 7,
  }) {
    final clamped = index.clamp(0, maxItems);
    return Duration(milliseconds: clamped * step.inMilliseconds);
  }
}

/// 有限时长弹簧曲线适配器，供隐式动画组件复用 M3 Expressive 物理参数并保证收敛。
class FiraSpringCurve extends Curve {
  FiraSpringCurve(
    this.spring, {
    this.durationSeconds = 0.65,
  }) : _simulation = SpringSimulation(spring, 0.0, 1.0, 0.0);

  final SpringDescription spring;
  final double durationSeconds;
  final SpringSimulation _simulation;

  @override
  double transformInternal(double t) {
    final raw = _simulation.x(t * durationSeconds);
    if (t >= 0.94) {
      final tail = (t - 0.94) / 0.06;
      return raw + (1.0 - raw) * tail;
    }
    return raw;
  }
}

/// Material 3 Expressive 弹簧物理方案：
/// - Spatial 系列带克制回弹（`ζ < 1.0`），用于布局展开、胶囊形变、按压回弹；
/// - Effects 系列临界阻尼（`ζ = 1.0`，零过冲），用于透明度与色彩过渡。
abstract final class FiraSprings {
  /// 快速空间弹簧：微交互、胶囊指示器、按压回弹。
  static final SpringDescription fastSpatial =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 800,
        ratio: 0.68,
      );

  /// 标准空间弹簧：悬浮导航栏形变、自适应侧边抽屉、双栏切换。
  static final SpringDescription defaultSpatial =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 380,
        ratio: 0.80,
      );

  /// 舒缓空间弹簧：影院 Hero 与页面级舞台过渡。
  static final SpringDescription slowSpatial =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 200,
        ratio: 0.86,
      );

  /// 快速效果弹簧（临界阻尼，零过冲）：图标着色与焦点淡入。
  static final SpringDescription fastEffects =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 3800,
        ratio: 1.0,
      );

  /// 标准效果弹簧（临界阻尼，零过冲）：遮罩与表面透明度过渡。
  static final SpringDescription defaultEffects =
      SpringDescription.withDampingRatio(
        mass: 1.0,
        stiffness: 1600,
        ratio: 1.0,
      );

  static final Curve fastSpatialCurve = FiraSpringCurve(
    fastSpatial,
    durationSeconds: 0.50,
  );
  static final Curve defaultSpatialCurve = FiraSpringCurve(
    defaultSpatial,
    durationSeconds: 0.65,
  );
  static final Curve slowSpatialCurve = FiraSpringCurve(
    slowSpatial,
    durationSeconds: 0.85,
  );
  static final Curve fastEffectsCurve = FiraSpringCurve(
    fastEffects,
    durationSeconds: 0.22,
  );
  static final Curve defaultEffectsCurve = FiraSpringCurve(
    defaultEffects,
    durationSeconds: 0.32,
  );
}

/// 2026 影院动效曲线标尺（保留历史常量并扩展 M3E 弹簧曲线别名）。
abstract final class FiraCurves {
  /// 标准界面响应曲线：迅速起势、柔和落位。
  static const Curve standard = Curves.easeOutCubic;

  /// 影院舞台与路由转场曲线：优雅的指数缓出。
  static const Curve cinema = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 强调元素入场曲线：用于指示条、微标签、焦点高光。
  static const Curve expressive = Cubic(0.16, 1.0, 0.3, 1.0);

  /// 触感按压回弹曲线（0.97 -> 1.0）。
  static const Curve spring = Curves.easeOutBack;

  /// 柔和退出曲线。
  static const Curve exit = Curves.easeInCubic;

  /// M3E 快速空间弹簧曲线。
  static Curve get spatialFast => FiraSprings.fastSpatialCurve;

  /// M3E 标准空间弹簧曲线。
  static Curve get spatial => FiraSprings.defaultSpatialCurve;

  /// M3E 临界阻尼效果曲线（零过冲）。
  static Curve get effects => FiraSprings.defaultEffectsCurve;
}

/// 2026 影院色板（92% 纯黑曜石灰度层次 + 苹果影院高对比纯白主 CTA + 克制焰橙点缀）。
abstract final class FiraPalette {
  // Light（暖象牙白）
  static const Color lightBackground = Color(0xFFFAF8F5);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceVariant = Color(0xFFF2EFEA);
  static const Color lightSurfaceElevated = Color(0xFFFFFFFF);
  static const Color lightOnBackground = Color(0xFF141418);
  static const Color lightOnSurface = Color(0xFF141418);
  static const Color lightOnSurfaceVariant = Color(0xFF63636B);
  static const Color lightOutline = Color(0x1F141418);
  static const Color lightHairlineBorder = Color(0x1C201B16);
  // Deepened Flame Ember (#B83E00) meets WCAG AA >= 4.5:1 on white, warm ivory,
  // lightAccentSoft (#FFEFE5), and with white onAccent text.
  static const Color lightAccent = Color(0xFFB83E00);
  static const Color lightAccentSoft = Color(0xFFFFEFE5);
  static const Color lightFlameGold = Color(0xFFA36200);
  static const Color lightCinemaCyan = Color(0xFF0E7490);
  static const Color lightJellyfinAccent = Color(0xFF6B3FD6);
  static const Color lightSuccess = Color(0xFF1B8A3E);
  static const Color lightWarning = Color(0xFFB4690E);
  static const Color lightDanger = Color(0xFFC41E3A);
  static const Color lightScrim = Color(0x66000000);
  static const Color lightGlassSpecularTop = Color(0xCCFFFFFF);
  static const Color lightGlassSpecularBottom = Color(0x28241E18);
  static const Color lightGlassSheen = Color(0x40FFFFFF);
  static const Color lightGlassShadow = Color(0x1F1C1814);
  static const Color lightSnackBackground = Color(0xFAFFFFFF);
  static const Color lightTooltipBackground = Color(0xF81B1917);
  static const Color lightTooltipInk = Color(0xFFFAF8F5);

  // Dark（2026 影院黑曜石：#07070A / #101015 / #14141A / #181820）
  static const Color darkBackground = Color(0xFF07070A);
  static const Color darkSurface = Color(0xFF101015);
  static const Color darkSurfaceVariant = Color(0xFF181820);
  static const Color darkSurfaceElevated = Color(0xFF14141A);
  static const Color darkOnBackground = Color(0xFFF5F5F7);
  static const Color darkOnSurface = Color(0xFFF5F5F7);
  static const Color darkOnSurfaceVariant = Color(0xFF9E9EA8);
  static const Color darkOutline = Color(0x14FFFFFF);
  static const Color darkAccent = Color(0xFFFF6B1A);
  static const Color darkAccentSoft = Color(0x26FF6B1A);
  static const Color darkFlameGold = Color(0xFFFFC14D);
  static const Color darkCinemaCyan = Color(0xFF6CE3FF);
  static const Color darkJellyfinAccent = Color(0xFFAA7BFF);
  static const Color darkSuccess = Color(0xFF34C759);
  static const Color darkWarning = Color(0xFFE5A93C);
  static const Color darkDanger = Color(0xFFFF4D6D);
  static const Color darkScrim = Color(0xB8000000);

  // 2026 Cinema Specular & High-Contrast White CTA Tokens
  static const Color cinemaWhiteButton = Color(0xFFF5F5F7);
  static const Color cinemaWhiteInk = Color(0xFF07070A);
  static const Color hairlineBorder = Color(0x12FFFFFF);
  static const Color glassSurface = Color(0x1AFFFFFF);
  static const Color glassSurfaceStrong = Color(0x26FFFFFF);
  static const Color darkGlassSpecularTop = Color(0x24FFFFFF);
  static const Color darkGlassSpecularBottom = Color(0x0AFFFFFF);
  static const Color darkGlassSheen = Color(0x0AFFFFFF);
  static const Color darkGlassShadow = Color(0x66000000);
  static const Color darkSnackBackground = Color(0xF21B1B24);
  static const Color darkTooltipBackground = Color(0xF51D1D26);

  // Pure Black OLED
  static const Color oledBackground = Color(0xFF000000);
  static const Color oledSurface = Color(0xFF08080B);
  static const Color oledSurfaceVariant = Color(0xFF121217);
  static const Color oledSurfaceElevated = Color(0xFF0D0D12);
  static const Color oledHairlineBorder = Color(0x1CFFFFFF);
  static const Color oledGlassSpecularTop = Color(0x2EFFFFFF);
  static const Color oledSnackBackground = Color(0xF5121218);
  static const Color oledTooltipBackground = Color(0xF514141C);
}

/// 语义扩展色板（通过 `context.firaColors` 访问）。
@immutable
class FiraColors extends ThemeExtension<FiraColors> {
  const FiraColors({
    required this.surfaceVariant,
    required this.surfaceElevated,
    required this.onSurfaceVariant,
    required this.outline,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.flameGold,
    required this.cinemaCyan,
    required this.danger,
    required this.scrim,
    this.jellyfinAccent = FiraPalette.darkJellyfinAccent,
    this.success = FiraPalette.darkSuccess,
    this.warning = FiraPalette.darkWarning,
    this.cinemaWhiteButton = FiraPalette.cinemaWhiteButton,
    this.cinemaWhiteInk = FiraPalette.cinemaWhiteInk,
    this.hairlineBorder = FiraPalette.hairlineBorder,
    this.glassSurface = FiraPalette.glassSurface,
    this.onSurface = FiraPalette.darkOnSurface,
    this.glassSpecularTop = FiraPalette.darkGlassSpecularTop,
    this.glassSpecularBottom = FiraPalette.darkGlassSpecularBottom,
    this.glassSheen = FiraPalette.darkGlassSheen,
    this.glassShadow = FiraPalette.darkGlassShadow,
  });

  final Color surfaceVariant;
  final Color surfaceElevated;
  final Color onSurfaceVariant;
  final Color outline;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color flameGold;
  final Color cinemaCyan;
  final Color jellyfinAccent;
  final Color success;
  final Color warning;
  final Color danger;
  final Color scrim;
  final Color cinemaWhiteButton;
  final Color cinemaWhiteInk;
  final Color hairlineBorder;
  final Color glassSurface;
  final Color onSurface;
  final Color glassSpecularTop;
  final Color glassSpecularBottom;
  final Color glassSheen;
  final Color glassShadow;

  static const FiraColors light = FiraColors(
    surfaceVariant: FiraPalette.lightSurfaceVariant,
    surfaceElevated: FiraPalette.lightSurfaceElevated,
    onSurfaceVariant: FiraPalette.lightOnSurfaceVariant,
    outline: FiraPalette.lightOutline,
    accent: FiraPalette.lightAccent,
    onAccent: Colors.white,
    accentSoft: FiraPalette.lightAccentSoft,
    flameGold: FiraPalette.lightFlameGold,
    cinemaCyan: FiraPalette.lightCinemaCyan,
    jellyfinAccent: FiraPalette.lightJellyfinAccent,
    success: FiraPalette.lightSuccess,
    warning: FiraPalette.lightWarning,
    danger: FiraPalette.lightDanger,
    scrim: FiraPalette.lightScrim,
    cinemaWhiteButton: FiraPalette.lightOnBackground,
    cinemaWhiteInk: Colors.white,
    hairlineBorder: FiraPalette.lightHairlineBorder,
    glassSurface: FiraPalette.lightSurfaceVariant,
    onSurface: FiraPalette.lightOnSurface,
    glassSpecularTop: FiraPalette.lightGlassSpecularTop,
    glassSpecularBottom: FiraPalette.lightGlassSpecularBottom,
    glassSheen: FiraPalette.lightGlassSheen,
    glassShadow: FiraPalette.lightGlassShadow,
  );

  static const FiraColors dark = FiraColors(
    surfaceVariant: FiraPalette.darkSurfaceVariant,
    surfaceElevated: FiraPalette.darkSurfaceElevated,
    onSurfaceVariant: FiraPalette.darkOnSurfaceVariant,
    outline: FiraPalette.darkOutline,
    accent: FiraPalette.darkAccent,
    onAccent: Colors.white,
    accentSoft: FiraPalette.darkAccentSoft,
    flameGold: FiraPalette.darkFlameGold,
    cinemaCyan: FiraPalette.darkCinemaCyan,
    jellyfinAccent: FiraPalette.darkJellyfinAccent,
    success: FiraPalette.darkSuccess,
    warning: FiraPalette.darkWarning,
    danger: FiraPalette.darkDanger,
    scrim: FiraPalette.darkScrim,
    cinemaWhiteButton: FiraPalette.cinemaWhiteButton,
    cinemaWhiteInk: FiraPalette.cinemaWhiteInk,
    hairlineBorder: FiraPalette.hairlineBorder,
    glassSurface: FiraPalette.glassSurface,
    onSurface: FiraPalette.darkOnSurface,
    glassSpecularTop: FiraPalette.darkGlassSpecularTop,
    glassSpecularBottom: FiraPalette.darkGlassSpecularBottom,
    glassSheen: FiraPalette.darkGlassSheen,
    glassShadow: FiraPalette.darkGlassShadow,
  );

  @override
  FiraColors copyWith({
    Color? surfaceVariant,
    Color? surfaceElevated,
    Color? onSurfaceVariant,
    Color? outline,
    Color? accent,
    Color? onAccent,
    Color? accentSoft,
    Color? flameGold,
    Color? cinemaCyan,
    Color? jellyfinAccent,
    Color? success,
    Color? warning,
    Color? danger,
    Color? scrim,
    Color? cinemaWhiteButton,
    Color? cinemaWhiteInk,
    Color? hairlineBorder,
    Color? glassSurface,
    Color? onSurface,
    Color? glassSpecularTop,
    Color? glassSpecularBottom,
    Color? glassSheen,
    Color? glassShadow,
  }) => FiraColors(
    surfaceVariant: surfaceVariant ?? this.surfaceVariant,
    surfaceElevated: surfaceElevated ?? this.surfaceElevated,
    onSurfaceVariant: onSurfaceVariant ?? this.onSurfaceVariant,
    outline: outline ?? this.outline,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    accentSoft: accentSoft ?? this.accentSoft,
    flameGold: flameGold ?? this.flameGold,
    cinemaCyan: cinemaCyan ?? this.cinemaCyan,
    jellyfinAccent: jellyfinAccent ?? this.jellyfinAccent,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    scrim: scrim ?? this.scrim,
    cinemaWhiteButton: cinemaWhiteButton ?? this.cinemaWhiteButton,
    cinemaWhiteInk: cinemaWhiteInk ?? this.cinemaWhiteInk,
    hairlineBorder: hairlineBorder ?? this.hairlineBorder,
    glassSurface: glassSurface ?? this.glassSurface,
    onSurface: onSurface ?? this.onSurface,
    glassSpecularTop: glassSpecularTop ?? this.glassSpecularTop,
    glassSpecularBottom: glassSpecularBottom ?? this.glassSpecularBottom,
    glassSheen: glassSheen ?? this.glassSheen,
    glassShadow: glassShadow ?? this.glassShadow,
  );

  @override
  FiraColors lerp(ThemeExtension<FiraColors>? other, double t) {
    if (other is! FiraColors) return this;
    return FiraColors(
      surfaceVariant: Color.lerp(surfaceVariant, other.surfaceVariant, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      onSurfaceVariant: Color.lerp(onSurfaceVariant, other.onSurfaceVariant, t)!,
      outline: Color.lerp(outline, other.outline, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      flameGold: Color.lerp(flameGold, other.flameGold, t)!,
      cinemaCyan: Color.lerp(cinemaCyan, other.cinemaCyan, t)!,
      jellyfinAccent: Color.lerp(jellyfinAccent, other.jellyfinAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      cinemaWhiteButton:
          Color.lerp(cinemaWhiteButton, other.cinemaWhiteButton, t)!,
      cinemaWhiteInk: Color.lerp(cinemaWhiteInk, other.cinemaWhiteInk, t)!,
      hairlineBorder: Color.lerp(hairlineBorder, other.hairlineBorder, t)!,
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      onSurface: Color.lerp(onSurface, other.onSurface, t)!,
      glassSpecularTop:
          Color.lerp(glassSpecularTop, other.glassSpecularTop, t)!,
      glassSpecularBottom:
          Color.lerp(glassSpecularBottom, other.glassSpecularBottom, t)!,
      glassSheen: Color.lerp(glassSheen, other.glassSheen, t)!,
      glassShadow: Color.lerp(glassShadow, other.glassShadow, t)!,
    );
  }
}

extension FiraColorsContext on BuildContext {
  FiraColors get firaColors =>
      Theme.of(this).extension<FiraColors>() ?? FiraColors.dark;
}
