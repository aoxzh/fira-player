// Fira Player 根组件：装配四语 ARB、焰夜/OLED/暖象牙主题、UiProfileScope 与主外壳。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge/fira_core_service.dart';
import 'bridge/fira_official_plugins_provider.dart';
import 'features/cast/connect_runtime.dart';
import 'features/settings/auto_sync_controller.dart';
import 'features/settings/crash_blackbox.dart';
import 'l10n/generated/app_localizations.dart';
import 'layout/tv_focus.dart';
import 'platform/desktop_global_hotkeys.dart';
import 'platform/fira_deep_link.dart';
import 'platform/linux_window_chrome.dart';
import 'platform/memory_budget.dart';
import 'platform/network_environment_monitor.dart';
import 'platform/window_caption.dart';
import 'shell/app_shell.dart';
import 'theme/theme.dart';
import 'theme/theme_settings.dart';

class FiraApp extends ConsumerStatefulWidget {
  const FiraApp({super.key});

  @override
  ConsumerState<FiraApp> createState() => _FiraAppState();
}

class _FiraAppState extends ConsumerState<FiraApp> with WidgetsBindingObserver {
  StreamSubscription<String>? _deepLinkSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _deepLinkSub = FiraDeepLinkListener.instance.stream.listen(_enqueueDeepLink);
    unawaited(_captureInitialDeepLink());
    unawaited(_triggerStartupSyncWhenCoreReady());
  }

  void _enqueueDeepLink(String raw) {
    if (!mounted || !looksLikeFiraDeepLink(raw)) return;
    ref.read(pendingFiraDeepLinkProvider.notifier).enqueue(raw);
  }

  Future<void> _captureInitialDeepLink() async {
    final defaultRoute = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
    if (looksLikeFiraDeepLink(defaultRoute)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _enqueueDeepLink(defaultRoute);
      });
      return;
    }
    final initial = await FiraDeepLinkListener.instance.fetchInitialDeepLink();
    if (initial != null && mounted) {
      _enqueueDeepLink(initial);
    }
  }

  Future<void> _triggerStartupSyncWhenCoreReady() async {
    try {
      final status = await ref.read(firaCoreStatusProvider.future);
      if (mounted && status.$1) {
        final core = ref.read(firaCoreProvider);
        unawaited(ref.read(networkEnvironmentMonitorProvider).start(core));
        await ref.read(autoSyncControllerProvider.notifier).onCoreReady();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_deepLinkSub?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final raw = routeInformation.uri.toString();
    if (looksLikeFiraDeepLink(raw)) {
      _enqueueDeepLink(raw);
      return true;
    }
    return super.didPushRouteInformation(routeInformation);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(appLifecycleBackgroundedProvider.notifier).setBackgrounded(false);
      unawaited(
        ref
            .read(networkEnvironmentMonitorProvider)
            .onAppResumed(ref.read(firaCoreProvider)),
      );
      ref.read(autoSyncControllerProvider.notifier).onAppResumed();
      if (CrashBlackbox.instance.isSessionStarted) {
        unawaited(CrashBlackbox.instance.onAppResumed());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      ref.read(appLifecycleBackgroundedProvider.notifier).setBackgrounded(true);
      ref.read(networkEnvironmentMonitorProvider).onAppPaused();
      ref.read(nsfwVaultUnlockedProvider.notifier).lock();
      FiraMemoryBudget.trimImageCacheOnBackground();
      if (state == AppLifecycleState.paused &&
          CrashBlackbox.instance.isSessionStarted) {
        unawaited(CrashBlackbox.instance.onAppPaused());
      }
    } else if (state == AppLifecycleState.detached &&
        CrashBlackbox.instance.isSessionStarted) {
      unawaited(CrashBlackbox.instance.endSessionCleanly());
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    FiraMemoryBudget.handleMemoryPressure();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(firaCoreStatusProvider, (_, next) {
      if (next.asData?.value.$1 == true) {
        unawaited(
          ref
              .read(networkEnvironmentMonitorProvider)
              .start(ref.read(firaCoreProvider)),
        );
        unawaited(ref.read(autoSyncControllerProvider.notifier).onCoreReady());
      }
    });
    final themeMode = ref.watch(themeModeProvider);
    final oled = ref.watch(oledBlackProvider);
    final locale = ref.watch(localeProvider);
    final uiProfileOverride = ref.watch(uiProfileOverrideProvider);
    final isAndroidTv = ref.watch(androidTvHintProvider).value ?? false;
    ref.watch(desktopGlobalHotkeysProvider);

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (ctx) => AppLocalizations.of(ctx).appWindowTitle,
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
        final platform = Theme.of(context).platform;
        final isTelevisionHint =
            platform == TargetPlatform.android && isAndroidTv;
        final isDirectionalOnly =
            MediaQuery.maybeNavigationModeOf(context) ==
            NavigationMode.directional;
        final hasTouchScreen = !isTelevisionHint && !isDirectionalOnly;
        final profile = UiProfileResolver.resolve(
          viewportSize: MediaQuery.sizeOf(context),
          platform: platform,
          userOverride: uiProfileOverride,
          isTelevisionHint: isTelevisionHint,
          hasTouchScreen: hasTouchScreen,
        );
        return UiProfileScope(
          profile: profile,
          child: WindowCaptionSync(
            child: WindowsTaskbarSync(
              child: LinuxWindowChrome(
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
      home: const FiraAppShell(),
    );
  }
}
