import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_custom_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PaginatedLibraryFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks, FiraCustomLibraryBridgeHooks {
  _PaginatedLibraryFakeCore({
    required this.items,
    this.customLibraries = const <FiraCustomLibrary>[],
    this.customLibraryItems = const <int, List<FiraMediaItem>>{},
    this.applySqlExtendedFilters = true,
  });

  final List<FiraMediaItem> items;
  final List<FiraCustomLibrary> customLibraries;
  final Map<int, List<FiraMediaItem>> customLibraryItems;
  final bool applySqlExtendedFilters;

  final Map<String, String> settings = <String, String>{};
  final List<FiraLibraryFilter> regularFilters = <FiraLibraryFilter>[];
  final List<FiraLibraryFilter> customFilters = <FiraLibraryFilter>[];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  List<FiraMediaItem> _sliceBackend(
    List<FiraMediaItem> base,
    FiraLibraryFilter filter,
  ) {
    final effectiveFilter = applySqlExtendedFilters
        ? filter
        : FiraLibraryFilter(
            kind: filter.kind,
            genre: filter.genre,
            yearMin: filter.yearMin,
            yearMax: filter.yearMax,
            hdrOnly: filter.hdrOnly,
            minResolutionHeight: filter.minResolutionHeight,
            watchedState: filter.watchedState,
            favoritesOnly: filter.favoritesOnly,
            sortBy: filter.sortBy,
            limit: filter.limit,
            offset: filter.offset,
          );
    final filtered = applyClientLibraryFilter(base, effectiveFilter);
    if (filter.offset >= filtered.length) return const <FiraMediaItem>[];
    final end = (filter.offset + filter.limit).clamp(0, filtered.length);
    return filtered.sublist(filter.offset, end);
  }

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async {
    regularFilters.add(filter);
    return _sliceBackend(items, filter);
  }

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const <FiraGenreCount>[];

  @override
  Future<List<FiraCustomLibrary>>? onListCustomLibraries({
    int? profileId,
  }) async => customLibraries;

  @override
  Future<List<FiraMediaItem>>? onListCustomLibraryItems(
    int libraryId,
    FiraLibraryFilter filter, {
    int? profileId,
  }) async {
    customFilters.add(filter);
    return _sliceBackend(customLibraryItems[libraryId] ?? const [], filter);
  }

  @override
  Future<List<FiraGenreCount>>? onListCustomLibraryGenres(
    int libraryId,
  ) async => const <FiraGenreCount>[];

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 100,
  }) async => const <FiraEnrichCandidate>[];

  @override
  Future<List<FiraMatchWorkbenchItem>>? onListUnmatchedOrLowConfidenceItems({
    int? sourceId,
    String filter = 'all',
    int limit = 100,
    int offset = 0,
  }) async => const <FiraMatchWorkbenchItem>[];
}

Widget _wrapLibrary(FiraCoreService core) => ProviderScope(
  overrides: [firaCoreProvider.overrideWithValue(core)],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme().copyWith(platform: TargetPlatform.windows),
    home: Scaffold(body: LibraryPage(onOpenSources: () {})),
  ),
);

/// Builds 201 movies ordered newest-first (simulating SQL `added_at DESC`):
/// - Movie 001 (id=1): earliest added, rating 1.0, H.264, matched
/// - Movies 002..200 (id=2..200): newer, rating 8.0, H.264, matched
/// - Movie 201 (id=201): newest, rating 8.0, AV1, unmatched (`local:file:201` with no metadata)
/// Note: under `added_desc` Movie 201 is first, while under `title_asc` Movie 201 is #201 (page 2).
List<FiraMediaItem> _build201Movies({bool av1AtEndOfDefaultOrder = true}) {
  final out = <FiraMediaItem>[];
  if (av1AtEndOfDefaultOrder) {
    // 200 H.264 movies first (ids 201 down to 2, or 1..200), sole AV1 at index 200 (page 2!)
    for (var i = 1; i <= 200; i++) {
      out.add(
        FiraMediaItem(
          id: i,
          uid: 'tmdb:movie:${1000 + i}',
          kind: 'movie',
          title: 'Movie ${i.toString().padLeft(3, '0')}',
          year: 2024,
          rating: i == 1 ? 1.0 : 8.0,
          overview: 'Matched movie #$i',
          durationMs: 5400000,
          resolutionBadge: '1080p',
          videoCodec: 'h264',
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      );
    }
    out.add(
      const FiraMediaItem(
        id: 201,
        uid: 'local:file:201',
        kind: 'movie',
        title: 'Sole AV1 Movie 201',
        year: 2024,
        rating: null,
        durationMs: 5400000,
        resolutionBadge: '4K',
        hdrBadge: 'DV',
        videoCodec: 'av1',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    );
  } else {
    // Descending added order (id 201..1): earliest id=1 (rating 1.0) is at page 2!
    for (var i = 201; i >= 1; i--) {
      final isEarliest = i == 1;
      out.add(
        FiraMediaItem(
          id: i,
          uid: 'tmdb:movie:${2000 + i}',
          kind: 'movie',
          title: isEarliest
              ? 'Earliest Low-Rated Movie 001'
              : 'Movie ${i.toString().padLeft(3, '0')}',
          year: 2024,
          rating: isEarliest ? 1.0 : 8.0,
          overview: 'Movie #$i',
          durationMs: 5400000,
          resolutionBadge: '1080p',
          videoCodec: i == 201 ? 'av1' : 'h264',
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      );
    }
  }
  return out;
}

const FiraCustomLibrary _sampleCustomLib = FiraCustomLibrary(
  id: 42,
  uid: 'custom_cinema_201',
  name: 'Cinema 201',
  contentType: 'movie',
  icon: 'movie',
  coverMode: 'auto_collage',
  sortOrder: 0,
  showOnHome: true,
  strictKind: false,
  hideForKids: false,
  itemCount: 201,
);

void main() {
  group('Issue #13 & #14: Sort & Filter Contract Unit Tests', () {
    test('LibrarySortField maps added_asc and rating_asc directly without client reverse', () {
      expect(LibrarySortField.toBackendSortBy('added_asc'), 'added_asc');
      expect(LibrarySortField.toBackendSortBy('rating_asc'), 'rating_asc');
      expect(LibrarySortField.toBackendSortBy('added_desc'), 'added_desc');
      expect(LibrarySortField.toBackendSortBy('rating_desc'), 'rating_desc');
      expect(LibrarySortField.requiresClientReverse('added_asc'), isFalse);
      expect(LibrarySortField.requiresClientReverse('rating_asc'), isFalse);
    });

    test('FiraLibraryFilter equality uses deep list equality for Riverpod family stability', () {
      final a = FiraLibraryFilter(
        videoCodecs: List<String>.from(['av1', 'hevc']),
        resolutions: List<String>.from(['4k']),
        dynamicRanges: List<String>.from(['dv']),
        minRating: 7.5,
        sortBy: 'rating_asc',
      );
      final b = FiraLibraryFilter(
        videoCodecs: List<String>.from(['av1', 'hevc']),
        resolutions: List<String>.from(['4k']),
        dynamicRanges: List<String>.from(['dv']),
        minRating: 7.5,
        sortBy: 'rating_asc',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a.hasExtendedSqlFilters, isTrue);
      expect(a.toRpcJson()['video_codecs'], ['av1', 'hevc']);
      expect(a.toRpcJson()['sort_by'], 'rating_asc');
    });
  });

  group('Issue #13: 201-item AV1 & Client-Only Facet Pagination Regression', () {
    testWidgets(
      'Regular library: sole AV1 movie at #201 is pushed to SQL and shown immediately on page 1',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _PaginatedLibraryFakeCore(
          items: _build201Movies(av1AtEndOfDefaultOrder: true),
          applySqlExtendedFilters: true,
        );

        await tester.pumpWidget(_wrapLibrary(core));
        await tester.pumpAndSettle();

        // Open expanded Filters sheet and select AV1 codec
        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_codec_av1')),
        );
        await tester.tap(find.byKey(const Key('library_facet_codec_av1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        // Verify AV1 was pushed into backend FiraLibraryFilter before pagination
        expect(
          core.regularFilters.any((f) => f.videoCodecs.contains('av1')),
          isTrue,
        );
        expect(find.text('Sole AV1 Movie 201'), findsWidgets);
        expect(find.byKey(const Key('library_clear_filters_btn')), findsNothing);
      },
    );

    testWidgets(
      'Regular library: client-only filter matching only #201 on page 2 auto-fetches page 2 instead of showing empty state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Movie #201 is the ONLY unmatched item (`local:file:201`), sitting on page 2 (offset=200).
        // `matchStatus` is a client-only facet, so page 0 returns 200 matched items -> 0 local matches!
        final core = _PaginatedLibraryFakeCore(
          items: _build201Movies(av1AtEndOfDefaultOrder: true),
          applySqlExtendedFilters: true,
        );

        await tester.pumpWidget(_wrapLibrary(core));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_match_unmatched')),
        );
        await tester.tap(
          find.byKey(const Key('library_facet_match_unmatched')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        // Must have auto-fetched page 2 (offset=200) and rendered #201 instead of empty state!
        expect(core.regularFilters.any((f) => f.offset == 200), isTrue);
        expect(find.text('Sole AV1 Movie 201'), findsWidgets);
        expect(find.byKey(const Key('library_clear_filters_btn')), findsNothing);
      },
    );

    testWidgets(
      'Custom library: sole AV1 movie at #201 is pushed to SQL and shown immediately on page 1',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies201 = _build201Movies(av1AtEndOfDefaultOrder: true);
        final core = _PaginatedLibraryFakeCore(
          items: movies201,
          customLibraries: const [_sampleCustomLib],
          customLibraryItems: {42: movies201},
          applySqlExtendedFilters: true,
        );

        await tester.pumpWidget(_wrapLibrary(core));
        await tester.pumpAndSettle();

        // Switch to Custom Library "Cinema 201"
        await tester.tap(find.byKey(const Key('library_switcher_lib_42')));
        await tester.pumpAndSettle();

        // Filter by AV1 codec
        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_codec_av1')),
        );
        await tester.tap(find.byKey(const Key('library_facet_codec_av1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(
          core.customFilters.any((f) => f.videoCodecs.contains('av1')),
          isTrue,
        );
        expect(find.text('Sole AV1 Movie 201'), findsWidgets);
        expect(find.byKey(const Key('library_clear_filters_btn')), findsNothing);
      },
    );

    testWidgets(
      'Custom library: client-only filter matching only #201 auto-fetches page 2 instead of showing empty state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies201 = _build201Movies(av1AtEndOfDefaultOrder: true);
        final core = _PaginatedLibraryFakeCore(
          items: movies201,
          customLibraries: const [_sampleCustomLib],
          customLibraryItems: {42: movies201},
          applySqlExtendedFilters: false,
        );

        await tester.pumpWidget(_wrapLibrary(core));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('library_switcher_lib_42')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_codec_av1')),
        );
        await tester.tap(find.byKey(const Key('library_facet_codec_av1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        // Even if backend didn't filter codec, auto-pagination fetches offset=200 and finds #201!
        expect(core.customFilters.any((f) => f.offset == 200), isTrue);
        expect(find.text('Sole AV1 Movie 201'), findsWidgets);
        expect(find.byKey(const Key('library_clear_filters_btn')), findsNothing);
      },
    );
  });

  group('Issue #14: 201-item RatingAsc & AddedAsc Pagination Stability', () {
    testWidgets(
      'Regular library: AddedAsc and RatingAsc sort in backend before LIMIT so page 1 first item stays stable after loading page 2',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _PaginatedLibraryFakeCore(
          items: _build201Movies(av1AtEndOfDefaultOrder: false),
        );
        // Start in list view + added_asc so the first item is clearly visible at index 0
        core.settings[libraryViewModeSettingKey] = 'list';
        core.settings[librarySortBySettingKey] = 'added_asc';

        await tester.pumpWidget(_wrapLibrary(core));
        await tester.pumpAndSettle();

        expect(
          core.regularFilters.any((f) => f.sortBy == 'added_asc' && f.offset == 0),
          isTrue,
        );
        expect(find.byKey(const Key('library_list_item_1')), findsOneWidget);
        expect(find.text('Earliest Low-Rated Movie 001'), findsOneWidget);

        // Switch to RatingAsc -> backend receives sortBy='rating_asc' and item #1 (rating 1.0) is first on page 1
        core.regularFilters.clear();
        await tester.tap(find.byKey(const Key('library_sort_menu_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library_sort_rating')));
        await tester.pumpAndSettle();
        // Rating defaults to desc; toggle direction to asc!
        await tester.tap(find.byKey(const Key('library_sort_direction_btn')));
        await tester.pumpAndSettle();

        expect(
          core.regularFilters.any(
            (f) => f.sortBy == 'rating_asc' && f.offset == 0,
          ),
          isTrue,
        );
        expect(find.byKey(const Key('library_list_item_1')), findsOneWidget);
        expect(find.text('Earliest Low-Rated Movie 001'), findsOneWidget);

        // Scroll to the bottom of the vertical media list to trigger page 2 load (offset=200),
        // then scroll back to top: item #1 (rating 1.0) MUST remain the first item!
        final verticalScrollable = find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first;
        final scrollState = tester.state<ScrollableState>(verticalScrollable);
        scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          core.regularFilters.any(
            (f) => f.sortBy == 'rating_asc' && f.offset == 200,
          ),
          isTrue,
        );
        tester.state<ScrollableState>(verticalScrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_list_item_1')), findsOneWidget);
        expect(find.text('Earliest Low-Rated Movie 001'), findsOneWidget);
      },
    );

    testWidgets(
      'Custom library: RatingAsc and AddedAsc pass ascending sort directly to backend and show global minimum on page 1',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies201 = _build201Movies(av1AtEndOfDefaultOrder: false);
        final core = _PaginatedLibraryFakeCore(
          items: movies201,
          customLibraries: const [_sampleCustomLib],
          customLibraryItems: {42: movies201},
        );
        core.settings[libraryViewModeSettingKey] = 'list';
        core.settings[librarySortBySettingKey] = 'rating_asc';

        await tester.pumpWidget(_wrapLibrary(core));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('library_switcher_lib_42')));
        await tester.pumpAndSettle();

        expect(
          core.customFilters.any(
            (f) => f.sortBy == 'rating_asc' && f.offset == 0,
          ),
          isTrue,
        );
        expect(find.byKey(const Key('library_list_item_1')), findsOneWidget);
        expect(find.text('Earliest Low-Rated Movie 001'), findsOneWidget);

        // Load page 2 on custom library -> first item MUST still be #1 (rating 1.0)
        final verticalScrollable = find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first;
        final scrollState = tester.state<ScrollableState>(verticalScrollable);
        scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          core.customFilters.any(
            (f) => f.sortBy == 'rating_asc' && f.offset == 200,
          ),
          isTrue,
        );
        tester.state<ScrollableState>(verticalScrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_list_item_1')), findsOneWidget);
        expect(find.text('Earliest Low-Rated Movie 001'), findsOneWidget);
      },
    );
  });
}
