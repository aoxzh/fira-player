import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/online_anime_detail_page.dart';
import 'package:fira_player/src/features/cast/connect_remote_page.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/library/library_health_page.dart';
import 'package:fira_player/src/features/sources/direct_item_detail_page.dart';
import 'package:fira_player/src/features/sources/direct_server_browser_page.dart';
import 'package:fira_player/src/features/stats/viewing_stats_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/adaptive_layout.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _AuditFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  @override
  bool get nativeAvailable => true;

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => const [
    FiraOfflineDownload(
      itemId: 10,
      itemUid: 'tmdb:movie:10',
      title: 'Dune: Part Two',
      container: 'mkv',
      localPath: '/offline/dune2.mkv',
      status: 'completed',
      bytesDone: 4 * 1024 * 1024 * 1024,
      bytesTotal: 4 * 1024 * 1024 * 1024,
      updatedAt: 1700000000,
    ),
    FiraOfflineDownload(
      itemId: 11,
      itemUid: 'tmdb:movie:11',
      title: 'Blade Runner 2049',
      container: 'mkv',
      localPath: '/offline/br2049.mkv',
      status: 'downloading',
      bytesDone: 1500 * 1024 * 1024,
      bytesTotal: 3000 * 1024 * 1024,
      updatedAt: 1700000100,
    ),
  ];

  @override
  Future<FiraOfflineStorage> offlineStorage() async => const FiraOfflineStorage(
    usedBytes: 5500 * 1024 * 1024,
    quotaMb: 20480,
    completedCount: 1,
    activeCount: 1,
  );

  @override
  Future<FiraHealthSummary> healthSummary() async => const FiraHealthSummary(
    duplicateGroupCount: 1,
    missingPosterCount: 2,
    unmatchedMetadataCount: 1,
    missingFileCount: 1,
  );

  @override
  Future<List<FiraDuplicateVideoGroup>> healthDuplicates() async => const [
    FiraDuplicateVideoGroup(
      key: 'movie:tmdb:157336',
      title: 'Interstellar',
      year: 2014,
      keepFileId: 101,
      entries: [
        FiraDuplicateVideoEntry(
          itemId: 1,
          fileId: 101,
          sourceId: 1,
          sourceName: 'NAS 4K',
          title: 'Interstellar',
          path: '/movies/Interstellar.2160p.DV.mkv',
          container: 'mkv',
          sizeBytes: 42 * 1024 * 1024 * 1024,
          durationMs: 10140000,
          qualityScore: 400,
          resolutionBadge: '4K',
          hdrBadge: 'DV',
          videoCodec: 'hevc',
          suggestedKeep: true,
        ),
        FiraDuplicateVideoEntry(
          itemId: 1,
          fileId: 102,
          sourceId: 1,
          sourceName: 'NAS 1080p',
          title: 'Interstellar',
          path: '/movies/Interstellar.1080p.mkv',
          container: 'mkv',
          sizeBytes: 8 * 1024 * 1024 * 1024,
          durationMs: 10140000,
          qualityScore: 200,
          resolutionBadge: '1080p',
          videoCodec: 'h264',
          suggestedKeep: false,
        ),
      ],
    ),
  ];

  @override
  Future<List<FiraHealthIssueItem>> healthIssues(
    String kind, {
    int limit = 200,
  }) async {
    if (kind == 'missing_file') {
      return const [
        FiraHealthIssueItem(
          kind: 'missing_file',
          itemId: 22,
          title: 'Archived Cut',
          detail: 'File missing on volume',
          path: '/movies/Archived.mkv',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<List<FiraDirectLibraryView>>? onDirectListLibraries(
    int sourceId,
  ) async => const [
    FiraDirectLibraryView(
      sourceId: 1,
      libraryId: 'movies',
      name: 'Movies',
      collectionType: 'movies',
      itemCount: 42,
    ),
    FiraDirectLibraryView(
      sourceId: 1,
      libraryId: 'tv',
      name: 'TV Shows',
      collectionType: 'tvshows',
      itemCount: 18,
    ),
  ];

  @override
  Future<FiraDirectHomeSections>? onDirectGetHomeSections(
    int sourceId, {
    int? limit,
  }) async => const FiraDirectHomeSections(
    continueWatching: [
      FiraDirectMediaItem(
        sourceId: 1,
        remoteId: 'mov_1',
        kind: 'movie',
        title: 'Dune: Part Two',
        year: 2024,
        rating: 8.7,
        runtimeMs: 9960000,
        positionMs: 3600000,
        resolutionBadge: '4K',
        hdrBadge: 'DV',
      ),
    ],
    recentlyAdded: [
      FiraDirectMediaItem(
        sourceId: 1,
        remoteId: 'mov_2',
        kind: 'movie',
        title: 'Arrival',
        year: 2016,
        rating: 8.1,
        resolutionBadge: '4K',
      ),
    ],
  );

  @override
  Future<FiraDirectItemDetail>? onDirectGetItemDetail(
    int sourceId,
    String remoteId,
  ) async => const FiraDirectItemDetail(
    sourceId: 1,
    remoteId: 'mov_1',
    kind: 'movie',
    title: 'Dune: Part Two',
    year: 2024,
    rating: 8.7,
    overview: 'Paul Atreides unites with the Fremen on Arrakis.',
    runtimeMs: 9960000,
    positionMs: 3600000,
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    container: 'mkv',
    fileSize: 45 * 1024 * 1024 * 1024,
    genres: ['Sci-Fi', 'Adventure'],
  );

  @override
  Future<List<FiraConnectDevice>> connectDevices() async => const [
    FiraConnectDevice(
      deviceId: 'pc-1',
      name: 'Living Room PC',
      platform: 'windows',
      host: '192.168.1.20',
      port: 7359,
      paired: true,
      connected: true,
    ),
  ];

  @override
  Future<FiraRemoteState> connectRemoteState(String deviceId) async =>
      const FiraRemoteState(
        state: 'playing',
        positionMs: 1200000,
        durationMs: 7200000,
        volume: 0.75,
        queueIndex: 0,
        queueLen: 1,
        media: FiraRemoteMediaInfo(
          uid: 'tmdb:movie:693134',
          title: 'Dune: Part Two',
          subtitle: '4K · Dolby Vision',
          container: 'mkv',
          durationMs: 7200000,
        ),
      );
}

const _sampleSource = FiraSource(
  id: 1,
  kind: 'jellyfin',
  name: 'Home Jellyfin',
  addresses: ['https://jf.example.invalid'],
  rootPath: '',
  enabled: true,
  scanMode: 'direct',
);

const _sampleDevice = FiraConnectDevice(
  deviceId: 'pc-1',
  name: 'Living Room PC',
  platform: 'windows',
  host: '192.168.1.20',
  port: 7359,
  paired: true,
  connected: true,
);

const _sampleStats = FiraViewingStats(
  totalWatchMs: 42 * 3600 * 1000 + 18 * 60 * 1000,
  totalMovies: 128,
  totalSeries: 24,
  totalEpisodes: 410,
  watchedCount: 215,
  favoriteCount: 31,
  uhd4kCount: 94,
  hdrCount: 68,
  totalLibraryBytes: 4 * 1024 * 1024 * 1024 * 1024,
  recentWatched: [
    FiraMediaItem(
      id: 1,
      uid: 'tmdb:movie:693134',
      kind: 'movie',
      title: 'Dune: Part Two',
      year: 2024,
      durationMs: 9960000,
      positionMs: 9960000,
      isWatched: true,
      isFavorite: true,
      childCount: 0,
      resolutionBadge: '4K',
      hdrBadge: 'DV',
    ),
  ],
);

const _sampleAnimeRule = KazumiRuleModel(
  api: '1.3',
  type: 'anime',
  name: 'DemoRule',
  version: '1.0',
  baseURL: 'https://anime.example.invalid',
  searchURL: 'https://anime.example.invalid/search?q=@keyword',
  searchList: '',
  searchName: '',
  searchResult: '',
  chapterRoads: '',
  chapterResult: '',
);

const _sampleAnimeItem = KazumiSearchItem(
  ruleName: 'DemoRule',
  title: 'Frieren: Beyond Journey\'s End',
  detailUrl: 'https://anime.example.invalid/anime/1',
);

Widget _buildTestHarness({
  required Widget page,
  required ThemeData theme,
  required _AuditFakeCore core,
  bool pushedRoute = false,
}) {
  final fakeEngine = KazumiRuleEngine(
    fetcher: (_, {bool usePost = false, Map<String, String> headers = const {}}) async =>
        '{}',
    apiFetcher: (_, {bool usePost = false, Map<String, String> headers = const {}, String? body}) async =>
        '{}',
  );
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      kazumiEngineProvider.overrideWithValue(fakeEngine),
      kazumiStoreProvider.overrideWithValue(
        const KazumiLocalStore(memoryOnly: true),
      ),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: theme,
      home: pushedRoute
          ? Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const Key('push_secondary_btn'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => page),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            )
          : page,
    ),
  );
}

void main() {
  group('Static UI_DESIGN_SPEC Compliance Guards', () {
    const migratedPages = [
      'lib/src/features/library/downloads_page.dart',
      'lib/src/features/library/library_health_page.dart',
      'lib/src/features/stats/viewing_stats_page.dart',
      'lib/src/features/anime/online_anime_detail_page.dart',
      'lib/src/features/sources/direct_server_browser_page.dart',
      'lib/src/features/sources/direct_item_detail_page.dart',
      'lib/src/features/cast/connect_remote_page.dart',
    ];

    test('zero raw AppBar( usages across all 7 migrated secondary pages', () {
      final rawAppBarPattern = RegExp(r'\bAppBar\(');
      final offenders = <String>[];
      for (final path in migratedPages) {
        final content = File(path).readAsStringSync();
        if (rawAppBarPattern.hasMatch(content)) {
          offenders.add(path);
        }
      }
      expect(offenders, isEmpty);
    });

    test('zero hardcoded Color(0x...) in lib/src/widgets/', () {
      final hexPattern = RegExp(r'Color\(0x[0-9A-Fa-f]+\)');
      final widgetsDir = Directory('lib/src/widgets');
      final offenders = <String>[];
      for (final entity in widgetsDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        if (hexPattern.hasMatch(text)) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty);
    });

    test('Jellyfin accent is sourced cleanly from FiraColors tokens', () {
      expect(FiraColors.dark.jellyfinAccent, FiraPalette.darkJellyfinAccent);
      expect(FiraColors.light.jellyfinAccent, FiraPalette.lightJellyfinAccent);
      final (_, _, darkColor) = resolveFiraProtocolVisual(
        'jellyfin',
        FiraColors.dark,
        true,
      );
      final (_, _, lightColor) = resolveFiraProtocolVisual(
        'jellyfin',
        FiraColors.light,
        false,
      );
      expect(darkColor, FiraPalette.darkJellyfinAccent);
      expect(lightColor, FiraPalette.lightJellyfinAccent);
    });

    test('shellBottomClearance uses unified spec formula across sources & nsfw', () {
      final compact = FiraAdaptiveInfo.fromMedia(size: const Size(390, 844));
      expect(
        compact.shellBottomClearance,
        FiraSizes.floatingNavHeight +
            FiraSizes.floatingNavMargin * 2 +
            FiraSpacing.lg,
      );
      for (final path in const [
        'lib/src/features/sources/sources_page.dart',
        'lib/src/features/library/nsfw_vault_page.dart',
      ]) {
        final text = File(path).readAsStringSync();
        expect(
          text.contains('adaptive.shellBottomClearanceFor(context)'),
          isTrue,
          reason: '$path should use adaptive.shellBottomClearanceFor(context)',
        );
        expect(
          text.contains('FiraSizes.floatingNavHeight'),
          isFalse,
          reason: '$path should not duplicate floatingNavHeight clearance math',
        );
      }
    });

    test('extracted Direct Mode pages stay well below 900 lines', () {
      for (final path in const [
        'lib/src/features/sources/direct_server_browser_page.dart',
        'lib/src/features/sources/direct_item_detail_page.dart',
      ]) {
        final lines = File(path).readAsLinesSync().length;
        expect(
          lines,
          lessThan(900),
          reason: '$path has $lines lines (should stay < 900)',
        );
      }
    });
  });

  group('Multi-Theme Responsive Matrix (Compact / Medium / Desktop x Dark / OLED / Light)', () {
    final viewports = <(String, Size)>[
      ('Compact', const Size(390, 844)),
      ('Medium', const Size(720, 900)),
      ('Desktop', const Size(1440, 900)),
    ];
    final themes = <(String, ThemeData Function())>[
      ('Dark', firaDarkTheme),
      ('OLED', () => firaDarkTheme(oled: true)),
      ('Light', firaLightTheme),
    ];

    final pageBuilders = <(String, Widget Function())>[
      ('DownloadsPage', () => const DownloadsPage()),
      ('LibraryHealthPage', () => const LibraryHealthPage()),
      (
        'ViewingStatsPage',
        () => const ViewingStatsPage(initialStats: _sampleStats),
      ),
      (
        'OnlineAnimeDetailPage',
        () => const OnlineAnimeDetailPage(
          rule: _sampleAnimeRule,
          item: _sampleAnimeItem,
        ),
      ),
      (
        'DirectServerBrowserPage',
        () => const DirectServerBrowserPage(source: _sampleSource),
      ),
      (
        'DirectItemDetailPage',
        () => const DirectItemDetailPage(
          source: _sampleSource,
          remoteId: 'mov_1',
        ),
      ),
      (
        'ConnectRemotePage',
        () => const ConnectRemotePage(device: _sampleDevice),
      ),
    ];

    for (final (pageName, buildPage) in pageBuilders) {
      testWidgets(
        '$pageName renders with FiraPageHeader, zero AppBar, action budget <= 2, and zero overflow across viewports & themes',
        (tester) async {
          final core = _AuditFakeCore();
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          for (var i = 0; i < viewports.length; i++) {
            final (vpName, vpSize) = viewports[i];
            final (themeName, themeFn) = themes[i % themes.length];
            tester.view.physicalSize = vpSize;
            tester.view.devicePixelRatio = 1.0;

            await tester.pumpWidget(
              _buildTestHarness(
                page: buildPage(),
                theme: themeFn(),
                core: core,
              ),
            );
            await tester.pump(const Duration(milliseconds: 120));
            await tester.pump(const Duration(milliseconds: 240));

            expect(
              tester.takeException(),
              isNull,
              reason: '$pageName threw layout/overflow exception at $vpName/$themeName',
            );
            expect(
              find.byType(AppBar),
              findsNothing,
              reason: '$pageName must not render raw AppBar at $vpName/$themeName',
            );
            final headers = tester
                .widgetList<FiraPageHeader>(find.byType(FiraPageHeader))
                .toList();
            expect(
              headers,
              hasLength(1),
              reason: '$pageName must render one FiraPageHeader at $vpName/$themeName',
            );
            expect(
              headers.first.actions.length,
              lessThanOrEqualTo(2),
              reason: '$pageName header actions must stay <= 2 at $vpName/$themeName',
            );
          }

          // Also verify Dark, OLED, and Light all pass at Compact (tightest width)
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          for (final (themeName, themeFn) in themes) {
            await tester.pumpWidget(
              _buildTestHarness(
                page: buildPage(),
                theme: themeFn(),
                core: core,
              ),
            );
            await tester.pump(const Duration(milliseconds: 150));
            expect(
              tester.takeException(),
              isNull,
              reason: '$pageName overflowed at Compact/$themeName',
            );
          }
        },
      );
    }

    testWidgets('pushed secondary pages display clean back button in FiraPageHeader', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final core = _AuditFakeCore();
      for (final (pageName, buildPage) in pageBuilders) {
        await tester.pumpWidget(
          _buildTestHarness(
            page: buildPage(),
            theme: firaDarkTheme(),
            core: core,
            pushedRoute: true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('push_secondary_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(
          find.byType(AppBar),
          findsNothing,
          reason: '$pageName rendered raw AppBar when pushed',
        );
        expect(
          find.byIcon(Icons.arrow_back_rounded),
          findsOneWidget,
          reason: '$pageName missing back button in FiraPageHeader when pushed',
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '$pageName threw exception when pushed',
        );
      }
    });
  });
}
