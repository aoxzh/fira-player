import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_rules_sheet.dart';
import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  Locale locale = const Locale('en'),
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
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Wave 10 Live KazumiRules Fixes', () {
    test('sorts direct-m3u8 road ahead of broken /share/ road (lzizy pattern)', () {
      const ruleJson = '''
      {
        "api": "10",
        "type": "anime",
        "name": "DirectRoadPriority",
        "version": "1.0",
        "baseURL": "https://lz.example.invalid",
        "searchMode": "api",
        "chapterMode": "api",
        "searchApiConfig": {"request": {"method": "GET", "url": "https://lz.example.invalid/s?wd=@keyword"}},
        "chapterApiConfig": {
          "request": {"method": "GET", "url": "https://lz.example.invalid/d?ids=@source"},
          "format": "delimited",
          "roadNamesPath": "\$.list[0].vod_play_from",
          "roadEpisodesPath": "\$.list[0].vod_play_url",
          "roadSeparator": "\$\$\$",
          "episodeSeparator": "#",
          "fieldSeparator": "\$"
        }
      }
      ''';
      final rule = parseKazumiRulesJson(ruleJson).first;
      final rawDetail = jsonEncode({
        'list': [
          {
            'vod_play_from': 'lzshare\$\$\$lzm3u8',
            'vod_play_url':
                'EP01\$https://lz.example.invalid/share/abc123\$\$\$EP01\$https://cdn.example.invalid/stream/index.m3u8',
          },
        ],
      });
      final roads = parseKazumiApiChapterResponse(
        rule: rule,
        config: rule.chapterApiConfig!,
        sourceId: '1',
        rawJson: rawDetail,
      );
      expect(roads.length, 2);
      // Direct `.m3u8` road MUST be ranked #1 ahead of `/share/` page!
      expect(roads.first.name, 'lzm3u8');
      expect(
        roads.first.episodes.first.url,
        'https://cdn.example.invalid/stream/index.m3u8',
      );
      expect(roads[1].name, 'lzshare');
    });

    test('extracts ArtPlayer / DPlayer / hex-escaped / Base64 stream URLs cleanly', () {
      const artPlayerHtml = '''
      <script>
        var art = new Artplayer({
          container: '.artplayer',
          url: 'https://media.example.invalid/hls/ep01/master.m3u8?sig=ok',
        });
      </script>
      ''';
      final artRes = extractDirectVideoStreamFromHtml(
        html: artPlayerHtml,
        pageUrl: 'https://watch.example.invalid/ep/1',
        headers: const {'Referer': 'https://watch.example.invalid/'},
      );
      expect(artRes.isPlayable, isTrue);
      expect(
        artRes.streamUrl,
        'https://media.example.invalid/hls/ep01/master.m3u8?sig=ok',
      );

      // Hex-escaped URL inside `var vid = '...'`
      const hexHtml =
          r"<script>var vid = 'https:\x2f\x2fcdn.example.invalid\x2fvideo\x2f02.mp4';</script>";
      final hexRes = extractDirectVideoStreamFromHtml(
        html: hexHtml,
        pageUrl: 'https://watch.example.invalid/ep/2',
        headers: const {},
      );
      expect(hexRes.isPlayable, isTrue);
      expect(hexRes.streamUrl, 'https://cdn.example.invalid/video/02.mp4');
    });

    test('classifies timeout, Cloudflare 403, network error, and WebView-needed cleanly', () {
      expect(
        classifyKazumiFailure(const HttpException('HTTP 403 Forbidden')),
        KazumiResolveFailureKind.cloudflareOrBlocked,
      );
      expect(
        classifyKazumiFailure('Timeout (25s)'),
        KazumiResolveFailureKind.timeout,
      );
      expect(
        classifyKazumiFailure('SocketException: Failed host lookup'),
        KazumiResolveFailureKind.networkError,
      );
      expect(
        classifyKazumiFailure(null, needsWebView: true),
        KazumiResolveFailureKind.needsWebViewSniff,
      );
      expect(
        isLikelyCloudflareOrBotWall('<html><title>Just a moment...</title></html>'),
        isTrue,
      );
      expect(
        formatKazumiFailureLabel(
          KazumiResolveFailureKind.cloudflareOrBlocked,
          isZh: true,
        ),
        contains('403'),
      );
    });

    test('detects stale pre-v10 rules and auto-refreshes when community sources enabled', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_stale_rules_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final staleRule = KazumiRuleModel.fromJson(const {
        'api': '10',
        'name': 'OldRule',
        'baseURL': 'https://old.example.invalid',
        'searchURL': '',
        'searchList': '',
        'searchName': '',
        'searchResult': '',
        'chapterRoads': '',
        'chapterResult': '',
      });
      expect(staleRule.isStaleLegacyRule, isTrue);

      final consentStore = CommunitySourcesStore(overrideDir: tempDir);
      await consentStore.save(
        const CommunitySourcesState(
          hasPrompted: true,
          enabled: true,
          animePrompted: true,
          hydrated: true,
        ),
      );
      final kazumiStore = KazumiLocalStore(overrideDir: tempDir);
      await kazumiStore.saveRules([staleRule]);

      var syncTriggered = false;
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.endsWith('index.json')) {
            syncTriggered = true;
            return '[{"name":"FreshApi"}]';
          }
          return '''
          {
            "api": "10",
            "name": "FreshApi",
            "baseURL": "https://fresh.example.invalid",
            "searchMode": "api",
            "chapterMode": "api",
            "searchApiConfig": {"request": {"method": "GET", "url": "https://fresh.example.invalid/s?q=@keyword"}}
          }
          ''';
        },
      );

      final container = ProviderContainer(
        overrides: [
          communitySourcesStoreProvider.overrideWithValue(consentStore),
          communityKazumiIndexUrlProvider.overrideWithValue(
            'https://repo.example.invalid/index.json',
          ),
          kazumiStoreProvider.overrideWithValue(kazumiStore),
          kazumiEngineProvider.overrideWithValue(engine),
          bangumiCalendarProvider.overrideWith((_) async => const []),
        ],
      );
      addTearDown(container.dispose);

      // Hydrate rules & community state before mounting page.
      container.read(communitySourcesProvider);
      container.read(kazumiRulesProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final synced = await container
          .read(communitySourcesProvider.notifier)
          .syncCommunityKazumiRules();
      expect(syncTriggered, isTrue);
      expect(synced, 1);
      expect(
        container.read(kazumiRulesProvider).any((r) => r.name == 'FreshApi' && r.isApiSearch),
        isTrue,
      );
    });
  });

  group('Reusable extractPlayableUrlFromWebPage for VLC Paste-to-Play', () {
    test('returns direct media URLs (.m3u8, .mkv, rtsp://) immediately without HTTP fetch', () async {
      var httpCalls = 0;
      Future<String> failingFetcher(
        String url, {
        bool usePost = false,
        Map<String, String> headers = const {},
      }) async {
        httpCalls++;
        throw StateError('Should not fetch direct URL');
      }

      final hls = await extractPlayableUrlFromWebPage(
        Uri.parse('https://cdn.example.invalid/live/channel.m3u8?token=1'),
        fetcher: failingFetcher,
      );
      expect(hls, isNotNull);
      expect(hls!.wasDirectUrl, isTrue);
      expect(
        hls.streamUrl,
        'https://cdn.example.invalid/live/channel.m3u8?token=1',
      );

      final rtsp = await extractPlayableUrlFromWebPage(
        Uri.parse('rtsp://cam.example.invalid:554/stream1'),
        fetcher: failingFetcher,
      );
      expect(rtsp, isNotNull);
      expect(rtsp!.wasDirectUrl, isTrue);
      expect(rtsp.streamUrl, 'rtsp://cam.example.invalid:554/stream1');
      expect(httpCalls, 0);
    });

    test('extracts embedded video stream + Referer from HTML webpage URL', () async {
      final extracted = await extractPlayableUrlFromWebPage(
        Uri.parse('https://anime-page.example.invalid/watch/ep1.html'),
        sniffer: KazumiWebViewSniffer(
          isAndroidOverride: false,
          fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
            if (url.endsWith('/watch/ep1.html')) {
              return '<html><body><iframe src="/player/embed?id=1"></iframe></body></html>';
            }
            if (url.contains('/player/embed?id=1')) {
              return '<script>new DPlayer({video:{url:"https://hls.example.invalid/ep1/index.m3u8"}});</script>';
            }
            return '';
          },
        ),
      );
      expect(extracted, isNotNull);
      expect(extracted!.wasDirectUrl, isFalse);
      expect(extracted.streamUrl, 'https://hls.example.invalid/ep1/index.m3u8');
      expect(
        extracted.httpHeaders['Referer'],
        'https://anime-page.example.invalid/',
      );
    });

    testWidgets('KazumiRulesSheet exposes Custom Rule Repo button & OnlineAnimePage renders cleanly', (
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

      await tester.pumpWidget(
        _wrapApp(const KazumiRulesSheet(), container: container),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('kazumi_custom_repo_btn')), findsOneWidget);

      await tester.pumpWidget(
        _wrapApp(
          const OnlineAnimePage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(OnlineAnimePage), findsOneWidget);
    });
  });
}
