// Platform system font stacks with full Latin + CJK + Emoji coverage
// (zero bundled fonts; ported from lekis-music).
//
// Linux distributions vary widely in installed CJK packages (`fonts-noto-cjk`,
// `fonts-wqy-zenhei`, `fonts-wqy-microhei`, `fonts-droid-fallback`, Adobe
// Source Han Sans, etc.). Requesting an uninstalled primary Latin family or
// omitting common CJK sans-serif names and the generic `sans-serif` alias lets
// Skia/Fontconfig fall back to `AR PL UMing CN` (Songti/serif, Regular only)
// at w400/w500 while jumping to a bold sans-serif CJK face at w600/w700.
// Anchoring Linux on Fontconfig's `sans-serif` alias with a comprehensive CJK
// sans-serif fallback chain guarantees uniform sans-serif rendering across all
// weights and distros.

import 'package:flutter/foundation.dart';

/// Platform-resolved system font family and fallback chains for Fira Player.
abstract final class FiraSystemFonts {
  /// Primary UI font family for [platform].
  static String? familyFor(TargetPlatform platform) => switch (platform) {
    TargetPlatform.windows => 'Segoe UI Variable Text',
    TargetPlatform.linux => 'sans-serif',
    TargetPlatform.macOS || TargetPlatform.iOS => '.AppleSystemUIFont',
    // Android uses Roboto + system Noto CJK fallback automatically.
    _ => null,
  };

  /// Ordered fallback font families for [platform].
  static List<String>? fallbackFor(TargetPlatform platform) =>
      switch (platform) {
        TargetPlatform.windows => const [
          'Segoe UI',
          'Microsoft YaHei UI',
          'Microsoft YaHei',
          'Yu Gothic UI',
          'Malgun Gothic',
          'Segoe UI Emoji',
        ],
        TargetPlatform.linux => const [
          'Noto Sans CJK SC',
          'Noto Sans SC',
          'Source Han Sans CN',
          'Source Han Sans SC',
          'WenQuanYi Micro Hei',
          'WenQuanYi Zen Hei',
          'Droid Sans Fallback',
          'HarmonyOS Sans SC',
          'MiSans',
          'Microsoft YaHei UI',
          'Microsoft YaHei',
          'PingFang SC',
          'Noto Sans CJK TC',
          'Noto Sans CJK JP',
          'Noto Sans CJK KR',
          'Noto Sans',
          'Ubuntu',
          'Cantarell',
          'Liberation Sans',
          'DejaVu Sans',
          'sans-serif',
          'Noto Color Emoji',
        ],
        TargetPlatform.macOS || TargetPlatform.iOS => const ['PingFang SC'],
        _ => null,
      };

  static String? get family => familyFor(defaultTargetPlatform);

  static List<String>? get fallback => fallbackFor(defaultTargetPlatform);
}
