// Fira Player（焰狮影院）浅色 / 深色 / OLED 纯黑主题构建。

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

export '../widgets/fira_glass.dart';
export '../widgets/fira_ui_kit.dart';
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
    secondaryContainer: colors.surfaceVariant,
    onSecondaryContainer: onSurface,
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
      letterSpacing: -0.3,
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
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.control),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: colors.surfaceVariant,
        foregroundColor: onSurface,
        minimumSize: const Size(0, FiraSizes.buttonHeight),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        side: BorderSide(color: colors.hairlineBorder, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.control),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return colors.onSurfaceVariant.withValues(alpha: 0.45);
          }
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused) ||
              states.contains(WidgetState.pressed)) {
            return onSurface;
          }
          return colors.onSurfaceVariant;
        }),
        minimumSize: const WidgetStatePropertyAll(
          Size(0, FiraSizes.segmentedHeight),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FiraRadius.control),
          ),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: colors.surfaceElevated,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.card),
        side: BorderSide(color: colors.hairlineBorder, width: 1),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.card),
        side: BorderSide(color: colors.hairlineBorder, width: 1),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surfaceVariant,
      selectedColor: colors.accent.withValues(alpha: 0.16),
      side: BorderSide(color: colors.hairlineBorder, width: 0.75),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceVariant,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        borderSide: BorderSide(color: colors.hairlineBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        borderSide: BorderSide(color: colors.hairlineBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        borderSide: BorderSide(color: colors.accent, width: 1.25),
      ),
    ),
  );
}
