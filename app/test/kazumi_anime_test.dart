import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_rules_sheet.dart';
import 'package:fira_player/src/features/anime/kazumi_xpath.dart';
import 'package:fira_player/src/features/anime/online_anime_detail_page.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _syntheticRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "FixtureAnimeSource",
  "version": "1.2",
  "muliSources": true,
  "useWebview": false,
  "useNativePlayer": true,
  "usePost": false,
  "userAgent": "FiraTestAgent/1.0",
  "baseURL": "https://fixture.example.invalid",
  "searchURL": "https://fixture.example.invalid/search?q=@keyword",
  "searchList": "//ul[@class='result-list']/li",
  "searchName": ".//a[contains(@class,'title')]/text()",
  "searchResult": ".//a[contains(@class,'title')]/@href",
  "chapterRoads": "//div[contains(@class,'route-box')]",
  "chapterResult": ".//a[@href]",
  "referer": "https://fixture.example.invalid/"
}
''';

const String _syntheticSearchHtml = '''
<html><body>
  <ul class="result-list">
    <li>
      <img data-src="/img/star.jpg" />
      <a class="item title" href="/anime/starlight">Starlight Odyssey</a>
    </li>
    <li>
      <img src="/img/ember.jpg" />
      <a class="item title" href="/anime/ember-lion">Ember Lion Chronicles</a>
    </li>
  </ul>
</body></html>
''';

const String _syntheticDetailHtml = '''
<html><body>
  <div class="route-box" data-road="1">
    <a href="/watch/starlight/1">EP 01</a>
    <a href="/watch/starlight/2">EP 02</a>
  </div>
  <div class="route-box" data-road="2">
    <a href="/watch/starlight/alt/1">EP 01 HD</a>
  </div>
</body></html>
''';

const String _syntheticEpisodeHtml = r'''
<html><body>
  <script>
    var player_cfg = {"url": "https:\/\/cdn.example.invalid\/hls\/starlight_ep1.m3u8?sig=ok"};
  </script>
</body></html>
''';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(child: app);
}

void main() {
  group('Kazumi Clean-Room XPath 1.0 Evaluator', () {
    test('evaluates axes, predicates, unions, attributes, text() and normalize-space', () {
      const html = '''
      <html><body>
        <div id="main">
          <ul class="cards">
            <li data-id="1"><a class="title primary" href="/ep/1">  Episode   One  </a></li>
            <li data-id="2"><a class="title" href="/ep/2">Episode Two</a></li>
            <li data-id="3"><span class="alt">Extra Clip</span></li>
          </ul>
        </div>
      </body></html>
      ''';
      final doc = parseKazumiHtml(html);

      final items = evaluateKazumiXPathNodes(doc, "//ul[@class='cards']/li");
      expect(items.length, 3);

      expect(
        evaluateKazumiXPathStrings(items.first, 'normalize-space(.//a/text())'),
        ['Episode One'],
      );
      expect(
        evaluateKazumiXPathStrings(items.first, ".//a[contains(@class,'primary')]/@href"),
        ['/ep/1'],
      );
      expect(
        evaluateKazumiXPathStrings(doc, "//ul[@class='cards']/li[last()]/span/text()"),
        ['Extra Clip'],
      );
      expect(
        evaluateKazumiXPathStrings(
          doc,
          "//a[starts-with(@href,'/ep/2')]/text() | //span[@class='alt']/text()",
        ),
        ['Episode Two', 'Extra Clip'],
      );
      expect(
        resolveKazumiUrl('https://fixture.example.invalid/list/1', '/ep/1'),
        'https://fixture.example.invalid/ep/1',
      );
    });
  });

  group('Kazumi Rule Model & Clean-Room Engine', () {
    test('parses Kazumi muliSources typo & multiSources alias and validates schemes', () {
      final parsed = parseKazumiRulesJson(_syntheticRuleJson);
      expect(parsed.length, 1);
      final rule = parsed.first;
      expect(rule.name, 'FixtureAnimeSource');
      expect(rule.multiSources, isTrue);
      expect(rule.version, '1.2');
      expect(rule.buildRequestHeaders()['Referer'], 'https://fixture.example.invalid/');
      expect(rule.buildRequestHeaders()['User-Agent'], 'FiraTestAgent/1.0');

      // Rejects non-HTTP(S) schemes
      expect(
        () => parseKazumiRulesJson(
          jsonEncode({
            'name': 'BadRule',
            'baseURL': 'javascript:alert(1)',
            'searchURL': 'https://fixture.example.invalid/?q=@keyword',
            'searchList': '//li',
            'searchName': './/a',
            'searchResult': './/a/@href',
          }),
        ),
        throwsFormatException,
      );

      // Built-in public-domain sample is valid and targets archive.org only
      final sample = KazumiRuleModel.publicDomainSample();
      sample.validate();
      expect(sample.baseURL, 'https://archive.org');
    });

    test('executes search -> multi-route roads -> direct m3u8/iframe/webview stream resolution', () async {
      final capturedHeaders = <String, Map<String, String>>{};
      final engine = KazumiRuleEngine(
        fetcher: (url, {usePost = false, headers = const {}}) async {
          capturedHeaders[url] = headers;
          if (url.contains('/search?q=')) return _syntheticSearchHtml;
          if (url.endsWith('/anime/starlight')) return _syntheticDetailHtml;
          if (url.endsWith('/watch/starlight/1')) return _syntheticEpisodeHtml;
          if (url.endsWith('/watch/starlight/2')) {
            return '<html><body><iframe src="/embed/ep2"></iframe></body></html>';
          }
          if (url.endsWith('/embed/ep2')) {
            return '<html><body><video src="https://cdn.example.invalid/ep2.mp4"></video></body></html>';
          }
          return '<html><body>No direct stream</body></html>';
        },
      );

      final rule = parseKazumiRulesJson(_syntheticRuleJson).first;

      final items = await engine.search(rule, 'Starlight');
      expect(items.length, 2);
      expect(items.first.title, 'Starlight Odyssey');
      expect(items.first.detailUrl, 'https://fixture.example.invalid/anime/starlight');
      expect(items.first.coverUrl, 'https://fixture.example.invalid/img/star.jpg');
      expect(
        capturedHeaders['https://fixture.example.invalid/search?q=Starlight']?['User-Agent'],
        'FiraTestAgent/1.0',
      );

      final roads = await engine.fetchRoads(rule, items.first.detailUrl);
      expect(roads.length, 2);
      expect(roads[0].episodes.map((e) => e.name), ['EP 01', 'EP 02']);
      expect(roads[1].episodes.map((e) => e.name), ['EP 01 HD']);

      // Direct .m3u8 inside escaped script JSON
      final ep1 = await engine.resolveEpisodeStream(rule, roads[0].episodes[0].url);
      expect(ep1.isPlayable, isTrue);
      expect(ep1.streamUrl, 'https://cdn.example.invalid/hls/starlight_ep1.m3u8?sig=ok');
      expect(ep1.httpHeaders['Referer'], 'https://fixture.example.invalid/');

      // 1-hop iframe direct <video src>
      final ep2 = await engine.resolveEpisodeStream(rule, roads[0].episodes[1].url);
      expect(ep2.isPlayable, isTrue);
      expect(ep2.streamUrl, 'https://cdn.example.invalid/ep2.mp4');

      // Fallback to webview sniff when no direct stream exists
      final alt = await engine.resolveEpisodeStream(rule, roads[1].episodes[0].url);
      expect(alt.isPlayable, isFalse);
      expect(alt.needsWebviewSniff, isTrue);
    });

    test('imports repository index.json and persists rules toggle/delete locally', () async {
      final tempDir = await Directory.systemTemp.createTemp('fira_kazumi_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final engine = KazumiRuleEngine(
        fetcher: (url, {usePost = false, headers = const {}}) async {
          if (url.endsWith('/index.json')) {
            return '[{"name": "FixtureAnimeSource", "version": "1.2"}]';
          }
          if (url.endsWith('/FixtureAnimeSource.json')) {
            return _syntheticRuleJson;
          }
          throw StateError('Unexpected URL $url');
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            KazumiLocalStore(overrideDir: tempDir),
          ),
          kazumiEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);

      final imported = await container
          .read(kazumiRulesProvider.notifier)
          .importFromUrl('https://repo.example.invalid/rules/index.json');
      expect(imported, 1);
      expect(container.read(kazumiRulesProvider).length, 1);

      await container
          .read(kazumiRulesProvider.notifier)
          .toggleEnabled('FixtureAnimeSource', false);
      expect(container.read(kazumiRulesProvider).first.enabled, isFalse);

      // Verify persisted on disk
      final reloaded = await KazumiLocalStore(overrideDir: tempDir).loadRules();
      expect(reloaded.length, 1);
      expect(reloaded.first.enabled, isFalse);

      await container
          .read(kazumiRulesProvider.notifier)
          .deleteRule('FixtureAnimeSource');
      expect(container.read(kazumiRulesProvider), isEmpty);
    });
  });

  group('Zero-Source Online Anime UI & Rule Manager Widgets', () {
    testWidgets('OnlineAnimePage renders zero-source onboarding, searches rules, and opens detail', (
      tester,
    ) async {
      final engine = KazumiRuleEngine(
        fetcher: (url, {usePost = false, headers = const {}}) async {
          if (url.contains('api.bgm.tv/calendar')) {
            return jsonEncode([
              {
                'weekday': {'id': DateTime.now().weekday},
                'items': [
                  {
                    'id': 1,
                    'name': 'Starlight Odyssey',
                    'name_cn': '星光物语',
                    'rating': {'score': 8.9},
                  },
                ],
              },
            ]);
          }
          if (url.contains('/search?q=')) return _syntheticSearchHtml;
          if (url.endsWith('/anime/starlight')) return _syntheticDetailHtml;
          return '';
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
          kazumiEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(body: OnlineAnimePage()),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Zero rules state + Bangumi airing schedule rendered cleanly
      expect(find.text('No Kazumi Rules Imported Yet'), findsOneWidget);
      expect(find.text('星光物语'), findsOneWidget);

      // Import synthetic rule into provider and search
      await container
          .read(kazumiRulesProvider.notifier)
          .importFromJsonString(_syntheticRuleJson);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Starlight');
      await tester.pump();
      await tester.tap(find.byKey(const Key('anime_search_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Starlight Odyssey'), findsOneWidget);
      expect(find.text('Ember Lion Chronicles'), findsOneWidget);

      // Tap search hit -> OnlineAnimeDetailPage shows multi-route tabs & episodes
      await tester.tap(find.text('Starlight Odyssey'));
      await tester.pumpAndSettle();

      expect(find.byType(OnlineAnimeDetailPage), findsOneWidget);
      expect(find.text('Source 1 (2)'), findsOneWidget);
      expect(find.text('Source 2 (1)'), findsOneWidget);
      expect(find.text('EP 01'), findsOneWidget);
      expect(find.text('EP 02'), findsOneWidget);

      // Track favorite ("追番收藏")
      await tester.tap(find.byTooltip('Track Anime'));
      await tester.pumpAndSettle();
      expect(find.text('Tracked'), findsOneWidget);
    });

    testWidgets('KazumiRulesSheet shows disclaimer, adds sample rule, toggles & deletes', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(body: KazumiRulesSheet()),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Compliance Notice'), findsOneWidget);
      await tester.tap(find.text('Try Public-Domain Sample'));
      await tester.pumpAndSettle();

      expect(find.text('Internet Archive (Public Domain Sample)'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(container.read(kazumiRulesProvider).first.enabled, isFalse);

      await tester.tap(find.byTooltip('Uninstall'));
      await tester.pumpAndSettle();
      expect(container.read(kazumiRulesProvider), isEmpty);
    });
  });
}
