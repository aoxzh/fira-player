import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart'
    show activeFamilyProfileProvider;
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart'
    show FiraUserProfile;
import 'package:fira_player/src/features/anime/community_sources_consent.dart'
    show communityAppStoreChannelProvider;
import 'package:fira_player/src/features/plugins/community_source_browser_page.dart';
import 'package:fira_player/src/features/plugins/community_source_entry_card.dart';
import 'package:fira_player/src/features/plugins/community_source_service.dart';
import 'package:fira_player/src/features/plugins/community_vod_feed_parser.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RealHttpOverrides extends HttpOverrides {}

/// Deterministic public DNS resolver returning a public IPv4 address for
/// `*.example.invalid` test hosts without making real network calls.
Future<List<InternetAddress>> _fakePublicDns(String host) async {
  return [InternetAddress('93.184.216.34')];
}

CommunityHttpRawResponse _okTextResponse(
  String body, {
  Map<String, String> headers = const {},
}) {
  final bytes = utf8.encode(body);
  return CommunityHttpRawResponse(
    statusCode: 200,
    headers: headers,
    byteStream: Stream<List<int>>.value(bytes),
    contentLength: bytes.length,
  );
}

void main() {
  group('CommunityVodFeedParser — JSON VOD feeds', () {
    test(r'parses categories, pagination, multi-route $$$ and episodes', () {
      const payload = '''
      {
        "code": 1,
        "page": 2,
        "pagecount": 5,
        "limit": "20",
        "total": 95,
        "class": [
          {"type_id": 1, "type_name": "Sci-Fi", "type_pid": 0},
          {"type_id": 2, "type_name": "Documentary", "type_pid": 0}
        ],
        "list": [
          {
            "vod_id": 101,
            "vod_name": "Orbit Horizon",
            "vod_pic": "https://cdn.example.invalid/posters/101.jpg",
            "vod_remarks": "12 Episodes",
            "vod_content": "<p>Deep space&nbsp;exploration.<br/>Season 1.</p>",
            "vod_year": "2026",
            "vod_area": "Global",
            "type_id": 1,
            "type_name": "Sci-Fi",
            "vod_play_from": "HLS-Primary\$\$\$MP4-Mirror",
            "vod_play_url": "EP 1\$https://stream.example.invalid/101/ep1.m3u8#EP 2\$https://stream.example.invalid/101/ep2.m3u8#Bad\$javascript:alert(1)#File\$file:///etc/passwd\$\$\$HD 1\$https://mirror.example.invalid/101/ep1.mp4"
          }
        ]
      }
      ''';

      final page = CommunityVodFeedParser.parseJsonFeed(payload);
      expect(page.page, 2);
      expect(page.pageCount, 5);
      expect(page.total, 95);
      expect(page.categories, hasLength(2));
      expect(page.categories.first.id, '1');
      expect(page.categories.first.name, 'Sci-Fi');

      expect(page.items, hasLength(1));
      final item = page.items.first;
      expect(item.id, '101');
      expect(item.title, 'Orbit Horizon');
      expect(item.posterUrl, 'https://cdn.example.invalid/posters/101.jpg');
      expect(item.remarks, '12 Episodes');
      expect(item.description, 'Deep space exploration.\nSeason 1.');
      expect(item.year, '2026');
      expect(item.area, 'Global');

      expect(item.routes, hasLength(2));
      expect(item.routes[0].name, 'HLS-Primary');
      expect(item.routes[0].episodes, hasLength(2));
      expect(item.routes[0].episodes[0].title, 'EP 1');
      expect(
        item.routes[0].episodes[0].url,
        'https://stream.example.invalid/101/ep1.m3u8',
      );
      expect(item.routes[1].name, 'MP4-Mirror');
      expect(item.routes[1].episodes, hasLength(1));
      expect(
        item.routes[1].episodes[0].url,
        'https://mirror.example.invalid/101/ep1.mp4',
      );
    });

    test('enforces max 500 items per page and max 2000 episodes per route', () {
      final list = List.generate(
        560,
        (i) => {'vod_id': i + 1, 'vod_name': 'Item $i'},
      );
      final manyEpisodes = List.generate(
        2150,
        (i) => 'E${i + 1}\$https://stream.example.invalid/ep/$i.m3u8',
      ).join('#');
      list[0] = {
        'vod_id': 1,
        'vod_name': 'Huge Series',
        'vod_play_from': 'Main',
        'vod_play_url': manyEpisodes,
      };
      final page = CommunityVodFeedParser.parseJsonFeed(
        jsonEncode({'code': 1, 'page': 1, 'pagecount': 1, 'list': list}),
      );
      expect(page.items.length, kCommunityMaxItemsPerPage);
      expect(
        page.items.first.routes.first.episodes.length,
        kCommunityMaxEpisodesPerRoute,
      );
    });
  });

  group('CommunityVodFeedParser — XML VOD feeds', () {
    test('parses <rss><class><ty> and <list><video><dl><dd flag=...>', () {
      const xml = '''
      <?xml version="1.0" encoding="utf-8"?>
      <rss version="5.1">
        <class>
          <ty id="10">Open Films</ty>
          <ty id="11">Shorts &amp; Talks</ty>
        </class>
        <list page="1" pagecount="4" pagesize="20" recordcount="78">
          <video>
            <id>501</id>
            <name><![CDATA[Solar Wind]]></name>
            <pic>https://cdn.example.invalid/posters/501.png</pic>
            <note>4K HDR</note>
            <year>2025</year>
            <area>EU</area>
            <des><![CDATA[Independent sci-fi &amp; short film.]]></des>
            <dl>
              <dd flag="HLS"><![CDATA[Part 1\$https://stream.example.invalid/501/p1.m3u8#Part 2\$https://stream.example.invalid/501/p2.m3u8#Drop\$ftp://bad.example.invalid/x.mp4]]></dd>
              <dd flag="Direct">Full\$https://direct.example.invalid/501/full.mp4</dd>
            </dl>
          </video>
        </list>
      </rss>
      ''';

      final page = CommunityVodFeedParser.parseFeed(xml);
      expect(page.page, 1);
      expect(page.pageCount, 4);
      expect(page.total, 78);
      expect(page.categories, hasLength(2));
      expect(page.categories[1].name, 'Shorts & Talks');

      expect(page.items, hasLength(1));
      final item = page.items.first;
      expect(item.id, '501');
      expect(item.title, 'Solar Wind');
      expect(item.remarks, '4K HDR');
      expect(item.description, 'Independent sci-fi & short film.');
      expect(item.routes, hasLength(2));
      expect(item.routes[0].name, 'HLS');
      expect(item.routes[0].episodes, hasLength(2));
      expect(item.routes[1].name, 'Direct');
      expect(item.routes[1].episodes.single.title, 'Full');
    });
  });

  group('CommunityVodFeedParser — Subscription Manifest', () {
    test('parses object and array manifests and caps at 200 sources', () {
      const objectManifest = '''
      {
        "name": "Community Test Pack",
        "author": "Tester",
        "sources": [
          {
            "id": "alpha",
            "name": "Alpha Feed",
            "apiUrl": "https://alpha.example.invalid/api/vod",
            "format": "json",
            "description": "JSON fixture"
          },
          {
            "id": "invalid_scheme",
            "name": "Bad Scheme",
            "apiUrl": "file:///etc/passwd"
          }
        ]
      }
      ''';

      final parsed = CommunityVodFeedParser.parseSubscriptionManifest(
        objectManifest,
      );
      expect(parsed.name, 'Community Test Pack');
      expect(parsed.sources, hasLength(1));
      expect(parsed.sources.first.id, 'alpha');
      expect(parsed.sources.first.isCommunityUnofficial, isTrue);

      final hugeArray = List.generate(
        240,
        (i) => {
          'id': 's_$i',
          'name': 'Source $i',
          'apiUrl': 'https://s$i.example.invalid/vod',
        },
      );
      final capped = CommunityVodFeedParser.parseSubscriptionManifest(
        jsonEncode(hugeArray),
      );
      expect(capped.sources.length, kCommunityMaxManifestSources);
      expect(capped.truncated, isTrue);
    });
  });

  group('CommunitySsrfGuard & CommunityHardenedHttpClient', () {
    final guard = CommunitySsrfGuard(dnsLookup: _fakePublicDns);

    final blockedTargets = <String>[
      'http://127.0.0.1/api',
      'http://localhost/api',
      'http://[::1]/api',
      'http://10.0.0.1/api',
      'http://172.16.12.3/api',
      'http://192.168.1.10/api',
      'http://169.254.169.254/latest/meta-data/',
      'http://[::ffff:169.254.169.254]/latest/meta-data/',
      'http://[::ffff:127.0.0.1]/api',
      'http://[::ffff:10.0.0.1]/api',
      'http://[fd00:ec2::1]/latest/meta-data/',
      'http://[fd00:ec2::254]/',
      'http://[fc00::1]/api',
      'http://[fe80::1]/api',
      'http://[fe80::1%25eth0]/api',
      'file:///etc/passwd',
      'ftp://files.example.invalid/feed.json',
      'javascript:alert(1)',
      'https://user:pass@feed.example.invalid/api',
      'http://2130706433/api',
      'http://0177.0.0.1/api',
    ];

    for (final target in blockedTargets) {
      test('blocks SSRF / unsafe target: $target', () async {
        await expectLater(
          guard.validateUrlString(target),
          throwsA(
            isA<CommunitySourceException>().having(
              (e) => e.code,
              'code',
              anyOf(
                CommunitySourceErrorCode.ssrfBlocked,
                CommunitySourceErrorCode.invalidUrl,
              ),
            ),
          ),
        );
      });
    }

    test('blocks hostname resolving via DNS to metadata/private IP', () async {
      final rebindGuard = CommunitySsrfGuard(
        dnsLookup: (_) async => [InternetAddress('169.254.169.254')],
      );
      await expectLater(
        rebindGuard.validateUrlString('https://rebind.example.invalid/feed'),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.ssrfBlocked,
          ),
        ),
      );
    });

    test('re-validates redirect hops and blocks redirect to private IP', () async {
      final requestedUris = <Uri>[];
      final receivedHeaders = <Map<String, String>>[];
      final client = CommunityHardenedHttpClient(
        ssrfGuard: guard,
        transport: (uri, {required headers, required timeout}) async {
          requestedUris.add(uri);
          receivedHeaders.add(headers);
          if (uri.host == 'start.example.invalid') {
            return CommunityHttpRawResponse(
              statusCode: 302,
              headers: const {'location': 'http://169.254.169.254/latest/'},
              byteStream: const Stream<List<int>>.empty(),
            );
          }
          return _okTextResponse('{"code":1,"list":[]}');
        },
      );

      await expectLater(
        client.getText('https://start.example.invalid/feed'),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.ssrfBlocked,
          ),
        ),
      );
      expect(requestedUris, hasLength(1));
      expect(receivedHeaders.single.containsKey('Cookie'), isFalse);
      expect(receivedHeaders.single.containsKey('Authorization'), isFalse);
    });

    test('rejects redirect chains exceeding max 5 hops', () async {
      var hopCount = 0;
      final client = CommunityHardenedHttpClient(
        ssrfGuard: guard,
        transport: (uri, {required headers, required timeout}) async {
          hopCount++;
          return CommunityHttpRawResponse(
            statusCode: 302,
            headers: {
              'location': 'https://hop$hopCount.example.invalid/next',
            },
            byteStream: const Stream<List<int>>.empty(),
          );
        },
      );

      await expectLater(
        client.getText('https://hop0.example.invalid/start'),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.redirectLimitExceeded,
          ),
        ),
      );
      expect(hopCount, kCommunityMaxRedirects + 1);
    });

    test('aborts chunked streaming response exceeding 4 MiB cap', () async {
      var chunksEmitted = 0;
      Stream<List<int>> oversizedStream() async* {
        final oneMiB = List<int>.filled(1024 * 1024, 65);
        for (var i = 0; i < 10; i++) {
          chunksEmitted++;
          yield oneMiB;
        }
      }

      final client = CommunityHardenedHttpClient(
        ssrfGuard: guard,
        transport: (uri, {required headers, required timeout}) async {
          return CommunityHttpRawResponse(
            statusCode: 200,
            headers: const {},
            contentLength: -1, // chunked transfer, unknown length
            byteStream: oversizedStream(),
          );
        },
      );

      await expectLater(
        client.getText('https://large.example.invalid/feed'),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.responseTooLarge,
          ),
        ),
      );
      // Must abort immediately at chunk 5 (> 4 MiB) without reading all 10.
      expect(chunksEmitted, lessThanOrEqualTo(6));
    });
  });

  group('CommunitySourceService — gating, consent & external import', () {
    test('defaults OFF with zero sources and blocks before disclaimer', () async {
      final service = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        httpClient: CommunityHardenedHttpClient(
          ssrfGuard: CommunitySsrfGuard(dnsLookup: _fakePublicDns),
          transport: (_, {required headers, required timeout}) async =>
              _okTextResponse('{"code":1,"list":[]}'),
        ),
        isAppStoreBuildOverride: false,
      );

      expect(service.isAvailable(isKidsMode: false), isTrue);
      expect(service.isAvailable(isKidsMode: true), isFalse);
      expect(await service.isEnabled(), isFalse);
      expect(await service.hasAcceptedDisclaimer(), isFalse);
      expect(await service.listSources(), isEmpty);

      await expectLater(
        service.importSingleSource(
          name: 'Blocked',
          apiUrl: 'https://feed.example.invalid/vod',
        ),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.disclaimerRequired,
          ),
        ),
      );

      await service.acceptDisclaimer();
      expect(await service.hasAcceptedDisclaimer(), isTrue);
      expect(await service.isEnabled(), isTrue);

      final added = await service.importSingleSource(
        name: 'My Feed',
        apiUrl: 'https://feed.example.invalid/vod',
      );
      expect((await service.listSources()).length, 1);

      await service.toggleSource(added.id, false);
      expect((await service.listSources()).single.enabled, isFalse);

      await service.revokeDisclaimerAndClear();
      expect(await service.hasAcceptedDisclaimer(), isFalse);
      expect(await service.isEnabled(), isFalse);
      expect(await service.listSources(), isEmpty);
    });

    test('App Store build guard disables availability completely', () async {
      final service = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        isAppStoreBuildOverride: true,
      );
      expect(service.isAvailable(isKidsMode: false), isFalse);
      expect(await service.isEnabled(), isFalse);
      await expectLater(
        service.acceptDisclaimer(),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.unavailable,
          ),
        ),
      );
    });

    test('importFromExternalPayload supports fira:// and JSON manifest', () async {
      final service = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        httpClient: CommunityHardenedHttpClient(
          ssrfGuard: CommunitySsrfGuard(dnsLookup: _fakePublicDns),
          transport: (_, {required headers, required timeout}) async =>
              _okTextResponse('{"code":1,"list":[]}'),
        ),
        isAppStoreBuildOverride: false,
      );
      await service.acceptDisclaimer();

      final deepLinkResult = await service.importFromExternalPayload(
        'fira://community-source?url=https%3A%2F%2Fpush.example.invalid%2Fvod&name=PhonePush',
      );
      expect(deepLinkResult.importedSources, hasLength(1));
      expect(deepLinkResult.importedSources.first.name, 'PhonePush');

      final manifestResult = await service.importFromExternalPayload(
        jsonEncode({
          'name': 'Shared Pack',
          'sources': [
            {
              'id': 'pack_1',
              'name': 'Pack Feed',
              'apiUrl': 'https://pack.example.invalid/vod',
            },
          ],
        }),
      );
      expect(manifestResult.manifestName, 'Shared Pack');
      expect(manifestResult.importedSources.single.id, 'pack_1');
      expect((await service.listSources()).length, 2);
    });
  });

  group('CommunitySourceBrowserPage — widget tests', () {
    Widget wrapApp(Widget child) {
      return MaterialApp(
        theme: firaDarkTheme(),
        home: child,
      );
    }

    testWidgets('shows blocked state when Kids Mode or App Store build active', (
      tester,
    ) async {
      final service = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        isAppStoreBuildOverride: false,
      );
      await tester.pumpWidget(
        wrapApp(
          CommunitySourceBrowserPage(service: service, isKidsMode: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('community_unavailable_state')), findsOneWidget);
      expect(find.text('Blocked in Kids Mode'), findsOneWidget);

      final appStoreService = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        isAppStoreBuildOverride: true,
      );
      await tester.pumpWidget(
        wrapApp(CommunitySourceBrowserPage(service: appStoreService)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unavailable on App Store Build'), findsOneWidget);
    });

    testWidgets(
      'gates behind disclaimer dialog, imports source, browses and plays stream',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeFeedJson = jsonEncode({
          'code': 1,
          'page': 1,
          'pagecount': 1,
          'total': 1,
          'class': [
            {'type_id': 7, 'type_name': 'Sci-Fi'},
          ],
          'list': [
            {
              'vod_id': 42,
              'vod_name': 'Starlight Test',
              'vod_remarks': 'HD',
              'vod_year': '2026',
              'vod_area': 'Earth',
              'vod_content': 'A fixture movie.',
              'vod_play_from': 'RouteA\$\$\$RouteB',
              'vod_play_url':
                  'Ep1\$https://cdn.example.invalid/42/ep1.m3u8\$\$\$Alt1\$https://cdn.example.invalid/42/alt1.mp4',
            },
          ],
        });

        final service = CommunitySourceService(
          store: MemoryCommunitySourceStore(),
          httpClient: CommunityHardenedHttpClient(
            ssrfGuard: CommunitySsrfGuard(dnsLookup: _fakePublicDns),
            transport: (_, {required headers, required timeout}) async =>
                _okTextResponse(fakeFeedJson),
          ),
          isAppStoreBuildOverride: false,
        );

        String? playedTitle;
        String? playedUrl;
        String? playedSource;

        await tester.pumpWidget(
          wrapApp(
            CommunitySourceBrowserPage(
              service: service,
              onPlayStream: ({
                required String title,
                required String url,
                required String sourceName,
              }) {
                playedTitle = title;
                playedUrl = url;
                playedSource = sourceName;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Persistent "Community · Unofficial" banner + consent gate visible.
        expect(
          find.byKey(const Key('community_unofficial_banner')),
          findsOneWidget,
        );
        expect(find.text('Community · Unofficial'), findsWidgets);
        expect(find.byKey(const Key('community_consent_gate')), findsOneWidget);

        // Open disclaimer dialog; confirm button disabled until checkbox checked.
        await tester.tap(
          find.byKey(const Key('community_open_disclaimer_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('community_source_disclaimer_dialog')),
          findsOneWidget,
        );
        final confirmBtnBefore = tester.widget<FilledButton>(
          find.byKey(const Key('community_disclaimer_confirm_btn')),
        );
        expect(confirmBtnBefore.onPressed, isNull);

        await tester.tap(find.byKey(const Key('community_disclaimer_checkbox')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('community_disclaimer_confirm_btn')),
        );
        await tester.pumpAndSettle();

        // Now unlocked; add a community source via modal.
        expect(find.byKey(const Key('community_add_source_btn')), findsOneWidget);
        await tester.tap(find.byKey(const Key('community_add_source_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('community_import_name_input')),
          'Example Community',
        );
        await tester.enterText(
          find.byKey(const Key('community_import_url_input')),
          'https://feed.example.invalid/api/vod',
        );
        await tester.tap(find.byKey(const Key('community_import_submit_btn')));
        await tester.pumpAndSettle();

        // Source pill, category chip, and poster card rendered.
        expect(find.text('Example Community'), findsOneWidget);
        expect(find.text('Sci-Fi'), findsOneWidget);
        expect(find.byKey(const Key('community_vod_card_42')), findsOneWidget);
        expect(find.text('Starlight Test'), findsOneWidget);

        // Open item detail sheet, switch to RouteB, and tap episode.
        await tester.tap(find.byKey(const Key('community_vod_card_42')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('community_route_chip_1')), findsOneWidget);
        await tester.tap(find.byKey(const Key('community_route_chip_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('community_episode_btn_1_0')));
        await tester.pumpAndSettle();

        expect(playedTitle, 'Starlight Test · Alt1');
        expect(playedUrl, 'https://cdn.example.invalid/42/alt1.mp4');
        expect(playedSource, 'Example Community');
      },
    );

    test('SSRF hardening: pins validated IP, fails closed on null remoteAddress, rejects unsafe posters & episodes', () async {
      // 1. Fail closed when requireRemoteAddress == true and remoteAddress == null.
      final strictClient = CommunityHardenedHttpClient(
        ssrfGuard: CommunitySsrfGuard(dnsLookup: _fakePublicDns),
        requireRemoteAddress: true,
        transport: (_, {required headers, required timeout}) async =>
            _okTextResponse('{"code":1,"list":[]}'),
      );
      await expectLater(
        strictClient.getText('https://strict.example.invalid/feed'),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.ssrfBlocked,
          ),
        ),
      );

      // 2. Real HttpServer test proving HttpClient.connectionFactory pins validated IP
      //    without secondary DNS lookup and preserves original Host header.
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        try {
          String? capturedHost;
          server.listen((req) async {
            capturedHost = req.headers.value(HttpHeaders.hostHeader);
            req.response
              ..statusCode = 200
              ..write('{"code":1,"list":[]}');
            await req.response.close();
          });

          final pinnedClient = CommunityHardenedHttpClient(
            ssrfGuard: CommunitySsrfGuard(
              dnsLookup: (_) async => [InternetAddress.loopbackIPv4],
              allowLoopbackForTest: true,
            ),
          );
          final body = await pinnedClient.getText(
            'http://rebind.example.invalid:${server.port}/vod',
          );
          expect(body, '{"code":1,"list":[]}');
          expect(capturedHost, 'rebind.example.invalid:${server.port}');
        } finally {
          await server.close(force: true);
        }
      }, _RealHttpOverrides());

      // 3. Feed parser rejects non-public/obfuscated/userinfo URLs for posters & episodes.
      final unsafeFeed = jsonEncode({
        'code': 1,
        'list': [
          {
            'vod_id': 1,
            'vod_name': 'Unsafe Poster & Episodes',
            'vod_pic': 'http://169.254.169.254/latest/meta-data/',
            'vod_play_from': 'Main',
            'vod_play_url':
                'Loop\$http://127.0.0.1/a.m3u8#Obf\$http://2130706433/b.m3u8#Cred\$https://u:p@cdn.example.invalid/c.m3u8#Zone\$http://[fe80::1%25eth0]/d.m3u8#Ok\$https://cdn.example.invalid/ok.m3u8',
          },
        ],
      });
      final parsed = CommunityVodFeedParser.parseJsonFeed(unsafeFeed);
      expect(parsed.items.single.posterUrl, isNull);
      expect(parsed.items.single.routes.single.episodes, hasLength(1));
      expect(
        parsed.items.single.routes.single.episodes.single.url,
        'https://cdn.example.invalid/ok.m3u8',
      );

      // 4. Multiline episodes with '#' in titles are not split on '#'.
      final multiline = CommunityVodFeedParser.parsePlayRoutes(
        playFrom: 'Main',
        playUrl:
            'Ep #1\$https://cdn.example.invalid/1.m3u8\nEp #2\$https://cdn.example.invalid/2.m3u8',
      );
      expect(multiline.single.episodes, hasLength(2));
      expect(multiline.single.episodes[0].title, 'Ep #1');
      expect(multiline.single.episodes[1].title, 'Ep #2');

      // 5. XML _extractTags skips CDATA and comments during opening scan.
      const xmlWithCdata = '''
      <rss><list page="1" pagecount="1">
        <!-- <video><id>999</id><name>Commented Out</name></video> -->
        <video>
          <id>7</id>
          <name><![CDATA[Real <video> Title]]></name>
          <des><![CDATA[<name>Fake Inside CDATA</name>]]></des>
          <pic>http://127.0.0.1/ssrf.jpg</pic>
        </video>
      </list></rss>
      ''';
      final xmlPage = CommunityVodFeedParser.parseXmlFeed(xmlWithCdata);
      expect(xmlPage.items, hasLength(1));
      expect(xmlPage.items.single.id, '7');
      expect(xmlPage.items.single.title, 'Real <video> Title');
      expect(xmlPage.items.single.posterUrl, isNull);
    });

    test('setEnabled(false) blocks _requireReady, external import wraps parseError, FNV-1a UID deterministic, provider respects App Store channel', () async {
      final service = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        httpClient: CommunityHardenedHttpClient(
          ssrfGuard: CommunitySsrfGuard(dnsLookup: _fakePublicDns),
          transport: (_, {required headers, required timeout}) async =>
              _okTextResponse('{"code":1,"list":[]}'),
        ),
        isAppStoreBuildOverride: false,
      );
      await service.acceptDisclaimer();
      final src = await service.importSingleSource(
        name: 'Feed',
        apiUrl: 'https://feed.example.invalid/vod',
      );

      // Disabling master toggle MUST block browse/import via _requireReady().
      await service.setEnabled(false);
      await expectLater(
        service.browse(src),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.unavailable,
          ),
        ),
      );
      // Re-enabling works cleanly without deadlock.
      await service.setEnabled(true);
      expect((await service.browse(src)).items, isEmpty);

      // Invalid manifest JSON wraps FormatException into CommunitySourceException(parseError).
      await expectLater(
        service.importFromExternalPayload('{"sources":[]}'),
        throwsA(
          isA<CommunitySourceException>().having(
            (e) => e.code,
            'code',
            CommunitySourceErrorCode.parseError,
          ),
        ),
      );

      // Deterministic FNV-1a UID & QR payload kind filter.
      final uid1 = communityStreamItemUid('https://cdn.example.invalid/a.m3u8');
      final uid2 = communityStreamItemUid('https://cdn.example.invalid/a.m3u8');
      expect(uid1, equals(uid2));
      expect(uid1, startsWith('community:'));
      expect(isAcceptedCommunityQrPayloadKind('community_source'), isTrue);
      expect(isAcceptedCommunityQrPayloadKind('server_url'), isTrue);
      expect(isAcceptedCommunityQrPayloadKind('tmdb_key'), isFalse);
      expect(isAcceptedCommunityQrPayloadKind('subtitle_file'), isFalse);

      // communitySourceServiceProvider wired to communityAppStoreChannelProvider.
      final container = ProviderContainer(
        overrides: [communityAppStoreChannelProvider.overrideWithValue(true)],
      );
      addTearDown(container.dispose);
      expect(
        container.read(communitySourceServiceProvider).isAvailable(isKidsMode: false),
        isFalse,
      );
    });

    testWidgets(
      'browser guards destructive revoke with confirmation, shows single error with Retry, drops stale feed, wraps poster in TvFocusableCard, and validates episode SSRF',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var failFeed = true;
        final slowSource1 = Completer<CommunityHttpRawResponse>();
        var dnsToPrivate = false;
        final service = CommunitySourceService(
          store: MemoryCommunitySourceStore(),
          httpClient: CommunityHardenedHttpClient(
            ssrfGuard: CommunitySsrfGuard(
              dnsLookup: (host) async => dnsToPrivate
                  ? [InternetAddress('169.254.169.254')]
                  : [InternetAddress('93.184.216.34')],
            ),
            transport: (uri, {required headers, required timeout}) async {
              if (uri.host == 'slow.example.invalid') {
                return slowSource1.future;
              }
              if (failFeed) {
                return const CommunityHttpRawResponse(
                  statusCode: 500,
                  headers: {},
                  byteStream: Stream<List<int>>.empty(),
                );
              }
              return _okTextResponse(
                jsonEncode({
                  'code': 1,
                  'list': [
                    {
                      'vod_id': 9,
                      'vod_name': 'Fast Film',
                      'vod_remarks': '4K',
                      'vod_play_from': 'Main',
                      'vod_play_url': 'Ep 1\$https://rebind-ep.example.invalid/1.m3u8',
                    },
                  ],
                }),
              );
            },
          ),
          isAppStoreBuildOverride: false,
        );
        await service.acceptDisclaimer();
        await service.importSingleSource(
          id: 'fast',
          name: 'Fast Feed',
          apiUrl: 'https://fast.example.invalid/vod',
        );
        await service.importSingleSource(
          id: 'slow',
          name: 'Slow Feed',
          apiUrl: 'https://slow.example.invalid/vod',
        );

        String? playedUrl;
        var currentProfile = FiraUserProfile.defaultOwner;
        final container = ProviderContainer(
          overrides: [
            activeFamilyProfileProvider.overrideWith((_) async => currentProfile),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: wrapApp(
              CommunitySourceBrowserPage(
                service: service,
                onPlayStream: ({
                  required String title,
                  required String url,
                  required String sourceName,
                }) => playedUrl = url,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Feed error shows single error state with Retry (NOT "No Videos Found").
        expect(find.byKey(const Key('community_feed_error_state')), findsOneWidget);
        expect(find.byKey(const Key('community_feed_retry_btn')), findsOneWidget);
        expect(find.text('No Videos Found'), findsNothing);

        // Retry succeeds -> TvFocusableCard rendered.
        failFeed = false;
        await tester.tap(find.byKey(const Key('community_feed_retry_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(TvFocusableCard), findsOneWidget);

        // Stale feed race: select slow source, switch back to fast, then complete slow -> fast stays!
        await tester.tap(find.byKey(const Key('community_source_pill_slow')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('community_source_pill_fast')));
        await tester.pumpAndSettle();
        slowSource1.complete(
          _okTextResponse(
            jsonEncode({
              'code': 1,
              'list': [
                {'vod_id': 99, 'vod_name': 'Stale Clobber Film'},
              ],
            }),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Fast Film'), findsOneWidget);
        expect(find.text('Stale Clobber Film'), findsNothing);

        // Open detail & simulate DNS rebinding to metadata IP at episode play time -> blocked!
        await tester.tap(find.byKey(const Key('community_vod_card_9')));
        await tester.pumpAndSettle();
        dnsToPrivate = true;
        await tester.tap(find.byKey(const Key('community_episode_btn_0_0')));
        await tester.pumpAndSettle();
        expect(playedUrl, isNull);
        expect(find.byKey(const Key('community_detail_retry_btn')), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const Key('community_detail_retry_btn')))).pop();
        await tester.pumpAndSettle();

        // Revoke-All requires confirmation dialog before clearing.
        await tester.tap(find.byKey(const Key('community_revoke_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('community_revoke_confirm_btn')), findsOneWidget);
        expect((await service.listSources()).length, 2); // NOT cleared yet
        await tester.tap(find.byKey(const Key('community_revoke_confirm_btn')));
        await tester.pumpAndSettle();
        expect(await service.listSources(), isEmpty);

        // Live Kids Mode switch via activeFamilyProfileProvider immediately blocks browser!
        currentProfile = const FiraUserProfile(
          id: 2,
          uid: 'kids',
          name: 'Kids',
          avatarColor: '#34C759',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        );
        container.invalidate(activeFamilyProfileProvider);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('community_unavailable_state')), findsOneWidget);
      },
    );

    testWidgets('disclaimer dialog scrolls clauses with D-Pad arrowDown', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = CommunitySourceService(
        store: MemoryCommunitySourceStore(),
        isAppStoreBuildOverride: false,
      );
      await tester.pumpWidget(
        wrapApp(CommunitySourceBrowserPage(service: service)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('community_open_disclaimer_btn')));
      await tester.pumpAndSettle();

      final scrollView = tester.widget<SingleChildScrollView>(
        find.byKey(const Key('community_disclaimer_scroll_view')),
      );
      final before = scrollView.controller!.offset;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(scrollView.controller!.offset, greaterThan(before));
    });
  });
}
