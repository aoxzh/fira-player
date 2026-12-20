// Fira Player（焰狮影院）设计 Token。唯一来源：design/tokens.json。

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
  static const double pageGutter = 16;
  static const double pageGutterDesktop = 32;
}

/// 圆角标尺（逻辑像素）。
abstract final class FiraRadius {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 18;
  static const double xl = 28;
  static const double posterGrid = 12;
  static const double posterList = 8;
  static const double stillCard = 12;
  static const double heroBackdrop = 20;
  static const double pill = 999;
  static const double button = 14;
  static const double panel = 28;
}

/// 固定组件尺寸（逻辑像素）。
abstract final class FiraSizes {
  static const double posterGridMin = 156;
  static const double stillCardWidth = 280;
  static const double desktopSidebarWidth = 248;
  static const double playerDrawerWidth = 340;
  static const double touchTargetMin = 48;
  static const double buttonHeight = 40;
  static const double segmentedHeight = 36;
}

/// 动效时长标尺。
abstract final class FiraDurations {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 250);
  static const Duration slow = Duration(milliseconds: 400);
  static const Duration osdAutoHide = Duration(milliseconds: 3000);
}

/// 焰夜影院色板（与 design/tokens.json 严格一致）。
abstract final class FiraPalette {
  // Light（暖象牙白）
  static const Color lightBackground = Color(0xFFFAF8F5);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceVariant = Color(0xFFF2ECE6);
  static const Color lightSurfaceElevated = Color(0xFFFFFFFF);
  static const Color lightOnBackground = Color(0xFF1C1614);
  static const Color lightOnSurface = Color(0xFF1C1614);
  static const Color lightOnSurfaceVariant = Color(0xFF6B5F58);
  static const Color lightOutline = Color(0xFFE4DCD4);
  static const Color lightAccent = Color(0xFFD94E0A);
  static const Color lightAccentSoft = Color(0xFFFFE9D9);
  static const Color lightFlameGold = Color(0xFFA36200);
  static const Color lightCinemaCyan = Color(0xFF0E7490);
  static const Color lightDanger = Color(0xFFC41E3A);
  static const Color lightScrim = Color(0x66000000);

  // Dark（焰夜暗曜，默认主主题）
  static const Color darkBackground = Color(0xFF0A080C);
  static const Color darkSurface = Color(0xFF120F15);
  static const Color darkSurfaceVariant = Color(0xFF1C1720);
  static const Color darkSurfaceElevated = Color(0xFF17131B);
  static const Color darkOnBackground = Color(0xFFF8F4F1);
  static const Color darkOnSurface = Color(0xFFF8F4F1);
  static const Color darkOnSurfaceVariant = Color(0xFFACA3AE);
  static const Color darkOutline = Color(0xFF2E2633);
  static const Color darkAccent = Color(0xFFFF6B1A);
  static const Color darkAccentSoft = Color(0xFF2F1A11);
  static const Color darkFlameGold = Color(0xFFFFB838);
  static const Color darkCinemaCyan = Color(0xFF5CE1FF);
  static const Color darkDanger = Color(0xFFFF4D6D);
  static const Color darkScrim = Color(0xB8000000);

  // Pure Black OLED
  static const Color oledBackground = Color(0xFF000000);
  static const Color oledSurface = Color(0xFF09070B);
  static const Color oledSurfaceVariant = Color(0xFF141017);
  static const Color oledSurfaceElevated = Color(0xFF0E0B11);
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
    );
  }
}

extension FiraColorsContext on BuildContext {
  FiraColors get firaColors =>
      Theme.of(this).extension<FiraColors>() ?? FiraColors.dark;
}
