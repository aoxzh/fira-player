import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/collections_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _R3FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _R3FakeCore({
    this.items = const [],
    this.collections = const [],
    this.collectionItems = const {},
  });

  final List<FiraMediaItem> items;
  final List<FiraCollectionSummary> collections;
  final Map<int, List<FiraMediaItem>> collectionItems;
  bool failContinueWatching = false;
  int continueWatchingCalls = 0;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async => items;

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async {
    continueWatchingCalls++;
    if (failContinueWatching) {
      throw StateError('NAS SMB connection timed out');
    }
    return items.where((m) => m.positionMs > 0).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => applyClientLibraryFilter(items, filter);

  @override
  Future<List<FiraGenreCount>> onListGenres() async => const [];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => collections;

  @override
  Future<List<FiraMediaItem>> listCollectionItems(int collectionId) async =>
      collectionItems[collectionId] ?? const [];

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    final item = items.where((m) => m.id == itemId).firstOrNull;
    if (item == null) return null;
    return FiraPlaybackTarget(
      itemId: item.id,
      itemUid: item.uid,
      title: item.title,
      uri: '/media/${item.id}.mkv',
      viaProxy: false,
      container: 'mkv',
      sizeBytes: 4200000000,
      resumePositionMs: item.positionMs,
      durationMs: item.durationMs,
    );
  }
}

List<FiraMediaItem> _sampleMovies() => const [
  FiraMediaItem(
    id: 101,
    uid: 'tmdb:693134',
    kind: 'movie',
    title: 'Dune: Part Two',
    year: 2024,
    rating: 8.8,
    overview:
        'Paul Atreides unites with the Fremen while on a warpath of revenge against the conspirators who destroyed his family.',
    durationMs: 9960000,
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    positionMs: 2400000,
    isWatched: false,
    isFavorite: true,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 102,
    uid: 'tmdb:335984',
    kind: 'movie',
    title: 'Blade Runner 2049',
    year: 2017,
    rating: 8.1,
    overview:
        'Young Blade Runner K unearths a long-buried secret that leads him to track down former Blade Runner Rick Deckard.',
    durationMs: 9840000,
    resolutionBadge: '4K',
    hdrBadge: 'HDR10',
    videoCodec: 'hevc',
    positionMs: 0,
    isWatched: false,
    isFavorite: true,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 103,
    uid: 'tmdb:157336',
    kind: 'movie',
    title: 'Interstellar',
    year: 2014,
    rating: 8.7,
    overview:
        'A team of explorers travel through a wormhole in space in an attempt to ensure humanity survival.',
    durationMs: 10140000,
    resolutionBadge: '4K',
    hdrBadge: 'HDR10',
    videoCodec: 'av1',
    positionMs: 0,
    isWatched: true,
    isFavorite: false,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 104,
    uid: 'tmdb:329865',
    kind: 'movie',
    title: 'Arrival',
    year: 2016,
    rating: 8.0,
    overview:
        'A linguist works with the military to communicate with alien lifeforms after twelve mysterious spacecraft appear around the world.',
    durationMs: 6960000,
    resolutionBadge: '1080p',
    videoCodec: 'hevc',
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  ),
];

Widget _wrapTestApp(
  Widget child, {
  FiraCoreService? core,
  UiProfile? uiProfile,
  Locale locale = const Locale('en'),
  GlobalKey? boundaryKey,
  bool disableAnimations = false,
}) {
  Widget body = child;
  if (uiProfile != null) {
    body = UiProfileScope(profile: uiProfile, child: body);
  }
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    builder: (context, widget) {
      Widget result = widget ?? const SizedBox.shrink();
      if (disableAnimations) {
        result = MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: result,
        );
      }
      if (uiProfile != null) {
        result = UiProfileScope(profile: uiProfile, child: result);
      }
      return result;
    },
    home: Scaffold(body: body),
  );
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: boundaryKey != null
        ? RepaintBoundary(key: boundaryKey, child: app)
        : app,
  );
}

Future<void> _maybeSaveShot(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await File(
      '${dir.path}${Platform.pathSeparator}$filename',
    ).writeAsBytes(byteData.buffer.asUint8List(), flush: true);
  });
}

void main() {
  group('GAP-09 Shuffle Play & CollectionsPage FiraPageHeader migration', () {
    test('fisherYatesShuffle returns a non-mutating deterministic permutation', () {
      final source = [1, 2, 3, 4, 5, 6, 7, 8];
      final shuffled = fisherYatesShuffle(source, random: math.Random(42));
      expect(source, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(shuffled.length, source.length);
      expect(shuffled.toSet(), source.toSet());
      expect(shuffled, isNot(equals(source)));
      expect(fisherYatesShuffle<int>(const []), isEmpty);
      expect(fisherYatesShuffle<int>(const [99]), [99]);
    });

    testWidgets('LibraryPage ••• menu Shuffle Play builds Fisher-Yates FiraPlaybackQueue', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final movies = _sampleMovies();
      final core = _R3FakeCore(items: movies);
      VideoPlayerPage? launched;

      await tester.pumpWidget(
        _wrapTestApp(
          LibraryPage(
            onOpenSources: () {},
            shuffleRandomForTest: math.Random(7),
            onLaunchPlayerForTest: (page) => launched = page,
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_tool_shuffle_play')), findsOneWidget);

      await tester.tap(find.byKey(const Key('library_tool_shuffle_play')));
      await tester.pumpAndSettle();

      expect(launched, isNotNull);
      expect(launched!.queue, isNotNull);
      expect(launched!.queue!.items.length, movies.length);
      expect(
        launched!.queue!.items.map((m) => m.id).toSet(),
        movies.map((m) => m.id).toSet(),
      );
      expect(launched!.queue!.currentIndex, 0);
      expect(launched!.target.itemId, launched!.queue!.items.first.id);
    });

    testWidgets(
      'CollectionsPage & CollectionDetailPage use FiraPageHeader (zero raw AppBar) and Shuffle Play launches queue',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies = _sampleMovies();
        const col = FiraCollectionSummary(
          id: 10,
          uid: 'col:sci-fi',
          name: 'Sci-Fi Classics',
          description: 'Curated 4K Sci-Fi masterpieces',
          isSmart: false,
          itemCount: 4,
          updatedAt: 1700000000,
        );
        final core = _R3FakeCore(
          items: movies,
          collections: const [col],
          collectionItems: {10: movies},
        );

        await tester.pumpWidget(
          _wrapTestApp(const CollectionsPage(), core: core),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppBar), findsNothing);
        expect(find.byKey(const Key('collections_page_header')), findsOneWidget);
        expect(find.text('Sci-Fi Classics'), findsOneWidget);

        VideoPlayerPage? launched;
        await tester.pumpWidget(
          _wrapTestApp(
            CollectionDetailPage(
              collection: col,
              shuffleRandomForTest: math.Random(19),
              onLaunchPlayerForTest: (page) => launched = page,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppBar), findsNothing);
        expect(
          find.byKey(const Key('collection_detail_page_header')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('collection_detail_shuffle_btn')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('collection_detail_shuffle_btn')));
        await tester.pumpAndSettle();

        expect(launched, isNotNull);
        expect(launched!.queue, isNotNull);
        expect(launched!.queue!.items.length, 4);
        expect(
          launched!.queue!.items.map((m) => m.id).toSet(),
          {101, 102, 103, 104},
        );
        expect(launched!.target.itemId, launched!.queue!.items.first.id);
      },
    );
  });

  group('GAP-10a TV 10-Foot Spotlight Stage & Focus Memory', () {
    testWidgets(
      'HomePage in TV mode shows TvSpotlightHeader, updates on TvFocusableCard focus, and preserves focus memory',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies = _sampleMovies();
        final shotKey = GlobalKey();

        await tester.pumpWidget(
          _wrapTestApp(
            HomePage(
              onOpenSources: () {},
              initialContinueWatching: [movies.first],
              initialNextUp: const [],
              initialRecent: movies,
            ),
            uiProfile: UiProfile.tv,
            boundaryKey: shotKey,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tv_spotlight_header')), findsOneWidget);
        expect(find.byType(HomeHeroBanner), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_title'))).data,
          'Dune: Part Two',
        );

        // Move focus to the second movie's TvFocusableCard ("Blade Runner 2049")
        final card2 = find.byKey(const Key('tv_home_recent_102'));
        expect(card2, findsOneWidget);
        final focus2 = tester
            .widget<Focus>(
              find.descendant(of: card2, matching: find.byType(Focus)).first,
            )
            .focusNode!;
        focus2.requestFocus();
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_title'))).data,
          'Blade Runner 2049',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_year'))).data,
          '2017',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_rating'))).data,
          '★ 8.1',
        );
        expect(find.byKey(const Key('tv_spotlight_overview')), findsOneWidget);

        await _maybeSaveShot(tester, shotKey, 'tv_spotlight_home.png');

        // Unfocus card -> Spotlight preserves focus memory (still Blade Runner 2049)
        focus2.unfocus();
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_title'))).data,
          'Blade Runner 2049',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LibraryPage in TV mode shows TvSpotlightHeader driven by focused TvFocusableCard',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies = _sampleMovies();
        final core = _R3FakeCore(items: movies);

        await tester.pumpWidget(
          _wrapTestApp(
            LibraryPage(onOpenSources: () {}),
            core: core,
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tv_spotlight_header')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_title'))).data,
          'Dune: Part Two',
        );

        final card3 = find.byKey(const Key('tv_library_card_103'));
        expect(card3, findsOneWidget);
        final focus3 = tester
            .widget<Focus>(
              find.descendant(of: card3, matching: find.byType(Focus)).first,
            )
            .focusNode!;
        focus3.requestFocus();
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_title'))).data,
          'Interstellar',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Per-Shelf Home Error Isolation (Streamyfin parity)', () {
    testWidgets(
      'isolates failing Continue Watching shelf with inline retry while keeping healthy shelves visible',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final movies = _sampleMovies();
        final core = _R3FakeCore(items: movies)..failContinueWatching = true;

        await tester.pumpWidget(
          _wrapTestApp(
            HomePage(onOpenSources: () {}),
            core: core,
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        // Failing shelf renders isolated inline error card with Retry button
        expect(
          find.byKey(const Key('home_shelf_error_continue_watching')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('home_shelf_retry_continue_watching')),
          findsOneWidget,
        );
        // Healthy shelves remain fully intact!
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(find.text('Blade Runner 2049'), findsWidgets);

        // Fix backend and tap Retry -> shelf recovers cleanly
        core.failContinueWatching = false;
        await tester.ensureVisible(
          find.byKey(const Key('home_shelf_retry_continue_watching')),
        );
        await tester.tap(
          find.byKey(const Key('home_shelf_retry_continue_watching')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('home_shelf_error_continue_watching')),
          findsNothing,
        );
        expect(core.continueWatchingCalls, greaterThanOrEqualTo(2));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
