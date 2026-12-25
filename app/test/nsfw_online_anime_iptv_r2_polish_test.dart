import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_preview_card.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_rules_sheet.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/library/nsfw_vault_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_detail_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_rules_sheet.dart';
import 'package:fira_player/src/features/plugins/official_plugins_hub_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _R2FakeCore extends FiraCoreService with FiraNsfwBridgeHooks {
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig(
    enabled: true,
    hasVaultPin: false,
    blurThumbnails: true,
  );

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
  ) async => const [];

  @override
  Future<FiraNsfwFacets> onListNsfwFacets() async => const FiraNsfwFacets();
}

const KazumiRuleModel _ruleFast = KazumiRuleModel(
  api: '1',
  type: 'nsfw',
  name: 'FastVaultSource',
  version: '2.1',
  useWebview: false,
  adBlocker: true,
  baseURL: 'https://fast.example.invalid',
  searchURL: 'https://fast.example.invalid/search?q=@keyword',
  searchList: '//div[@class="card"]',
  searchName: './/a[@class="title"]',
  searchResult: './/a[@class="title"]/@href',
  chapterRoads: '//ul[@class="road"]',
  chapterResult: './/a',
);

const KazumiRuleModel _ruleEmpty = KazumiRuleModel(
  api: '1',
  type: 'nsfw',
  name: 'SlowMirror',
  version: '1.0',
  useWebview: true,
  baseURL: 'https://mirror.example.invalid',
  searchURL: 'https://mirror.example.invalid/search?q=@keyword',
  searchList: '//div[@class="card"]',
  searchName: './/a[@class="title"]',
  searchResult: './/a[@class="title"]/@href',
  chapterRoads: '//ul[@class="road"]',
  chapterResult: './/a',
);

const KazumiRuleModel _animeRule = KazumiRuleModel(
  api: '1',
  type: 'anime',
  name: 'SakuraHD',
  version: '1.4',
  useWebview: false,
  baseURL: 'https://anime.example.invalid',
  searchURL: 'https://anime.example.invalid/search?q=@keyword',
  searchList: '//li',
  searchName: './/a/text()',
  searchResult: './/a/@href',
  chapterRoads: '//div[@class="road"]',
  chapterResult: './/a',
);

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  GlobalKey? boundaryKey,
  Locale locale = const Locale('en'),
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
  return UncontrolledProviderScope(
    container: container,
    child: boundaryKey != null
        ? RepaintBoundary(key: boundaryKey, child: app)
        : app,
  );
}

Future<void> _maybeSaveScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$filename');
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
  });
}

void main() {
  group('Isolated NSFW Search History Persistence & Clearing', () {
    test(
      'persists strictly inside fira_nsfw_online/nsfw_search_history.json and clears cleanly',
      () async {
        final tmp = Directory.systemTemp.createTempSync('fira_nsfw_sh_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        final store = NsfwOnlineLocalStore(overrideDir: tmp);
        final container = ProviderContainer(
          overrides: [nsfwOnlineStoreProvider.overrideWithValue(store)],
        );
        addTearDown(container.dispose);

        final notifier = container.read(
          nsfwOnlineSearchHistoryProvider.notifier,
        );
        await notifier.recordQuery('ABC-123');
        await notifier.recordQuery('XYZ-789');
        await notifier.recordQuery('abc-123'); // case-insensitive dedupe

        expect(container.read(nsfwOnlineSearchHistoryProvider), [
          'abc-123',
          'XYZ-789',
        ]);

        final histFile = File(
          '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}nsfw_search_history.json',
        );
        expect(histFile.existsSync(), isTrue);
        expect(
          Directory('${tmp.path}${Platform.pathSeparator}fira_kazumi')
              .existsSync(),
          isFalse,
        );

        // Reload in fresh container verifies disk persistence.
        final reloaded = await store.loadSearchHistory();
        expect(reloaded, ['abc-123', 'XYZ-789']);

        // Clear removes file and empties state.
        await notifier.clearAll();
        expect(container.read(nsfwOnlineSearchHistoryProvider), isEmpty);
        expect(histFile.existsSync(), isFalse);
      },
    );

    testWidgets(
      'NsfwOnlinePanel renders clickable history chips, latency badges & 1-tap clear at desktop and compact mobile',
      (tester) async {
        final fakeCore = _R2FakeCore();
        final fakeEngine = KazumiRuleEngine(
          fetcher: (url, {usePost = false, headers = const {}}) async {
            if (url.contains('fast.example.invalid/search')) {
              return '''
                <div class="card"><a class="title" href="/v/1">STAR-001 Director Cut</a></div>
                <div class="card"><a class="title" href="/v/2">STAR-002 Encore</a></div>
              ''';
            }
            return '<html><body></body></html>';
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
            .importFromJsonString(
              jsonEncode([_ruleFast.toJson(), _ruleEmpty.toJson()]),
            );
        await container
            .read(nsfwOnlineSearchHistoryProvider.notifier)
            .recordQuery('PREV-900');

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            const NsfwVaultPage(embeddedInShell: true),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        // History chip is visible before searching; tapping it executes search.
        expect(find.byKey(const Key('nsfw_search_history_bar')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_search_history_chip_0')), findsOneWidget);
        expect(find.text('PREV-900'), findsOneWidget);

        await tester.tap(find.byKey(const Key('nsfw_search_history_chip_0')));
        await tester.pumpAndSettle();

        // Verify live latency + hit badge pill rendered on hit group.
        final latencyBadge = find.byKey(
          const Key('nsfw_latency_badge_FastVaultSource'),
        );
        expect(latencyBadge, findsOneWidget);
        expect(
          find.descendant(of: latencyBadge, matching: find.textContaining('ms · 2')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'nsfw_online_hub_desktop.png',
        );

        // Verify zero overflow on compact mobile 390x844 as well.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'nsfw_online_hub_mobile.png',
        );

        // 1-tap clear removes search history bar cleanly.
        await tester.tap(find.byKey(const Key('nsfw_search_history_clear_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_search_history_bar')), findsNothing);
        expect(container.read(nsfwOnlineSearchHistoryProvider), isEmpty);
      },
    );

    testWidgets(
      'OfficialPluginsHubCard clears isolated search history when NSFW plugin is disabled',
      (tester) async {
        final fakeCore = _R2FakeCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .refresh();
        await container
            .read(nsfwOnlineSearchHistoryProvider.notifier)
            .recordQuery('SECRET-42');
        expect(container.read(nsfwOnlineSearchHistoryProvider), ['SECRET-42']);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(
              body: SingleChildScrollView(
                child: OfficialPluginsHubCard(channel: 'open_source'),
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('official_plugin_nsfw_switch')));
        await tester.pumpAndSettle();

        expect(container.read(nsfwOnlineSearchHistoryProvider), isEmpty);
      },
    );
  });

  group('1-Tap Clipboard Rule Import + Live JSON Preview', () {
    test('parseKazumiRulePreview parses valid JSON, Base64, and reports errors cleanly', () {
      expect(parseKazumiRulePreview('   ').isEmpty, isTrue);

      final valid = parseKazumiRulePreview(jsonEncode(_ruleFast.toJson()));
      expect(valid.isValid, isTrue);
      expect(valid.rules.single.name, 'FastVaultSource');

      final b64 = parseKazumiRulePreview(
        'kazumi://${encodeKazumiRuleBase64(_animeRule)}',
      );
      expect(b64.isValid, isTrue);
      expect(b64.rules.single.name, 'SakuraHD');

      final invalid = parseKazumiRulePreview('{"name": "Broken"}');
      expect(invalid.isValid, isFalse);
      expect(invalid.error, isNotEmpty);
    });

    testWidgets(
      'NsfwRulesSheet 1-tap clipboard button shows parsed preview card and imports cleanly',
      (tester) async {
        final clipPayload = jsonEncode(_ruleFast.toJson());
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.getData') {
                return <String, dynamic>{'text': clipPayload};
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(body: NsfwRulesSheet()),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('nsfw_rules_clipboard_quick_btn')),
        );
        await tester.pumpAndSettle();

        // Live preview card shows rule name, baseURL, capability flags & valid state!
        expect(find.byKey(const Key('rule_preview_valid_card')), findsOneWidget);
        expect(find.text('FastVaultSource'), findsOneWidget);
        expect(find.text('https://fast.example.invalid'), findsOneWidget);
        expect(find.text('Search: XPath'), findsOneWidget);
        expect(find.text('Chapters: XPath'), findsOneWidget);
        expect(find.text('Sniffer: Direct'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'rule_import_preview_dialog.png',
        );

        await tester.tap(find.byKey(const Key('nsfw_rule_dialog_confirm_btn')));
        await tester.pumpAndSettle();

        expect(container.read(nsfwOnlineRulesProvider).length, 1);
        expect(
          container.read(nsfwOnlineRulesProvider).first.name,
          'FastVaultSource',
        );

        // Invalid JSON disables import confirmation and shows error preview card.
        await tester.tap(find.byKey(const Key('nsfw_rules_paste_json_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('nsfw_rule_dialog_input')),
          '{"broken": true}',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('rule_preview_error_card')), findsOneWidget);
        final confirmBtn = tester.widget<FilledButton>(
          find.byKey(const Key('nsfw_rule_dialog_confirm_btn')),
        );
        expect(confirmBtn.onPressed, isNull);
      },
    );

    testWidgets(
      'KazumiRulesSheet supports 1-tap clipboard paste with parsed preview badge',
      (tester) async {
        final clipPayload = jsonEncode(_animeRule.toJson());
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.getData') {
                return <String, dynamic>{'text': clipPayload};
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final container = ProviderContainer(
          overrides: [
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            communitySourcesStoreProvider.overrideWithValue(
              const CommunitySourcesStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: KazumiRulesSheet()), container: container),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('kazumi_rules_clipboard_quick_btn')),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('rule_preview_valid_card')), findsOneWidget);
        expect(find.text('SakuraHD'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const Key('kazumi_rule_dialog_confirm_btn')),
        );
        await tester.pumpAndSettle();

        expect(container.read(kazumiRulesProvider).length, 1);
        expect(container.read(kazumiRulesProvider).first.name, 'SakuraHD');
      },
    );
  });

  group('NSFW Episode Navigation & Shift+L Panic-Lock Hotkey', () {
    testWidgets(
      'NsfwOnlineDetailPage shows Prev / Resume / Next episode buttons with proper bounds',
      (tester) async {
        final fakeEngine = KazumiRuleEngine(
          fetcher: (url, {usePost = false, headers = const {}}) async {
            return '''
              <ul class="road">
                <li><a href="/ep/1">EP 01</a></li>
                <li><a href="/ep/2">EP 02</a></li>
                <li><a href="/ep/3">EP 03</a></li>
              </ul>
            ''';
          },
        );
        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwOnlineEngineProvider.overrideWithValue(fakeEngine),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(nsfwOnlineHistoryProvider.notifier)
            .upsertWatchProgress(
              ruleName: _ruleFast.name,
              title: 'Multi-Ep Title',
              detailUrl: 'https://fast.example.invalid/v/multi',
              roadIndex: 0,
              episodeIndex: 1,
              episodeName: 'EP 02',
            );

        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const NsfwOnlineDetailPage(
              rule: _ruleFast,
              item: KazumiSearchItem(
                ruleName: 'FastVaultSource',
                title: 'Multi-Ep Title',
                detailUrl: 'https://fast.example.invalid/v/multi',
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('nsfw_detail_episode_nav_bar')),
          findsOneWidget,
        );
        final prevBtn = tester.widget<OutlinedButton>(
          find.byKey(const Key('nsfw_detail_prev_ep_btn')),
        );
        final nextBtn = tester.widget<OutlinedButton>(
          find.byKey(const Key('nsfw_detail_next_ep_btn')),
        );
        expect(prevBtn.onPressed, isNotNull);
        expect(nextBtn.onPressed, isNotNull);
        expect(find.text('Resume: EP 02'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'NsfwVaultPage Shift+L hotkey instantly locks vault when not editing text',
      (tester) async {
        final fakeCore = _R2FakeCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const NsfwVaultPage(embeddedInShell: true),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_online_panel')), findsOneWidget);

        // Typing Shift+L while focused inside search TextField must NOT panic-lock.
        await tester.tap(find.byKey(const Key('nsfw_online_search_input')));
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_online_panel')), findsOneWidget);

        // Unfocus text field -> Shift+L immediately panic-locks the vault!
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(container.read(nsfwVaultUnlockedProvider), isFalse);
      },
    );
  });

  group('Online Anime Live Search Latency Badge & IPTV Favorites + EPG Progress', () {
    testWidgets(
      'OnlineAnimePage displays latency pill on live search groups with zero overflow on desktop & mobile',
      (tester) async {
        final engine = KazumiRuleEngine(
          fetcher: (url, {usePost = false, headers = const {}}) async {
            return '<html><body><li><a href="/a/1">Frieren S2</a></li></body></html>';
          },
        );
        final container = ProviderContainer(
          overrides: [
            kazumiEngineProvider.overrideWithValue(engine),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            communitySourcesStoreProvider.overrideWithValue(
              const CommunitySourcesStore(memoryOnly: true),
            ),
            bangumiCalendarProvider.overrideWith((_) async => const []),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(kazumiRulesProvider.notifier)
            .importFromJsonString(jsonEncode(_animeRule.toJson()));

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(
              body: OnlineAnimePage(autoPromptCommunitySources: false),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, 'Frieren');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        final badge = find.byKey(const Key('anime_latency_badge_SakuraHD'));
        expect(badge, findsOneWidget);
        expect(
          find.descendant(of: badge, matching: find.textContaining('ms · 1')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'IptvStore persists favoriteChannelIds to local disk and reloads cleanly',
      () async {
        final tmp = Directory.systemTemp.createTempSync('fira_iptv_fav_disk_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        final store = IptvStore(directoryProvider: () async => tmp);
        final container = ProviderContainer(
          overrides: [iptvStoreProvider.overrideWithValue(store)],
        );
        addTearDown(container.dispose);

        final rec = await container
            .read(iptvStateProvider.notifier)
            .importM3uText(
              name: 'Disk Fav Test',
              autoFetchEpg: false,
              content: '''
#EXTM3U
#EXTINF:-1 tvg-id="ch.news" group-title="News",Global News 4K
https://live.example.invalid/news.m3u8
#EXTINF:-1 tvg-id="ch.doc" group-title="Docs",Planet Docs HD
https://live.example.invalid/docs.m3u8
''',
            );
        await container
            .read(iptvStateProvider.notifier)
            .toggleFavorite(rec.channels[0].id);
        await container
            .read(iptvStateProvider.notifier)
            .toggleFavorite(rec.channels[1].id);

        final (loadedPlaylists, loadedFavs) = await store.load();
        expect(loadedPlaylists.length, 1);
        expect(
          loadedFavs,
          containsAll([rec.channels[0].id, rec.channels[1].id]),
        );
      },
    );

    testWidgets(
      'IptvPage toggles heart favorites, filters via group-bar Favorites chip & shows EPG elapsed percentage on desktop & mobile',
      (tester) async {
        final fixedNow = DateTime.utc(2026, 5, 1, 12, 30);

        final container = ProviderContainer(
          overrides: [
            iptvStoreProvider.overrideWithValue(
              const IptvStore(memoryOnly: true),
            ),
            communitySourcesStoreProvider.overrideWithValue(
              const CommunitySourcesStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        final rec = await container
            .read(iptvStateProvider.notifier)
            .importM3uText(
              name: 'Cinema IPTV',
              autoFetchEpg: false,
              content: '''
#EXTM3U
#EXTINF:-1 tvg-id="ch.news" tvg-chno="01" group-title="News",Global News 4K
https://live.example.invalid/news.m3u8
#EXTINF:-1 tvg-id="ch.doc" tvg-chno="02" group-title="Docs",Planet Docs HD
https://live.example.invalid/docs.m3u8
#EXTINF:-1 tvg-id="ch.sports" tvg-chno="03" group-title="Sports",Arena Sports
https://live.example.invalid/sports.m3u8
''',
            );

        container.read(iptvStateProvider.notifier).loadEpgXml('''
<tv>
  <programme start="20260501120000 +0000" stop="20260501130000 +0000" channel="ch.news">
    <title>Midday World Report</title>
  </programme>
  <programme start="20260501130000 +0000" stop="20260501140000 +0000" channel="ch.news">
    <title>Market Close</title>
  </programme>
  <programme start="20260501114500 +0000" stop="20260501124500 +0000" channel="ch.doc">
    <title>Deep Ocean Odyssey</title>
  </programme>
</tv>
''');

        final newsCh = rec.channels[0];
        final docsCh = rec.channels[1];

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: IptvPage(
                clock: () => fixedNow,
                autoPromptCommunitySources: false,
              ),
            ),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        // EPG progress bars and elapsed percentages render accurately (50% and 75%).
        expect(
          find.byKey(Key('iptv_epg_progress_${newsCh.id}')),
          findsOneWidget,
        );
        expect(find.byKey(Key('iptv_epg_percent_${newsCh.id}')), findsOneWidget);
        expect(find.text('50%'), findsOneWidget);
        expect(find.text('75%'), findsOneWidget);

        // Toggle favorite via heart icon on Global News 4K and Planet Docs HD.
        await tester.tap(find.byKey(Key('iptv_fav_btn_${newsCh.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('iptv_fav_btn_${docsCh.id}')));
        await tester.pumpAndSettle();

        // Group bar shows Favorites chip with count (2).
        final favChip = find.byKey(const Key('iptv_group_chip_favorites'));
        expect(favChip, findsOneWidget);
        expect(
          find.descendant(of: favChip, matching: find.textContaining('(2)')),
          findsOneWidget,
        );

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'iptv_favorites_epg_desktop.png',
        );

        // Tap Favorites chip -> filters down to only the 2 favorited channels.
        await tester.tap(favChip);
        await tester.pumpAndSettle();
        expect(find.text('Global News 4K'), findsOneWidget);
        expect(find.text('Planet Docs HD'), findsOneWidget);
        expect(find.text('Arena Sports'), findsNothing);

        // Compact mobile 390x844 renders cleanly with zero overflow.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'iptv_favorites_epg_mobile.png',
        );

        // Tapping All chip clears Favorites filter cleanly.
        await tester.tap(find.byKey(const Key('iptv_group_chip_all')));
        await tester.pumpAndSettle();
        expect(find.text('Arena Sports'), findsOneWidget);
      },
    );
  });
}
