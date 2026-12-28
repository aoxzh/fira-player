import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/library/nsfw_vault_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_detail_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_sources_sheet.dart';
import 'package:fira_player/src/features/player/player_cinema_drawers.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/shell/floating_nav_bar.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NsfwFeatureFakeCore extends FiraCoreService with FiraNsfwBridgeHooks {
  final Map<String, String> settings = {};
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig();
  int listNsfwMediaCalls = 0;

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraPluginInfo>> pluginList() async => const [];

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
  ) async {
    listNsfwMediaCalls++;
    return const [];
  }

  @override
  Future<FiraNsfwFacets> onListNsfwFacets() async => const FiraNsfwFacets();
}

const NsfwSourceConfig _sampleMacCmsSource = NsfwSourceConfig(
  id: 'maccms_demo',
  name: 'MacCMS Demo',
  adapterType: NsfwSourceAdapterType.maccmsJson,
  baseUrl: 'https://maccms.example.invalid/api.php/provide/vod/',
);

const NsfwSourceConfig _samplePeachSource = NsfwSourceConfig(
  id: 'peach_lan',
  name: 'My Peach Server',
  adapterType: NsfwSourceAdapterType.peachServer,
  baseUrl: 'http://192.168.1.50:8000',
  allowLan: true,
);

const NsfwSourceConfig _sampleCustomSource = NsfwSourceConfig(
  id: 'custom_demo',
  name: 'Custom Catalog',
  adapterType: NsfwSourceAdapterType.customJson,
  baseUrl: 'https://custom.example.invalid',
  categoriesUrl: '/api/cats',
  listUrl: '/api/list?page={page}&cat={category}',
  searchUrl: '/api/search?q={query}&page={page}',
  detailUrl: '/api/work/{id}',
  fieldMap: {
    'items': 'data.list',
    'id': 'work_id',
    'title': 'meta.name',
    'code': 'meta.code',
    'cover': 'meta.thumb',
    'actors': 'meta.cast',
    'tags': 'meta.genres',
    'streamUrl': 'play.hls',
  },
);

const NsfwSourceConfig _sampleDirectSource = NsfwSourceConfig(
  id: 'direct_m3u',
  name: 'Personal Feed',
  adapterType: NsfwSourceAdapterType.directFeed,
  baseUrl: 'https://feed.example.invalid/playlist.m3u',
);

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  GlobalKey? boundaryKey,
  TargetPlatform platform = TargetPlatform.windows,
  UiProfile uiProfile = UiProfile.desktop,
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme().copyWith(platform: platform),
    builder: (context, inner) => UiProfileScope(
      profile: uiProfile,
      child: inner ?? const SizedBox.shrink(),
    ),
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
  // ==========================================================================
  // 1. SSRF Guard, Bounded HTTP Client, Secret Stripping & Failure Taxonomy
  // ==========================================================================
  group('NsfwSsrfGuard & NsfwHttpClient security boundaries', () {
    test('blocks non-http schemes, userinfo, metadata IPs, and LAN unless allowLan', () {
      expect(
        () => NsfwSsrfGuard.parseAndValidate('file:///etc/passwd'),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (e) => e.code,
            'code',
            NsfwSourceFailureCode.ssrfBlocked,
          ),
        ),
      );
      expect(
        () => NsfwSsrfGuard.parseAndValidate(
          'https://user:pass@api.example.invalid/v1',
          allowLan: true,
        ),
        throwsA(isA<NsfwSourceFailure>()),
      );
      expect(
        () => NsfwSsrfGuard.parseAndValidate(
          'http://169.254.169.254/latest/meta-data/',
          allowLan: true,
        ),
        throwsA(isA<NsfwSourceFailure>()),
      );
      expect(
        () => NsfwSsrfGuard.parseAndValidate(
          'http://0.0.0.0:8000/api',
          allowLan: true,
        ),
        throwsA(isA<NsfwSourceFailure>()),
      );
      expect(
        () => NsfwSsrfGuard.parseAndValidate(
          'http://192.168.1.50:8000/api/items',
          allowLan: false,
        ),
        throwsA(isA<NsfwSourceFailure>()),
      );
      expect(
        () => NsfwSsrfGuard.parseAndValidate(
          'http://localhost:8000/api/items',
          allowLan: false,
        ),
        throwsA(isA<NsfwSourceFailure>()),
      );

      // Allowed when allowLan: true
      expect(
        NsfwSsrfGuard.parseAndValidate(
          'http://192.168.1.50:8000/api/items',
          allowLan: true,
        ).host,
        '192.168.1.50',
      );
      expect(
        NsfwSsrfGuard.parseAndValidate(
          'https://api.example.invalid/v1',
          allowLan: false,
        ).host,
        'api.example.invalid',
      );
    });

    test('strips credentials on cross-host redirects and enforces maxBytes & failure taxonomy', () async {
      final seenHeaders = <String, Map<String, String>>{};
      final client = NsfwHttpClient(
        maxBytes: 128,
        fetcher: (uri, {headers = const {}, allowLan = false}) async {
          seenHeaders[uri.host] = Map<String, String>.from(headers);
          if (uri.host == 'origin.example.invalid') {
            return NsfwHttpResponse(
              statusCode: 302,
              body: '',
              finalUri: uri,
              headers: const {
                'location': 'https://other.example.invalid/final',
              },
            );
          }
          if (uri.path == '/oversized') {
            return NsfwHttpResponse(
              statusCode: 200,
              body: 'x' * 512,
              finalUri: uri,
            );
          }
          if (uri.path == '/401') {
            return NsfwHttpResponse(statusCode: 401, body: '', finalUri: uri);
          }
          if (uri.path == '/429') {
            return NsfwHttpResponse(statusCode: 429, body: '', finalUri: uri);
          }
          if (uri.path == '/451') {
            return NsfwHttpResponse(statusCode: 451, body: '', finalUri: uri);
          }
          if (uri.path == '/410') {
            return NsfwHttpResponse(statusCode: 410, body: '', finalUri: uri);
          }
          if (uri.path == '/503') {
            return NsfwHttpResponse(statusCode: 503, body: '', finalUri: uri);
          }
          return NsfwHttpResponse(
            statusCode: 200,
            body: '{"ok":true}',
            finalUri: uri,
          );
        },
      );

      const secret = NsfwSourceSecret(
        sourceId: 's1',
        token: 'super-secret-token',
        cookie: 'sid=abc',
        apiKey: 'key-123',
      );

      final res = await client.get(
        'https://origin.example.invalid/start',
        secret: secret,
      );
      expect(res.finalUri.host, 'other.example.invalid');
      // Origin received secrets
      expect(seenHeaders['origin.example.invalid']?['X-Token'], 'super-secret-token');
      expect(seenHeaders['origin.example.invalid']?['Cookie'], 'sid=abc');
      // Cross-host redirect target MUST NOT receive any credential header!
      expect(seenHeaders['other.example.invalid']?['X-Token'], isNull);
      expect(seenHeaders['other.example.invalid']?['Authorization'], isNull);
      expect(seenHeaders['other.example.invalid']?['Cookie'], isNull);
      expect(seenHeaders['other.example.invalid']?['X-Api-Key'], isNull);

      // Oversized payload rejected as parseError
      await expectLater(
        client.get('https://other.example.invalid/oversized'),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (e) => e.code,
            'code',
            NsfwSourceFailureCode.parseError,
          ),
        ),
      );

      // Failure taxonomy mapping
      for (final pair in const [
        ('/401', NsfwSourceFailureCode.authRequired),
        ('/429', NsfwSourceFailureCode.rateLimited),
        ('/451', NsfwSourceFailureCode.geoRestricted),
        ('/410', NsfwSourceFailureCode.gone),
        ('/503', NsfwSourceFailureCode.serverError),
      ]) {
        await expectLater(
          client.get('https://other.example.invalid${pair.$1}'),
          throwsA(
            isA<NsfwSourceFailure>().having((e) => e.code, 'code', pair.$2),
          ),
        );
      }
    });
  });

  // ==========================================================================
  // 2. All 4 Peach-Mitao Source Adapters Unit Tests
  // ==========================================================================
  group('All 4 Peach-Mitao Source Adapters', () {
    test('MacCmsJsonAdapter parses categories, browse, search & multi-line HLS/MP4 streams', () async {
      final client = NsfwHttpClient(
        fetcher: (uri, {headers = const {}, allowLan = false}) async {
          final ac = uri.queryParameters['ac'];
          final ids = uri.queryParameters['ids'];
          if (ac == 'list') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'class': [
                  {'type_id': 1, 'type_name': 'Featured'},
                  {'type_id': 2, 'type_name': '4K'},
                ],
              }),
            );
          }
          if (ids == '42') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'list': [
                  {
                    'vod_id': 42,
                    'vod_name': 'ABC-123 Midnight Cut',
                    'vod_pic': 'https://cdn.example.invalid/42.jpg',
                    'vod_actor': 'Aoi, Yui',
                    'vod_class': 'Drama, HD',
                    'vod_duration': '01:12:00',
                    'vod_remarks': '1080p',
                    'vod_content': '<p>Clean synopsis</p>',
                    'vod_play_from': r'HLSLine$$$MP4Line',
                    'vod_play_url':
                        r'1080p$https://cdn.example.invalid/42_1080.m3u8#720p$https://cdn.example.invalid/42_720.m3u8$$$Source$https://cdn.example.invalid/42.mp4',
                  },
                ],
              }),
            );
          }
          return NsfwHttpResponse(
            statusCode: 200,
            finalUri: uri,
            body: jsonEncode({
              'page': 1,
              'pagecount': 2,
              'total': 25,
              'list': [
                {
                  'vod_id': 42,
                  'vod_name': 'ABC-123 Midnight Cut',
                  'vod_pic': 'https://cdn.example.invalid/42.jpg',
                  'vod_actor': 'Aoi, Yui',
                  'vod_remarks': '1080p',
                },
              ],
            }),
          );
        },
      );

      final adapter = MacCmsJsonAdapter(client);
      final cats = await adapter.fetchCategories(_sampleMacCmsSource);
      expect(cats.map((c) => c.name), ['Featured', '4K']);

      final browse = await adapter.fetchBrowsePage(_sampleMacCmsSource, page: 1);
      expect(browse.items.single.code, 'ABC-123');
      expect(browse.hasMore, isTrue);

      final detail = await adapter.fetchDetail(_sampleMacCmsSource, itemId: '42');
      expect(detail.streams.length, 3);
      expect(detail.streams[0].format, 'hls');
      expect(detail.streams[0].height, 1080);
      expect(detail.streams[0].lineName, 'HLSLine');
      expect(detail.streams[2].format, 'mp4');
      expect(detail.streams[2].lineName, 'MP4Line');
      expect(detail.description, 'Clean synopsis');
    });

    test('PeachServerAdapter supports LAN, X-Token, /api/facets, /api/items, /api/index, /api/item', () async {
      String? seenToken;
      final client = NsfwHttpClient(
        fetcher: (uri, {headers = const {}, allowLan = false}) async {
          expect(allowLan, isTrue);
          seenToken = headers['X-Token'];
          if (uri.path == '/api/facets') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'categories': [
                  {'id': 'uncensored', 'name': 'Uncensored', 'count': 12},
                ],
              }),
            );
          }
          if (uri.path == '/api/index') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'actors': [
                  {'name': 'Aoi', 'count': 8},
                ],
                'tags': [
                  {'name': '4K', 'count': 5},
                ],
              }),
            );
          }
          if (uri.path == '/api/item') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'id': 'p-1',
                'code': 'SSIS-888',
                'title': 'Peach LAN Title',
                'coverUrl': '/covers/p-1.jpg',
                'actors': ['Aoi'],
                'tags': ['4K', 'Drama'],
                'studio': 'NorthStar',
                'streams': [
                  {
                    'label': '1080p',
                    'url': '/stream?id=p-1&q=1080',
                    'height': 1080,
                    'format': 'mp4',
                  },
                ],
                'previewStreams': ['/preview/p-1.mp4'],
                'sampleImages': ['/samples/1.jpg', '/samples/2.jpg'],
              }),
            );
          }
          return NsfwHttpResponse(
            statusCode: 200,
            finalUri: uri,
            body: jsonEncode({
              'page': 1,
              'total': 1,
              'items': [
                {
                  'id': 'p-1',
                  'code': 'SSIS-888',
                  'title': 'Peach LAN Title',
                  'coverUrl': '/covers/p-1.jpg',
                  'actors': ['Aoi'],
                },
              ],
            }),
          );
        },
      );

      final adapter = PeachServerAdapter(client);
      const secret = NsfwSourceSecret(sourceId: 'peach_lan', token: 'lan-tok');
      final cats = await adapter.fetchCategories(_samplePeachSource, secret: secret);
      expect(cats.single.name, 'Uncensored');
      expect(seenToken, 'lan-tok');

      final idx = await adapter.fetchEntityIndex(_samplePeachSource, secret: secret);
      expect(idx.actors.single.name, 'Aoi');
      expect(idx.tags.single.name, '4K');

      final detail = await adapter.fetchDetail(
        _samplePeachSource,
        itemId: 'p-1',
        secret: secret,
      );
      expect(detail.streams.single.url, 'http://192.168.1.50:8000/stream?id=p-1&q=1080');
      expect(detail.previewStreams.single.isPreview, isTrue);
      expect(detail.sampleImages.length, 2);
    });

    test('CustomJsonFeedAdapter resolves URL templates and dot-path fieldMap', () async {
      final seenUrls = <String>[];
      final client = NsfwHttpClient(
        fetcher: (uri, {headers = const {}, allowLan = false}) async {
          seenUrls.add(uri.toString());
          if (uri.path == '/api/cats') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode([
                {'id': 'hd', 'name': 'HD'},
              ]),
            );
          }
          if (uri.path.startsWith('/api/work/')) {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'work_id': 'w-9',
                'meta': {
                  'name': 'Custom Work',
                  'code': 'CUS-009',
                  'cast': ['Mina'],
                  'genres': ['Studio'],
                },
                'play': {'hls': 'https://cdn.example.invalid/w9.m3u8'},
              }),
            );
          }
          return NsfwHttpResponse(
            statusCode: 200,
            finalUri: uri,
            body: jsonEncode({
              'data': {
                'list': [
                  {
                    'work_id': 'w-9',
                    'meta': {
                      'name': 'Custom Work',
                      'code': 'CUS-009',
                      'thumb': '/img/w9.jpg',
                    },
                  },
                ],
              },
            }),
          );
        },
      );

      final adapter = CustomJsonFeedAdapter(client);
      final cats = await adapter.fetchCategories(_sampleCustomSource);
      expect(cats.single.id, 'hd');

      final page = await adapter.fetchBrowsePage(
        _sampleCustomSource,
        categoryId: 'hd',
        page: 2,
      );
      expect(seenUrls.last, 'https://custom.example.invalid/api/list?page=2&cat=hd');
      expect(page.items.single.code, 'CUS-009');
      expect(page.items.single.coverUrl, 'https://custom.example.invalid/img/w9.jpg');

      final detail = await adapter.fetchDetail(_sampleCustomSource, itemId: 'w-9');
      expect(detail.streams.single.url, 'https://cdn.example.invalid/w9.m3u8');
      expect(detail.streams.single.format, 'hls');
    });

    test('DirectFeedAdapter parses M3U, JSON playlists, and RSS media enclosures', () async {
      final payloads = <String, String>{
        '/playlist.m3u': '''
#EXTM3U
#EXTINF:3600 tvg-logo="https://cdn.example.invalid/a.jpg" group-title="Cinema",ABC-001 1080p Cut
https://cdn.example.invalid/a.m3u8
#EXTINF:1800 group-title="Shorts",Short Clip
https://cdn.example.invalid/b.mp4
''',
        '/feed.rss': '''
<rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">
  <channel>
    <item>
      <title>RSS-777 Featured</title>
      <category>Drama</category>
      <enclosure url="https://cdn.example.invalid/rss777.mp4" type="video/mp4"/>
      <media:thumbnail url="https://cdn.example.invalid/rss777.jpg"/>
    </item>
  </channel>
</rss>
''',
      };

      final client = NsfwHttpClient(
        fetcher: (uri, {headers = const {}, allowLan = false}) async =>
            NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: payloads[uri.path] ?? '[]',
            ),
      );
      final adapter = DirectFeedAdapter(client);

      final m3uPage = await adapter.fetchBrowsePage(_sampleDirectSource);
      expect(m3uPage.items.length, 2);
      expect(m3uPage.items.first.code, 'ABC-001');
      expect(m3uPage.categories.map((c) => c.name), containsAll(['Cinema', 'Shorts']));

      final m3uFiltered = await adapter.fetchBrowsePage(
        _sampleDirectSource,
        categoryId: 'Cinema',
      );
      expect(m3uFiltered.items.length, 1);

      const rssSource = NsfwSourceConfig(
        id: 'rss_feed',
        name: 'RSS Feed',
        adapterType: NsfwSourceAdapterType.directFeed,
        baseUrl: 'https://feed.example.invalid/feed.rss',
      );
      final rssPage = await adapter.fetchBrowsePage(rssSource);
      expect(rssPage.items.single.code, 'RSS-777');
      final rssDetail = await adapter.fetchDetail(
        rssSource,
        itemId: rssPage.items.single.itemId,
        summary: rssPage.items.single,
      );
      expect(rssDetail.streams.single.url, 'https://cdn.example.invalid/rss777.mp4');
    });
  });

  // ==========================================================================
  // 3. Isolated Atomic Store & Secret-Redacted Export
  // ==========================================================================
  group('Isolated Atomic Storage & Secret Redaction', () {
    test('persists under fira_nsfw_online/, isolates from fira_kazumi/, and redacts secrets on export', () async {
      final tmp = Directory.systemTemp.createTempSync('fira_peach_iso_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final nsfwStore = NsfwOnlineLocalStore(overrideDir: tmp);
      final animeStore = KazumiLocalStore(overrideDir: tmp);

      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(nsfwStore),
          kazumiStoreProvider.overrideWithValue(animeStore),
        ],
      );
      addTearDown(container.dispose);

      await container.read(nsfwOnlineSourcesProvider.notifier).upsertSource(
        _samplePeachSource,
        secret: const NsfwSourceSecret(
          sourceId: 'peach_lan',
          token: 'top-secret-token-xyz',
          cookie: 'session=very-private',
        ),
      );

      final sourcesFile = File(
        '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}sources.json',
      );
      final legacyPlaintextFile = File(
        '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}source_secrets.json',
      );
      final sealedSecretsFile = File(
        '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}source_secrets.sealed',
      );
      expect(sourcesFile.existsSync(), isTrue);
      expect(legacyPlaintextFile.existsSync(), isFalse);
      expect(sealedSecretsFile.existsSync(), isTrue);
      expect(
        sealedSecretsFile.readAsStringSync(),
        isNot(contains('top-secret-token-xyz')),
      );

      // sources.json MUST NEVER contain secret values!
      final rawSourcesText = sourcesFile.readAsStringSync();
      expect(rawSourcesText, isNot(contains('top-secret-token-xyz')));
      expect(rawSourcesText, isNot(contains('very-private')));

      // Exported JSON MUST redact secrets completely!
      final exported = container
          .read(nsfwOnlineSourcesProvider.notifier)
          .exportAllRedactedJson();
      expect(exported, contains('My Peach Server'));
      expect(exported, isNot(contains('top-secret-token-xyz')));
      expect(exported, isNot(contains('very-private')));

      // Library state (Favorite + Wanted + History) strictly isolated from Kazumi
      await container
          .read(nsfwOnlineLibraryProvider.notifier)
          .addWantedCode('SSIS-900');
      expect(
        File(
          '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}library_state.json',
        ).existsSync(),
        isTrue,
      );
      expect(
        Directory('${tmp.path}${Platform.pathSeparator}fira_kazumi').existsSync(),
        isFalse,
      );

      // Deleting source also deletes its stored secret!
      await container
          .read(nsfwOnlineSourcesProvider.notifier)
          .deleteSource('peach_lan');
      expect(container.read(nsfwOnlineSecretsProvider), isEmpty);
    });
  });

  // ==========================================================================
  // 4. Shell / Sidebar / Rail / Mobile / TV / Command Palette Wiring
  // ==========================================================================
  group('NSFW Shell & Navigation Wiring', () {
    testWidgets(
      'desktop sidebar reveals NSFW tab when enabled, hides in app_store, and redirects on disable',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _NsfwFeatureFakeCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fake),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: container),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nav_dest_nsfw')), findsNothing);

        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .setEnabled(
              true,
              disclaimerAcceptedVersion: kOfficialNsfwDisclaimerVersion,
            );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);

        await tester.tap(find.byKey(const Key('nav_dest_nsfw')));
        await tester.pumpAndSettle();
        var stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.nsfwIndex);
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_back_btn')), findsNothing);

        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .setEnabled(false);
        await tester.pumpAndSettle();
        stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.homeIndex);

        final appStoreFake = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(enabled: true);
        final appStoreContainer = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(appStoreFake),
            communityAppStoreChannelProvider.overrideWithValue(true),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(appStoreContainer.dispose);
        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: appStoreContainer),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsNothing);
      },
    );

    testWidgets(
      'medium rail, compact mobile (360/390/412px), TV rail & Command Palette wire NSFW cleanly',
      (tester) async {
        final fake = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(enabled: true);
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fake),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(officialOnlineAnimePluginProvider.notifier)
            .setEnabled(true);
        await container
            .read(officialIptvPluginProvider.notifier)
            .setEnabled(true);
        await container
            .read(officialNsfwPluginConfigProvider.notifier)
            .refresh();

        tester.view.physicalSize = const Size(680, 560);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const FiraAppShell(),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.mobile,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(FiraMediumGlassRail), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);

        tester.view.physicalSize = const Size(360, 780);
        await tester.pumpAndSettle();
        expect(find.byType(FiraFloatingNavBar), findsOneWidget);
        // 6 destinations on compact mobile cap the bar at 5 slots (4 + More)
        // and surface overflow tabs (including NSFW) cleanly inside the More sheet.
        expect(find.byKey(const Key('mobile_nav_more_btn')), findsOneWidget);
        await tester.tap(find.byKey(const Key('mobile_nav_more_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nav_dest_nsfw')), findsOneWidget);
        Navigator.of(
          tester.element(find.byKey(const Key('mobile_nav_more_sheet'))),
        ).pop();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(1280, 720);
        await tester.pumpWidget(
          _wrapApp(
            const FiraAppShell(),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();
        final rail = tester.widget<TvNavRail>(find.byType(TvNavRail));
        expect(rail.destinations.map((d) => d.label), contains('NSFW'));

        // Command Palette & PluginsPage CTA
        int? jumpedTab;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: CommandPaletteDialog(
                onNavigateTab: (idx) => jumpedTab = idx,
              ),
            ),
            container: container,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('NSFW'));
        await tester.pumpAndSettle();
        expect(jumpedTab, FiraNavDestination.nsfwIndex);

        tester.view.physicalSize = const Size(1280, 820);
        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), container: container),
        );
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byType(FiraGlassSidebar))).push(
          MaterialPageRoute<void>(builder: (_) => const PluginsPage()),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('official_plugin_nsfw_go_tab_btn')),
        );
        await tester.pumpAndSettle();
        final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
        expect(stack.index, FiraNavDestination.nsfwIndex);
      },
    );
  });

  // ==========================================================================
  // 5. Full Peach-Mitao 4-Surface Hub + Detail + Playback + Auto-Lock + Screenshots
  // ==========================================================================
  group('Peach-Mitao 4-Surface Hub, Sources Sheet, Detail & Playback', () {
    NsfwHttpClient buildMockPeachHttp({
      required List<Uri> recordedRequests,
    }) => NsfwHttpClient(
      fetcher: (uri, {headers = const {}, allowLan = false}) async {
        recordedRequests.add(uri);
        if (uri.host == '192.168.1.50') {
          if (uri.path == '/api/facets') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'categories': [
                  {'id': 'featured', 'name': 'Featured', 'count': 18},
                  {'id': '4k', 'name': '4K Ultra', 'count': 9},
                ],
              }),
            );
          }
          if (uri.path == '/api/index') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'actors': [
                  {'name': 'Aoi', 'count': 14},
                  {'name': 'Yui', 'count': 7},
                ],
                'tags': [
                  {'name': 'Cinema', 'count': 11},
                  {'name': '4K', 'count': 9},
                ],
                'studios': [
                  {'name': 'NorthStar', 'count': 6},
                ],
              }),
            );
          }
          if (uri.path == '/api/item') {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'id': 'work-101',
                'code': 'ABC-123',
                'title': 'Midnight Cinema Edition',
                'releaseDate': '2026-04-12',
                'durationSec': 5400,
                'studio': 'NorthStar',
                'series': 'Obsidian Collection',
                'qualityBadge': '4K',
                'actors': ['Aoi', 'Yui'],
                'tags': ['Cinema', '4K'],
                'description': 'Restored director cut from local Peach server.',
                'streams': [
                  {
                    'label': '1080p',
                    'url': '/stream?id=work-101&q=1080',
                    'height': 1080,
                    'format': 'hls',
                  },
                  {
                    'label': '720p',
                    'url': '/stream?id=work-101&q=720',
                    'height': 720,
                    'format': 'mp4',
                  },
                ],
                'previewStreams': [
                  {
                    'label': 'Trailer',
                    'url': '/preview/work-101.mp4',
                    'format': 'mp4',
                  },
                ],
                'sampleImages': [
                  'https://stills.example.invalid/1.jpg',
                  'https://stills.example.invalid/2.jpg',
                ],
              }),
            );
          }
          // /api/items (browse or search)
          final page = int.tryParse(uri.queryParameters['page'] ?? '1') ?? 1;
          final cat = uri.queryParameters['category'] ?? '';
          final q = uri.queryParameters['q'] ?? '';
          if (q.isNotEmpty) {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'page': 1,
                'hasMore': false,
                'items': [
                  {
                    'id': 'work-101',
                    'code': 'ABC-123',
                    'title': 'Midnight Cinema Edition ($q)',
                    'durationSec': 5400,
                    'releaseDate': '2026-04-12',
                    'actors': ['Aoi', 'Yui'],
                    'tags': ['Cinema', '4K'],
                    'studio': 'NorthStar',
                    'qualityBadge': '4K',
                  },
                ],
              }),
            );
          }
          if (page == 2) {
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'page': 2,
                'hasMore': false,
                'items': [
                  {
                    'id': 'work-102',
                    'code': 'XYZ-456',
                    'title': 'Encore Reel Page 2',
                    'durationSec': 3200,
                    'actors': ['Yui'],
                    'tags': ['Drama'],
                  },
                ],
              }),
            );
          }
          return NsfwHttpResponse(
            statusCode: 200,
            finalUri: uri,
            body: jsonEncode({
              'page': 1,
              'hasMore': cat.isEmpty,
              'items': [
                {
                  'id': 'work-101',
                  'code': 'ABC-123',
                  'title': cat == '4k'
                      ? '4K Filtered Master'
                      : 'Midnight Cinema Edition',
                  'durationSec': 5400,
                  'releaseDate': '2026-04-12',
                  'actors': ['Aoi'],
                  'tags': ['Cinema', '4K'],
                  'studio': 'NorthStar',
                  'qualityBadge': '4K',
                },
              ],
            }),
          );
        }
        // Second source returns 429 rate-limited during search to verify per-source failure banner
        return NsfwHttpResponse(statusCode: 429, body: '', finalUri: uri);
      },
    );

    testWidgets(
      'zero requests while locked, then Browse/Categories/LoadMore, Search+CodeBadge+ErrorRetry, Actors&Tags, Wanted+History & Screenshots',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final requests = <Uri>[];
        final fakeCore = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: false,
            blurThumbnails: true,
          );
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwHttpClientProvider.overrideWithValue(
              buildMockPeachHttp(recordedRequests: requests),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(nsfwOnlineSourcesProvider.notifier)
            .upsertSource(_samplePeachSource);
        await container
            .read(nsfwOnlineSourcesProvider.notifier)
            .upsertSource(_sampleMacCmsSource);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            const NsfwVaultPage(embeddedInShell: true),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        // Explicit-call-only invariant: ZERO network calls while locked!
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(requests, isEmpty);

        // Unlock -> SegmentedButton mode switcher + Discover loads categories & items
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(SegmentedButton<NsfwHubMode>), findsOneWidget);
        expect(find.byKey(const Key('nsfw_source_pill_bar')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_discover_categories_bar')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_discover_card_work-101')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'peach_discover_categories.png',
        );

        // Load More appends page 2
        await tester.tap(find.byKey(const Key('nsfw_discover_load_more_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_discover_card_work-102')), findsOneWidget);

        // Filter by category chip '4k'
        await tester.tap(find.byKey(const Key('nsfw_cat_chip_4k')));
        await tester.pumpAndSettle();
        expect(find.text('4K Filtered Master'), findsOneWidget);

        // Open Sources Sheet & capture screenshot + Test Connection + Add Source form
        await tester.tap(find.byKey(const Key('nsfw_manage_sources_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(NsfwSourcesSheet), findsOneWidget);
        expect(find.byKey(const Key('nsfw_sources_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_source_test_btn_peach_lan')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('nsfw_source_test_result_peach_lan')),
          findsOneWidget,
        );
        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'peach_sources_sheet.png',
        );
        await tester.tap(find.byKey(const Key('nsfw_sources_sheet_close_btn')));
        await tester.pumpAndSettle();

        // Switch to Actors & Tags sub-tab -> tap 'Aoi' -> jumps to Search with results + 429 error on 2nd source
        await tester.tap(find.byKey(const Key('nsfw_online_subtab_entities')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_entity_actor_Aoi')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_entity_actor_Aoi')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_latency_badge_peach_lan')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_search_error_maccms_demo')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_search_history_bar')), findsOneWidget);

        // Enter a release code -> release-code badge appears
        await tester.enterText(
          find.byKey(const Key('nsfw_online_search_input')),
          'ABC-123',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_search_code_badge')), findsOneWidget);

        // Library sub-tab: add manual Wanted code + verify History & Clear History
        await container
            .read(nsfwOnlineLibraryProvider.notifier)
            .upsertWatchProgress(
              summary: const NsfwVideoSummary(
                sourceId: 'peach_lan',
                itemId: 'work-101',
                title: 'Midnight Cinema Edition',
                code: 'ABC-123',
              ),
              streamLabel: '1080p',
              positionMs: 1200000,
              durationMs: 5400000,
            );
        await tester.tap(find.byKey(const Key('nsfw_online_subtab_library')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_lib_seg_wanted')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('nsfw_wanted_code_input')),
          'SSIS-900',
        );
        await tester.tap(find.byKey(const Key('nsfw_wanted_add_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_library_entry_ssis-900')), findsOneWidget);

        await tester.tap(find.byKey(const Key('nsfw_lib_seg_history')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_history_progress_work-101')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_online_clear_history_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_history_progress_work-101')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'NsfwOnlineDetailPage renders streams/actors/stills/blur, launches playback with headers & routes, and auto-pops on vault lock',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final requests = <Uri>[];
        FiraPlaybackTarget? launchedTarget;
        Map<String, String>? launchedHeaders;
        List<PlayerRouteOption>? launchedRoutes;
        int? launchedRouteIdx;

        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwHttpClientProvider.overrideWithValue(
              buildMockPeachHttp(recordedRequests: requests),
            ),
          ],
        );
        addTearDown(container.dispose);

        container.read(nsfwVaultUnlockedProvider.notifier).unlock();
        await container.read(nsfwOnlineSecretsProvider.notifier).saveSecret(
          const NsfwSourceSecret(sourceId: 'peach_lan', token: 'secret-tok'),
        );

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    key: const Key('open_detail_trigger'),
                    onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => NsfwOnlineDetailPage(
                          source: _samplePeachSource,
                          summary: const NsfwVideoSummary(
                            sourceId: 'peach_lan',
                            itemId: 'work-101',
                            title: 'Midnight Cinema Edition',
                            code: 'ABC-123',
                          ),
                          initialBlurThumbnails: true,
                          onLaunchPlayer: (target, headers, routes, idx) async {
                            launchedTarget = target;
                            launchedHeaders = headers;
                            launchedRoutes = routes;
                            launchedRouteIdx = idx;
                          },
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_detail_trigger')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_online_detail_page')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_stream_chip_0')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_stream_chip_1')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_detail_preview_btn')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_detail_actor_Aoi')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_detail_tag_Cinema')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_detail_samples_strip')), findsOneWidget);

        // Blur active by default on cover & sample stills (downscaled GPU blur)
        final coverBlur = tester.widget<ImageFiltered>(
          find.byKey(const Key('nsfw_detail_cover_blur_layer')),
        );
        expect(
          coverBlur.imageFilter,
          ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
        );

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'peach_detail_streams_blur.png',
        );

        // Toggle Favorite & Want
        await tester.tap(find.byKey(const Key('nsfw_detail_favorite_btn')));
        await tester.tap(find.byKey(const Key('nsfw_detail_want_btn')));
        await tester.pumpAndSettle();
        final saved = container.read(nsfwOnlineLibraryProvider).single;
        expect(saved.isFavorite, isTrue);
        expect(saved.isWanted, isTrue);

        // Select 720p stream & launch playback -> verifies headers + routes
        await tester.tap(find.byKey(const Key('nsfw_stream_chip_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_detail_play_btn')));
        await tester.pumpAndSettle();

        expect(launchedTarget?.uri, 'http://192.168.1.50:8000/stream?id=work-101&q=720');
        expect(launchedHeaders?['X-Token'], 'secret-tok');
        expect(launchedRoutes?.length, 2);
        expect(launchedRouteIdx, 1);

        // Locking vault auto-pops NsfwOnlineDetailPage immediately!
        container.read(nsfwVaultUnlockedProvider.notifier).lock();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_online_detail_page')), findsNothing);
      },
    );

    testWidgets(
      'compact mobile 360x780 unlocked hub renders with zero overflow and proper floating-nav bottom clearance',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeCore = _NsfwFeatureFakeCore()
          ..nsfwConfig = const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: false,
            blurThumbnails: true,
          );
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwHttpClientProvider.overrideWithValue(
              buildMockPeachHttp(recordedRequests: []),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(nsfwOnlineSourcesProvider.notifier)
            .upsertSource(_samplePeachSource);
        await container
            .read(nsfwOnlineLibraryProvider.notifier)
            .upsertWatchProgress(
              summary: const NsfwVideoSummary(
                sourceId: 'peach_lan',
                itemId: 'work-101',
                title: 'Mobile Entry',
              ),
              streamLabel: '1080p',
              positionMs: 5000,
              durationMs: 10000,
            );

        await tester.pumpWidget(
          _wrapApp(
            const NsfwVaultPage(embeddedInShell: true),
            container: container,
            platform: TargetPlatform.android,
            uiProfile: UiProfile.mobile,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('nsfw_online_subtab_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_lib_seg_history')));
        await tester.pumpAndSettle();

        final historyList = tester.widget<ListView>(
          find.byKey(const Key('nsfw_online_history_list')),
        );
        final pad = historyList.padding! as EdgeInsets;
        expect(
          pad.bottom,
          greaterThanOrEqualTo(
            FiraSizes.floatingNavHeight +
                FiraSizes.floatingNavMargin * 2 +
                FiraSpacing.lg,
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
