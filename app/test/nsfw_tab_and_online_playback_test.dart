import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/library/nsfw_vault_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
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

class _NsfwFeatureFakeCore extends FiraCoreService with FiraNsfwBridgeHooks {
  final Map<String, String> settings = {};
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig();
  int listNsfwMediaCalls = 0;

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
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
    nsfwConfig = nsfwConfig.copyWith(
      enabled: enabled,
      disclaimerAcceptedVersion: enabled ? disclaimerAcceptedVersion : null,
      clearDisclaimerAcceptedVersion: !enabled,
    );
    return nsfwConfig;
  }

  @override
  Future<List<FiraNsfwMediaItem>> onListNsfwMedia(
    FiraNsfwLibraryFilter filter,
  ) async {
    listNsfwMediaCalls++;
    return const [];
  }

  @override
  Future<FiraNsfwFacets> onListNsfwFacets() async => const FiraNsfwFacets();
}

const KazumiRuleModel _sampleNsfwRuleA = KazumiRuleModel(
  api: '1',
  type: 'nsfw',
  name: 'AlphaSource',
  version: '1.0',
  baseURL: 'https://alpha.example.invalid',
  searchURL: 'https://alpha.example.invalid/search?q=@keyword',
  searchList: '//div[@class="card"]',
  searchName: './/a[@class="title"]',
  searchResult: './/a[@class="title"]/@href',
  chapterRoads: '//ul[@class="road"]',
  chapterResult: './/a',
);

const KazumiRuleModel _sampleNsfwRuleB = KazumiRuleModel(
  api: '1',
  type: 'nsfw',
  name: 'BetaSource',
  version: '1.0',
  baseURL: 'https://beta.example.invalid',
  searchURL: 'https://beta.example.invalid/search?q=@keyword',
  searchList: '//div[@class="card"]',
  searchName: './/a[@class="title"]',
  searchResult: './/a[@class="title"]/@href',
  chapterRoads: '//ul[@class="road"]',
  chapterResult: './/a',
);

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  TargetPlatform platform = TargetPlatform.windows,
  UiProfile uiProfile = UiProfile.desktop,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme().copyWith(platform: platform),
      builder: (context, inner) => UiProfileScope(
        profile: uiProfile,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: child,
    ),
  );
}

void main() {
  group('NSFW Sidebar / Rail / Mobile / TV Tab & Command Palette Wiring', () {
    testWidgets(
      'desktop sidebar reveals NSFW tab when enabled, embeds hub without back button, redirects on disable, and hides in app_store channel',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _NsfwFeatureFakeCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fake),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: container),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nav_dest_nsfw')), findsNothing);

        // Enable NSFW plugin -> NSFW tab appears in FiraGlassSidebar
        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .setEnabled(
              true,
              disclaimerAcceptedVersion: kOfficialNsfwDisclaimerVersion,
            );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);

        // Tap NSFW tab -> mounts embedded NsfwVaultPage without redundant back button
        await tester.tap(find.byKey(const Key('nav_dest_nsfw')));
        await tester.pumpAndSettle();
        var stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.nsfwIndex);
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_back_btn')), findsNothing);

        // Disable NSFW plugin while viewing it -> cleanly redirects to Home
        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .setEnabled(false);
        await tester.pumpAndSettle();
        stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.homeIndex);
        expect(find.byKey(const Key('nav_dest_nsfw')), findsNothing);

        // App Store channel strictly hides NSFW tab even if config reports enabled
        final appStoreFake = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(enabled: true);
        final appStoreContainer = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(appStoreFake),
            communityAppStoreChannelProvider.overrideWithValue(true),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(appStoreContainer.dispose);

        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: appStoreContainer),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsNothing);
      },
    );

    testWidgets(
      'medium rail, compact mobile (all 6 tabs at 360px & 412px without overflow), and TV rail wire NSFW cleanly',
      (tester) async {
        final fake = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(enabled: true);
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fake),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(officialOnlineAnimePluginProvider.notifier)
            .setEnabled(true);
        await container
            .read(officialIptvPluginProvider.notifier)
            .setEnabled(true);
        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .refresh();

        // 1. Medium foldable (680x560)
        tester.view.physicalSize = const Size(680, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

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
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Narrow Compact phone (360x780) with ALL 6 destinations enabled:
        // Home + Library + Anime + Live TV + NSFW + Settings -> zero overflow!
        tester.view.physicalSize = const Size(360, 780);
        await tester.pumpAndSettle();

        expect(find.byType(FiraFloatingNavBar), findsOneWidget);
        expect(find.byKey(const Key('mobile_bottom_nav_bar')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.byKey(const Key('nav_dest_nsfw')));
        await tester.tap(find.byKey(const Key('nav_dest_nsfw')));
        await tester.pumpAndSettle();
        var stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.nsfwIndex);
        expect(tester.takeException(), isNull);

        // 3. 390x844 & 412x880 Compact phones with all 6 tabs -> zero overflow!
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(412, 880);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 4. TV Nav Rail (1280x720) includes NSFW destination
        tester.view.physicalSize = const Size(1280, 720);
        await tester.pumpWidget(
          _wrapApp(
            const FiraAppShell(),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        final rail = tester.widget<TvNavRail>(find.byType(TvNavRail));
        expect(rail.destinations.map((d) => d.label), contains('NSFW'));
        final nsfwPos = rail.destinations.indexWhere((d) => d.label == 'NSFW');
        rail.onDestinationSelected(nsfwPos);
        await tester.pumpAndSettle();
        stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.nsfwIndex);
      },
    );

    testWidgets(
      'Command Palette and OfficialPluginsHubCard jump directly to NSFW tab when enabled',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _NsfwFeatureFakeCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fake),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Command Palette hides NSFW when disabled
        int? jumpedTab;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: CommandPaletteDialog(
                onNavigateTab: (idx) => jumpedTab = idx,
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('NSFW'), findsNothing);

        // Enable NSFW -> Command Palette exposes NSFW quick action
        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .setEnabled(
              true,
              disclaimerAcceptedVersion: kOfficialNsfwDisclaimerVersion,
            );
        await tester.pumpAndSettle();
        expect(find.text('NSFW'), findsOneWidget);
        await tester.tap(find.text('NSFW'));
        await tester.pumpAndSettle();
        expect(jumpedTab, FiraNavDestination.nsfwIndex);

        // Inside FiraAppShell -> opening PluginsPage shows "Open NSFW Tab" CTA
        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: container),
        );
        await tester.pumpAndSettle();

        final navigator = Navigator.of(
          tester.element(find.byType(FiraGlassSidebar)),
        );
        navigator.push(
          MaterialPageRoute<void>(builder: (_) => const PluginsPage()),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sidebar Tab On'), findsOneWidget);
        final goTabBtn = find.byKey(const Key('official_plugin_nsfw_go_tab_btn'));
        expect(goTabBtn, findsOneWidget);
        await tester.tap(goTabBtn);
        await tester.pumpAndSettle();

        // PluginsPage popped and FiraAppShell switched directly to NSFW tab
        expect(find.byType(PluginsPage), findsNothing);
        final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.nsfwIndex);
      },
    );
  });

  group('Isolated Online NSFW Store & Kazumi Rule Isolation', () {
    test(
      'NsfwOnlineLocalStore persists strictly in fira_nsfw_online and never leaks into fira_kazumi',
      () async {
        final tmp = Directory.systemTemp.createTempSync('fira_nsfw_iso_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        final nsfwStore = NsfwOnlineLocalStore(overrideDir: tmp);
        final animeStore = KazumiLocalStore(overrideDir: tmp);

        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(nsfwStore),
            kazumiStoreProvider.overrideWithValue(animeStore),
          ],
        );
        addTearDown(container.dispose);

        // Import Base64-encoded Kazumi-compatible NSFW rule
        final b64 = 'kazumi://${encodeKazumiRuleBase64(_sampleNsfwRuleA)}';
        final count = await container
            .read(nsfwOnlineRulesProvider.notifier)
            .importFromJsonString(b64);
        expect(count, 1);
        expect(container.read(nsfwOnlineRulesProvider).length, 1);
        expect(container.read(kazumiRulesProvider), isEmpty);

        // Record online NSFW favorite & history -> never leaks to anime history
        await container
            .read(nsfwOnlineHistoryProvider.notifier)
            .upsertWatchProgress(
              ruleName: _sampleNsfwRuleA.name,
              title: 'Private Demo Title',
              detailUrl: 'https://alpha.example.invalid/v/1',
              roadIndex: 0,
              episodeIndex: 0,
              episodeName: 'Part 1',
              positionMs: 12000,
            );
        await container
            .read(nsfwOnlineHistoryProvider.notifier)
            .toggleFavorite(
              ruleName: _sampleNsfwRuleA.name,
              title: 'Private Demo Title',
              detailUrl: 'https://alpha.example.invalid/v/1',
            );

        expect(container.read(nsfwOnlineHistoryProvider).length, 1);
        expect(container.read(kazumiHistoryProvider), isEmpty);

        // Verify disk isolation
        expect(
          File(
            '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}nsfw_rules.json',
          ).existsSync(),
          isTrue,
        );
        expect(
          File(
            '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}nsfw_history.json',
          ).existsSync(),
          isTrue,
        );
        expect(
          File(
            '${tmp.path}${Platform.pathSeparator}fira_kazumi${Platform.pathSeparator}rules.json',
          ).existsSync(),
          isFalse,
        );
        expect(
          File(
            '${tmp.path}${Platform.pathSeparator}fira_kazumi${Platform.pathSeparator}history.json',
          ).existsSync(),
          isFalse,
        );

        // Reload in a fresh store instance
        final reloadedRules = await nsfwStore.loadRules();
        final reloadedHistory = await nsfwStore.loadHistory();
        expect(reloadedRules.map((r) => r.name), ['AlphaSource']);
        expect(reloadedHistory.first.isFavorite, isTrue);
        expect(reloadedHistory.first.lastEpisodeName, 'Part 1');
      },
    );
  });

  group('Online NSFW Hub UI, Rules Sheet, Live Search, Blur & Detail Page', () {
    testWidgets(
      'embedded hub unlocks into Online NSFW, imports rules, searches multi-source with blur toggle, opens detail page with roads & isolated favorites',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeCore = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: false,
            blurThumbnails: true,
          );

        final fakeEngine = KazumiRuleEngine(
          fetcher: (url, {usePost = false, headers = const {}}) async {
            if (url.contains('alpha.example.invalid/search')) {
              return '''
                <div class="card">
                  <a class="title" href="/video/abc-123">ABC-123 Midnight Cut</a>
                </div>
              ''';
            }
            if (url.contains('beta.example.invalid/search')) {
              return '<html><body></body></html>';
            }
            if (url.contains('alpha.example.invalid/video/abc-123')) {
              return '''
                <ul class="road">
                  <li><a href="/play/abc-123-1">HD Stream 1</a></li>
                  <li><a href="/play/abc-123-2">HD Stream 2</a></li>
                </ul>
                <ul class="road">
                  <li><a href="/play/abc-123-backup">Backup Stream</a></li>
                </ul>
              ''';
            }
            return '<html></html>';
          },
        );

        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwOnlineEngineProvider.overrideWithValue(fakeEngine),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const NsfwVaultPage(embeddedInShell: true),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        // Starts locked with no back button in embedded mode
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_back_btn')), findsNothing);

        // Unlock -> lands directly on Online NSFW mode (zero local vault calls yet)
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_hub_mode_switcher')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_online_panel')), findsOneWidget);
        expect(
          find.byKey(const Key('nsfw_online_empty_rules_view')),
          findsOneWidget,
        );
        expect(fakeCore.listNsfwMediaCalls, 0);

        // Open NSFW Rules Sheet & import 2 rules via Paste JSON
        await tester.tap(find.byKey(const Key('nsfw_online_manage_rules_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_rules_sheet')), findsOneWidget);

        await tester.tap(find.byKey(const Key('nsfw_rules_paste_json_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('nsfw_rule_dialog_input')),
          jsonEncode([_sampleNsfwRuleA.toJson(), _sampleNsfwRuleB.toJson()]),
        );
        await tester.tap(find.byKey(const Key('nsfw_rule_dialog_confirm_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('nsfw_rule_card_AlphaSource')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('nsfw_rule_card_BetaSource')),
          findsOneWidget,
        );
        expect(container.read(kazumiRulesProvider), isEmpty);

        // Close sheet and run multi-source search
        await tester.tap(find.byKey(const Key('nsfw_rules_sheet_close_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('nsfw_online_search_input')),
          'ABC-123',
        );
        await tester.tap(find.byKey(const Key('nsfw_online_search_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('nsfw_online_result_AlphaSource_0')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('nsfw_online_result_AlphaSource_0')),
            matching: find.text('ABC-123 Midnight Cut'),
          ),
          findsAtLeastNWidgets(1),
        );
        // BetaSource returned 0 hits -> neatly collapsed in unavailable bar
        expect(find.textContaining('1 empty or blocked'), findsOneWidget);

        // Discreet blur is respected on online result cards by default
        final blurKey = Key(
          'nsfw_online_card_blur_AlphaSource_${'https://alpha.example.invalid/video/abc-123'.hashCode}',
        );
        final blurred = tester.widget<ImageFiltered>(find.byKey(blurKey));
        expect(
          blurred.imageFilter,
          ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        );

        // Toggle discreet blur OFF -> online result card blur removes cleanly
        await tester.tap(find.byKey(const Key('nsfw_vault_blur_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(blurKey), findsNothing);

        // Tap result -> opens NsfwOnlineDetailPage with 2 roads
        await tester.tap(
          find.byKey(const Key('nsfw_online_result_AlphaSource_0')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('nsfw_online_detail_page')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('nsfw_road_chip_0')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_road_chip_1')), findsOneWidget);
        expect(find.text('HD Stream 1'), findsOneWidget);

        // Switch to Road 2
        await tester.tap(find.byKey(const Key('nsfw_road_chip_1')));
        await tester.pumpAndSettle();
        expect(find.text('Backup Stream'), findsOneWidget);

        // Bookmark favorite -> saved exclusively to nsfwOnlineHistoryProvider
        await tester.tap(find.byKey(const Key('nsfw_detail_favorite_btn')));
        await tester.pumpAndSettle();
        expect(container.read(nsfwOnlineHistoryProvider).length, 1);
        expect(container.read(nsfwOnlineHistoryProvider).first.isFavorite, isTrue);
        expect(container.read(kazumiHistoryProvider), isEmpty);

        // Locking the NSFW vault session auto-pops NsfwOnlineDetailPage!
        container.read(nsfwVaultUnlockedProvider.notifier).lock();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_online_detail_page')), findsNothing);
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);

        // Unlock again and switch to Private Vault tab -> loads local vault lazily
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_hub_tab_vault')));
        await tester.pumpAndSettle();
        expect(fakeCore.listNsfwMediaCalls, 1);
      },
    );

    testWidgets(
      'compact mobile 360x780 unlocked NsfwOnlinePanel renders search bar, wrapped sub-tabs + Clear History, and floating-nav bottom clearance with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeCore = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: false,
            blurThumbnails: true,
          );
        final fakeEngine = KazumiRuleEngine(
          fetcher: (url, {usePost = false, headers = const {}}) async {
            if (url.contains('alpha.example.invalid/search')) {
              return '''
                <div class="card">
                  <a class="title" href="/video/compact-1">COMPACT-001 Mobile Result</a>
                </div>
              ''';
            }
            return '<html></html>';
          },
        );

        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwOnlineEngineProvider.overrideWithValue(fakeEngine),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(nsfwOnlineRulesProvider.notifier)
            .importFromJsonString(jsonEncode(_sampleNsfwRuleA.toJson()));
        await container
            .read(nsfwOnlineHistoryProvider.notifier)
            .upsertWatchProgress(
              ruleName: _sampleNsfwRuleA.name,
              title: 'Watched Mobile Entry',
              detailUrl: 'https://alpha.example.invalid/v/99',
              roadIndex: 0,
              episodeIndex: 0,
              episodeName: 'EP 1',
            );

        await tester.pumpWidget(
          _wrapApp(
            const NsfwVaultPage(embeddedInShell: true),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.mobile,
          ),
        );
        await tester.pumpAndSettle();

        // Unlock into Online NSFW on 360x780 compact viewport
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Search field keeps ample usable width (not squeezed by Manage Rules button)
        final searchFieldRect = tester.getRect(
          find.byKey(const Key('nsfw_online_search_input')),
        );
        expect(searchFieldRect.width, greaterThanOrEqualTo(180));
        expect(
          find.byKey(const Key('nsfw_online_manage_rules_btn')),
          findsOneWidget,
        );

        // Switch to History sub-tab where Favorites + History + Clear History all appear
        await tester.tap(find.byKey(const Key('nsfw_online_subtab_history')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('nsfw_online_clear_history_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Verify floating-nav bottom clearance padding on embedded compact ListView
        final historyList = tester.widget<ListView>(
          find.byKey(const Key('nsfw_online_history_list')),
        );
        final historyPadding = historyList.padding as EdgeInsets;
        expect(
          historyPadding.bottom,
          greaterThanOrEqualTo(FiraSizes.floatingNavHeight + FiraSpacing.xl),
        );

        // Run search on 360x780 -> zero overflow + proper bottom clearance
        await tester.enterText(
          find.byKey(const Key('nsfw_online_search_input')),
          'COMPACT',
        );
        await tester.tap(find.byKey(const Key('nsfw_online_search_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('nsfw_online_result_AlphaSource_0')),
          findsOneWidget,
        );
        final resultsList = tester.widget<ListView>(
          find.byKey(const Key('nsfw_online_search_results')),
        );
        final resultsPadding = resultsList.padding as EdgeInsets;
        expect(
          resultsPadding.bottom,
          greaterThanOrEqualTo(FiraSizes.floatingNavHeight + FiraSpacing.xl),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
