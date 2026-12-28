import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_plugin_rpc_ext.dart';
import 'package:fira_player/src/features/discover/discover_detail_sheet.dart';
import 'package:fira_player/src/features/discover/discover_page.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/podcasts/podcast_service.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _SecurityTestFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;
  List<FiraMediaItem> allowedForProfile = const [];
  List<FiraPluginInfo> plugins = const [
    FiraPluginInfo(
      id: 'org.fira.sample',
      name: 'Sample Rule',
      version: '1.0.0',
      author: 'Community',
      kinds: ['source'],
      runtime: 'rule',
      enabled: true,
      capabilities: ['search'],
      domains: ['api.example.invalid'],
      verified: true,
      installedAt: 1000,
    ),
  ];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => activeProfile;

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async => allowedForProfile;

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async => FiraMediaDetail(
    summary: FiraMediaItem(
      id: itemId,
      uid: 'tmdb:999',
      kind: 'movie',
      title: 'Restricted Adult Movie',
      year: 2026,
      rating: 8.1,
      overview: '',
      durationMs: 6000000,
      resolutionBadge: '4K',
      hdrBadge: '',
      videoCodec: 'hevc',
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
  );

  @override
  Future<List<FiraPluginInfo>> pluginList() async => plugins;
}

Widget _wrapWithScope(Widget child, ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('en'),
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
  group('Podcast SSRF Hardening & RFC 2822 Dates', () {
    test('rejects obfuscated IPs, zone IDs, and DNS resolving to private/metadata IPs', () async {
      expect(
        () => validatePodcastUri('http://2130706433/feed.xml'),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://0177.0.0.1/feed.xml'),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://0x7f000001/feed.xml'),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://[fe80::1%25eth0]/feed.xml', allowLan: true),
        throwsFormatException,
      );

      // DNS resolves to AWS metadata -> always blocked even with allowLan: true.
      await expectLater(
        resolveAndValidatePodcastUri(
          'https://rebind.example.invalid/feed.xml',
          allowLan: true,
          dnsLookup: (_) async => [InternetAddress('169.254.169.254')],
        ),
        throwsFormatException,
      );

      // DNS resolves to RFC1918 LAN IP -> blocked when allowLan: false, allowed when true.
      await expectLater(
        resolveAndValidatePodcastUri(
          'https://nas.example.invalid/feed.xml',
          allowLan: false,
          dnsLookup: (_) async => [InternetAddress('192.168.1.50')],
        ),
        throwsFormatException,
      );
      final lanOk = await resolveAndValidatePodcastUri(
        'https://nas.example.invalid/feed.xml',
        allowLan: true,
        dnsLookup: (_) async => [InternetAddress('192.168.1.50')],
      );
      expect(lanOk.addresses.single.address, '192.168.1.50');
    });

    test('defaultPodcastHttpFetch pins validated IP, preserves Host, and blocks unsafe redirect hop', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        try {
          String? capturedHostHeader;
          server.listen((req) async {
            if (req.uri.path == '/ok') {
              capturedHostHeader = req.headers.value(HttpHeaders.hostHeader);
              req.response
                ..statusCode = 200
                ..write('<rss><channel><title>Pinned</title></channel></rss>');
              await req.response.close();
            } else if (req.uri.path == '/redir') {
              req.response
                ..statusCode = 302
                ..headers.set(
                  HttpHeaders.locationHeader,
                  'http://meta.example.invalid/latest/meta-data/',
                );
              await req.response.close();
            }
          });

          final body = await defaultPodcastHttpFetch(
            'http://lan-podcast.example.invalid:${server.port}/ok',
            allowLan: true,
            dnsLookup: (host) async => [InternetAddress.loopbackIPv4],
          );
          expect(body, contains('<title>Pinned</title>'));
          expect(capturedHostHeader, 'lan-podcast.example.invalid:${server.port}');

          await expectLater(
            defaultPodcastHttpFetch(
              'http://lan-podcast.example.invalid:${server.port}/redir',
              allowLan: true,
              dnsLookup: (host) async {
                if (host == 'meta.example.invalid') {
                  return [InternetAddress('169.254.169.254')];
                }
                return [InternetAddress.loopbackIPv4];
              },
            ),
            throwsFormatException,
          );
        } finally {
          await server.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('parses RFC 2822 pubDate strings with numeric offsets (+0000, -0700, +0530) and named zones', () {
      final utcZero = parsePodcastTimestampMs('Tue, 10 Mar 2026 12:00:00 +0000');
      expect(utcZero, DateTime.utc(2026, 3, 10, 12, 0, 0).millisecondsSinceEpoch);

      final pdt = parsePodcastTimestampMs('Tue, 10 Mar 2026 05:00:00 -0700');
      expect(pdt, DateTime.utc(2026, 3, 10, 12, 0, 0).millisecondsSinceEpoch);

      final ist = parsePodcastTimestampMs('Tue, 10 Mar 2026 17:30:00 +0530');
      expect(ist, DateTime.utc(2026, 3, 10, 12, 0, 0).millisecondsSinceEpoch);

      final jst = parsePodcastTimestampMs('Tue, 10 Mar 2026 21:00:00 JST');
      expect(jst, DateTime.utc(2026, 3, 10, 12, 0, 0).millisecondsSinceEpoch);

      final gmt = parsePodcastTimestampMs('Tue, 10 Mar 2026 12:00:00 GMT');
      expect(gmt, DateTime.utc(2026, 3, 10, 12, 0, 0).millisecondsSinceEpoch);
    });
  });

  group('Discover Profile Isolation & PluginsPage Hygiene', () {
    test('scopes Discover watchlist setting key by active profile ID', () async {
      expect(discoverWatchlistSettingKeyForProfile(1), kDiscoverWatchlistSettingKey);
      expect(
        discoverWatchlistSettingKeyForProfile(2),
        '$kDiscoverWatchlistSettingKey.p2',
      );

      final fake = _SecurityTestFakeCore();
      const card = FiraDiscoverMediaCard(
        tmdbId: 550,
        mediaType: 'movie',
        title: 'Adult Thriller',
        year: 1999,
      );
      fake.settings[kDiscoverWatchlistSettingKey] = jsonEncode([card.toJson()]);

      // Switch to Kids profile #2 -> must NOT see owner profile's watchlist.
      fake.activeProfile = const FiraUserProfile(
        id: 2,
        uid: 'kids',
        name: 'Kids',
        avatarColor: '#34C759',
        isKids: true,
        maxRating: 'PG',
        hasPin: false,
      );
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(fake),
          activeFamilyProfileProvider.overrideWith((_) async => fake.activeProfile),
        ],
      );
      addTearDown(container.dispose);

      await container.read(activeFamilyProfileProvider.future);
      container.read(discoverWatchlistProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(discoverWatchlistProvider), isEmpty);

      // Toggling under Kids profile persists to `.p2`, never overwriting owner key.
      const kidsCard = FiraDiscoverMediaCard(
        tmdbId: 862,
        mediaType: 'movie',
        title: 'Toy Story',
        year: 1995,
      );
      await container.read(discoverWatchlistProvider.notifier).toggle(kidsCard);
      expect(fake.settings['$kDiscoverWatchlistSettingKey.p2'], contains('Toy Story'));
      expect(fake.settings[kDiscoverWatchlistSettingKey], contains('Adult Thriller'));
    });

    testWidgets('DiscoverDetailSheet blocks restricted library items in Kids Mode', (
      tester,
    ) async {
      final fake = _SecurityTestFakeCore()
        ..activeProfile = const FiraUserProfile(
          id: 2,
          uid: 'kids',
          name: 'Kids',
          avatarColor: '#34C759',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        )
        ..allowedForProfile = const []; // item 99 is NOT allowed for Kids

      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(fake),
          activeFamilyProfileProvider.overrideWith((_) async => fake.activeProfile),
        ],
      );
      addTearDown(container.dispose);

      int? openedId;
      await tester.pumpWidget(
        _wrapWithScope(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showDiscoverDetailSheet(
                ctx,
                card: const FiraDiscoverMediaCard(
                  tmdbId: 999,
                  mediaType: 'movie',
                  title: 'Restricted Adult Movie',
                  inLibraryItemId: 99,
                ),
                onOpenLibraryItem: (id) => openedId = id,
              ),
              child: const Text('Open'),
            ),
          ),
          container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('discover_detail_play_library_btn')));
      await tester.pumpAndSettle();

      expect(openedId, isNull);
      expect(find.textContaining('restricted'), findsOneWidget);
    });

    testWidgets('PluginsPage removes duplicate header actions and consolidates card actions', (
      tester,
    ) async {
      final fake = _SecurityTestFakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrapWithScope(const PluginsPage(), container));
      await tester.pumpAndSettle();

      // Overflow menu on card holds Settings / Export / Uninstall (not 5 inline TextButtons).
      expect(
        find.byKey(const Key('plugin_item_more_org.fira.sample')),
        findsOneWidget,
      );
      expect(find.text('Test'), findsOneWidget);

      // Top header overflow menu does NOT duplicate Plugin Gallery or Public Domain example.
      await tester.tap(find.byKey(const Key('plugins_compact_actions_menu')));
      await tester.pumpAndSettle();
      expect(find.text('Install folder'), findsOneWidget);
      expect(find.text('Plugin Gallery'), findsOneWidget); // only the toolbar button, not duplicated in menu
    });
  });
}
