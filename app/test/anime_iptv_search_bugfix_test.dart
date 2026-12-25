import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_xpath.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSearchAndPluginCore extends FiraCoreService {
  List<FiraMediaItem> searchResults = const [];
  List<FiraPluginInfo> plugins = const [];
  bool throwOnToggle = false;
  int searchCalls = 0;

  @override
  Future<List<FiraMediaItem>> searchMedia(String query, {int limit = 50}) async {
    searchCalls++;
    final q = query.trim().toLowerCase();
    return searchResults
        .where((i) => i.title.toLowerCase().contains(q))
        .take(limit)
        .toList();
  }

  @override
  Future<List<FiraPluginInfo>> pluginList() async => plugins;

  @override
  Future<FiraPluginInfo> pluginSetEnabled(String pluginId, bool enabled) async {
    if (throwOnToggle) {
      throw StateError('Corrupted plugin manifest');
    }
    return plugins.first;
  }
}

Widget _wrapApp(
  Widget child, {
  ProviderContainer? container,
  Locale locale = const Locale('en'),
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(child: app);
}

void main() {
  group('Kazumi XPath & Real Predidit/KazumiRules Compatibility', () {
    test('relative leading // on card elements matches ONLY within card, not whole document', () {
      const ruleJson = '''
      {
        "api": "1",
        "type": "anime",
        "name": "RealKazumiPattern",
        "version": "1.2",
        "muliSources": 1,
        "useWebview": "false",
        "useNativePlayer": true,
        "baseURL": "https://site.example.invalid",
        "searchURL": "https://site.example.invalid/search/@keyword",
        "searchList": "//div[@class='module-search-item']",
        "searchName": "//div[@class='video-info-header']/h3/a",
        "searchResult": "//div[@class='video-info-header']/h3/a",
        "chapterRoads": "//div[@class='scroll-content']",
        "chapterResult": "//a"
      }
      ''';
      final rule = KazumiRuleModel.fromJson(
        jsonDecode(ruleJson) as Map<String, dynamic>,
      );
      expect(rule.multiSources, isTrue);
      expect(rule.useWebview, isFalse);

      // Notice HTML5 void tags (<img ...>, <br>, <meta>, <input>) without `/`
      // and unclosed <li>/<p> siblings!
      const html = '''
      <!doctype html>
      <html>
        <head><meta charset="utf-8"><link rel="stylesheet" href="/a.css"></head>
        <body>
          <input name="q" value="test">
          <div class="module-search-item">
            <img data-original="/img/a.jpg" alt="A"><br>
            <div class="video-info-header">
              <h3><a href="/vod/101.html">葬送的芙莉莲 &mdash; 第一季</a></h3>
              <p>简介未闭合
              <p>第二段
            </div>
          </div>
          <div class="module-search-item">
            <img src="/img/b.jpg" alt="B">
            <div class="video-info-header">
              <h3><a href="/vod/202.html">迷宫饭</a></h3>
            </div>
          </div>
        </body>
      </html>
      ''';

      final items = KazumiRuleEngine().parseSearchResults(rule, html);
      expect(items.length, 2);
      expect(items[0].title, '葬送的芙莉莲 — 第一季');
      expect(items[0].detailUrl, 'https://site.example.invalid/vod/101.html');
      expect(items[0].coverUrl, 'https://site.example.invalid/img/a.jpg');
      expect(items[1].title, '迷宫饭');
      expect(items[1].detailUrl, 'https://site.example.invalid/vod/202.html');
      expect(items[1].coverUrl, 'https://site.example.invalid/img/b.jpg');
    });

    test('HTML5 implied end tags keep unclosed <li> siblings flat and //div[2] scopes per parent', () {
      const html = '''
      <html><body>
        <ul class="list">
          <li><div><a href="/a1">First</a></div><div><a href="/a2">First-2</a></div>
          <li><div><a href="/b1">Second</a></div><div><a href="/b2">Second-2</a></div>
        </ul>
      </body></html>
      ''';
      final doc = parseKazumiHtml(html);
      final lis = evaluateKazumiXPathNodes(doc, '//ul[@class="list"]/li');
      expect(lis.length, 2);

      // //div[2]/a on each li selects the 2nd div within THAT li (and globally matches both 2nd divs).
      final allSecond = evaluateKazumiXPathStrings(doc, '//div[2]/a');
      expect(allSecond, ['First-2', 'Second-2']);

      final card2Links = evaluateKazumiXPathLinks(lis[1], '//div[2]/a');
      expect(card2Links, ['/b2']);
    });

    test('parseKazumiRulesJson strips UTF-8 BOM and handles path @keyword percent-encoding', () async {
      String? capturedUrl;
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          capturedUrl = url;
          return '<html><body></body></html>';
        },
      );

      final rules = parseKazumiRulesJson(
        '\uFEFF{"api":"1","name":"BomRule","baseURL":"https://bom.example.invalid","searchURL":"https://bom.example.invalid/s/@keyword","searchList":"//li","searchName":".//a","searchResult":".//a","chapterRoads":"//ul","chapterResult":".//a"}',
      );
      expect(rules.length, 1);

      await engine.search(rules.first, 'Spy x Family');
      // Path segment uses %20 instead of + so path-based searchURLs work on real sites.
      expect(
        capturedUrl,
        'https://bom.example.invalid/s/Spy%20x%20Family',
      );
    });
  });

  group('IPTV BOM, Attributes, Deduplication, Broken Logo & EPG Error Resilience', () {
    test('handles UTF-8 BOM, CRLF, single/unquoted attrs, missing comma & missing group', () {
      const raw =
          '\uFEFF#EXTM3U url-tvg=\'https://epg.example.invalid/g.xml\'\r\n'
          '#EXTINF:-1 tvg-id=ch1 tvg-logo="https://logo.example.invalid/broken.png" tvg-name=\'Fallback Name\'\r\n'
          'https://live.example.invalid/s1.m3u8\r\n'
          '#EXTINF:-1 group-title="News",Evening News\r\n'
          'https://live.example.invalid/s2.m3u8\r\n';

      final parsed = parseIptvM3u(raw, playlistId: 'p1');
      expect(parsed.discoveredEpgUrl, 'https://epg.example.invalid/g.xml');
      expect(parsed.channels.length, 2);
      expect(parsed.channels[0].name, 'Fallback Name');
      expect(parsed.channels[0].group, 'General');
      expect(parsed.channels[0].tvgId, 'ch1');
      expect(
        parsed.channels[0].tvgLogo,
        'https://logo.example.invalid/broken.png',
      );
      expect(parsed.channels[1].name, 'Evening News');
      expect(parsed.channels[1].group, 'News');
    });

    test('re-importing same M3U URL replaces playlist in-place without duplicating channels', () async {
      final container = ProviderContainer(
        overrides: [
          iptvStoreProvider.overrideWithValue(
            const IptvStore(memoryOnly: true),
          ),
          iptvHttpFetcherProvider.overrideWithValue((
            url, {
            Map<String, String> headers = const {},
          }) async {
            if (url.endsWith('.xml')) {
              throw Exception('EPG server unreachable');
            }
            return '#EXTM3U url-tvg="https://epg.example.invalid/dead.xml"\n'
                '#EXTINF:-1 group-title="Public",Channel A\n'
                'https://live.example.invalid/a.m3u8\n';
          }),
        ],
      );
      addTearDown(container.dispose);

      await container.read(iptvStateProvider.notifier).importM3uUrl(
        name: 'FTA',
        url: 'https://list.example.invalid/fta.m3u',
      );
      await container.read(iptvStateProvider.notifier).importM3uUrl(
        name: 'FTA',
        url: 'https://list.example.invalid/fta.m3u',
      );

      final st = container.read(iptvStateProvider);
      expect(st.playlists.length, 1);
      expect(st.allChannels.length, 1);

      // Dead EPG refresh does NOT throw and records epgError cleanly.
      final count = await container
          .read(iptvStateProvider.notifier)
          .refreshEpg();
      expect(count, 0);
      expect(
        container.read(iptvStateProvider).epgError,
        contains('epg.example.invalid'),
      );
    });

    testWidgets('IptvPage renders channel with broken tvg-logo safely via errorBuilder fallback', (
      tester,
    ) async {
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

      await container.read(iptvStateProvider.notifier).importM3uText(
        name: 'Logo Test',
        autoFetchEpg: false,
        content: '#EXTM3U\n'
            '#EXTINF:-1 tvg-chno="88" tvg-logo="https://broken.example.invalid/404.png" group-title="HD",Broken Logo TV\n'
            'https://live.example.invalid/88.m3u8\n',
      );

      await tester.pumpWidget(
        _wrapApp(
          const IptvPage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Broken Logo TV'), findsOneWidget);
      // Fallback channel number '88' is rendered cleanly when network image fails.
      expect(find.text('88'), findsOneWidget);
    });
  });

  group('Search Refresh & Plugins Resilience', () {
    testWidgets('SearchPage automatically re-queries after NAS scan bumps libraryRefreshTickProvider', (
      tester,
    ) async {
      final fakeCore = _FakeSearchAndPluginCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fakeCore)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrapApp(const SearchPage(), container: container));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '芙莉莲');
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pumpAndSettle();
      expect(find.text('葬送的芙莉莲'), findsNothing);

      // Simulate NAS scan completing and populating library + bumping refresh tick.
      fakeCore.searchResults = const [
        FiraMediaItem(
          id: 42,
          uid: 'nas:frieren',
          kind: 'series',
          title: '葬送的芙莉莲',
          durationMs: 0,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 28,
        ),
      ];
      container.read(libraryRefreshTickProvider.notifier).bump();
      await tester.pumpAndSettle();

      expect(find.text('葬送的芙莉莲'), findsAtLeastNWidgets(1));
      expect(fakeCore.searchCalls, 2);
    });

    testWidgets('PluginsPage handles corrupted plugin errors & toggle exceptions without throwing', (
      tester,
    ) async {
      final fakeCore = _FakeSearchAndPluginCore()
        ..throwOnToggle = true
        ..plugins = const [
          FiraPluginInfo(
            id: 'broken.plugin',
            name: 'Broken Manifest Plugin',
            version: '0.0.1',
            runtime: 'rule',
            author: 'test',
            kinds: [],
            capabilities: [],
            domains: [],
            enabled: true,
            verified: false,
            installedAt: 0,
            loadError: 'Invalid JSON manifest at line 3',
          ),
        ];

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fakeCore)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(const PluginsPage(), container: container),
      );
      await tester.pumpAndSettle();

      expect(find.text('Broken Manifest Plugin v0.0.1'), findsOneWidget);
      expect(find.text('Invalid JSON manifest at line 3'), findsOneWidget);

      final brokenSwitch = find.byKey(
        const Key('plugin_item_switch_broken.plugin'),
      );
      await tester.ensureVisible(brokenSwitch);
      await tester.tap(brokenSwitch);
      await tester.pumpAndSettle();

      // Exception caught cleanly and surfaced via SnackBar instead of crashing.
      expect(find.textContaining('Corrupted plugin manifest'), findsOneWidget);
    });
  });
}
