import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/sources/bluray_folder_opener.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/rust/api.dart' as rust_api;
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _slowRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "RaceRule",
  "version": "1.0",
  "baseURL": "https://race.example.invalid",
  "searchURL": "https://race.example.invalid/search?q=@keyword",
  "searchList": "//li",
  "searchName": ".//a/text()",
  "searchResult": ".//a/@href",
  "chapterRoads": "//div[@class='r']",
  "chapterResult": ".//a"
}
''';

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
  group('KazumiRules Real-World Hardening', () {
    test('encodes CJK and spaces cleanly in index.json URL resolution', () {
      final base = Uri.parse(
        'https://rules.example.invalid/Predidit/KazumiRules/main/index.json',
      );
      expect(
        resolveKazumiIndexEntryUrl(base, {'name': '蜜柑 番剧'}),
        'https://rules.example.invalid/Predidit/KazumiRules/main/%E8%9C%9C%E6%9F%91%20%E7%95%AA%E5%89%A7.json',
      );
      expect(
        resolveKazumiIndexEntryUrl(base, {'name': 'Already.json'}),
        'https://rules.example.invalid/Predidit/KazumiRules/main/Already.json',
      );
      expect(
        resolveKazumiIndexEntryUrl(base, {
          'rule_url': 'sub dir/樱花 动漫.json',
        }),
        'https://rules.example.invalid/Predidit/KazumiRules/main/sub%20dir/%E6%A8%B1%E8%8A%B1%20%E5%8A%A8%E6%BC%AB.json',
      );
    });

    test('decodeKazumiHttpBytes falls back cleanly from invalid UTF-8 to Latin-1', () {
      expect(decodeKazumiHttpBytes(utf8.encode('葬送的芙莉莲')), '葬送的芙莉莲');
      // 0xE9 in ISO-8859-1 is 'é', invalid standalone UTF-8 byte.
      expect(decodeKazumiHttpBytes(<int>[0x63, 0x61, 0x66, 0xE9]), 'café');
    });

    test('defaultKazumiHttpFetch sends POST form body and follows 302 redirects', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? capturedMethod;
      String? capturedQuery;
      String? capturedBody;
      String? capturedContentType;

      server.listen((req) async {
        if (req.uri.path == '/search.php') {
          capturedMethod = req.method;
          capturedQuery = req.uri.query;
          capturedContentType = req.headers.contentType?.mimeType;
          capturedBody = await utf8.decoder.bind(req).join();
          req.response.statusCode = 302;
          req.response.headers.set(HttpHeaders.locationHeader, '/results');
          await req.response.close();
        } else if (req.uri.path == '/results') {
          req.response.statusCode = 200;
          req.response.write('OK:${req.method}');
          await req.response.close();
        }
      });

      final url =
          'http://127.0.0.1:${server.port}/search.php?wd=frieren&page=1';
      final body = await defaultKazumiHttpFetch(url, usePost: true);
      expect(body, 'OK:GET');
      expect(capturedMethod, 'POST');
      expect(capturedQuery, isEmpty);
      expect(capturedContentType, 'application/x-www-form-urlencoded');
      expect(capturedBody, 'wd=frieren&page=1');
    });

    test('fetchRulesFromUrl emits live onProgress counts', () async {
      final progress = <(int, int)>[];
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.endsWith('index.json')) {
            return '[{"name":"蜜柑 番剧"},{"name":"RaceRule"}]';
          }
          return _slowRuleJson;
        },
      );

      final rules = await engine.fetchRulesFromUrl(
        'https://rules.example.invalid/repo/index.json',
        onProgress: (done, total) => progress.add((done, total)),
      );
      expect(rules.length, 2);
      expect(progress.first, (0, 2));
      expect(progress.last, (2, 2));
    });

    testWidgets('OnlineAnimePage search cancellation token discards stale slow response', (
      tester,
    ) async {
      final slowCompleter = Completer<String>();
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) {
          if (url.contains('q=stale')) {
            return slowCompleter.future;
          }
          return Future.value(
            '<html><body><li><a href="/anime/fresh">Fresh Winner</a></li></body></html>',
          );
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
          .importFromJsonString(_slowRuleJson);

      await tester.pumpWidget(
        _wrapApp(
          const OnlineAnimePage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Trigger slow first query 'stale' via integrated search submit icon.
      await tester.enterText(find.byType(TextField).first, 'stale');
      await tester.pump();
      await tester.tap(find.byKey(const Key('anime_search_submit_btn')));
      await tester.pump();

      // Immediately submit faster second query 'fresh' while 'stale' is in flight.
      await tester.enterText(find.byType(TextField).first, 'fresh');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(find.text('Fresh Winner'), findsOneWidget);

      // Now complete the stale query — UI MUST NOT overwrite with stale result.
      slowCompleter.complete(
        '<html><body><li><a href="/anime/old">Stale Loser</a></li></body></html>',
      );
      await tester.pumpAndSettle();

      expect(find.text('Fresh Winner'), findsOneWidget);
      expect(find.text('Stale Loser'), findsNothing);
    });
  });

  group('IPTV Isolate Large Playlist, Auto-EPG & Debounced Search', () {
    test('parses 2,000-channel M3U inside Isolate.run and auto-fetches url-tvg EPG', () async {
      final buf = StringBuffer(
        '#EXTM3U url-tvg="https://epg.example.invalid/guide.xml"\n',
      );
      for (var i = 1; i <= 2000; i++) {
        buf.writeln(
          '#EXTINF:-1 tvg-id="ch.$i" tvg-chno="$i" group-title="Group ${i % 10}",Channel $i',
        );
        buf.writeln('https://live.example.invalid/stream/$i.m3u8');
      }

      var epgFetched = false;
      final container = ProviderContainer(
        overrides: [
          iptvStoreProvider.overrideWithValue(
            const IptvStore(memoryOnly: true),
          ),
          iptvHttpFetcherProvider.overrideWithValue((
            url, {
            Map<String, String> headers = const {},
          }) async {
            if (url == 'https://epg.example.invalid/guide.xml') {
              epgFetched = true;
              return '''
              <tv>
                <programme start="20260501120000 +0000" stop="20260501130000 +0000" channel="ch.1">
                  <title>Auto Fetched EPG Show</title>
                </programme>
              </tv>
              ''';
            }
            return '';
          }),
        ],
      );
      addTearDown(container.dispose);

      final record = await container
          .read(iptvStateProvider.notifier)
          .importM3uText(name: 'Big Playlist', content: buf.toString());

      expect(record.channels.length, 2000);
      expect(record.epgUrl, 'https://epg.example.invalid/guide.xml');

      // Allow auto-fetched EPG Isolate task to finish.
      for (var i = 0; i < 20 && !epgFetched; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(epgFetched, isTrue);
      final (nowProg, _) = container
          .read(iptvStateProvider)
          .epg
          .nowAndNext('ch.1', DateTime.utc(2026, 5, 1, 12, 30));
      expect(nowProg?.title, 'Auto Fetched EPG Show');

      // Verify channel zap queue builder.
      final queue = buildIptvChannelQueue(record.channels.take(5).toList(), 2);
      expect(queue.items.length, 5);
      expect(queue.hasPrevious, isTrue);
      expect(queue.hasNext, isTrue);
      expect(queue.nextItem?.title, 'Channel 4');
    });

    testWidgets('IptvPage debounces search input cleanly (200ms)', (tester) async {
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
        name: 'Debounce Test',
        autoFetchEpg: false,
        content: '''
#EXTM3U
#EXTINF:-1 group-title="News",Alpha News
https://live.example.invalid/alpha.m3u8
#EXTINF:-1 group-title="Sports",Omega Sports
https://live.example.invalid/omega.m3u8
''',
      );

      await tester.pumpWidget(
        _wrapApp(
          const IptvPage(autoPromptCommunitySources: false),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Omega');
      // Immediately before 200ms debounce, Alpha News is still visible.
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Alpha News'), findsOneWidget);

      // After debounce settles, only Omega Sports remains.
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(find.text('Omega Sports'), findsOneWidget);
      expect(find.text('Alpha News'), findsNothing);
    });
  });

  group('OpenList Source Dialog & Local Blu-ray BDMV Folder Opener', () {
    testWidgets('NetworkSourceDialog exposes first-class OpenList / Alist protocol option', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () => showNetworkSourceDialog(ctx),
              child: const Text('Open Network Dialog'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Network Dialog'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('SMB 2 / 3 (NAS)'));
      await tester.pumpAndSettle();
      expect(find.text('OpenList / Alist'), findsOneWidget);

      await tester.tap(find.text('OpenList / Alist').last);
      await tester.pumpAndSettle();
      expect(find.text('Password or API Token (OS Keychain)'), findsOneWidget);
    });

    testWidgets('SourcesPage exposes Open Blu-ray Folder (BDMV) quick action', (
      tester,
    ) async {
      await tester.pumpWidget(_wrapApp(const SourcesPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sources_more_menu_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sources_open_bluray_btn')), findsOneWidget);
    });

    test('detectLocalBlurayRoot finds BDMV/index.bdmv from disc root and BDMV subdir', () {
      final tempDir = Directory.systemTemp.createTempSync('fira_bdmv_detect_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      expect(detectLocalBlurayRoot(tempDir.path), isNull);

      final bdmvDir = Directory('${tempDir.path}${Platform.pathSeparator}BDMV')
        ..createSync(recursive: true);
      File('${bdmvDir.path}${Platform.pathSeparator}index.bdmv')
          .writeAsBytesSync(const [0x49, 0x4E, 0x44, 0x58]);

      expect(detectLocalBlurayRoot(tempDir.path), tempDir.path);
      expect(detectLocalBlurayRoot(bdmvDir.path), tempDir.path);

      final dto = rust_api.BlurayDiscMenuDto(
        discTitle: 'Sample Remux 4K',
        thumbnails: const [],
        hasHdmvMenu: true,
        hasBdjMenu: false,
        mainFeature: rust_api.BlurayPlaylistDto(
          playlistId: 800,
          name: '00800.mpls',
          version: '0200',
          durationMs: BigInt.from(7200000),
          segmentCount: 1,
          hasMultiAngle: false,
          chapters: [
            rust_api.BlurayChapterDto(
              index: 0,
              title: 'Chapter 1',
              startMs: BigInt.zero,
              playItemId: 0,
            ),
          ],
          videoStreams: const [
            rust_api.BlurayStreamSummaryDto(codec: 'HEVC', detail: '2160p'),
          ],
          audioStreams: const [
            rust_api.BlurayStreamSummaryDto(
              codec: 'TrueHD',
              detail: '7.1',
              language: 'eng',
            ),
          ],
          subtitleStreams: const [
            rust_api.BlurayStreamSummaryDto(codec: 'PGS', language: 'zho'),
          ],
        ),
        alternateEditions: const [],
        extras: const [],
      );
      final menu = buildBlurayDiscMenuFromDto(
        dto,
        fallbackTitle: 'Fallback',
        isNativeBdUri: true,
      );
      expect(menu.discTitle, 'Sample Remux 4K');
      expect(menu.hasHdmvMenu, isTrue);
      expect(menu.titlePlaylists.length, 1);
      expect(menu.activePlaylist?.videoSpec, 'HEVC · 2160p');
      expect(menu.activePlaylist?.audioTracks.first.codec, 'TrueHD');
      expect(menu.activePlaylist?.subtitleTracks.first.language, 'zho');
    });
  });
}
