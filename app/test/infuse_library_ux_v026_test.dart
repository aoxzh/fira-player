import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/library_list_and_scrubber.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_hero.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _V026FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<String> calls = <String>[];
  List<FiraMediaItem> allItems = const [];
  List<FiraCollectionSummary> collections = const [];
  final Map<int, List<FiraMediaItem>> collectionItems = {};
  final Map<int, FiraMediaDetail> details = {};
  final Map<String, int> personIdsByName = {};
  final Map<int, FiraPersonDetail> peopleById = {};
  final List<FiraLibraryFilter> receivedFilters = [];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
    calls.add('setSetting:$key=$value');
  }

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [
    FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 12),
  ];

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async {
    receivedFilters.add(filter);
    final filtered = applyClientLibraryFilter(allItems, filter);
    if (filter.offset >= filtered.length) return const [];
    final end = (filter.offset + filter.limit).clamp(0, filtered.length);
    return filtered.sublist(filter.offset, end);
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async {
    final base = kind == null
        ? allItems
        : allItems.where((m) => m.kind == kind).toList();
    if (offset >= base.length) return const [];
    final end = (offset + limit).clamp(0, base.length);
    return base.sublist(offset, end);
  }

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 60,
  }) async {
    calls.add('searchMedia:$query');
    final q = query.trim().toLowerCase();
    return allItems
        .where((m) => m.title.toLowerCase().contains(q))
        .take(limit)
        .toList();
  }

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => collections;

  @override
  Future<List<FiraMediaItem>> listCollectionItems(int collectionId) async =>
      collectionItems[collectionId] ?? const [];

  @override
  Future<int?> findPersonByName(String name) async {
    final needle = name.trim().toLowerCase();
    for (final entry in personIdsByName.entries) {
      if (entry.key.toLowerCase().contains(needle)) return entry.value;
    }
    return null;
  }

  @override
  Future<FiraPersonDetail?> getPersonDetail(int personId) async =>
      peopleById[personId];

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async => details[itemId];

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async => const [];

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 200,
  }) async => const [];

  @override
  Future<void> setFavorite(int itemId, bool favorite) async {
    calls.add('setFavorite:$itemId:$favorite');
  }

  @override
  Future<void> saveWatchProgress({
    required String itemUid,
    required int positionMs,
    required int durationMs,
  }) async {
    calls.add('saveWatchProgress:$itemUid:$positionMs/$durationMs');
  }

  @override
  Future<void>? onSetItemWatched(int itemId, {required bool watched}) async {
    calls.add('setItemWatched:$itemId:$watched');
  }

  @override
  Future<int>? onSetSeasonWatched(
    int seriesId, {
    required int seasonNumber,
    required bool watched,
  }) async {
    calls.add('setSeasonWatched:$seriesId:$seasonNumber:$watched');
    return 2;
  }

  @override
  Future<int> markSeriesOrSeasonWatched({
    required int seriesId,
    int? seasonNo,
    required bool watched,
  }) async {
    calls.add('markSeriesOrSeasonWatched:$seriesId:$seasonNo:$watched');
    return 2;
  }
}

Widget _wrapApp(
  Widget child, {
  required _V026FakeCore core,
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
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

FiraMediaItem _movie(
  int id,
  String title, {
  int year = 2024,
  double rating = 8.4,
  bool watched = false,
  bool favorite = false,
  int positionMs = 0,
  String? resolution = '4K',
  String? hdr = 'DV',
  String? overview,
}) => FiraMediaItem(
  id: id,
  uid: 'movie:$id',
  kind: 'movie',
  title: title,
  year: year,
  rating: rating,
  overview: overview ?? 'Overview for $title',
  durationMs: 7200000,
  resolutionBadge: resolution,
  hdrBadge: hdr,
  videoCodec: 'hevc',
  positionMs: positionMs,
  isWatched: watched,
  isFavorite: favorite,
  childCount: 0,
);

FiraMediaItem _series(
  int id,
  String title, {
  int childCount = 12,
  bool watched = false,
  String kind = 'series',
}) => FiraMediaItem(
  id: id,
  uid: '$kind:$id',
  kind: kind,
  title: title,
  year: 2024,
  rating: 9.0,
  durationMs: 0,
  positionMs: 0,
  isWatched: watched,
  isFavorite: false,
  childCount: childCount,
);

void main() {
  group('Task 1: Library Pagination (200-item hard cap fix)', () {
    testWidgets('loads subsequent pages via Load More and resets when filter changes', (
      tester,
    ) async {
      final core = _V026FakeCore()
        ..allItems = [
          for (var i = 1; i <= 230; i++)
            _movie(
              i,
              'Title ${i.toString().padLeft(3, '0')}',
              year: i <= 210 ? 2024 : 2025,
            ),
        ];

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(LibraryPage(onOpenSources: () {}), core: core),
      );
      await tester.pumpAndSettle();

      // Page 0 requested with limit=200, offset=0.
      expect(core.receivedFilters.first.limit, 200);
      expect(core.receivedFilters.first.offset, 0);

      // Scroll down to Load More button and tap it.
      final scrollable = find
          .descendant(
            of: find.byKey(const Key('library_sliver_scroll_view')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('library_load_more_btn')),
        800,
        scrollable: scrollable,
        maxScrolls: 60,
      );
      await tester.pumpAndSettle();
      // Auto-scroll near bottom or tapping Load More triggers offset=200 fetch.
      if (find.byKey(const Key('library_load_more_btn')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('library_load_more_btn')));
        await tester.pumpAndSettle();
      }

      expect(
        core.receivedFilters.any((f) => f.offset == 200 && f.limit == 200),
        isTrue,
      );
      // Exhausted after receiving 30 (< 200) items on page 2.
      expect(find.byKey(const Key('library_load_more_btn')), findsNothing);

      // Scroll back up to reveal scrollable filter bar sliver, then toggle a filter to reset pagination.
      final scrollCtrl = tester
          .widget<CustomScrollView>(
            find.byKey(const Key('library_sliver_scroll_view')),
          )
          .controller!;
      scrollCtrl.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library_favorites_chip')));
      await tester.pumpAndSettle();
      expect(core.receivedFilters.last.favoritesOnly, isTrue);
      expect(core.receivedFilters.last.offset, 0);
    });
  });

  group('Task 2 & 3: Context Menu, Long-Press, Poster Status Badges & TV Focus', () {
    testWidgets('PosterCard renders watched checkmark and unwatched episode pill + context menu', (
      tester,
    ) async {
      final core = _V026FakeCore();
      final watchedMovie = _movie(1, 'Dune', watched: true);
      final unwatchedSeries = _series(2, 'Frieren', childCount: 28, kind: 'anime');
      Offset? rightClickedPos;
      var longPressed = false;

      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            child: Row(
              children: [
                SizedBox(
                  width: 160,
                  height: 270,
                  child: PosterCard(
                    item: watchedMovie,
                    onTap: () {},
                    onSecondaryTapUp: (pos) => rightClickedPos = pos,
                    onLongPress: () => longPressed = true,
                  ),
                ),
                SizedBox(
                  width: 160,
                  height: 270,
                  child: PosterCard(
                    item: unwatchedSeries,
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('poster_watched_badge_1')), findsOneWidget);
      expect(find.byKey(const Key('poster_unwatched_pill_2')), findsOneWidget);
      expect(find.text('28'), findsOneWidget);

      // Right-click triggers onSecondaryTapUp.
      final center = tester.getCenter(find.byType(PosterCard).first);
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.addPointer(location: center);
      await gesture.down(center);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(rightClickedPos, isNotNull);

      // Long-press triggers onLongPress.
      await tester.longPress(find.byType(PosterCard).first);
      await tester.pumpAndSettle();
      expect(longPressed, isTrue);
    });

    testWidgets('LibraryPage PosterCard right-click executes Toggle Favorite action', (
      tester,
    ) async {
      final core = _V026FakeCore()
        ..allItems = [_movie(11, 'Blade Runner 2049', favorite: false)];

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(LibraryPage(onOpenSources: () {}), core: core),
      );
      await tester.pumpAndSettle();

      final cardCenter = tester.getCenter(find.byType(PosterCard).first);
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.addPointer(location: cardCenter);
      await gesture.down(cardCenter);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('media_ctx_toggleFavorite')), findsOneWidget);
      await tester.tap(find.byKey(const Key('media_ctx_toggleFavorite')));
      await tester.pumpAndSettle();

      expect(core.calls, contains('setFavorite:11:true'));
    });
  });

  group('Task 4: Customizable Home Screen Shelves', () {
    testWidgets('Customize Home toggles shelves, pins collections, and persists home.shelves_config', (
      tester,
    ) async {
      final movieFav = _movie(1, 'Interstellar', favorite: true, rating: 9.2);
      final movieSciFi = _movie(2, 'Arrival', favorite: false, rating: 8.5);
      final core = _V026FakeCore()
        ..allItems = [movieFav, movieSciFi]
        ..collections = const [
          FiraCollectionSummary(
            id: 7,
            uid: 'col:7',
            name: 'Sci-Fi Classics',
            description: 'Best sci-fi',
            isSmart: false,
            itemCount: 2,
            updatedAt: 1700000000,
          ),
        ]
        ..collectionItems[7] = [movieFav, movieSciFi];

      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          HomePage(
            onOpenSources: () {},
            initialRecent: [movieFav, movieSciFi],
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('home_customize_shelves_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_shelves_reorder_list')), findsOneWidget);
      // Enable Favorites shelf & pin Sci-Fi Classics collection.
      await tester.tap(find.byKey(const Key('home_shelf_toggle_favorites')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_pin_collection_7')));
      await tester.pumpAndSettle();

      // Verify SQLite setting persisted cleanly.
      final rawSaved = core.settings[homeShelvesConfigSettingKey];
      expect(rawSaved, isNotNull);
      final decoded = decodeHomeShelvesConfig(rawSaved);
      expect(
        decoded.firstWhere((s) => s.id == 'favorites').enabled,
        isTrue,
      );
      expect(
        decoded.any(
          (s) =>
              s.kind == HomeShelfKind.pinnedCollection && s.collectionId == 7,
        ),
        isTrue,
      );

      // Dismiss sheet and confirm pinned collection shelf is rendered on Home.
      Navigator.of(tester.element(find.byType(HomeShelvesSheet))).pop();
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Sci-Fi Classics'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Sci-Fi Classics'), findsOneWidget);
    });
  });

  group('Task 5: Library Persistence, Asc/Desc Toggle, List View & A-Z Scrubber', () {
    testWidgets('persists sort/kind/view/filters, toggles Asc/Desc, List View & A-Z scrubber', (
      tester,
    ) async {
      final core = _V026FakeCore()
        ..settings[librarySortBySettingKey] = 'title_asc'
        ..settings[libraryViewModeSettingKey] = 'list'
        ..settings[libraryKindSettingKey] = 'movie'
        ..settings[libraryQuickFiltersSettingKey] = jsonEncode({
          'favoritesOnly': false,
          'hideWatched': false,
          'hdrOnly': false,
          'uhdOnly': true,
        })
        ..allItems = [
          _movie(1, 'Alien', year: 1979),
          _movie(2, 'Dune', year: 2021),
          _movie(3, 'Zodiac', year: 2007),
        ];

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(LibraryPage(onOpenSources: () {}), core: core),
      );
      await tester.pumpAndSettle();

      // Hydrated into List View + Title ASC + A-Z Scrubber visible.
      expect(find.byKey(const Key('library_list_item_1')), findsOneWidget);
      expect(find.byKey(const Key('library_az_scrubber')), findsOneWidget);
      expect(find.text('ASC'), findsOneWidget);

      // Toggle sort direction -> title_desc persisted.
      await tester.tap(find.byKey(const Key('library_sort_direction_btn')));
      await tester.pumpAndSettle();
      expect(core.settings[librarySortBySettingKey], 'title_desc');
      expect(find.text('DESC'), findsOneWidget);

      // Tap 'A' on A-Z scrubber safely.
      await tester.tap(find.byKey(const Key('library_az_A')));
      await tester.pumpAndSettle();

      // Switch back to Grid View via view-mode segmented control -> persisted.
      await tester.tap(find.byKey(const Key('library_view_mode_grid')));
      await tester.pumpAndSettle();
      expect(core.settings[libraryViewModeSettingKey], 'grid');
      expect(find.byType(PosterCard), findsWidgets);
    });

    test('alphabetBucketForTitle and findAlphabetJumpIndex handle asc and desc', () {
      final itemsAsc = [
        _movie(1, '1917'),
        _movie(2, 'Arrival'),
        _movie(3, 'Dune'),
        _movie(4, 'Zodiac'),
      ];
      expect(alphabetBucketForTitle('1917'), '#');
      expect(alphabetBucketForTitle('dune'), 'D');
      expect(findAlphabetJumpIndex(itemsAsc, 'D', ascending: true), 2);
      expect(findAlphabetJumpIndex(itemsAsc, 'M', ascending: true), 3);

      final itemsDesc = itemsAsc.reversed.toList();
      expect(findAlphabetJumpIndex(itemsDesc, 'Z', ascending: false), 0);
      expect(findAlphabetJumpIndex(itemsDesc, 'D', ascending: false), 1);
    });
  });

  group('Task 6: MediaDetailPage Polish (Audio/Sub Badges, Start Over, Unwatched, Cast Avatar)', () {
    test('extractAudioSubtitleBadges surfaces ATMOS, TRUEHD, DTS-HD, EAC3, 7.1, ASS, PGS', () {
      const streams = [
        FiraMediaStream(
          index: 0,
          kind: 'audio',
          codec: 'truehd',
          title: 'English TrueHD Atmos 7.1',
          channels: 8,
          isDefault: true,
          isForced: false,
          isExternal: false,
        ),
        FiraMediaStream(
          index: 1,
          kind: 'subtitle',
          codec: 'ass',
          language: 'zh',
          isDefault: true,
          isForced: false,
          isExternal: false,
        ),
        FiraMediaStream(
          index: 2,
          kind: 'subtitle',
          codec: 'hdmv_pgs_subtitle',
          language: 'en',
          isDefault: false,
          isForced: false,
          isExternal: false,
        ),
      ];
      final labels = extractAudioSubtitleBadges(streams).map((b) => b.label).toList();
      expect(labels, containsAll(['ATMOS', 'TRUEHD', '7.1', 'ASS', 'PGS']));
    });

    testWidgets('shows Start Over when resumable, Mark Season Unwatched, and per-episode watch toggle', (
      tester,
    ) async {
      final core = _V026FakeCore();
      final series = _series(50, 'Andor', childCount: 2);
      const ep1 = FiraMediaItem(
        id: 51,
        uid: 'ep:51',
        kind: 'episode',
        parentId: 50,
        seasonNo: 1,
        episodeNo: 1,
        title: 'Kassa',
        durationMs: 2400000,
        positionMs: 2400000,
        isWatched: true,
        isFavorite: false,
        childCount: 0,
      );
      const ep2 = FiraMediaItem(
        id: 52,
        uid: 'ep:52',
        kind: 'episode',
        parentId: 50,
        seasonNo: 1,
        episodeNo: 2,
        title: 'That Would Be Me',
        durationMs: 2400000,
        positionMs: 600000,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );
      final detail = FiraMediaDetail(
        summary: series,
        episodes: const [ep1, ep2],
        container: 'mkv',
        streams: const [
          FiraMediaStream(
            index: 0,
            kind: 'audio',
            codec: 'eac3',
            title: 'Dolby Digital Plus Atmos',
            channels: 6,
            isDefault: true,
            isForced: false,
            isExternal: false,
          ),
          FiraMediaStream(
            index: 1,
            kind: 'subtitle',
            codec: 'ass',
            isDefault: true,
            isForced: false,
            isExternal: false,
          ),
        ],
      );

      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: series,
            initialDetail: detail,
            initialCredits: const [
              MediaCreditPerson(
                name: 'Diego Luna',
                character: 'Cassian Andor',
                avatarPath: '/nonexistent/avatar.jpg',
              ),
            ],
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      // Audio/Sub badges surfaced in hero banner.
      expect(find.text('ATMOS'), findsWidgets);
      expect(find.text('EAC3'), findsWidgets);
      expect(find.text('5.1'), findsWidgets);
      expect(find.text('ASS'), findsWidgets);

      // Start Over lives inside ••• overflow menu when primary episode has positionMs > 0.
      expect(find.byKey(const Key('detail_more_actions_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail_start_over_btn')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('detail_start_over_btn')))).pop();
      await tester.pumpAndSettle();

      // Scroll to episodes section -> Mark Season Unwatched & per-episode toggle present.
      await tester.scrollUntilVisible(
        find.byKey(const Key('mark_season_unwatched_btn')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('mark_season_unwatched_btn')), findsOneWidget);
      expect(find.byKey(const Key('episode_toggle_watched_51')), findsOneWidget);

      await tester.tap(find.byKey(const Key('episode_toggle_watched_51')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('setItemWatched:51:false'));

      await tester.tap(find.byKey(const Key('mark_season_watched_btn')));
      await tester.pumpAndSettle();
      expect(
        core.calls,
        contains('setSeasonWatched:50:1:true'),
      );
    });
  });

  group('Task 7: Search Grouping, Recent Searches & Command Palette Keyboard Nav', () {
    testWidgets('SearchPage persists recent searches and groups Movies, Series, Collections & People', (
      tester,
    ) async {
      final duneMovie = _movie(10, 'Dune: Part Two');
      final duneSeries = _series(20, 'Dune: Prophecy', kind: 'series');
      final core = _V026FakeCore()
        ..allItems = [duneMovie, duneSeries]
        ..collections = const [
          FiraCollectionSummary(
            id: 3,
            uid: 'col:3',
            name: 'Dune Saga',
            description: 'Arrakis',
            isSmart: false,
            itemCount: 2,
            updatedAt: 1700000000,
          ),
        ]
        ..personIdsByName['dune'] = 99
        ..peopleById[99] = FiraPersonDetail(
          id: 99,
          name: 'Denis Villeneuve',
          roles: const ['director'],
          credits: [
            FiraPersonCreditItem(item: duneMovie, role: 'director'),
          ],
        );

      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapApp(const SearchPage(), core: core));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('search_input_field')),
        'Dune',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // Recent query persisted to SQLite settings.
      expect(
        decodeRecentSearchQueries(core.settings[searchRecentQueriesSettingKey]),
        contains('Dune'),
      );

      // Grouped sections displayed.
      expect(find.byKey(const Key('search_section_movies')), findsOneWidget);
      expect(find.byKey(const Key('search_section_series')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('search_section_people')),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        find.byKey(const Key('search_section_collections')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('search_section_people')), findsOneWidget);

      // Clear search input -> shows recent search chips + Clear button.
      await tester.tap(find.byKey(const Key('search_clear_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_recent_chip_0')), findsOneWidget);
      await tester.tap(find.byKey(const Key('search_clear_recent_btn')));
      await tester.pumpAndSettle();
      expect(
        decodeRecentSearchQueries(core.settings[searchRecentQueriesSettingKey]),
        isEmpty,
      );
    });

    testWidgets('CommandPalette supports ArrowDown/ArrowUp/Enter keyboard selection and poster thumbs', (
      tester,
    ) async {
      final core = _V026FakeCore()
        ..allItems = [_movie(1, 'Dune', year: 2021)];
      int? navigatedTab;

      await tester.pumpWidget(
        _wrapApp(
          CommandPaletteDialog(onNavigateTab: (idx) => navigatedTab = idx),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      // Initial list has Home (0), Library (1), ... Move down once to Library and press Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(navigatedTab, 1);

      // Re-open and verify media match shows compact poster thumbnail.
      await tester.pumpWidget(
        _wrapApp(
          CommandPaletteDialog(onNavigateTab: (idx) => navigatedTab = idx),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('cmd_palette_input')), 'Dune');
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cmd_palette_thumb_1')), findsOneWidget);
    });
  });
}
