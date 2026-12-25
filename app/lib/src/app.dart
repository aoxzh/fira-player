// Fira Player 根组件：装配四语 ARB、焰夜/OLED/暖象牙主题、UiProfileScope 与主外壳。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge/fira_core_service.dart';
import 'bridge/fira_official_plugins_provider.dart';
import 'features/settings/auto_sync_controller.dart';
import 'l10n/generated/app_localizations.dart';
import 'layout/tv_focus.dart';
import 'shell/app_shell.dart';
import 'theme/theme.dart';
import 'theme/theme_settings.dart';

class FiraApp extends ConsumerStatefulWidget {
  const FiraApp({super.key});

  @override
  ConsumerState<FiraApp> createState() => _FiraAppState();
}

class _FiraAppState extends ConsumerState<FiraApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_triggerStartupSyncWhenCoreReady());
  }

  Future<void> _triggerStartupSyncWhenCoreReady() async {
    try {
      final status = await ref.read(firaCoreStatusProvider.future);
      if (mounted && status.$1) {
        await ref.read(autoSyncControllerProvider.notifier).onCoreReady();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(autoSyncControllerProvider.notifier).onAppResumed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      ref.read(nsfwVaultUnlockedProvider.notifier).lock();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(firaCoreStatusProvider, (_, next) {
      if (next.asData?.value.$1 == true) {
        unawaited(ref.read(autoSyncControllerProvider.notifier).onCoreReady());
      }
    });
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
