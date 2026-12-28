// Clean 4-locale (en / zh-Hans / zh-Hant / ja) copy helper for Plugin API 1.4
// Manager UX, Video Podcasts, Cinema Discovery Hub, and Custom Shader Studio.
// Keeps .arb files untouched during parallel Phase 2 development.

import 'package:material_ui/material_ui.dart';

/// Resolves a localized string across FirePlayer's 4 UI locales.
String pluginL10nText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}

/// Convenience helper pulling [Locale] from [BuildContext].
String pluginText(
  BuildContext context, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => pluginL10nText(
  Localizations.localeOf(context),
  en: en,
  zhHans: zhHans,
  zhHant: zhHant,
  ja: ja,
);
