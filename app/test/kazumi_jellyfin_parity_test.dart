import 'dart:async';
import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/anime/bangumi_anime_enricher.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/syncplay_sheet.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _sampleRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "WebViewRule",
  "version": "1.0",
  "useWebview": true,
  "adBlocker": true,
  "baseURL": "https://anime.example.invalid",
  "searchURL": "https://anime.example.invalid/search?q=@keyword",
  "searchList": "//li",
  "searchName": ".//a/text()",
  "searchResult": ".//a/@href",
  "chapterRoads": "//div[@class='road']",
  "chapterResult": ".//a[@href]",
  "referer": "https://anime.example.invalid/"
}
''';

const String _mockBangumiTrendingJson = '''
{
  "data": [
    {
      "id": 400602,
      "name": "Sousou no Frieren",
      "name_cn": "葬送的芙莉莲",
      "date": "2023-09-29",
      "rating": {"score": 9.1},
      "images": {"large": "https://bgm.example.invalid/frieren.jpg"}
    }
  ]
}
''';

const String _mockBangumiTagSearchJson = '''
{
  "results": 1,
  "list": [
    {
      "id": 315460,
      "name": "Mushoku Tensei",
      "name_cn": "无职转生",
      "air_date": "2021-01-10",
      "rating": {"score": 8.4},
      "images": {"large": "https://bgm.example.invalid/mushoku.jpg"}
    }
  ]
}
''';

class _MockSyncPlayTransport implements SyncPlayTransport {
  final StreamController<String> incoming = StreamController<String>.broadcast();
  final List<Map<String, dynamic>> sent = [];
  String? lastCreatedServer;
  String? lastJoinedCode;
  bool closed = false;

  @override
  Future<String> createRoom({
    required String serverBaseUrl,
    required String mediaId,
    required String title,
  }) async {
    lastCreatedServer = serverBaseUrl;
    return 'FIRA42';
  }

  @override
  Future<Stream<String>> connectWebSocket({
    required String serverBaseUrl,
    required String roomCode,
  }) async {
    lastJoinedCode = roomCode;
    return incoming.stream;
  }

  @override
  void sendText(String payload) {
    sent.add(jsonDecode(payload) as Map<String, dynamic>);
  }

  @override
  Future<void> close() async {
    closed = true;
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
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Kazumi AdBlocker & WebView Video Sniffer', () {
    test('blocks ad/tracker domains & prerolls while allowing clean HLS/MP4', () {
      expect(
        isKazumiAdOrTrackerUrl('https://googleads.g.doubleclick.net/ads/preroll.mp4'),
        isTrue,
      );
      expect(
        isKazumiAdOrTrackerUrl('https://cdn.example.invalid/adserver/banner_ad.mp4'),
        isTrue,
      );
      expect(
        isKazumiCandidateMediaUrl(
          'https://googleads.g.doubleclick.net/ads/preroll.mp4',
          adBlocker: true,
        ),
        isFalse,
      );
      expect(
        isKazumiCandidateMediaUrl(
          'https://stream.example.invalid/hls/ep01/index.m3u8?token=abc',
          adBlocker: true,
        ),
        isTrue,
      );
      expect(
        isKazumiCandidateMediaUrl(
          'https://stream.example.invalid/static/player.js',
          adBlocker: true,
        ),
        isFalse,
      );
      expect(
        isKazumiCandidateMediaUrl(
          'https://stream.example.invalid/hls/seg_0001.ts',
          adBlocker: true,
        ),
        isFalse,
      );
    });

    test('invokes Android MethodChannel dev.fira.player/sniffer with headers & adBlocker', () async {
      final rule = KazumiRuleModel.fromJson(
        jsonDecode(_sampleRuleJson) as Map<String, dynamic>,
      );
      const channel = MethodChannel(kKazumiSnifferChannelName);
      Map<dynamic, dynamic>? capturedArgs;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'sniffVideoUrl') {
              capturedArgs = call.arguments as Map<dynamic, dynamic>;
              return <String, dynamic>{
                'streamUrl': 'https://cdn.example.invalid/video/ep1.m3u8',
                'usedNativeWebView': true,
              };
            }
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final sniffer = KazumiWebViewSniffer(
        channel: channel,
        isAndroidOverride: true,
      );
      final res = await sniffer.sniff(
        rule: rule,
        pageUrl: 'https://anime.example.invalid/watch/1',
        timeout: const Duration(seconds: 10),
      );
      expect(res.isPlayable, isTrue);
      expect(res.usedNativeWebView, isTrue);
      expect(res.streamUrl, 'https://cdn.example.invalid/video/ep1.m3u8');
      expect(capturedArgs?['adBlocker'], isTrue);
      expect(capturedArgs?['timeoutMs'], 10000);
      expect(capturedArgs?['referer'], 'https://anime.example.invalid/');
    });

    test('desktop fallback follows nested iframe & decodes base64 player_aaaa URL', () async {
      final rule = KazumiRuleModel.fromJson(
        jsonDecode(_sampleRuleJson) as Map<String, dynamic>,
      );
      final encodedStream = base64Encode(
        utf8.encode('https://cdn.example.invalid/decoded/ep2.m3u8'),
      );
      final sniffer = KazumiWebViewSniffer(
        isAndroidOverride: false,
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url == 'https://anime.example.invalid/watch/2') {
            return '<html><body><iframe src="/embed/player?id=2"></iframe></body></html>';
          }
          if (url == 'https://anime.example.invalid/embed/player?id=2') {
            return '<script>var player_aaaa = {"url":"$encodedStream"};</script>';
          }
          return '';
        },
      );

      final res = await sniffer.sniff(
        rule: rule,
        pageUrl: 'https://anime.example.invalid/watch/2',
      );
      expect(res.isPlayable, isTrue);
      expect(res.usedNativeWebView, isFalse);
      expect(res.streamUrl, 'https://cdn.example.invalid/decoded/ep2.m3u8');
    });
  });

  group('Bangumi Trending / Tag Discovery & Watchlist Status Tabs', () {
    testWidgets('switches between Schedule, Trending (+tag filter), and Watchlist (+status filter)', (
      tester,
    ) async {
      final enricher = BangumiAnimeEnricher(
        memoryOnly: true,
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.contains('/v0/subjects?type=2&sort=rank')) {
            return _mockBangumiTrendingJson;
          }
          if (url.contains('/search/subject/')) {
            return _mockBangumiTagSearchJson;
          }
          return '{}';
        },
      );

      final container = ProviderContainer(
        overrides: [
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
          .importFromJsonString(_sampleRuleJson);
      await container
          .read(kazumiHistoryProvider.notifier)
          .setWatchStatus(
            ruleName: 'WebViewRule',
            title: '葬送的芙莉莲',
            detailUrl: 'https://anime.example.invalid/frieren',
            status: KazumiWatchStatus.watching,
          );
      await container
          .read(kazumiRulesProvider.notifier)
          .importFromJsonString(_sampleRuleJson);
      await container
          .read(kazumiHistoryProvider.notifier)
          .setWatchStatus(
            ruleName: 'WebViewRule',
            title: '进击的巨人',
            detailUrl: 'https://anime.example.invalid/aot',
            status: KazumiWatchStatus.completed,
          );

      await tester.pumpWidget(
        _wrapApp(
          const OnlineAnimePage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Trending tab.
      await tester.tap(find.text('Trending'));
      await tester.pumpAndSettle();
      expect(find.text('葬送的芙莉莲'), findsOneWidget);

      // Tap tag filter chip '奇幻'.
      await tester.tap(find.text('奇幻'));
      await tester.pumpAndSettle();
      expect(find.text('无职转生'), findsOneWidget);

      // Switch to Watchlist tab and filter by 'Completed'.
      await tester.tap(find.textContaining('Watchlist'));
      await tester.pumpAndSettle();
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.text('进击的巨人'), findsOneWidget);

      await tester.tap(find.text('Completed').first);
      await tester.pumpAndSettle();
      expect(find.text('进击的巨人'), findsOneWidget);
      expect(find.text('葬送的芙莉莲'), findsNothing);
    });
  });

  group('In-Player Cinema Drawers, Seekbar Thumbnail Bubble & Sleep Timer', () {
    test('PlayerQualityPreset rewrites Jellyfin/fira-node stream URI cleanly', () {
      const base = 'https://node.example.invalid/api/v1/stream/42?token=xyz';
      final p720 = PlayerQualityPreset.p720.buildStreamUri(base);
      expect(p720, contains('maxStreamingBitrate=4000000'));
      expect(p720, contains('maxHeight=720'));
      expect(p720, contains('token=xyz'));

      final restored = PlayerQualityPreset.original.buildStreamUri(p720);
      expect(restored, isNot(contains('maxStreamingBitrate')));
      expect(restored, contains('token=xyz'));
    });

    test('PlayerSleepTimerController ticks down, auto-pauses, and handles End of Episode', () async {
      var pauseCalls = 0;
      final ctrl = PlayerSleepTimerController(onTriggerPause: () => pauseCalls++);
      addTearDown(ctrl.dispose);

      ctrl.setPreset(
        PlayerSleepTimerPreset.min15,
        customDuration: const Duration(seconds: 1),
      );
      expect(ctrl.isActive, isTrue);
      expect(ctrl.formattedRemaining, '00:01');

      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(pauseCalls, 1);
      expect(ctrl.isActive, isFalse);

      ctrl.setPreset(PlayerSleepTimerPreset.endOfEpisode);
      expect(ctrl.formattedRemaining, 'EP');
      expect(ctrl.handleEpisodeCompleted(), isTrue);
      expect(pauseCalls, 2);
      expect(ctrl.isActive, isFalse);
    });

    testWidgets('Route switcher sheet switches route and dispatches episode selection', (
      tester,
    ) async {
      int? chosenRoute;
      int? chosenEp;
      final routes = [
        const PlayerRouteOption(
          name: 'Route 1',
          episodes: [
            PlayerRouteEpisode(name: 'EP 01', url: 'https://r1.example.invalid/1'),
          ],
        ),
        const PlayerRouteOption(
          name: 'Route 2',
          episodes: [
            PlayerRouteEpisode(name: 'EP 01 HD', url: 'https://r2.example.invalid/1'),
            PlayerRouteEpisode(name: 'EP 02 HD', url: 'https://r2.example.invalid/2'),
          ],
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () => showPlayerRoutesAndEpisodesSheet(
                ctx,
                routes: routes,
                activeRouteIndex: 0,
                activeEpisodeIndex: 0,
                onSelectEpisode: (r, e) {
                  chosenRoute = r;
                  chosenEp = e;
                },
              ),
              child: const Text('Open Routes'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Routes'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Route 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EP 02 HD'));
      await tester.pumpAndSettle();

      expect(chosenRoute, 1);
      expect(chosenEp, 1);
    });

    testWidgets('ChapterSeekbarTrack displays 16:9 SeekbarThumbnailBubble with chapter & time while scrubbing', (
      tester,
    ) async {
      const chapters = [
        FiraPlayerChapter(
          index: 0,
          title: 'Prologue',
          start: Duration.zero,
        ),
        FiraPlayerChapter(
          index: 1,
          title: 'Opening Theme',
          start: Duration(minutes: 2),
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: SizedBox(
              width: 500,
              height: 180,
              child: ChapterSeekbarTrack(
                valueMs: const Duration(minutes: 3, seconds: 15).inMilliseconds.toDouble(),
                bufferMs: const Duration(minutes: 5).inMilliseconds.toDouble(),
                maxMs: const Duration(minutes: 24).inMilliseconds.toDouble(),
                chapters: chapters,
                activeColor: FiraPalette.darkAccent,
                isScrubbing: true,
                onRequestTrickplayFrame: (pos) async => TrickplayPreviewFrame(
                  position: pos,
                  chapterTitle: 'Opening Theme',
                ),
                onChangeStart: () {},
                onChanged: (_) {},
                onChangeEnd: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('seekbar_thumbnail_bubble')), findsOneWidget);
      expect(find.text('03:15'), findsOneWidget);
      expect(find.text('Opening Theme'), findsOneWidget);
    });

    testWidgets('VideoPlayerTopBar shows SyncPlay participant count & Sleep Timer indicator', (
      tester,
    ) async {
      const target = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'uid-1',
        title: 'Demo Film',
        uri: 'https://node.example.invalid/stream/1',
        viaProxy: false,
        container: 'mp4',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 0,
      );
      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerTopBar(
            target: target,
            hasChapters: false,
            showStatsHud: false,
            sleepTimerLabel: '14:59',
            syncPlayParticipants: 3,
            onBack: () {},
            onOpenChapters: () {},
            onOpenDanmaku: () {},
            onCaptureScreenshot: () {},
            onOpenSleepTimer: () {},
            onOpenSyncPlay: () {},
            onOpenEngineSettings: () {},
            onOpenCast: () {},
            onToggleStatsHud: () {},
            onToggleLock: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('osd_syncplay_btn')), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.byKey(const Key('osd_sleep_timer_btn')), findsOneWidget);
    });
  });

  group('SyncPlay Protocol & Sheet', () {
    test('StateSync computes drift-compensated position & suppresses echo loops', () async {
      final transport = _MockSyncPlayTransport();
      addTearDown(transport.incoming.close);

      var remotePlays = 0;
      var remotePauses = 0;
      Duration? remoteSeekPos;

      late SyncPlayController ctrl;
      ctrl = SyncPlayController(
        transport: transport,
        onRemotePlay: () {
          remotePlays++;
          // Simulate player callback trying to echo Play back during remote apply.
          ctrl.sendPlay(const Duration(seconds: 60));
        },
        onRemotePause: () => remotePauses++,
        onRemoteSeek: (pos) => remoteSeekPos = pos,
      );
      addTearDown(ctrl.dispose);

      final code = await ctrl.createAndJoinRoom(
        serverBaseUrl: 'https://node.example.invalid',
        mediaId: 'item-99',
        title: 'Movie Night',
      );
      expect(code, 'FIRA42');
      expect(ctrl.isConnected, isTrue);
      expect(transport.lastJoinedCode, 'FIRA42');
      expect(transport.sent.first['type'], 'Join');

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      transport.incoming.add(
        jsonEncode({
          'type': 'StateSync',
          'position_ms': 60000,
          'playing': true,
          'server_time_ms': nowMs - 400,
          'participants': 4,
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(ctrl.participants, 4);
      expect(remotePlays, 1);
      expect(remotePauses, 0);
      expect(remoteSeekPos, isNotNull);
      expect(remoteSeekPos!.inMilliseconds, greaterThanOrEqualTo(60350));
      // Echo Play must NOT have been sent back.
      expect(transport.sent.where((e) => e['type'] == 'Play'), isEmpty);

      // Local user seek DOES broadcast.
      ctrl.sendSeek(const Duration(seconds: 90), playing: true);
      expect(transport.sent.last['type'], 'Seek');
      expect(transport.sent.last['position_ms'], 90000);

      await ctrl.leaveRoom();
      expect(ctrl.isConnected, isFalse);
      expect(transport.closed, isTrue);
    });

    testWidgets('SyncPlaySheet creates room, displays 6-char code, and leaves cleanly', (
      tester,
    ) async {
      final transport = _MockSyncPlayTransport();
      addTearDown(transport.incoming.close);
      final ctrl = SyncPlayController(transport: transport);
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        _wrapApp(
          SyncPlaySheet(
            controller: ctrl,
            mediaId: 'ep-1',
            title: 'Episode 1',
            initialServerUrl: 'https://node.example.invalid',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create Room'));
      await tester.pumpAndSettle();

      expect(find.text('FIRA42'), findsOneWidget);
      expect(find.text('1 watching'), findsOneWidget);

      await tester.tap(find.text('Leave Room'));
      await tester.pumpAndSettle();
      expect(find.text('Create Room'), findsOneWidget);
    });
  });
}
