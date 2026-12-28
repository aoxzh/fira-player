import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/plugins/community_source_browser_page.dart';
import 'package:fira_player/src/features/plugins/community_source_service.dart';
import 'package:fira_player/src/features/plugins/community_vod_feed_parser.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  });
}
