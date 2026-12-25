import 'package:fira_player/src/app.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/library/nsfw_vault_page.dart';
import 'package:fira_player/src/features/plugins/nsfw_disclaimer_dialog.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/shell/floating_nav_bar.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _OfficialPluginsFakeCore extends FiraCoreService
    with FiraNsfwBridgeHooks {
  final Map<String, String> settings = {};
  final List<String> calls = [];
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig();
  String? savedEndpointToken;
  String? savedVaultPin;

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
    calls.add('setSetting:$key=$value');
  }

  @override
  Future<List<FiraPluginInfo>> pluginList() async => const [];

  @override
  Future<FiraNsfwPluginConfig> onGetNsfwPluginConfig() async => nsfwConfig;

  @override
  Future<FiraNsfwPluginConfig> onSetNsfwPluginEnabled(
    bool enabled, {
    String? disclaimerAcceptedVersion,
  }) async {
    calls.add('setNsfwPluginEnabled:$enabled:$disclaimerAcceptedVersion');
    if (enabled &&
        (disclaimerAcceptedVersion == null ||
            disclaimerAcceptedVersion.trim().isEmpty)) {
      throw StateError('Disclaimer acceptance required');
    }
    nsfwConfig = nsfwConfig.copyWith(
      enabled: enabled,
      disclaimerAcceptedVersion: enabled ? disclaimerAcceptedVersion : null,
      clearDisclaimerAcceptedVersion: !enabled,
    );
    return nsfwConfig;
  }

  @override
  Future<FiraNsfwPluginConfig> onUpdateNsfwPluginConfig({
    required bool tmdbR18,
    String? customEndpointUrl,
    required bool autoCropPoster,
    required bool blurThumbnails,
  }) async {
    calls.add(
      'updateNsfwPluginConfig:r18=$tmdbR18:url=$customEndpointUrl:crop=$autoCropPoster:blur=$blurThumbnails',
    );
    nsfwConfig = nsfwConfig.copyWith(
      tmdbR18Enabled: tmdbR18,
      customEndpointUrl: customEndpointUrl,
      clearCustomEndpointUrl: customEndpointUrl == null,
      autoCropPoster: autoCropPoster,
      blurThumbnails: blurThumbnails,
    );
    return nsfwConfig;
  }

  @override
  Future<void> onSetNsfwCustomEndpointToken(String? token) async {
    final cleaned = token?.trim();
    savedEndpointToken = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    calls.add('setNsfwCustomEndpointToken:${savedEndpointToken != null}');
    nsfwConfig = nsfwConfig.copyWith(
      hasCustomEndpointToken: savedEndpointToken != null,
    );
  }

  @override
  Future<bool> onSetNsfwVaultPin(String? pin) async {
    final cleaned = pin?.trim();
    savedVaultPin = (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    calls.add('setNsfwVaultPin:${savedVaultPin != null}');
    nsfwConfig = nsfwConfig.copyWith(hasVaultPin: savedVaultPin != null);
    return savedVaultPin != null;
  }

  @override
  Future<FiraTmdbR18ProbeResult> onTestTmdbR18Visibility() async {
    calls.add('testTmdbR18Visibility');
    return const FiraTmdbR18ProbeResult(
      ok: true,
      adultResultsVisible: true,
      resultCount: 5,
      message: 'TMDB R18 visibility verified',
    );
  }
}

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  Locale locale = const Locale('en'),
  TargetPlatform platform = TargetPlatform.windows,
  UiProfile? uiProfile,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme().copyWith(platform: platform),
      builder: (context, inner) => UiProfileScope(
        profile: uiProfile ?? UiProfile.desktop,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: child,
    ),
  );
}

void main() {
  group('Official Modular Plugin Providers (Strict Default-OFF)', () {
    test(
      'all 3 official plugins default to OFF and persist setting updates cleanly',
      () async {
        final fake = _OfficialPluginsFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        expect(container.read(officialOnlineAnimePluginProvider), isFalse);
        expect(container.read(officialIptvPluginProvider), isFalse);
        expect(container.read(officialNsfwPluginConfigProvider).enabled, isFalse);
        expect(container.read(nsfwVaultUnlockedProvider), isFalse);

        await container
            .read(officialOnlineAnimePluginProvider.notifier)
            .setEnabled(true);
        await container
            .read(officialIptvPluginProvider.notifier)
            .setEnabled(true);

        expect(container.read(officialOnlineAnimePluginProvider), isTrue);
        expect(container.read(officialIptvPluginProvider), isTrue);
        expect(fake.settings[kOfficialOnlineAnimePluginSettingKey], 'true');
        expect(fake.settings[kOfficialIptvPluginSettingKey], 'true');
      },
    );

    testWidgets(
      'FiraApp auto-locks nsfwVaultUnlockedProvider when app pauses or hides',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _OfficialPluginsFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const FiraApp(),
          ),
        );
        await tester.pumpAndSettle();

        container.read(nsfwVaultUnlockedProvider.notifier).unlock();
        expect(container.read(nsfwVaultUnlockedProvider), isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.paused,
        );
        await tester.pump();
        expect(container.read(nsfwVaultUnlockedProvider), isFalse);

        container.read(nsfwVaultUnlockedProvider.notifier).unlock();
        expect(container.read(nsfwVaultUnlockedProvider), isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.hidden,
        );
        await tester.pump();
        expect(container.read(nsfwVaultUnlockedProvider), isFalse);
      },
    );
  });

  group('Pure Local & NAS Cinema Shell (Dynamic Official Tabs)', () {
    testWidgets(
      'desktop sidebar hides Anime & Live TV by default, reveals when enabled, and redirects to Home on disable',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _OfficialPluginsFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: container),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FiraGlassSidebar), findsOneWidget);
        expect(find.text('Home'), findsOneWidget);
        expect(find.text('Library'), findsOneWidget);
        expect(find.text('Search'), findsOneWidget);
        expect(find.text('Settings'), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_online_anime')), findsNothing);
        expect(find.byKey(const Key('nav_dest_iptv')), findsNothing);

        // Enable Online Anime plugin -> tab appears and can be selected
        await container
            .read(officialOnlineAnimePluginProvider.notifier)
            .setEnabled(true);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_online_anime')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_iptv')), findsNothing);

        await tester.tap(find.byKey(const Key('nav_dest_online_anime')));
        await tester.pumpAndSettle();
        var stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.onlineAnimeIndex);

        // Turn OFF Online Anime while viewing it -> gracefully redirects to Home
        await container
            .read(officialOnlineAnimePluginProvider.notifier)
            .setEnabled(false);
        await tester.pumpAndSettle();
        stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.homeIndex);
        expect(find.byKey(const Key('nav_dest_online_anime')), findsNothing);

        // Same lifecycle for IPTV Live TV
        await container
            .read(officialIptvPluginProvider.notifier)
            .setEnabled(true);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_iptv')), findsOneWidget);

        await tester.tap(find.byKey(const Key('nav_dest_iptv')));
        await tester.pumpAndSettle();
        stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.iptvIndex);

        await container
            .read(officialIptvPluginProvider.notifier)
            .setEnabled(false);
        await tester.pumpAndSettle();
        stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.homeIndex);
        expect(find.byKey(const Key('nav_dest_iptv')), findsNothing);
      },
    );

    testWidgets(
      'medium glass rail and compact mobile nav only show pure Local/NAS tabs by default',
      (tester) async {
        // Medium foldable (680x560)
        tester.view.physicalSize = const Size(680, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _OfficialPluginsFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const FiraAppShell(),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.mobile,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FiraMediumGlassRail), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_online_anime')), findsNothing);
        expect(find.byKey(const Key('nav_dest_iptv')), findsNothing);

        // Compact phone (412x880)
        tester.view.physicalSize = const Size(412, 880);
        await tester.pumpAndSettle();

        expect(find.byType(FiraFloatingNavBar), findsOneWidget);
        var navBar = tester.widget<NavigationBar>(
          find.byKey(const Key('mobile_bottom_nav_bar')),
        );
        // Pure Local/NAS mobile bar: Home, Library, Settings (3 items) + detached Search orb
        expect(navBar.destinations.length, 3);

        await container
            .read(officialOnlineAnimePluginProvider.notifier)
            .setEnabled(true);
        await tester.pumpAndSettle();
        navBar = tester.widget<NavigationBar>(
          find.byKey(const Key('mobile_bottom_nav_bar')),
        );
        expect(navBar.destinations.length, 4);

        await container
            .read(officialIptvPluginProvider.notifier)
            .setEnabled(true);
        await tester.pumpAndSettle();
        navBar = tester.widget<NavigationBar>(
          find.byKey(const Key('mobile_bottom_nav_bar')),
        );
        expect(navBar.destinations.length, 5);
      },
    );

    testWidgets(
      'TV nav rail hides Anime & Live TV by default and navigates cleanly to Sources/Settings',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _OfficialPluginsFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const FiraAppShell(),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TvNavRail), findsOneWidget);
        final rail = tester.widget<TvNavRail>(find.byType(TvNavRail));
        expect(
          rail.destinations.map((d) => d.label).toList(),
          ['Home', 'Library', 'Search', 'Sources', 'Settings'],
        );

        // Selecting positional index 3 ("Sources") activates tab index 5
        rail.onDestinationSelected(3);
        await tester.pumpAndSettle();
        final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.sourcesIndex);
      },
    );
  });

  group('Official Plugins Hub, 18+ Disclaimer Gate & NSFW Config Sheet', () {
    testWidgets(
      'PluginsPage shows 3 default-OFF official plugins, hides NSFW in App Store channel, and gates NSFW behind 6-clause disclaimer',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _OfficialPluginsFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(const PluginsPage(), container: container),
        );
        await tester.pumpAndSettle();

        // All 3 official plugin switches exist and default to OFF
        final animeSwitch = find.byKey(
          const Key('official_plugin_online_anime_switch'),
        );
        final iptvSwitch = find.byKey(const Key('official_plugin_iptv_switch'));
        final nsfwSwitch = find.byKey(const Key('official_plugin_nsfw_switch'));
        expect(animeSwitch, findsOneWidget);
        expect(iptvSwitch, findsOneWidget);
        expect(nsfwSwitch, findsOneWidget);
        expect(tester.widget<Switch>(animeSwitch).value, isFalse);
        expect(tester.widget<Switch>(iptvSwitch).value, isFalse);
        expect(tester.widget<Switch>(nsfwSwitch).value, isFalse);
        expect(
          find.byKey(const Key('official_plugin_nsfw_config_btn')),
          findsNothing,
        );

        // App Store channel completely hides the NSFW official plugin row
        await tester.tap(find.text('App Store'));
        await tester.pumpAndSettle();
        expect(nsfwSwitch, findsNothing);
        expect(
          find.byKey(const Key('official_plugin_nsfw_row')),
          findsNothing,
        );

        // Switch back to Open Source channel -> NSFW plugin row reappears
        await tester.tap(find.text('Open Source'));
        await tester.pumpAndSettle();
        expect(nsfwSwitch, findsOneWidget);

        // Toggle Online Anime & IPTV switches -> persist enabled
        await tester.tap(animeSwitch);
        await tester.pumpAndSettle();
        expect(container.read(officialOnlineAnimePluginProvider), isTrue);

        await tester.tap(iptvSwitch);
        await tester.pumpAndSettle();
        expect(container.read(officialIptvPluginProvider), isTrue);

        // Tapping NSFW switch opens the scrollable 6-clause 18+ Disclaimer Dialog
        await tester.tap(nsfwSwitch);
        await tester.pumpAndSettle();
        expect(find.byType(NsfwDisclaimerDialog), findsOneWidget);
        expect(
          find.byKey(const Key('nsfw_disclaimer_scroll_view')),
          findsOneWidget,
        );
        expect(find.textContaining('1. Age Requirement'), findsOneWidget);
        expect(find.textContaining('6. Reversible Opt-In'), findsOneWidget);

        // Confirm button MUST stay disabled until checkbox is checked
        final confirmBtnFinder = find.byKey(
          const Key('nsfw_disclaimer_confirm_btn'),
        );
        expect(
          tester.widget<FilledButton>(confirmBtnFinder).onPressed,
          isNull,
        );

        // Canceling keeps NSFW plugin OFF without calling setNsfwPluginEnabled
        await tester.tap(find.byKey(const Key('nsfw_disclaimer_cancel_btn')));
        await tester.pumpAndSettle();
        expect(container.read(officialNsfwPluginConfigProvider).enabled, isFalse);
        expect(
          fake.calls.where((c) => c.startsWith('setNsfwPluginEnabled')),
          isEmpty,
        );

        // Re-open disclaimer, check mandatory box, and confirm -> enables plugin
        await tester.tap(nsfwSwitch);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('nsfw_disclaimer_accept_checkbox')),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<FilledButton>(confirmBtnFinder).onPressed,
          isNotNull,
        );

        await tester.tap(confirmBtnFinder);
        await tester.pumpAndSettle();

        expect(
          fake.calls,
          contains('setNsfwPluginEnabled:true:$kOfficialNsfwDisclaimerVersion'),
        );
        expect(container.read(officialNsfwPluginConfigProvider).enabled, isTrue);

        // Configure button is now visible -> opens adaptive settings sheet
        final cfgBtn = find.byKey(const Key('official_plugin_nsfw_config_btn'));
        expect(cfgBtn, findsOneWidget);
        await tester.tap(cfgBtn);
        await tester.pumpAndSettle();

        // Local-first NFO note + TMDB R18 + Test R18 + Custom Endpoint + Token + Crop + Blur + PIN
        expect(find.textContaining('.nfo'), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_config_tmdb_r18_switch')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_config_test_r18_btn')));
        await tester.pumpAndSettle();
        expect(fake.calls, contains('testTmdbR18Visibility'));
        expect(find.textContaining('R18 VISIBLE (5)'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('nsfw_config_endpoint_url_field')),
          'https://metatube.lan.local',
        );
        await tester.enterText(
          find.byKey(const Key('nsfw_config_endpoint_token_field')),
          'secret-token-123',
        );
        await tester.ensureVisible(
          find.byKey(const Key('nsfw_config_pin_field')),
        );
        await tester.enterText(
          find.byKey(const Key('nsfw_config_pin_field')),
          '2468',
        );
        await tester.tap(find.byKey(const Key('nsfw_config_set_pin_btn')));
        await tester.pumpAndSettle();
        expect(fake.savedVaultPin, '2468');
        expect(
          container.read(officialNsfwPluginConfigProvider).hasVaultPin,
          isTrue,
        );

        await tester.ensureVisible(
          find.byKey(const Key('nsfw_config_save_btn')),
        );
        await tester.tap(find.byKey(const Key('nsfw_config_save_btn')));
        await tester.pumpAndSettle();

        expect(fake.savedEndpointToken, 'secret-token-123');
        expect(
          container.read(officialNsfwPluginConfigProvider).tmdbR18Enabled,
          isTrue,
        );
        expect(
          container.read(officialNsfwPluginConfigProvider).customEndpointUrl,
          'https://metatube.lan.local',
        );

        // Close sheet, verify Open Vault navigates to NsfwVaultPage, then disable -> auto-locks vault
        Navigator.of(
          tester.element(find.byKey(const Key('nsfw_config_save_btn'))),
        ).pop();
        await tester.pumpAndSettle();

        final openVaultBtn = find.byKey(
          const Key('official_plugin_nsfw_open_vault_btn'),
        );
        expect(openVaultBtn, findsOneWidget);
        await tester.tap(openVaultBtn);
        await tester.pumpAndSettle();
        expect(find.byType(NsfwVaultPage), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_vault_back_btn')));
        await tester.pumpAndSettle();

        container.read(nsfwVaultUnlockedProvider.notifier).unlock();
        expect(container.read(nsfwVaultUnlockedProvider), isTrue);

        await tester.tap(nsfwSwitch);
        await tester.pumpAndSettle();
        expect(container.read(officialNsfwPluginConfigProvider).enabled, isFalse);
        expect(container.read(nsfwVaultUnlockedProvider), isFalse);
      },
    );

    testWidgets(
      '6-clause 18+ disclaimer localizes cleanly in Japanese and Traditional Chinese',
      (tester) async {
        for (final entry in const [
          (Locale('ja'), '18+ 成人向けメタデータおよび法令遵守免責事項', '6. いつでも撤回可能なオプトインとストア配布基準'),
          (Locale('zh', 'TW'), '18+ 成人內容與合規免責聲明', '6. 可隨時撤銷的自願啟用與商店合規聲明'),
        ]) {
          final container = ProviderContainer();
          addTearDown(container.dispose);
          await tester.pumpWidget(
            _wrapApp(
              const Scaffold(body: NsfwDisclaimerDialog()),
              container: container,
              locale: entry.$1,
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(entry.$2), findsOneWidget);
          expect(find.text(entry.$3), findsOneWidget);
        }
      },
    );
  });
}
