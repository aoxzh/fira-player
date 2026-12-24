// Fira Player（焰狮影院）浅色 / 深色 / OLED 纯黑主题构建。

import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

export 'tokens.dart';

/// 平台感知轻量影院玻璃态容器：
/// - Android / 移动端 / 滚动列表内禁用 `BackdropFilter`（避免 Mali/Adreno 全屏离屏 Blit 掉帧），
///   改用轻量化半透明黑曜石底色 + 1px 细描边；
/// - 仅在桌面端静态非滚动弹层按需启用克制高斯模糊。
class FiraGlassSurface extends StatelessWidget {
  const FiraGlassSurface({
    super.key,
    required this.child,
    this.borderRadius,
    this.padding,
    this.enableDesktopBlur = false,
    this.blurSigma = 12.0,
    this.opacity = 0.86,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool enableDesktopBlur;
  final double blurSigma;
  final double opacity;

  static bool shouldUseBlur({
    required bool enableDesktopBlur,
    required TargetPlatform platform,
  }) =>
      enableDesktopBlur &&
      platform != TargetPlatform.android &&
      platform != TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final radius = borderRadius ?? BorderRadius.circular(FiraRadius.md);
    final useBlur = shouldUseBlur(
      enableDesktopBlur: enableDesktopBlur,
      platform: Theme.of(context).platform,
    );
    final surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surfaceElevated.withValues(alpha: opacity),
        borderRadius: radius,
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: child,
    );
    if (!useBlur) return surface;
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: surface,
      ),
    );
  }
}

ThemeData firaLightTheme() => _buildTheme(
  brightness: Brightness.light,
  background: FiraPalette.lightBackground,
  surface: FiraPalette.lightSurface,
  onBackground: FiraPalette.lightOnBackground,
  onSurface: FiraPalette.lightOnSurface,
  colors: FiraColors.light,
);

ThemeData firaDarkTheme({bool oled = false}) {
  final colors = oled
      ? FiraColors.dark.copyWith(
          surfaceVariant: FiraPalette.oledSurfaceVariant,
          surfaceElevated: FiraPalette.oledSurfaceElevated,
        )
      : FiraColors.dark;
  return _buildTheme(
    brightness: Brightness.dark,
    background: oled
        ? FiraPalette.oledBackground
        : FiraPalette.darkBackground,
    surface: oled ? FiraPalette.oledSurface : FiraPalette.darkSurface,
    onBackground: FiraPalette.darkOnBackground,
    onSurface: FiraPalette.darkOnSurface,
    colors: colors,
  );
}

String? get _systemFontFamily => switch (defaultTargetPlatform) {
  TargetPlatform.windows => 'Segoe UI Variable Text',
  TargetPlatform.linux => 'Noto Sans',
  TargetPlatform.macOS || TargetPlatform.iOS => '.AppleSystemUIFont',
  _ => null,
};

List<String>? get _systemFontFallback => switch (defaultTargetPlatform) {
  TargetPlatform.windows => const ['Segoe UI', 'Microsoft YaHei UI'],
  TargetPlatform.linux => const ['Noto Sans CJK SC', 'WenQuanYi Micro Hei'],
  TargetPlatform.macOS || TargetPlatform.iOS => const ['PingFang SC'],
  _ => null,
};

ThemeData _buildTheme({
  required Brightness brightness,
  required Color background,
  required Color surface,
  required Color onBackground,
  required Color onSurface,
  required FiraColors colors,
}) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: colors.accent,
    onPrimary: colors.onAccent,
    primaryContainer: colors.accentSoft,
    onPrimaryContainer: onSurface,
    secondary: colors.flameGold,
    onSecondary: brightness == Brightness.dark ? Colors.black : Colors.white,
    tertiary: colors.cinemaCyan,
    onTertiary: Colors.black,
    error: colors.danger,
    onError: Colors.white,
    surface: surface,
    onSurface: onSurface,
    onSurfaceVariant: colors.onSurfaceVariant,
    outline: colors.outline,
    outlineVariant: colors.outline.withValues(alpha: 0.5),
    surfaceContainerHighest: colors.surfaceVariant,
    surfaceContainerHigh: colors.surfaceElevated,
    scrim: colors.scrim,
  );

  final baseText =
      (brightness == Brightness.dark
              ? Typography.material2021().white
              : Typography.material2021().black)
          .apply(
            fontFamily: _systemFontFamily,
            fontFamilyFallback: _systemFontFallback,
            bodyColor: onSurface,
            displayColor: onBackground,
          );

  final cinemaText = baseText.copyWith(
    displaySmall: baseText.displaySmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
    ),
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    titleLarge: baseText.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.25,
    ),
    titleMedium: baseText.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: -0.15,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    cardColor: colors.surfaceElevated,
    dividerColor: colors.hairlineBorder,
    textTheme: cinemaText,
    extensions: <ThemeExtension<dynamic>>[colors],
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, FiraSizes.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.button),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, FiraSizes.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        side: BorderSide(color: colors.hairlineBorder),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.button),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceElevated,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.lg),
        side: BorderSide(color: colors.hairlineBorder, width: 0.75),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surfaceVariant,
      selectedColor: colors.cinemaWhiteButton.withValues(alpha: 0.14),
      side: BorderSide(color: colors.hairlineBorder, width: 0.75),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.pill),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceVariant,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        borderSide: BorderSide(color: colors.hairlineBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        borderSide: BorderSide(color: colors.hairlineBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        borderSide: BorderSide(color: colors.accent, width: 1.25),
      ),
    ),
  );
}
