import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/anime/bangumi_anime_enricher.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/online_anime_detail_page.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/settings/app_updater.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _mockKazumiIndexUrl =
    'https://rules.example.invalid/repo/index.json';
const String _mockIptvZhUrl = 'https://iptv.example.invalid/languages/zho.m3u';
const String _mockIptvGlobalUrl = 'https://iptv.example.invalid/index.m3u';

const String _mockKazumiIndexJson = '''
[
  {"name": "AlphaSource", "version": "1.0", "useNativePlayer": true, "author": "community"},
  {"name": "BetaSource", "version": "1.1", "rule_url": "https://rules.example.invalid/custom/beta.json"},
  {"name": "BrokenSource", "version": "0.1"}
]
''';

const String _mockAlphaRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "AlphaSource",
  "version": "1.0",
  "muliSources": true,
  "useWebview": false,
  "useNativePlayer": true,
  "baseURL": "https://alpha.example.invalid",
  "searchURL": "https://alpha.example.invalid/search?q=@keyword",
  "searchList": "//ul[@class='cards']/li",
  "searchName": ".//a[@class='title']/text()",
  "searchResult": ".//a[@class='title']/@href",
  "chapterRoads": "//div[@class='route']",
  "chapterResult": ".//a[@href]"
}
''';

const String _mockBetaRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "BetaSource",
  "version": "1.1",
  "muliSources": true,
  "useWebview": false,
  "useNativePlayer": true,
  "baseURL": "https://beta.example.invalid",
  "searchURL": "https://beta.example.invalid/s/@keyword",
  "searchList": "//div[@class='item']",
  "searchName": ".//a/text()",
  "searchResult": ".//a/@href",
  "chapterRoads": "//ul[@class='eps']",
  "chapterResult": ".//a[@href]"
}
''';

const String _mockM3uZh = '''
#EXTM3U
#EXTINF:-1 tvg-id="fta1" group-title="Public News",Public News HD
https://stream.example.invalid/live/news.m3u8
#EXTINF:-1 tvg-id="fta2" group-title="Culture",Culture Channel
https://stream.example.invalid/live/culture.m3u8
''';

const String _mockM3uGlobal = '''
#EXTM3U
#EXTINF:-1 tvg-id="glob1" group-title="International",Global Science FTA
https://stream.example.invalid/live/science.m3u8
''';

const String _mockBangumiSearchJson = '''
{
  "results": 1,
  "list": [
    {
      "id": 400602,
      "name": "Sousou no Frieren",
      "name_cn": "葬送的芙莉莲",
      "air_date": "2023-09-29",
      "summary": "打倒魔王之后，精灵魔法使芙莉莲踏上了解人类与回忆过往的旅程。",
      "rating": {"score": 9.1},
      "images": {
        "large": "https://bgm.example.invalid/pic/cover/l/frieren.jpg",
        "common": "https://bgm.example.invalid/pic/cover/c/frieren.jpg"
      }
    }
  ]
}
''';

const String _mockBangumiSubjectJson = '''
{
  "id": 400602,
  "name": "Sousou no Frieren",
  "name_cn": "葬送的芙莉莲",
  "date": "2023-09-29",
  "summary": "在打倒魔王的十年冒险结束后，长寿的精灵魔法使芙莉莲与新伙伴踏上前往灵魂长眠之地的静谧旅途。",
  "total_episodes": 28,
  "rating": {"score": 9.1},
  "images": {
    "large": "https://bgm.example.invalid/pic/cover/l/frieren.jpg"
  },
  "tags": [
    {"name": "奇幻", "count": 5000},
    {"name": "治愈", "count": 4200},
    {"name": "公路片", "count": 3100}
  ]
}
''';

const String _mockBangumiEpisodesJson = '''
{
  "data": [
    {
      "id": 1001,
      "sort": 1,
      "ep": 1,
      "name": "冒険の終わり",
      "name_cn": "冒险的终点",
      "airdate": "2023-09-29",
      "duration": "24:00",
      "desc": "勇者小队凯旋归来，约定五十年后再一同观赏半世纪流星雨。"
    },
    {
      "id": 1002,
      "sort": 2,
      "ep": 2,
      "name": "別に魔法じゃなくたって…",
      "name_cn": "没必要非得是魔法…",
      "airdate": "2023-09-29",
      "duration": "24:00",
      "desc": "芙莉莲受海塔所托照看少女菲伦，并教导她掌握基础魔法。"
    }
  ]
}
''';

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  Locale locale = const Locale('en'),
  bool wrapScaffold = true,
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
      theme: firaDarkTheme(),
      home: wrapScaffold ? Scaffold(body: child) : child,
    ),
  );
}

void main() {
  test('app version constant matches pubspec.yaml and Bangumi User-Agent', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([^\s+]+)',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull);
    final pubspecVersion = match!.group(1)!;
    expect(kFiraAppVersion, pubspecVersion);
    expect(kBangumiApiHeaders['User-Agent'], contains('FiraPlayer/$kFiraAppVersion'));
  });

  group('KazumiRuleEngine upgrades', () {
    test(
      'fetches KazumiRules index resolving relative name.json & rule_url with graceful error skip',
      () async {
        final requested = <String>[];
        final engine = KazumiRuleEngine(
          fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
            requested.add(url);
            if (url == _mockKazumiIndexUrl) return _mockKazumiIndexJson;
            if (url == 'https://rules.example.invalid/repo/AlphaSource.json') {
              return _mockAlphaRuleJson;
            }
            if (url == 'https://rules.example.invalid/custom/beta.json') {
              return _mockBetaRuleJson;
            }
            if (url == 'https://rules.example.invalid/repo/BrokenSource.json') {
              throw const HttpException('404 Not Found');
            }
            throw StateError('Unexpected URL: $url');
          },
        );

        final rules = await engine.fetchRulesFromUrl(_mockKazumiIndexUrl);
        expect(rules.length, 2);
        expect(
          rules.map((r) => r.name),
          containsAll(['AlphaSource', 'BetaSource']),
        );
        expect(
          requested,
          containsAll([
            _mockKazumiIndexUrl,
            'https://rules.example.invalid/repo/AlphaSource.json',
            'https://rules.example.invalid/custom/beta.json',
            'https://rules.example.invalid/repo/BrokenSource.json',
          ]),
        );
      },
    );

    test(
      'parseSearchResults extracts CSS background-image and data-lazy-src covers',
      () {
        final rule = KazumiRuleModel.fromJson(
          jsonDecode(_mockAlphaRuleJson) as Map<String, dynamic>,
        );
        const html = '''
        <html><body>
          <ul class="cards">
            <li>
              <div class="poster" style="background-image: url('/covers/css-bg.jpg');"></div>
              <a class="title" href="/detail/1">CSS Cover Show</a>
            </li>
            <li>
              <img data-lazy-src="/covers/lazy.png" />
              <a class="title" href="/detail/2">Lazy Cover Show</a>
            </li>
          </ul>
        </body></html>
        ''';
        final items = KazumiRuleEngine().parseSearchResults(rule, html);
        expect(items.length, 2);
        expect(
          items[0].coverUrl,
          'https://alpha.example.invalid/covers/css-bg.jpg',
        );
        expect(
          items[1].coverUrl,
          'https://alpha.example.invalid/covers/lazy.png',
        );
      },
    );
  });

  group('BangumiAnimeEnricher', () {
    test('extractKazumiEpisodeNumber parses CJK, EP, and numeric labels', () {
      expect(extractKazumiEpisodeNumber('第01集', 9), 1);
      expect(extractKazumiEpisodeNumber('第 12 话', 0), 12);
      expect(extractKazumiEpisodeNumber('EP 02', 0), 2);
      expect(extractKazumiEpisodeNumber('03 HD', 0), 3);
      expect(extractKazumiEpisodeNumber('OVA Special', 4), 5);
    });

    test(
      'searches Bangumi, fetches subject + episodes, and caches to disk',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('fira_bgm_enrich_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        var networkCalls = 0;
        String? capturedUa;
        final enricher = BangumiAnimeEnricher(
          cacheDir: tempDir,
          fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
            networkCalls++;
            capturedUa = headers['User-Agent'];
            if (url.contains('/search/subject/')) return _mockBangumiSearchJson;
            if (url.contains('/v0/subjects/400602')) {
              return _mockBangumiSubjectJson;
            }
            if (url.contains('/v0/episodes?subject_id=400602')) {
              return _mockBangumiEpisodesJson;
            }
            throw StateError('Unexpected Bangumi URL: $url');
          },
        );

        final result = await enricher.fetchEnrichment(title: '葬送的芙莉莲 第1季');
        expect(result, isNotNull);
        expect(capturedUa, contains('FiraPlayer/$kFiraAppVersion'));
        expect(result!.subject.id, 400602);
        expect(result.subject.rating, 9.1);
        expect(result.subject.tags, contains('奇幻'));
        expect(result.subject.summary, contains('芙莉莲'));
        expect(result.episodesByNumber.length, 2);
        expect(
          result.matchEpisode('第01集', 0)?.formattedHeadline(),
          '第 01 话 冒险的终点',
        );
        expect(result.matchEpisode('EP 02', 1)?.summary, contains('菲伦'));
        expect(networkCalls, 3);

        // Fresh enricher pointed at the same disk cache makes 0 network calls.
        var secondCalls = 0;
        final cachedEnricher = BangumiAnimeEnricher(
          cacheDir: tempDir,
          fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
            secondCalls++;
            throw StateError('Should have hit disk cache for $url');
          },
        );
        final cached = await cachedEnricher.fetchEnrichment(
          title: '葬送的芙莉莲',
          subjectId: 400602,
        );
        expect(cached, isNotNull);
        expect(cached!.subject.title, '葬送的芙莉莲');
        expect(cached.episodesByNumber[1]?.title, '冒险的终点');
        expect(secondCalls, 0);
      },
    );
  });

  group('Opt-in Community Sources Consent & Disclaimer', () {
    testWidgets(
      'defaults OFF, decline persists across reload and does not re-prompt',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('fira_consent_off_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final consentStore = CommunitySourcesStore(overrideDir: tempDir);
        final initialState = await consentStore.load();
        expect(initialState.enabled, isFalse);
        expect(initialState.hasPrompted, isFalse);

        final container1 = ProviderContainer(
          overrides: [
            communitySourcesStoreProvider.overrideWithValue(consentStore),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            bangumiCalendarProvider.overrideWith((_) async => const []),
          ],
        );
        addTearDown(container1.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const OnlineAnimePage(autoPromptCommunitySources: true),
            container: container1,
          ),
        );
        await tester.pumpAndSettle();

        // Disclaimer dialog is shown automatically on first run.
        expect(
          find.text('Enable Third-Party Community Sources?'),
          findsOneWidget,
        );
        expect(find.text('Third-Party Community Disclaimer'), findsOneWidget);

        await tester.tap(find.text('Keep Disabled (Local / Manual Only)'));
        await tester.pumpAndSettle();

        expect(find.text('Third-Party Community Disclaimer'), findsNothing);
        final persisted = await consentStore.load();
        expect(persisted.hasPrompted, isTrue);
        expect(persisted.enabled, isFalse);

        // Re-mount with a brand-new container using the same disk store: must NOT re-prompt.
        final container2 = ProviderContainer(
          overrides: [
            communitySourcesStoreProvider.overrideWithValue(consentStore),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            bangumiCalendarProvider.overrideWith((_) async => const []),
          ],
        );
        addTearDown(container2.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const OnlineAnimePage(autoPromptCommunitySources: true),
            container: container2,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Third-Party Community Disclaimer'), findsNothing);
      },
    );

    testWidgets(
      'accepting consent on OnlineAnimePage persists enabled & syncs external Kazumi index',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync(
          'fira_consent_anime_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final consentStore = CommunitySourcesStore(overrideDir: tempDir);
        final engine = KazumiRuleEngine(
          fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
            if (url == _mockKazumiIndexUrl) return _mockKazumiIndexJson;
            if (url == 'https://rules.example.invalid/repo/AlphaSource.json') {
              return _mockAlphaRuleJson;
            }
            if (url == 'https://rules.example.invalid/custom/beta.json') {
              return _mockBetaRuleJson;
            }
            throw const HttpException('404');
          },
        );

        final container = ProviderContainer(
          overrides: [
            communitySourcesStoreProvider.overrideWithValue(consentStore),
            communityKazumiIndexUrlProvider.overrideWithValue(
              _mockKazumiIndexUrl,
            ),
            kazumiEngineProvider.overrideWithValue(engine),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            bangumiCalendarProvider.overrideWith((_) async => const []),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const OnlineAnimePage(autoPromptCommunitySources: true),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Agree & Enable Community Sources'));
        await tester.pumpAndSettle();

        expect(container.read(communitySourcesProvider).enabled, isTrue);
        expect(container.read(kazumiRulesProvider).length, 2);
        final persisted = await consentStore.load();
        expect(persisted.enabled, isTrue);
        expect(persisted.hasPrompted, isTrue);
      },
    );

    testWidgets(
      'accepting consent on IptvPage imports chosen community FTA playlist',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync(
          'fira_consent_iptv_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });

        final consentStore = CommunitySourcesStore(overrideDir: tempDir);
        final container = ProviderContainer(
          overrides: [
            communitySourcesStoreProvider.overrideWithValue(consentStore),
            communityIptvUrlBuilderProvider.overrideWithValue(
              (region) => region == CommunityIptvRegion.globalFta
                  ? _mockIptvGlobalUrl
                  : _mockIptvZhUrl,
            ),
            iptvHttpFetcherProvider.overrideWithValue(
              (url, {Map<String, String> headers = const {}}) async {
                if (url == _mockIptvZhUrl) return _mockM3uZh;
                if (url == _mockIptvGlobalUrl) return _mockM3uGlobal;
                throw StateError('Unexpected IPTV URL: $url');
              },
            ),
            iptvStoreProvider.overrideWithValue(
              const IptvStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const IptvPage(autoPromptCommunitySources: true),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chinese FTA (zho.m3u)'), findsOneWidget);
        expect(find.text('Global FTA (index.m3u)'), findsOneWidget);

        await tester.tap(find.text('Agree & Enable Community Sources'));
        await tester.pumpAndSettle();

        expect(container.read(communitySourcesProvider).enabled, isTrue);
        expect(find.text('Public News HD'), findsOneWidget);
        expect(find.text('Culture Channel'), findsOneWidget);
      },
    );

    testWidgets(
      'App Store channel flag hides consent prompt and community sync buttons',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            communityAppStoreChannelProvider.overrideWithValue(true),
            communitySourcesStoreProvider.overrideWithValue(
              const CommunitySourcesStore(memoryOnly: true),
            ),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            bangumiCalendarProvider.overrideWith((_) async => const []),
            iptvStoreProvider.overrideWithValue(
              const IptvStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const OnlineAnimePage(autoPromptCommunitySources: true),
            container: container,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Third-Party Community Disclaimer'), findsNothing);
        expect(find.text('Sync Community Sources'), findsNothing);

        await tester.pumpWidget(
          _wrapApp(
            const IptvPage(autoPromptCommunitySources: true),
            container: container,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Third-Party Community Disclaimer'), findsNothing);
        expect(find.text('Sync Community Sources'), findsNothing);
      },
    );
  });

  group('OnlineAnimePage & OnlineAnimeDetailPage Bangumi Enrichment UI', () {
    testWidgets('search results show Bangumi rating, air date, and synopsis', (
      tester,
    ) async {
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.contains('alpha.example.invalid/search')) {
            return '''
            <html><body>
              <ul class="cards">
                <li>
                  <a class="title" href="/detail/frieren">葬送的芙莉莲</a>
                </li>
              </ul>
            </body></html>
            ''';
          }
          return '';
        },
      );
      final enricher = BangumiAnimeEnricher(
        memoryOnly: true,
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.contains('/search/subject/')) return _mockBangumiSearchJson;
          if (url.contains('/v0/subjects/400602')) {
            return _mockBangumiSubjectJson;
          }
          if (url.contains('/v0/episodes')) return _mockBangumiEpisodesJson;
          return '{}';
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiEngineProvider.overrideWithValue(engine),
          bangumiEnricherProvider.overrideWithValue(enricher),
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
          .importFromJsonString(_mockAlphaRuleJson);

      await tester.pumpWidget(
        _wrapApp(
          const OnlineAnimePage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '芙莉莲');
      await tester.pump();
      await tester.tap(find.byKey(const Key('anime_search_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.text('★ 9.1'), findsOneWidget);
      expect(find.text('2023-09-29'), findsOneWidget);
      expect(find.textContaining('打倒魔王之后'), findsOneWidget);
    });

    testWidgets('detail page renders Bangumi tags, synopsis, and episode plots', (
      tester,
    ) async {
      final rule = KazumiRuleModel.fromJson(
        jsonDecode(_mockAlphaRuleJson) as Map<String, dynamic>,
      );
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.contains('/detail/frieren')) {
            return '''
            <html><body>
              <div class="route">
                <a href="/watch/1">第01集</a>
                <a href="/watch/2">第02集</a>
              </div>
            </body></html>
            ''';
          }
          return '';
        },
      );
      final enricher = BangumiAnimeEnricher(
        memoryOnly: true,
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.contains('/search/subject/')) return _mockBangumiSearchJson;
          if (url.contains('/v0/subjects/400602')) {
            return _mockBangumiSubjectJson;
          }
          if (url.contains('/v0/episodes?subject_id=400602')) {
            return _mockBangumiEpisodesJson;
          }
          return '{}';
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiEngineProvider.overrideWithValue(engine),
          bangumiEnricherProvider.overrideWithValue(enricher),
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          OnlineAnimeDetailPage(
            rule: rule,
            item: KazumiSearchItem(
              ruleName: rule.name,
              title: '葬送的芙莉莲',
              detailUrl: 'https://alpha.example.invalid/detail/frieren',
            ),
            bangumiSubjectId: 400602,
          ),
          container: container,
          wrapScaffold: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('★ 9.1'), findsOneWidget);
      expect(find.text('奇幻'), findsOneWidget);
      expect(find.text('Synopsis'), findsOneWidget);
      expect(find.textContaining('长寿的精灵魔法使芙莉莲'), findsOneWidget);
      expect(find.text('第 01 话 冒险的终点'), findsOneWidget);
      expect(find.textContaining('半世纪流星雨'), findsOneWidget);
      expect(find.text('第 02 话 没必要非得是魔法…'), findsOneWidget);
      expect(find.textContaining('照看少女菲伦'), findsOneWidget);
    });
  });
}
