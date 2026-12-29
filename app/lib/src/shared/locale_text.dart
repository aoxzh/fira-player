// Shared 4-locale UI text helper (`en` / `zh-Hans` / `zh-Hant` / `ja`) for
// modules that format localized copy without binary `isZh ?` ternaries.

import 'package:material_ui/material_ui.dart';

/// Shared 4-locale resolution helper (`en`, `zh-Hans`, `zh-Hant`/`zh-TW`, `ja`).
abstract final class FiraLocaleText {
  /// Returns true when [locale] represents Traditional Chinese (`zh-Hant`, `zh-TW`, `zh-HK`, `zh-MO`).
  static bool isTraditionalChinese(Locale locale) {
    if (!locale.languageCode.toLowerCase().startsWith('zh')) return false;
    final script = locale.scriptCode?.toLowerCase();
    final country = locale.countryCode?.toUpperCase();
    return script == 'hant' ||
        country == 'TW' ||
        country == 'HK' ||
        country == 'MO';
  }

  /// Resolves localized text for [locale] across English, Simplified Chinese,
  /// Traditional Chinese, and Japanese.
  static String resolve(
    Locale? locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) {
    if (locale == null) return en;
    final lang = locale.languageCode.toLowerCase();
    if (lang == 'ja') return ja;
    if (lang.startsWith('zh')) {
      return isTraditionalChinese(locale) ? zhHant : zhHans;
    }
    return en;
  }

  /// Resolves localized text using the ambient [Localizations] in [context].
  static String of(
    BuildContext context, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => resolve(
    Localizations.maybeLocaleOf(context),
    en: en,
    zhHans: zhHans,
    zhHant: zhHant,
    ja: ja,
  );
}
