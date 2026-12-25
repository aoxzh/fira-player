import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_horizontal_shelf.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/media_detail_episode_card.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _R2FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final List<String> calls = <String>[];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => const [];

  @override
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 10,
  }) async => const [];

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async => const [];

  @override
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async => const [];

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
    return 3;
  }
}

Widget _wrapTestApp(
  Widget child, {
  FiraCoreService? core,
  ThemeData? theme,
  TargetPlatform platform = TargetPlatform.windows,
  bool disableAnimations = false,
  EdgeInsets padding = EdgeInsets.zero,
  Locale locale = const Locale('en'),
}) {
  final effectiveTheme = (theme ?? firaDarkTheme()).copyWith(
    platform: platform,
  );
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: locale,
      theme: effectiveTheme,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, widget) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          padding: padding,
        ),
        child: widget!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

List<FiraMediaItem> _sampleMovies([int count = 8]) => [
  for (var i = 0; i < count; i++)
    FiraMediaItem(
      id: 100 + i,
      uid: 'movie:${100 + i}',
      kind: 'movie',
      title: 'Cinema Feature ${i + 1}',
      year: 2020 + (i % 5),
      rating: 8.1 + (i % 4) * 0.2,
      overview: 'An atmospheric cinema showcase entry #${i + 1}.',
      durationMs: 7200000,
      resolutionBadge: '4K',
      hdrBadge: i.isEven ? 'HDR10' : 'DV',
      videoCodec: 'hevc',
      positionMs: i == 0 ? 2400000 : 0,
      isWatched: i == 1,
      isFavorite: i.isEven,
      childCount: 0,
    ),
];

const FiraMediaDetail _seriesDetail = FiraMediaDetail(
  summary: FiraMediaItem(
    id: 500,
    uid: 'series:andor',
    kind: 'series',
    title: 'Andor',
    originalTitle: 'Star Wars: Andor',
    year: 2022,
    rating: 8.6,
    overview: 'Cassian Andor embarks on a path toward the Rebellion.',
    durationMs: 2700000,
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    positionMs: 0,
    isWatched: false,
    isFavorite: true,
    childCount: 3,
  ),
  container: 'mkv',
  fileSize: 6400000000,
  streams: [
    FiraMediaStream(
      index: 0,
      kind: 'video',
      codec: 'hevc',
      width: 3840,
      height: 2160,
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 1,
      kind: 'audio',
      codec: 'truehd',
      language: 'eng',
      channels: 8,
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
  ],
  episodes: [
    FiraMediaItem(
      id: 501,
      uid: 'ep:1',
      kind: 'episode',
      parentId: 500,
      seasonNo: 1,
      episodeNo: 1,
      title: 'Kassa',
      overview: 'Episode 1 summary.',
      durationMs: 2400000,
      positionMs: 2400000,
      isWatched: true,
      isFavorite: false,
      childCount: 0,
    ),
    FiraMediaItem(
      id: 502,
      uid: 'ep:2',
      kind: 'episode',
      parentId: 500,
      seasonNo: 1,
      episodeNo: 2,
      title: 'That Would Be Me',
      overview: 'Episode 2 summary.',
      durationMs: 2400000,
      positionMs: 1200000,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
    FiraMediaItem(
      id: 503,
      uid: 'ep:3',
      kind: 'episode',
      parentId: 500,
      seasonNo: 1,
      episodeNo: 3,
      title: 'Reckoning',
      overview: 'Episode 3 summary.',
      durationMs: 2400000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
  ],
);

void main() {
  group('Round 2 HomeHeroBanner Carousel & Theme Contrast', () {
    testWidgets(
      'auto-advances after 8s, pauses on desktop hover, and supports hover glass arrows with zero pending timers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final items = _sampleMovies(3);
        await tester.pumpWidget(
          _wrapTestApp(
            HomeHeroBanner(
              items: items,
              onPlay: (_) {},
              onOpenDetail: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Cinema Feature 1'), findsOneWidget);

        // Auto-advances after 8 seconds
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        expect(find.text('Cinema Feature 2'), findsOneWidget);

        // Hover over hero stage: pauses auto-advance & reveals desktop edge glass arrows
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.byKey(const Key('home_hero_stage'))));
        await tester.pumpAndSettle();

        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        // Still on Feature 2 because hover paused the timer
        expect(find.text('Cinema Feature 2'), findsOneWidget);

        // Click desktop hover next edge glass arrow -> Feature 3
        await tester.tap(find.byKey(const Key('hero_stage_next_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Cinema Feature 3'), findsOneWidget);

        // Click indicator 0 -> back to Feature 1
        await tester.tap(find.byKey(const Key('hero_indicator_0')));
        await tester.pumpAndSettle();
        expect(find.text('Cinema Feature 1'), findsOneWidget);
      },
    );

    testWidgets('strictly disables auto-advance when disableAnimations is true', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = _sampleMovies(3);
      await tester.pumpWidget(
        _wrapTestApp(
          HomeHeroBanner(
            items: items,
            onPlay: (_) {},
            onOpenDetail: (_) {},
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cinema Feature 1'), findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      expect(find.text('Cinema Feature 1'), findsOneWidget);
    });

    testWidgets(
      'renders cleanly in Light (Warm Ivory) and Dark/OLED themes across desktop & compact mobile with zero overflow',
      (tester) async {
        final items = _sampleMovies(6);
        for (final theme in [
          firaLightTheme(),
          firaDarkTheme(),
          firaDarkTheme(oled: true),
        ]) {
          for (final size in const [
            Size(1280, 800),
            Size(800, 600),
            Size(360, 780),
          ]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            await tester.pumpWidget(
              _wrapTestApp(
                HomePage(
                  onOpenSources: () {},
                  initialContinueWatching: items,
                  initialNextUp: items.take(4).toList(),
                  initialRecent: items,
                ),
                theme: theme,
                platform: size.width < 600
                    ? TargetPlatform.android
                    : TargetPlatform.windows,
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });

  group('Round 2 HomeHorizontalShelf Desktop Paddles & See All', () {
    testWidgets('desktop scroll paddles glide shelf smoothly and See All sheet opens', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = _sampleMovies(8);
      await tester.pumpWidget(
        _wrapTestApp(
          HomePage(
            onOpenSources: () {},
            initialContinueWatching: items,
            initialNextUp: items.take(3).toList(),
            initialRecent: items,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeHorizontalShelf), findsWidgets);
      expect(find.byKey(const Key('cw_scroll_right')), findsOneWidget);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(HomeHorizontalShelf).first));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cw_scroll_right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cw_scroll_left')), findsOneWidget);

      await tester.tap(find.byKey(const Key('cw_see_all_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Continue Watching (8)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Round 2 MediaDetailPage Episode Filter, Batch Watched, Progress & Light Theme', () {
    testWidgets(
      'Unwatched filter chip filters episodes, progress bar + watched badge render, and Mark Season Watched/Unwatched updates state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _R2FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            MediaDetailPage(
              initialItem: _seriesDetail.summary,
              initialDetail: _seriesDetail,
            ),
            core: core,
            theme: firaLightTheme(),
          ),
        );
        await tester.pumpAndSettle();

        // Partially watched episode 502 has progress bar + watched episode 501 has watched badge
        expect(find.byKey(const Key('episode_progress_bar_502')), findsOneWidget);
        expect(find.byKey(const Key('episode_watched_badge_501')), findsOneWidget);
        expect(find.byKey(const Key('season_watched_progress_tag')), findsOneWidget);
        expect(find.byType(MediaDetailEpisodeCard), findsNWidgets(3));

        // Filter to Unwatched -> only 2 episodes remain (502 & 503)
        await tester.tap(find.byKey(const Key('episode_filter_unwatched')));
        await tester.pumpAndSettle();
        expect(find.byType(MediaDetailEpisodeCard), findsNWidgets(2));
        expect(find.text('Kassa'), findsNothing);
        expect(find.text('That Would Be Me'), findsOneWidget);

        // Batch mark season watched -> shows calm all-watched empty filter state
        await tester.tap(find.byKey(const Key('mark_season_watched_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('setSeasonWatched:500:1:true'));
        expect(
          find.byKey(const Key('episode_filter_all_watched_empty')),
          findsOneWidget,
        );

        // Reset filter to All -> all 3 episodes reappear
        await tester.tap(find.byKey(const Key('episode_filter_reset_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(MediaDetailEpisodeCard), findsNWidgets(3));

        // Batch mark season unwatched
        await tester.tap(find.byKey(const Key('mark_season_unwatched_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('setSeasonWatched:500:1:false'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'compact mobile MediaDetailPage includes bottom safe-area clearance in Light & Dark themes with zero overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final theme in [firaLightTheme(), firaDarkTheme()]) {
          await tester.pumpWidget(
            _wrapTestApp(
              MediaDetailPage(
                initialItem: _seriesDetail.summary,
                initialDetail: _seriesDetail,
              ),
              theme: theme,
              platform: TargetPlatform.android,
              padding: const EdgeInsets.only(top: 24, bottom: 34),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await tester.scrollUntilVisible(
            find.byKey(const Key('media_detail_bottom_clearance')),
            300,
            scrollable: find.byType(Scrollable).first,
          );
          final box = tester.widget<SizedBox>(
            find.descendant(
              of: find.byKey(const Key('media_detail_bottom_clearance')),
              matching: find.byType(SizedBox),
            ),
          );
          expect(box.height, greaterThanOrEqualTo(FiraSpacing.xxxl + 34));
        }
      },
    );
  });

  group('Round 2 PosterCard Micro-Interactions (Hover Cue & Focus Ring)', () {
    testWidgets(
      'shows desktop hover corner play cue and visible keyboard/TV focus ring in Dark & Light themes',
      (tester) async {
        final movie = _sampleMovies(1).first;
        var activated = 0;

        for (final theme in [firaDarkTheme(), firaLightTheme()]) {
          await tester.pumpWidget(
            _wrapTestApp(
              Center(
                child: SizedBox(
                  width: 172,
                  height: 300,
                  child: PosterCard(
                    item: movie,
                    onTap: () => activated++,
                  ),
                ),
              ),
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('poster_hover_play_cue_${movie.id}')),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('poster_focus_ring_${movie.id}')),
            findsOneWidget,
          );

          // Hover triggers elevation & scale
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(tester.getCenter(find.byType(PosterCard)));
          await tester.pumpAndSettle();
          expect(
            tester
                .widgetList<AnimatedScale>(find.byType(AnimatedScale))
                .any((s) => s.scale > 1.0),
            isTrue,
          );
          await mouse.removePointer();

          // Keyboard Tab focuses PosterCard and Enter activates it
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          final ring = tester.widget<AnimatedContainer>(
            find.byKey(Key('poster_focus_ring_${movie.id}')),
          );
          final dec = ring.decoration! as BoxDecoration;
          final border = dec.border! as Border;
          expect(border.top.width, 2.5);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
        }
        expect(activated, 2);
      },
    );
  });
}
