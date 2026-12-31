// Fira Player（焰狮影院）浅色 / 深色 / OLED 纯黑主题构建。

import 'package:material_ui/material_ui.dart';

import '../widgets/fira_slider.dart';
import 'page_transitions.dart';
import 'system_fonts.dart';
import 'tokens.dart';

export '../widgets/fira_glass.dart';
export '../widgets/fira_slider.dart';
export '../widgets/fira_ui_kit.dart';
export 'page_transitions.dart';
export 'system_fonts.dart';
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
          hairlineBorder: FiraPalette.oledHairlineBorder,
          glassSpecularTop: FiraPalette.oledGlassSpecularTop,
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
    isOled: oled,
  );
}

ThemeData _buildTheme({
  required Brightness brightness,
  required Color background,
  required Color surface,
  required Color onBackground,
  required Color onSurface,
  required FiraColors colors,
  bool isOled = false,
}) {
  final isDark = brightness == Brightness.dark;
  final snackBg = isOled
      ? FiraPalette.oledSnackBackground
      : isDark
      ? FiraPalette.darkSnackBackground
      : FiraPalette.lightSnackBackground;
  final snackBorder = isDark
      ? Colors.white.withValues(alpha: isOled ? 0.16 : 0.12)
      : colors.hairlineBorder;
  final popupBg = isOled
      ? Color.alphaBlend(
          Colors.white.withValues(alpha: 0.03),
          colors.surfaceElevated,
        )
      : colors.surfaceElevated;
  final popupBorder = isDark
      ? Colors.white.withValues(alpha: isOled ? 0.16 : 0.12)
      : colors.hairlineBorder;
  final tooltipBg = isOled
      ? FiraPalette.oledTooltipBackground
      : isDark
      ? FiraPalette.darkTooltipBackground
      : FiraPalette.lightTooltipBackground;
  final tooltipFg = isDark ? onSurface : FiraPalette.lightTooltipInk;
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
            fontFamily: FiraSystemFonts.family,
            fontFamilyFallback: FiraSystemFonts.fallback,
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
    fontFamily: FiraSystemFonts.family,
    fontFamilyFallback: FiraSystemFonts.fallback,
    textTheme: cinemaText,
    extensions: <ThemeExtension<dynamic>>[colors],
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FiraPageTransitionsBuilder(),
        TargetPlatform.windows: FiraPageTransitionsBuilder(),
        TargetPlatform.linux: FiraPageTransitionsBuilder(),
      },
    ),
    sliderTheme: SliderThemeData(
      // Keep the continuous track geometry across Material updates.
      // ignore: deprecated_member_use
      year2023: true,
      trackHeight: FiraSliderGeometry.track,
      activeTrackColor: colors.accent,
      inactiveTrackColor: colors.outline,
      thumbColor: colors.accent,
      tickMarkShape: SliderTickMarkShape.noTickMark,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: FiraSliderGeometry.thumb,
      ),
      overlayShape: const RoundSliderOverlayShape(
        overlayRadius: FiraSpacing.lg,
      ),
      overlayColor: colors.accent.withValues(alpha: 0.14),
      showValueIndicator: ShowValueIndicator.onDrag,
    ),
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
      backgroundColor: popupBg,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 14 : 8,
      shadowColor: colors.glassShadow.withValues(alpha: isDark ? 0.55 : 0.20),
      titleTextStyle: cinemaText.titleLarge?.copyWith(color: onSurface),
      contentTextStyle: cinemaText.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
        height: 1.45,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.card),
        side: BorderSide(color: popupBorder, width: 1),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: popupBg,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 14 : 8,
      shadowColor: colors.glassShadow.withValues(alpha: isDark ? 0.60 : 0.22),
      menuPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      iconColor: colors.onSurfaceVariant,
      iconSize: 18,
      enableFeedback: true,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final disabled = states.contains(WidgetState.disabled);
        return cinemaText.bodyMedium?.copyWith(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          color: disabled
              ? colors.onSurfaceVariant.withValues(alpha: 0.45)
              : onSurface,
        );
      }),
      textStyle: cinemaText.bodyMedium?.copyWith(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: onSurface,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        side: BorderSide(color: popupBorder, width: 1),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: isDark ? 8 : 5,
      backgroundColor: snackBg,
      contentTextStyle: cinemaText.bodyMedium?.copyWith(
        color: onSurface,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: colors.accent,
      closeIconColor: colors.onSurfaceVariant,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        side: BorderSide(color: snackBorder, width: 1),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 300),
      showDuration: const Duration(milliseconds: 2200),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      margin: const EdgeInsets.symmetric(horizontal: 12),
      preferBelow: true,
      textStyle: cinemaText.labelSmall?.copyWith(
        color: tooltipFg,
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.1,
      ),
      decoration: BoxDecoration(
        color: tooltipBg,
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.12),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.glassShadow.withValues(alpha: isDark ? 0.40 : 0.22),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surfaceVariant,
      selectedColor: isDark
          ? colors.accent.withValues(alpha: 0.18)
          : colors.accentSoft,
      checkmarkColor: colors.accent,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      labelStyle: cinemaText.labelMedium?.copyWith(
        color: onSurface,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: cinemaText.labelMedium?.copyWith(
        color: isDark
            ? Color.lerp(colors.accent, onSurface, 0.35)!
            : colors.accent,
        fontWeight: FontWeight.w600,
      ),
      side: WidgetStateBorderSide.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return BorderSide(
            color: colors.accent.withValues(alpha: isDark ? 0.55 : 0.45),
            width: 1,
          );
        }
        return BorderSide(color: colors.hairlineBorder, width: 0.85);
      }),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      isDense: true,
      fillColor: isDark
          ? colors.surfaceVariant
          : Color.alphaBlend(
              colors.surfaceVariant.withValues(alpha: 0.72),
              colors.surfaceElevated,
            ),
      hoverColor: colors.surfaceVariant.withValues(alpha: isDark ? 0.85 : 0.9),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: cinemaText.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant.withValues(alpha: 0.82),
      ),
      labelStyle: cinemaText.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
      ),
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
        borderSide: BorderSide(color: colors.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        borderSide: BorderSide(color: colors.danger, width: 1),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        borderSide: BorderSide(color: colors.danger, width: 1.5),
      ),
    ),
  );
}
