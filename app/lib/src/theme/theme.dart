// Fira Player（焰狮影院）浅色 / 深色 / OLED 纯黑主题构建。

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

export 'tokens.dart';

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

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    cardColor: colors.surfaceElevated,
    dividerColor: colors.outline,
    textTheme: baseText,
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
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.button),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, FiraSizes.buttonHeight),
        side: BorderSide(color: colors.outline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.button),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceElevated,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.lg),
        side: BorderSide(color: colors.outline.withValues(alpha: 0.7)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceVariant,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        borderSide: BorderSide(color: colors.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        borderSide: BorderSide(color: colors.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        borderSide: BorderSide(color: colors.accent, width: 1.5),
      ),
    ),
  );
}
