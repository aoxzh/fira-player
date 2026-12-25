// Fira Player（焰狮影院）2026 Cinema 设计 Token（Obsidian / Apple TV / Infuse 风格）。
// 唯一来源：design/tokens.json；保留全部公开标识符向后兼容。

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

/// 圆角标尺（逻辑像素）。
abstract final class FiraRadius {
  static const double xs = 5;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double posterGrid = 10;
  static const double posterList = 8;
  static const double stillCard = 12;
  static const double heroBackdrop = 20;
  static const double pill = 999;
  static const double button = 999;
  static const double panel = 24;
}

/// 固定组件尺寸（逻辑像素）。
abstract final class FiraSizes {
  static const double posterGridMin = 156;
  static const double stillCardWidth = 304;
  static const double desktopSidebarWidth = 212;
  static const double desktopSidebarCompactWidth = 68;
  static const double playerDrawerWidth = 340;
  static const double touchTargetMin = 48;
  static const double buttonHeight = 42;
  static const double segmentedHeight = 36;
}

/// 动效时长标尺。
abstract final class FiraDurations {
  static const Duration micro = Duration(milliseconds: 110);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 380);
  static const Duration cinema = Duration(milliseconds: 460);
  static const Duration staggerStep = Duration(milliseconds: 42);
  static const Duration osdAutoHide = Duration(milliseconds: 3000);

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

/// 2026 影院动效曲线标尺（Apple TV / Infuse 流体减速与轻弹触感）。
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
  static const Color lightAccent = Color(0xFFD94E0A);
  static const Color lightAccentSoft = Color(0xFFFFEFE5);
  static const Color lightFlameGold = Color(0xFFA36200);
  static const Color lightCinemaCyan = Color(0xFF0E7490);
  static const Color lightDanger = Color(0xFFC41E3A);
  static const Color lightScrim = Color(0x66000000);

  // Dark（2026 影院黑曜石：#07070A / #101015 / #181820）
  static const Color darkBackground = Color(0xFF07070A);
  static const Color darkSurface = Color(0xFF101015);
  static const Color darkSurfaceVariant = Color(0xFF181820);
  static const Color darkSurfaceElevated = Color(0xFF121218);
  static const Color darkOnBackground = Color(0xFFF5F5F7);
  static const Color darkOnSurface = Color(0xFFF5F5F7);
  static const Color darkOnSurfaceVariant = Color(0xFF9E9EA8);
  static const Color darkOutline = Color(0x14FFFFFF);
  static const Color darkAccent = Color(0xFFFF6B1A);
  static const Color darkAccentSoft = Color(0x26FF6B1A);
  static const Color darkFlameGold = Color(0xFFFFC14D);
  static const Color darkCinemaCyan = Color(0xFF6CE3FF);
  static const Color darkDanger = Color(0xFFFF4D6D);
  static const Color darkScrim = Color(0xB8000000);

  // 2026 Cinema Specular & High-Contrast White CTA Tokens
  static const Color cinemaWhiteButton = Color(0xFFF5F5F7);
  static const Color cinemaWhiteInk = Color(0xFF07070A);
  static const Color hairlineBorder = Color(0x12FFFFFF);
  static const Color glassSurface = Color(0x1AFFFFFF);
  static const Color glassSurfaceStrong = Color(0x26FFFFFF);

  // Pure Black OLED
  static const Color oledBackground = Color(0xFF000000);
  static const Color oledSurface = Color(0xFF08080B);
  static const Color oledSurfaceVariant = Color(0xFF121217);
  static const Color oledSurfaceElevated = Color(0xFF0D0D12);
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
    this.cinemaWhiteButton = FiraPalette.cinemaWhiteButton,
    this.cinemaWhiteInk = FiraPalette.cinemaWhiteInk,
    this.hairlineBorder = FiraPalette.hairlineBorder,
    this.glassSurface = FiraPalette.glassSurface,
    this.onSurface = FiraPalette.darkOnSurface,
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
  final Color danger;
  final Color scrim;
  final Color cinemaWhiteButton;
  final Color cinemaWhiteInk;
  final Color hairlineBorder;
  final Color glassSurface;
  final Color onSurface;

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
    danger: FiraPalette.lightDanger,
    scrim: FiraPalette.lightScrim,
    cinemaWhiteButton: FiraPalette.lightOnBackground,
    cinemaWhiteInk: Colors.white,
    hairlineBorder: FiraPalette.lightOutline,
    glassSurface: FiraPalette.lightSurfaceVariant,
    onSurface: FiraPalette.lightOnSurface,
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
    danger: FiraPalette.darkDanger,
    scrim: FiraPalette.darkScrim,
    cinemaWhiteButton: FiraPalette.cinemaWhiteButton,
    cinemaWhiteInk: FiraPalette.cinemaWhiteInk,
    hairlineBorder: FiraPalette.hairlineBorder,
    glassSurface: FiraPalette.glassSurface,
    onSurface: FiraPalette.darkOnSurface,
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
    Color? danger,
    Color? scrim,
    Color? cinemaWhiteButton,
    Color? cinemaWhiteInk,
    Color? hairlineBorder,
    Color? glassSurface,
    Color? onSurface,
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
    danger: danger ?? this.danger,
    scrim: scrim ?? this.scrim,
    cinemaWhiteButton: cinemaWhiteButton ?? this.cinemaWhiteButton,
    cinemaWhiteInk: cinemaWhiteInk ?? this.cinemaWhiteInk,
    hairlineBorder: hairlineBorder ?? this.hairlineBorder,
    glassSurface: glassSurface ?? this.glassSurface,
    onSurface: onSurface ?? this.onSurface,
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
      danger: Color.lerp(danger, other.danger, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      cinemaWhiteButton:
          Color.lerp(cinemaWhiteButton, other.cinemaWhiteButton, t)!,
      cinemaWhiteInk: Color.lerp(cinemaWhiteInk, other.cinemaWhiteInk, t)!,
      hairlineBorder: Color.lerp(hairlineBorder, other.hairlineBorder, t)!,
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      onSurface: Color.lerp(onSurface, other.onSurface, t)!,
    );
  }
}

extension FiraColorsContext on BuildContext {
  FiraColors get firaColors =>
      Theme.of(this).extension<FiraColors>() ?? FiraColors.dark;
}
