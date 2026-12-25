import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/fix_match_dialog.dart';
import 'package:fira_player/src/features/library/library_health_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/match_workbench_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SearchCall {
  const _SearchCall({
    required this.query,
    required this.year,
    required this.kind,
    required this.provider,
  });

  final String query;
  final int? year;
  final String kind;
  final String? provider;
}

class _ApplyCall {
  const _ApplyCall({
    required this.itemId,
    required this.provider,
    required this.externalId,
    required this.targetKind,
    required this.applyToSeries,
    required this.writeNfo,
  });

  final int itemId;
  final String provider;
  final String externalId;
  final String? targetKind;
  final bool applyToSeries;
  final bool writeNfo;
}

class _TmmWorkbenchFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final List<String> calls = [];
  final List<_SearchCall> searchCalls = [];
  final List<_ApplyCall> applyCalls = [];
  final List<({int? sourceId, String filter})> workbenchQueries = [];
  final List<({int? sourceId, bool writeNfo})> batchScrapeCalls = [];
  final List<int?> batchNfoSourceIds = [];
  final List<int> singleNfoItemIds = [];

  List<FiraSource> sources = const [
    FiraSource(
      id: 10,
      kind: 'smb',
      name: 'NAS-Main',
      addresses: ['192.168.1.10'],
      rootPath: '/media',
      enabled: true,
    ),
    FiraSource(
      id: 20,
      kind: 'webdav',
      name: 'Cloud-115',
      addresses: ['https://dav.example.com'],
      rootPath: '/Movies',
      enabled: true,
    ),
  ];

  List<FiraSearchEnrichCandidate> liveSearchResults = const [
    FiraSearchEnrichCandidate(
      provider: 'tmdb',
      providerId: '95479',
      mediaKind: 'series',
      title: '庆余年',
      originalTitle: 'Joy of Life',
      year: 2019,
      overview: 'A young man with a mysterious past uncovers political intrigue.',
      rating: 8.4,
      confidence: 0.94,
    ),
    FiraSearchEnrichCandidate(
      provider: 'bangumi',
      providerId: '400602',
      mediaKind: 'anime',
      title: '葬送的芙莉莲',
      originalTitle: 'Sousou no Frieren',
      year: 2023,
      overview: 'An elf mage journeys after the defeat of the Demon King.',
      rating: 9.1,
      confidence: 0.89,
    ),
  ];

  List<FiraMatchWorkbenchItem> workbenchItems = const [
    FiraMatchWorkbenchItem(
      itemId: 301,
      mediaKind: 'series',
      title: '庆余年第二季 第05集',
      year: null,
      sourceId: 10,
      sourceName: 'NAS-Main',
      filePath: '/NAS/剧集/庆余年第二季/【4K高码】庆余年第二季.第05集.国粤双语.mkv',
      status: 'pending_review',
      parsedTitleGuess: '庆余年',
      parsedSecondaryTitle: 'Joy of Life',
      parsedYearGuess: 2024,
      parsedSeason: 2,
      parsedEpisode: 5,
      parseConfidence: 0.91,
      topCandidate: FiraEnrichCandidate(
        id: 801,
        mediaItemId: 301,
        mediaTitle: '庆余年第二季 第05集',
        mediaKind: 'series',
        provider: 'tmdb',
        providerId: '95479',
        title: '庆余年',
        originalTitle: 'Joy of Life',
        year: 2019,
        confidence: 0.93,
        status: 'pending',
      ),
    ),
    FiraMatchWorkbenchItem(
      itemId: 302,
      mediaKind: 'movie',
      title: 'www.dytt8.com@流浪地球2.HDR',
      sourceId: 20,
      sourceName: 'Cloud-115',
      filePath: '/Cloud-115/Movies/www.dytt8.com@流浪地球2.The.Wandering.Earth.II.2023.HDR.mkv',
      status: 'unmatched',
      parsedTitleGuess: '流浪地球2',
      parsedSecondaryTitle: 'The Wandering Earth II',
      parsedYearGuess: 2023,
      parseConfidence: 0.86,
    ),
  ];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => const [];

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [];

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => const [];

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 50,
  }) async => const [];

  @override
  Future<FiraEnrichStats> enrichMediaItem(int itemId) async {
    calls.add('enrichMediaItem:$itemId');
    return const FiraEnrichStats(processed: 1);
  }

  @override
  Future<void> resolveEnrichCandidate(
    int candidateId, {
    required bool accept,
  }) async {
    calls.add('resolveEnrichCandidate:$candidateId:$accept');
  }

  @override
  Future<FiraHealthSummary> healthSummary() async => const FiraHealthSummary(
    totalItems: 12,
    duplicateGroupCount: 0,
    missingPosterCount: 1,
    unmatchedMetadataCount: 1,
    missingFileCount: 0,
  );

  @override
  Future<List<FiraDuplicateVideoGroup>> healthDuplicates() async => const [];

  @override
  Future<List<FiraHealthIssueItem>> healthIssues(
    String kind, {
    int limit = 200,
  }) async {
    if (kind == 'unmatched_metadata') {
      return const [
        FiraHealthIssueItem(
          kind: 'unmatched_metadata',
          itemId: 302,
          title: '流浪地球2',
          year: 2023,
          path: '/Cloud-115/Movies/流浪地球2.2023.mkv',
          detail: 'Unmatched metadata',
        ),
      ];
    }
    return const [];
  }

  @override
  Future<List<FiraSearchEnrichCandidate>>? onSearchEnrichCandidates(
    String query, {
    int? year,
    required String kind,
    String? provider,
    int limit = 15,
  }) async {
    searchCalls.add(
      _SearchCall(query: query, year: year, kind: kind, provider: provider),
    );
    return liveSearchResults.where((c) {
      if (provider != null && c.provider.toLowerCase() != provider) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  @override
  Future<FiraApplyEnrichResult>? onApplyEnrichCandidate(
    int itemId, {
    required String provider,
    required String externalId,
    String? targetKind,
    bool applyToSeries = true,
    bool writeNfo = false,
  }) async {
    applyCalls.add(
      _ApplyCall(
        itemId: itemId,
        provider: provider,
        externalId: externalId,
        targetKind: targetKind,
        applyToSeries: applyToSeries,
        writeNfo: writeNfo,
      ),
    );
    return FiraApplyEnrichResult(
      itemId: itemId,
      mediaKind: targetKind ?? 'movie',
      title: provider == 'tmdb' ? '庆余年' : '葬送的芙莉莲',
      year: provider == 'tmdb' ? 2019 : 2023,
      episodesUpdated: applyToSeries ? 5 : 0,
      nfoWritten: writeNfo,
      nfoPath: writeNfo ? '/NAS/tvshow.nfo' : null,
    );
  }

  @override
  Future<List<FiraMatchWorkbenchItem>>? onListUnmatchedOrLowConfidenceItems({
    int? sourceId,
    String filter = 'all',
    int limit = 100,
    int offset = 0,
  }) async {
    workbenchQueries.add((sourceId: sourceId, filter: filter));
    return workbenchItems.where((item) {
      if (sourceId != null && item.sourceId != sourceId) return false;
      if (filter != 'all' && item.status != filter) return false;
      return true;
    }).toList(growable: false);
  }

  @override
  Future<FiraBatchScrapeResult>? onBatchAutoScrapeUnmatched({
    int? sourceId,
    bool writeNfo = false,
    int limit = 200,
  }) async {
    batchScrapeCalls.add((sourceId: sourceId, writeNfo: writeNfo));
    return FiraBatchScrapeResult(
      processed: 2,
      autoApplied: 1,
      pendingReview: 1,
      noMatch: 0,
      nfoWritten: writeNfo ? 1 : 0,
    );
  }

  @override
  Future<FiraNfoBundleReport>? onWriteNfoBundleForItem(
    int itemId, {
    bool overwrite = true,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) async {
    singleNfoItemIds.add(itemId);
    return const FiraNfoBundleReport(
      mainNfoPath: '/NAS/剧集/庆余年/tvshow.nfo',
      mainOutcome: 'written',
      episodesWritten: 5,
      artworkWritten: 2,
    );
  }

  @override
  Future<FiraBatchNfoExportReport>? onBatchWriteNfo({
    List<int> itemIds = const [],
    int? sourceId,
    bool overwrite = false,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) async {
    batchNfoSourceIds.add(sourceId);
    return const FiraBatchNfoExportReport(
      written: 2,
      skipped: 1,
      failed: 0,
      episodesWritten: 8,
      artworkWritten: 4,
    );
  }
}

const _sampleMovie = FiraMediaItem(
  id: 301,
  uid: 'movie-301',
  kind: 'movie',
  title: '庆余年第二季 第05集',
  year: 2024,
  durationMs: 2700000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

Widget _wrapApp(
  Widget child, {
  required _TmmWorkbenchFakeCore core,
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: child,
    ),
  );
}

void main() {
  group('FixMatchDialog live candidate search & apply', () {
    testWidgets(
      'performs read-only searchEnrichCandidates, supports kind/provider filter + NFO toggle, and applies candidate',
      (tester) async {
        final core = _TmmWorkbenchFakeCore();
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        FixMatchResult? result;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await showFixMatchDialog(
                        ctx,
                        item: _sampleMovie,
                        initialQuery: '庆余年',
                        initialYear: 2024,
                        rawFilePath: '/NAS/剧集/庆余年第二季/05.mkv',
                      );
                    },
                    child: const Text('Launch Fix Match'),
                  ),
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Launch Fix Match'));
        await tester.pumpAndSettle();

        // Pre-filled query, year, and raw file path shown.
        expect(find.text('/NAS/剧集/庆余年第二季/05.mkv'), findsOneWidget);
        expect(find.byKey(const Key('fix_match_title_field')), findsOneWidget);

        // Reclassify Movie -> Series and filter provider to TMDB.
        await tester.tap(find.byKey(const Key('fix_match_kind_series')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('fix_match_search_provider_tmdb')),
        );
        await tester.pumpAndSettle();

        // Toggle Write .nfo on and keep Apply to whole series checked.
        await tester.tap(find.byKey(const Key('fix_match_write_nfo_toggle')));
        await tester.pumpAndSettle();

        // Trigger read-only live search.
        await tester.tap(find.byKey(const Key('fix_match_search_btn')));
        await tester.pumpAndSettle();

        // Zero silent enrichMediaItem mutations!
        expect(core.calls, isNot(contains('enrichMediaItem:301')));
        expect(core.searchCalls, isNotEmpty);
        final lastSearch = core.searchCalls.last;
        expect(lastSearch.query, '庆余年');
        expect(lastSearch.year, 2024);
        expect(lastSearch.kind, 'series');
        expect(lastSearch.provider, 'tmdb');

        // Visual candidate card renders title, original title, confidence, rating.
        expect(
          find.byKey(const Key('fix_match_live_candidate_tmdb_95479')),
          findsOneWidget,
        );
        expect(find.text('庆余年 (2019)'), findsOneWidget);
        expect(find.text('Joy of Life'), findsOneWidget);
        expect(find.text('94%'), findsOneWidget);
        expect(find.text('★ 8.4'), findsOneWidget);

        // Bind candidate via applyEnrichCandidate.
        await tester.tap(find.byKey(const Key('fix_match_apply_tmdb_95479')));
        await tester.pumpAndSettle();

        expect(core.applyCalls, hasLength(1));
        final applied = core.applyCalls.single;
        expect(applied.itemId, 301);
        expect(applied.provider, 'tmdb');
        expect(applied.externalId, '95479');
        expect(applied.targetKind, 'series');
        expect(applied.applyToSeries, isTrue);
        expect(applied.writeNfo, isTrue);

        expect(result, isNotNull);
        expect(result!.provider, 'tmdb');
        expect(result!.providerId, '95479');
        expect(result!.mediaKind, 'series');
        expect(result!.nfoWritten, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Direct ID tab uses live applyEnrichCandidate and stays overflow-free at 360px',
      (tester) async {
        final core = _TmmWorkbenchFakeCore();
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        FixMatchResult? result;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await showFixMatchDialog(
                        ctx,
                        item: _sampleMovie,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('fix_match_mode_id')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('fix_match_id_field')),
          'bgm:400602',
        );
        await tester.pumpAndSettle();
        expect(find.text('BANGUMI · 400602'), findsOneWidget);

        await tester.tap(find.byKey(const Key('fix_match_bind_id_btn')));
        await tester.pumpAndSettle();

        expect(core.applyCalls, hasLength(1));
        expect(core.applyCalls.single.provider, 'bangumi');
        expect(core.applyCalls.single.externalId, '400602');
        expect(result?.providerId, '400602');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('MatchWorkbenchPage batch scrape, 1-click accept, Pick Match & NFO export', () {
    testWidgets(
      'displays parsed guesses, supports filter/source switching, 1-click accept, batch scrape & NFO export',
      (tester) async {
        final core = _TmmWorkbenchFakeCore();
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(const MatchWorkbenchPage(), core: core),
        );
        await tester.pumpAndSettle();

        // Header and both items visible.
        expect(find.text('Match Workbench'), findsOneWidget);
        expect(find.byKey(const Key('workbench_item_301')), findsOneWidget);
        expect(find.byKey(const Key('workbench_item_302')), findsOneWidget);
        expect(
          find.textContaining('庆余年 · S02E05 (2024)'),
          findsOneWidget,
        );
        expect(find.textContaining('Joy of Life'), findsOneWidget);
        expect(
          find.textContaining('/NAS/剧集/庆余年第二季/'),
          findsOneWidget,
        );

        // Toggle Write .nfo on, then run Smart Auto-Scrape.
        await tester.tap(find.byKey(const Key('workbench_write_nfo_switch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('workbench_auto_scrape_btn')));
        await tester.pumpAndSettle();
        expect(core.batchScrapeCalls, hasLength(1));
        expect(core.batchScrapeCalls.single.writeNfo, isTrue);
        expect(find.textContaining('Smart scrape complete'), findsOneWidget);

        // Run Batch Export .nfo.
        await tester.tap(find.byKey(const Key('workbench_batch_nfo_btn')));
        await tester.pumpAndSettle();
        expect(core.batchNfoSourceIds, hasLength(1));
        expect(find.textContaining('Batch .nfo export complete'), findsOneWidget);

        // 1-click Accept top candidate on item 301.
        await tester.tap(find.byKey(const Key('workbench_accept_301')));
        await tester.pumpAndSettle();
        expect(core.applyCalls, hasLength(1));
        expect(core.applyCalls.single.itemId, 301);
        expect(core.applyCalls.single.provider, 'tmdb');
        expect(core.applyCalls.single.externalId, '95479');
        expect(core.applyCalls.single.writeNfo, isTrue);

        // Per-item Export .nfo on item 301.
        await tester.tap(find.byKey(const Key('workbench_export_nfo_301')));
        await tester.pumpAndSettle();
        expect(core.singleNfoItemIds, contains(301));

        // Filter to Unmatched only -> shows only item 302.
        await tester.tap(find.byKey(const Key('workbench_filter_unmatched')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('workbench_item_301')), findsNothing);
        expect(find.byKey(const Key('workbench_item_302')), findsOneWidget);

        // Pick Match on item 302 opens FixMatchDialog pre-filled with smart-parsed guess.
        await tester.tap(find.byKey(const Key('workbench_pick_match_302')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('fix_match_title_field')), findsOneWidget);
        expect(core.searchCalls.last.query, '流浪地球2');
        expect(core.searchCalls.last.year, 2023);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('renders cleanly on compact 390px viewport with zero overflow', (
      tester,
    ) async {
      final core = _TmmWorkbenchFakeCore();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          const MatchWorkbenchPage(),
          core: core,
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('影片识别工作台'), findsOneWidget);
      expect(find.text('一键智能刮削'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Entry points in LibraryHealthPage & LibraryPage', () {
    testWidgets(
      'LibraryHealthPage Metadata tab opens MatchWorkbenchPage & per-item FixMatchDialog',
      (tester) async {
        final core = _TmmWorkbenchFakeCore();
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(const LibraryHealthPage(), core: core),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Missing posters (2)'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('health_open_match_workbench_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('health_pick_match_302')), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('health_open_match_workbench_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Match Workbench'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('LibraryPage desktop tools strip opens MatchWorkbenchPage', (
      tester,
    ) async {
      final core = _TmmWorkbenchFakeCore();
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(Scaffold(body: LibraryPage(onOpenSources: () {})), core: core),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
      await tester.pumpAndSettle();
      final btn = find.byKey(const Key('library_tool_workbench'));
      expect(btn, findsOneWidget);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(find.text('Match Workbench'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
