// Fira Player 根组件：装配四语 ARB、焰夜/OLED/暖象牙主题、UiProfileScope 与主外壳。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/generated/app_localizations.dart';
import 'layout/tv_focus.dart';
import 'shell/app_shell.dart';
import 'theme/theme.dart';
import 'theme/theme_settings.dart';

class FiraApp extends ConsumerWidget {
  const FiraApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final oled = ref.watch(oledBlackProvider);
    final locale = ref.watch(localeProvider);
    final uiProfileOverride = ref.watch(uiProfileOverrideProvider);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Fira Player · 焰狮影院',
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      themeMode: themeMode,
      theme: firaLightTheme(),
      darkTheme: firaDarkTheme(oled: oled),
      builder: (context, child) {
        final profile = UiProfileResolver.resolve(
          viewportSize: MediaQuery.sizeOf(context),
          platform: Theme.of(context).platform,
          userOverride: uiProfileOverride,
        );
        return UiProfileScope(
          profile: profile,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const FiraAppShell(),
    );
  }
}
