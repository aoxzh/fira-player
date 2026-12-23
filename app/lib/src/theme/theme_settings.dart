// 外观与语言设置状态（Riverpod）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 默认采用深色影院主题（Ember Night），支持切换浅色或跟随系统。
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.dark;

  void set(ThemeMode mode) => state = mode;
}

/// 纯黑 OLED 观影模式。
final oledBlackProvider = NotifierProvider<OledBlackNotifier, bool>(
  OledBlackNotifier.new,
);

class OledBlackNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

/// 应用界面语言（显式支持四语：简体中文 zh / 繁體中文 zh_Hant / English en / 日本語 ja）。
final localeProvider = NotifierProvider<LocaleNotifier, Locale>(
  LocaleNotifier.new,
);

/// 繁體中文标准 Locale（zh_Hant）。
const Locale kTraditionalChineseLocale = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hant',
);

class LocaleNotifier extends Notifier<Locale> {
  @override
  Locale build() => const Locale('zh');

  void set(Locale locale) => state = locale;
}
