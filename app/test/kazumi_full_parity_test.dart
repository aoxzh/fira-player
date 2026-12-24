import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/anime/online_anime_detail_page.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _apiDelimitedRuleJson = '''
{
  "api": "10",
  "type": "anime",
  "name": "ApiDelimitedSource",
  "version": "2.0",
  "muliSources": true,
  "useWebview": false,
  "useNativePlayer": true,
  "usePost": false,
  "adBlocker": true,
  "userAgent": "FiraKazumiUA/2.0",
  "referer": "https://api-delim.example.invalid/",
  "baseURL": "https://api-delim.example.invalid",
  "searchURL": "",
  "searchList": "",
  "searchName": "",
  "searchResult": "",
  "chapterRoads": "",
  "chapterResult": "",
  "searchMode": "api",
  "chapterMode": "api",
  "antiCrawlerEnabled": true,
  "antiCrawlerConfig": {"mode": "none"},
  "searchApiConfig": {
    "request": {
      "method": "POST",
      "url": "https://api-delim.example.invalid/api/search",
      "bodyType": "json",
      "body": {"keyword": "@keyword", "page": 1}
    },
    "listPath": "\$.list[*]",
    "namePath": "\$.vod_name",
    "sourcePath": "\$.vod_id",
    "coverPath": "\$.vod_pic"
  },
  "chapterApiConfig": {
    "request": {
      "method": "GET",
      "url": "https://api-delim.example.invalid/api/detail",
      "query": {"ids": "@source"}
    },
    "format": "delimited",
    "roadNamesPath": "\$.list[0].vod_play_from",
    "roadEpisodesPath": "\$.list[0].vod_play_url",
    "roadSeparator": "\$\$\$",
    "episodeSeparator": "#",
    "fieldSeparator": "\$"
  }
}
''';

const String _apiNestedRuleJson = '''
{
  "api": "9",
  "type": "anime",
  "name": "ApiNestedSource",
  "version": "1.5",
  "muliSources": true,
  "useWebview": true,
  "baseURL": "https://api-nested.example.invalid",
  "searchMode": "api",
  "chapterMode": "api",
  "searchApiConfig": {
    "request": {
      "method": "GET",
      "url": "https://api-nested.example.invalid/v1/search?q=@keyword"
    },
    "listPath": "\$.data[*]",
    "namePath": "\$.name_cn",
    "sourcePath": "\$.id"
  },
  "chapterApiConfig": {
    "request": {
      "method": "GET",
      "url": "https://api-nested.example.invalid/v1/episodes/@source"
    },
    "format": "nested",
    "episodesPath": "\$.data[*]",
    "episodeNamePath": "\$.title",
    "episodeUrlPath": "\$.sort",
    "episodePage": {
      "url": "https://api-nested.example.invalid/play/@source/@roadNumber-@episodeNumber",
      "query": {"ep": "@episodeUrl"}
    }
  }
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
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Kazumi API v9/v10 JSONPath Engine (searchMode & chapterMode: api)', () {
    test('executes POST JSON searchApiConfig + delimited chapterApiConfig + direct m3u8', () async {
      String? capturedBody;
      String? capturedContentType;
      String? capturedReferer;

      final rule = parseKazumiRulesJson(_apiDelimitedRuleJson).first;
      expect(rule.isApiSearch, isTrue);
      expect(rule.isApiChapter, isTrue);
      expect(rule.multiSources, isTrue);
      expect(rule.adBlocker, isTrue);

      final engine = KazumiRuleEngine(
        apiFetcher: (url, {bool usePost = false, Map<String, String> headers = const {}, String? body}) async {
          if (url.contains('/api/search')) {
            capturedBody = body;
            capturedContentType = headers['Content-Type'];
            capturedReferer = headers['Referer'];
            return jsonEncode({
              'list': [
                {
                  'vod_id': 9001,
                  'vod_name': '葬送的芙莉莲',
                  'vod_pic': '/img/frieren.jpg',
                },
              ],
            });
          }
          if (url.contains('/api/detail') && url.contains('ids=9001')) {
            return jsonEncode({
              'list': [
                {
                  'vod_play_from': '主线路\$\$\$备用线路',
                  'vod_play_url':
                      '第01集\$https://cdn.example.invalid/ep1.m3u8#第02集\$https://cdn.example.invalid/ep2.m3u8\$\$\$第01集 HD\$https://bak.example.invalid/ep1.m3u8',
                },
              ],
            });
          }
          throw StateError('Unexpected API URL: $url');
        },
      );

      final items = await engine.search(rule, '芙莉莲');
      expect(capturedContentType, contains('application/json'));
      expect(capturedBody, contains('芙莉莲'));
      expect(capturedReferer, 'https://api-delim.example.invalid/');
      expect(items.length, 1);
      expect(items.first.title, '葬送的芙莉莲');
      expect(items.first.detailUrl, '9001');
      expect(
        items.first.coverUrl,
        'https://api-delim.example.invalid/img/frieren.jpg',
      );

      final roads = await engine.fetchRoads(rule, items.first.detailUrl);
      expect(roads.length, 2);
      expect(roads[0].name, '主线路');
      expect(roads[0].episodes.length, 2);
      expect(roads[1].name, '备用线路');
      expect(roads[1].episodes.first.name, '第01集 HD');

      // Direct m3u8 URL from API rule resolves immediately without extra HTML fetch.
      final resolved = await engine.resolveEpisodeStream(
        rule,
        roads[0].episodes.first.url,
      );
      expect(resolved.isPlayable, isTrue);
      expect(resolved.streamUrl, 'https://cdn.example.invalid/ep1.m3u8');
      expect(resolved.httpHeaders['User-Agent'], 'FiraKazumiUA/2.0');
      expect(
        resolved.httpHeaders['Referer'],
        'https://api-delim.example.invalid/',
      );
    });

    test('executes nested chapterApiConfig with episodePage URL template', () async {
      final rule = parseKazumiRulesJson(_apiNestedRuleJson).first;
      final engine = KazumiRuleEngine(
        apiFetcher: (url, {bool usePost = false, Map<String, String> headers = const {}, String? body}) async {
          if (url.contains('/v1/search')) {
            return jsonEncode({
              'data': [
                {'id': 42, 'name_cn': '迷宫饭'},
              ],
            });
          }
          if (url.contains('/v1/episodes/42')) {
            return jsonEncode({
              'data': [
                {'sort': 1, 'title': '水煮走路菇'},
                {'sort': 2, 'title': '烤蛇尾鸡'},
              ],
            });
          }
          throw StateError('Unexpected nested API URL: $url');
        },
      );

      final hits = await engine.search(rule, '迷宫饭');
      expect(hits.single.detailUrl, '42');

      final roads = await engine.fetchRoads(rule, '42');
      expect(roads.length, 1);
      expect(roads.first.episodes.length, 2);
      expect(roads.first.episodes[0].name, '水煮走路菇');
      expect(
        roads.first.episodes[0].url,
        'https://api-nested.example.invalid/play/42/1-1?ep=1',
      );
      expect(
        roads.first.episodes[1].url,
        'https://api-nested.example.invalid/play/42/1-2?ep=2',
      );
    });
  });

  group('Base64 Rule Share, player_aaaa Stream Extractor & Sniffer Headers', () {
    test('encodes and decodes Kazumi Base64 rule share strings (with & without prefix)', () {
      final orig = parseKazumiRulesJson(_apiDelimitedRuleJson).first;
      final b64 = encodeKazumiRuleBase64(orig);
      expect(b64.startsWith('{'), isFalse);

      final roundTrip = parseKazumiRulesJson(b64).single;
      expect(roundTrip.name, orig.name);
      expect(roundTrip.isApiSearch, isTrue);
      expect(roundTrip.referer, orig.referer);

      final withPrefix = parseKazumiRulesJson('kazumi://$b64').single;
      expect(withPrefix.name, orig.name);
    });

    test('decodes player_aaaa encrypt=2 Base64 URL and forwards sniffed Referer/UA', () async {
      final encoded = base64Encode(
        utf8.encode(
          Uri.encodeComponent('https://hls.example.invalid/stream/ep01.m3u8'),
        ),
      );
      final html =
          '<script>var player_aaaa = {"url":"$encoded","encrypt":2};</script>';
      final direct = extractDirectVideoStreamFromHtml(
        html: html,
        pageUrl: 'https://site.example.invalid/play/1-1.html',
        headers: const {'Referer': 'https://site.example.invalid/'},
      );
      expect(direct.isPlayable, isTrue);
      expect(direct.streamUrl, 'https://hls.example.invalid/stream/ep01.m3u8');

      // Verify Android WebViewSniffer returns sniffed referer & userAgent.
      const channel = MethodChannel(kKazumiSnifferChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'sniffVideoUrl') {
              return <String, dynamic>{
                'streamUrl': 'https://cdn.example.invalid/live/master.m3u8',
                'referer': 'https://player-iframe.example.invalid/',
                'userAgent': 'SniffedMobileUA/1.0',
                'usedNativeWebView': true,
              };
            }
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final rule = parseKazumiRulesJson(_apiNestedRuleJson).first;
      final sniffer = KazumiWebViewSniffer(
        channel: channel,
        isAndroidOverride: true,
        fetcher: (_, {bool usePost = false, Map<String, String> headers = const {}}) async =>
            '<html><body>no direct video</body></html>',
      );
      final sniffed = await sniffer.sniff(
        rule: rule,
        pageUrl: 'https://api-nested.example.invalid/play/42/1-1',
      );
      expect(sniffed.isPlayable, isTrue);
      expect(sniffed.usedNativeWebView, isTrue);
      expect(
        sniffed.httpHeaders['Referer'],
        'https://player-iframe.example.invalid/',
      );
      expect(sniffed.httpHeaders['User-Agent'], 'SniffedMobileUA/1.0');
    });

    test('Bangumi calendar parses episodeCount and Watchlist persists onHold status', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_kazumi_hist_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final calendar = await fetchBangumiCalendar(
        fetcher: (_, {bool usePost = false, Map<String, String> headers = const {}}) async =>
            jsonEncode([
              {
                'weekday': {'id': 5},
                'items': [
                  {
                    'id': 400602,
                    'name': 'Sousou no Frieren',
                    'name_cn': '葬送的芙莉莲',
                    'eps': 28,
                    'rating': {'score': 9.1},
                    'images': {'common': 'https://bgm.example.invalid/f.jpg'},
                  },
                ],
              },
            ]),
      );
      expect(calendar.single.episodeCount, 28);
      expect(calendar.single.weekday, 5);

      final store = KazumiLocalStore(overrideDir: tempDir);
      await store.saveHistory([
        const KazumiWatchRecord(
          ruleName: 'ApiDelimitedSource',
          title: '葬送的芙莉莲',
          detailUrl: '9001',
          isFavorite: true,
          watchStatus: KazumiWatchStatus.onHold,
          lastRoadIndex: 1,
          lastEpisodeIndex: 4,
          lastEpisodeName: '第05集',
          lastPositionMs: 125000,
          updatedAtMs: 1700000000000,
        ),
      ]);
      final reloaded = await store.loadHistory();
      expect(reloaded.single.watchStatus, KazumiWatchStatus.onHold);
      expect(reloaded.single.lastPositionMs, 125000);
    });
  });

  group('Full Kazumi Hub & Detail UX (History Tab, Source Switch, Sort, Status)', () {
    testWidgets('OnlineAnimePage displays History tab & On Hold watchlist filter', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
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
          .importFromJsonString(_apiDelimitedRuleJson);
      await container
          .read(kazumiHistoryProvider.notifier)
          .upsertWatchProgress(
            ruleName: 'ApiDelimitedSource',
            title: '葬送的芙莉莲',
            detailUrl: '9001',
            roadIndex: 0,
            episodeIndex: 2,
            episodeName: '第03集',
            positionMs: 185000,
          );
      await container
          .read(kazumiHistoryProvider.notifier)
          .setWatchStatus(
            ruleName: 'ApiDelimitedSource',
            title: '葬送的芙莉莲',
            detailUrl: '9001',
            status: KazumiWatchStatus.onHold,
          );

      await tester.pumpWidget(
        _wrapApp(
          const OnlineAnimePage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Switch to History tab.
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.textContaining('03:05'), findsOneWidget);

      // Switch to Watchlist tab & filter by On Hold.
      await tester.tap(find.textContaining('Watchlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('On Hold').first);
      await tester.pumpAndSettle();
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
    });

    testWidgets('OnlineAnimeDetailPage supports source switch, route switch, sort toggle & status', (
      tester,
    ) async {
      final ruleA = parseKazumiRulesJson(_apiDelimitedRuleJson).first;
      final ruleB = parseKazumiRulesJson(_apiNestedRuleJson).first;
      final engine = KazumiRuleEngine(
        apiFetcher: (url, {bool usePost = false, Map<String, String> headers = const {}, String? body}) async {
          if (url.contains('api-delim')) {
            return jsonEncode({
              'list': [
                {
                  'vod_play_from': 'LineA\$\$\$LineB',
                  'vod_play_url':
                      'EP 01\$https://cdn.example.invalid/1.m3u8#EP 02\$https://cdn.example.invalid/2.m3u8\$\$\$Alt 01\$https://cdn.example.invalid/alt1.m3u8',
                },
              ],
            });
          }
          return jsonEncode({
            'data': [
              {'sort': 1, 'title': 'Nested EP 1'},
            ],
          });
        },
        fetcher: (_, {bool usePost = false, Map<String, String> headers = const {}}) async =>
            '{}',
      );

      final container = ProviderContainer(
        overrides: [
          kazumiEngineProvider.overrideWithValue(engine),
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          OnlineAnimeDetailPage(
            rule: ruleA,
            item: const KazumiSearchItem(
              ruleName: 'ApiDelimitedSource',
              title: 'Demo Anime',
              detailUrl: '9001',
            ),
            alternatives: [
              (
                ruleA,
                const KazumiSearchItem(
                  ruleName: 'ApiDelimitedSource',
                  title: 'Demo Anime',
                  detailUrl: '9001',
                ),
              ),
              (
                ruleB,
                const KazumiSearchItem(
                  ruleName: 'ApiNestedSource',
                  title: 'Demo Anime',
                  detailUrl: '42',
                ),
              ),
            ],
          ),
          container: container,
          wrapScaffold: false,
        ),
      );
      await tester.pumpAndSettle();

      // Resume CTA, Watchlist status selector, and sort toggle are present.
      expect(find.byKey(const Key('anime_resume_play_btn')), findsOneWidget);
      expect(find.byKey(const Key('anime_status_selector')), findsOneWidget);
      expect(find.byKey(const Key('anime_ep_sort_toggle')), findsOneWidget);

      // Toggle episode sort order (Oldest -> Newest).
      await tester.tap(find.byKey(const Key('anime_ep_sort_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Newest'), findsOneWidget);

      // Switch Route 2 -> shows Alt 01.
      await tester.tap(find.textContaining('(1)'));
      await tester.pumpAndSettle();
      expect(find.text('Alt 01'), findsOneWidget);

      // Switch Source to ApiNestedSource -> reloads episodes from ruleB.
      await tester.tap(find.text('ApiNestedSource'));
      await tester.pumpAndSettle();
      expect(find.text('Nested EP 1'), findsOneWidget);
    });
  });
}
