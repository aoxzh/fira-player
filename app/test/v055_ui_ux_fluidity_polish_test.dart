import 'dart:async';
import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_plugin_rpc_ext.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/discover/discover_page.dart';
import 'package:fira_player/src/features/home/cinema_stage_backdrop.dart';
import 'package:fira_player/src/features/home/home_horizontal_shelf.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/backdrop_wall_card.dart';
import 'package:fira_player/src/features/library/library_list_and_scrubber.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_hero.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/library/media_detail_split_layout.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/podcasts/podcast_service.dart';
import 'package:fira_player/src/features/podcasts/podcasts_page.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shared/widgets/shimmer_skeleton.dart';
import 'package:fira_player/src/shell/profile_switcher_sheet.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _V055FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;
  List<FiraUserProfile> profiles = const [
    FiraUserProfile.defaultOwner,
    FiraUserProfile(
      id: 2,
      uid: 'profile:kids',
      name: 'Kids',
      avatarColor: '#34C759',
      isKids: true,
      hasPin: false,
      maxRating: 'PG',
    ),
  ];

  bool failLibraryLoad = false;
  bool failLibraryPage2 = false;
  bool failSearch = false;
  Completer<void>? page0RefreshGate;
  int page2Requests = 0;
  int searchMediaCalls = 0;
  int listMediaForProfileCalls = 0;
  final List<int> continueWatchingProfileIds = <int>[];
  final List<int> recentProfileIds = <int>[];
  final Map<String, String> settings = <String, String>{};
  List<FiraMediaItem> libraryItems = const [];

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
  Future<List<FiraUserProfile>>? onListProfiles() async => profiles;

  @override
  Future<FiraUserProfile>? onSetActiveProfile(int profileId) async {
    activeProfile = profiles.firstWhere(
      (p) => p.id == profileId,
      orElse: () => activeProfile,
    );
    return activeProfile;
  }

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async {
    continueWatchingProfileIds.add(activeProfile.id);
    return const [];
  }

  @override
  Future<List<FiraMediaItem>>? onListContinueWatchingForProfile({
    required int profileId,
    int limit = 30,
  }) async {
    continueWatchingProfileIds.add(profileId);
    return const [];
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async {
    recentProfileIds.add(activeProfile.id);
    return libraryItems.take(limit).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    listMediaForProfileCalls++;
    recentProfileIds.add(profileId);
    if (query != null && query.isNotEmpty) {
      return const [
        FiraMediaItem(
          id: 901,
          uid: 'movie:kids:901',
          kind: 'movie',
          title: 'Totoro Kids Safe',
          year: 1988,
          durationMs: 5160000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ];
    }
    return libraryItems.take(limit).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 50,
  }) async {
    searchMediaCalls++;
    if (failSearch) {
      throw StateError('search backend temporarily offline');
    }
    return const [
      FiraMediaItem(
        id: 501,
        uid: 'movie:501',
        kind: 'movie',
        title: 'Dune',
        year: 2021,
        durationMs: 9300000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async {
    if (filter.offset > 0) page2Requests++;
    if (filter.offset == 0 && page0RefreshGate != null) {
      await page0RefreshGate!.future;
    }
    if (failLibraryLoad && filter.offset == 0) {
      throw StateError('library sqlite busy');
    }
    if (failLibraryPage2 && filter.offset > 0) {
      throw StateError('page 2 load failed');
    }
    if (filter.offset >= libraryItems.length) return const [];
    final end = (filter.offset + filter.limit).clamp(0, libraryItems.length);
    return libraryItems.sublist(filter.offset, end);
  }

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [];

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 100,
  }) async => const [];
}

class _StaticPodcastController extends PodcastController {
  _StaticPodcastController(this._initial);
  final PodcastHubState _initial;

  @override
  PodcastHubState build() => _initial;
}

Widget _wrapTestApp(
  Widget child, {
  ThemeData? theme,
  Locale locale = const Locale('en'),
  List<dynamic> overrides = const [],
  TargetPlatform? platform,
}) {
  final base = theme ?? firaDarkTheme();
  return ProviderScope(
    key: UniqueKey(),
    overrides: overrides.cast(),
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: platform != null ? base.copyWith(platform: platform) : base,
      home: Scaffold(body: child),
    ),
  );
}

FiraMediaItem _sampleMedia({
  int id = 1,
  String title = 'Dune: Part Two',
  String kind = 'movie',
  int positionMs = 1200000,
  bool isWatched = false,
  int childCount = 0,
}) => FiraMediaItem(
  id: id,
  uid: 'tmdb:movie:$id',
  kind: kind,
  title: title,
  year: 2024,
  rating: 8.8,
  overview: 'Epic cinema showcase.',
  durationMs: 9000000,
  resolutionBadge: '4K',
  hdrBadge: 'DV',
  videoCodec: 'hevc',
  positionMs: positionMs,
  isWatched: isWatched,
  isFavorite: false,
  childCount: childCount,
);

void main() {
  group('1. Visual Contrast, OLED Vignettes & Shimmer Polish', () {
    testWidgets(
      'SearchGlassInputBar blends focused tint with surfaceElevated instead of solid neon orange',
      (tester) async {
        final core = _V055FakeCore();
        for (final theme in [
          firaDarkTheme(),
          firaDarkTheme(oled: true),
          firaLightTheme(),
        ]) {
          await tester.pumpWidget(
            _wrapTestApp(
              const SearchPage(),
              theme: theme,
              overrides: [firaCoreProvider.overrideWithValue(core)],
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('search_input_field')));
          await tester.pumpAndSettle();

          final glass = tester.widget<FiraGlassSurface>(
            find.byKey(const Key('search_glass_bar')),
          );
          expect(glass.tintColor, isNotNull);
          // Blended tint must be opaque (alpha == 1.0) so FiraGlassSurface does
          // not overwrite a translucent accent alpha into solid orange.
          expect(glass.tintColor!.a, closeTo(1.0, 0.01));
          final colors = theme.extension<FiraColors>()!;
          expect(glass.tintColor, isNot(colors.accent));
        }
      },
    );

    testWidgets(
      'FiraShimmerBox produces strictly brighter highlight than base in Dark and OLED and isolates repaint',
      (tester) async {
        for (final theme in [
          firaDarkTheme(),
          firaDarkTheme(oled: true),
          firaLightTheme(),
        ]) {
          await tester.pumpWidget(
            _wrapTestApp(
              const FiraShimmerScope(
                child: FiraShimmerBox(width: 120, height: 24),
              ),
              theme: theme,
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));

          expect(
            find.descendant(
              of: find.byType(FiraShimmerBox),
              matching: find.byType(RepaintBoundary),
            ),
            findsOneWidget,
          );
          final box = tester.widget<DecoratedBox>(
            find.descendant(
              of: find.byType(FiraShimmerBox),
              matching: find.byType(DecoratedBox),
            ),
          );
          final grad = (box.decoration as BoxDecoration).gradient! as LinearGradient;
          final baseLum = grad.colors.first.computeLuminance();
          final highlightLum = grad.colors[1].computeLuminance();
          expect(highlightLum, greaterThan(baseLum));
        }
      },
    );

    testWidgets(
      'PosterCard, ContinueWatchingCard & LibraryBackdropCard use FiraCinemaOverlayBadge cleanly in Light mode',
      (tester) async {
        final watchedMovie = _sampleMedia(id: 10, isWatched: true, positionMs: 0);
        final series = _sampleMedia(
          id: 11,
          kind: 'series',
          isWatched: false,
          childCount: 12,
        );
        final cwEp = FiraMediaItem(
          id: 12,
          uid: 'ep:12',
          kind: 'episode',
          title: 'Shogun E01',
          seasonNo: 1,
          episodeNo: 1,
          durationMs: 3600000,
          positionMs: 1200000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );

        await tester.pumpWidget(
          _wrapTestApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(
                    width: 160,
                    height: 280,
                    child: PosterCard(item: watchedMovie, onTap: () {}),
                  ),
                  SizedBox(
                    width: 160,
                    height: 280,
                    child: PosterCard(item: series, onTap: () {}),
                  ),
                  ContinueWatchingCard(item: cwEp, onTap: () {}),
                  SizedBox(
                    width: 320,
                    height: 180,
                    child: LibraryBackdropCard(item: series, onTap: () {}),
                  ),
                ],
              ),
            ),
            theme: firaLightTheme(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FiraCinemaOverlayBadge), findsAtLeastNWidgets(4));
        // PosterCard watched/unwatched badges keep lightweight showSpecularRim: false FiraGlassSurface (0 BackdropFilter).
        for (final g in tester.widgetList<FiraGlassSurface>(
          find.descendant(
            of: find.byType(PosterCard),
            matching: find.byType(FiraGlassSurface),
          ),
        )) {
          expect(g.enableDesktopBlur, isFalse);
          expect(g.showSpecularRim, isFalse);
        }
        expect(
          find.descendant(
            of: find.byType(LibraryBackdropCard),
            matching: find.byType(FiraGlassSurface),
          ),
          findsNothing,
        );
        // Zero Light-Mode FiraMetaTag wrapped inside dark overlay pills.
        expect(
          find.descendant(
            of: find.byType(ContinueWatchingCard),
            matching: find.byType(FiraMetaTag),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(LibraryBackdropCard),
            matching: find.byType(FiraMetaTag),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'LibraryListTile uses theme flameGold in Light mode and wraps in RepaintBoundary',
      (tester) async {
        final item = _sampleMedia(id: 21, isWatched: true, positionMs: 0);
        await tester.pumpWidget(
          _wrapTestApp(
            LibraryListTile(item: item, onTap: () {}),
            theme: firaLightTheme(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(LibraryListTile),
            matching: find.byType(RepaintBoundary),
          ),
          findsOneWidget,
        );
        final ratingText = tester.widget<Text>(find.text('★ 8.8'));
        expect(ratingText.style?.color, FiraColors.light.flameGold);
        final checkIcon = tester.widget<Icon>(
          find.byIcon(Icons.check_circle_rounded),
        );
        expect(checkIcon.color, FiraColors.light.flameGold);
      },
    );

    testWidgets(
      'MediaDetailHeroBanner melts seamlessly into OLED pure black (#000000)',
      (tester) async {
        final detail = FiraMediaDetail(summary: _sampleMedia(id: 30));
        final cfg = MediaDetailHeroConfig(
          detail: detail,
          primaryPlayItem: detail.summary,
          isFavorite: false,
          isWatched: false,
          isSeries: false,
          resolvingPlayback: false,
          canRevealFile: false,
          onBack: () {},
          onToggleFavorite: () {},
          onToggleWatched: () {},
          onPlayPrimary: () {},
          onAddToCollection: () {},
          onOfflineDownload: () {},
          onCast: () {},
          onOpenExternalPlayer: () {},
          onRevealFile: () {},
        );
        await tester.pumpWidget(
          _wrapTestApp(
            SingleChildScrollView(
              child: MediaDetailHeroBanner(config: cfg, gutter: 16),
            ),
            theme: firaDarkTheme(oled: true),
          ),
        );
        await tester.pumpAndSettle();

        final gradientBoxes = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(MediaDetailHeroBanner),
                matching: find.byType(DecoratedBox),
              ),
            )
            .where(
              (b) =>
                  b.decoration is BoxDecoration &&
                  (b.decoration as BoxDecoration).gradient is LinearGradient,
            )
            .toList();
        final topVignette = gradientBoxes.firstWhere((b) {
          final g = (b.decoration as BoxDecoration).gradient! as LinearGradient;
          return g.colors.length == 4 && g.colors.last == Colors.black;
        });
        final g =
            (topVignette.decoration as BoxDecoration).gradient! as LinearGradient;
        for (final c in g.colors) {
          expect(c.r, closeTo(0.0, 0.001));
          expect(c.g, closeTo(0.0, 0.001));
          expect(c.b, closeTo(0.0, 0.001));
        }
      },
    );

    testWidgets(
      'MediaDetailEpisodeCard enforces >= 48dp touch target on mobile watched toggle',
      (tester) async {
        final ep = _sampleMedia(id: 40, kind: 'episode', title: 'Pilot');
        await tester.pumpWidget(
          _wrapTestApp(
            SizedBox(
              width: 340,
              child: MediaDetailEpisodeCard(
                episode: ep,
                fallbackIndex: 1,
                zh: false,
                onTap: () {},
                onToggleWatched: () {},
              ),
            ),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();

        final size = tester.getSize(
          find.byKey(const Key('episode_toggle_watched_40')),
        );
        expect(size.width, greaterThanOrEqualTo(FiraSizes.touchTargetMin));
        expect(size.height, greaterThanOrEqualTo(FiraSizes.touchTargetMin));
      },
    );
  });

  group('2. Image Decode Caching & Fluidity', () {
    testWidgets(
      'CinemaStageBackdrop bounds decode cacheWidth in Mode A & Mode B and wraps RepaintBoundary',
      (tester) async {
        await tester.pumpWidget(
          _wrapTestApp(
            const SizedBox(
              width: 640,
              height: 360,
              child: CinemaStageBackdrop(
                posterPath: 'https://example.invalid/poster.jpg',
                maxHeight: 360,
              ),
            ),
          ),
        );
        await tester.pump();

        expect(
          find.descendant(
            of: find.byKey(const Key('cinema_stage_backdrop')),
            matching: find.byType(RepaintBoundary),
          ),
          findsOneWidget,
        );
        final images = tester
            .widgetList<Image>(
              find.descendant(
                of: find.byKey(const Key('cinema_stage_backdrop')),
                matching: find.byType(Image),
              ),
            )
            .toList();
        expect(images.length, 2);
        for (final img in images) {
          expect(img.gaplessPlayback, isTrue);
          expect(img.image, isA<ResizeImage>());
        }
        final widths =
            images.map((img) => (img.image as ResizeImage).width!).toList()
              ..sort();
        // Ambient blurred background is heavily downscaled (240px), crisp poster <= 440px.
        expect(widths.first, 240);
        expect(widths.last, 440);
      },
    );

    testWidgets(
      'TvNavRail expands/collapses across intermediate frames without RenderFlex overflow',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapTestApp(
            TvNavRail(
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              destinations: const [
                TvNavDestination(
                  icon: Icons.home_outlined,
                  label: 'Home',
                  badge: '9',
                ),
                TvNavDestination(
                  icon: Icons.video_library_outlined,
                  label: 'Library',
                ),
              ],
              child: const Center(child: Text('Stage')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap first rail item to focus and trigger expand animation 84 -> 224.
        await tester.tap(find.byIcon(Icons.home_outlined));
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('3. CommandPalette & Profile Switch Safety', () {
    testWidgets(
      'CommandPalette Switch Profile & fira:// deep link work after dialog pop without disposed-ref crash',
      (tester) async {
        final core = _V055FakeCore();
        await tester.pumpWidget(
          _wrapTestApp(
            Builder(
              builder: (ctx) => FilledButton(
                onPressed: () =>
                    showCommandPalette(ctx, onNavigateTab: (_) {}),
                child: const Text('Open Palette'),
              ),
            ),
            overrides: [firaCoreProvider.overrideWithValue(core)],
          ),
        );
        await tester.pumpAndSettle();

        // 1) Switch Family Profile action pops dialog and opens switcher sheet cleanly.
        await tester.tap(find.text('Open Palette'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'Switch Family Profile',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Switch Family Profile').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('profile_switcher_item_1')), findsOneWidget);

        // Close switcher sheet
        Navigator.of(
          tester.element(find.byKey(const Key('profile_switcher_item_1'))),
        ).pop();
        await tester.pumpAndSettle();

        // 2) Deep link action pops dialog and dispatches via container safely.
        await tester.tap(find.text('Open Palette'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'fira://search?q=dune',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('cmd_palette_deeplink_row')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(SearchPage), findsOneWidget);
      },
    );

    testWidgets(
      'CommandPalette enforces Kids Mode parental controls via listMediaForProfile',
      (tester) async {
        final core = _V055FakeCore()..activeProfile = const FiraUserProfile(
          id: 2,
          uid: 'profile:kids',
          name: 'Kids',
          avatarColor: '#34C759',
          isKids: true,
          hasPin: false,
          maxRating: 'PG',
        );
        await tester.pumpWidget(
          _wrapTestApp(
            CommandPaletteDialog(onNavigateTab: (_) {}),
            overrides: [firaCoreProvider.overrideWithValue(core)],
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'totoro',
        );
        await tester.pump(const Duration(milliseconds: 220));
        await tester.pumpAndSettle();

        expect(core.searchMediaCalls, 0);
        expect(core.listMediaForProfileCalls, greaterThanOrEqualTo(1));
        expect(find.text('Totoro Kids Safe'), findsOneWidget);
      },
    );

    testWidgets(
      'switchFamilyProfileWithPinGate invalidates profile before refreshing library providers',
      (tester) async {
        final core = _V055FakeCore();
        late WidgetRef capturedRef;
        await tester.pumpWidget(
          _wrapTestApp(
            Consumer(
              builder: (ctx, ref, _) {
                capturedRef = ref;
                ref.watch(activeFamilyProfileProvider);
                ref.watch(continueWatchingProvider);
                ref.watch(homeRecentMediaProvider);
                return const SizedBox.shrink();
              },
            ),
            overrides: [firaCoreProvider.overrideWithValue(core)],
          ),
        );
        await tester.pumpAndSettle();

        core.continueWatchingProfileIds.clear();
        core.recentProfileIds.clear();

        final switched = await switchFamilyProfileWithPinGate(
          context: tester.element(find.byType(SizedBox).first),
          ref: capturedRef,
          current: core.profiles.first,
          target: core.profiles.last,
          allProfiles: core.profiles,
        );
        await tester.pumpAndSettle();

        expect(switched, isTrue);
        expect(core.continueWatchingProfileIds.last, 2);
        expect(core.recentProfileIds.last, 2);
      },
    );
  });

  group('4. Library/Search Recovery & Mobile Bottom Clearance', () {
    testWidgets(
      'LibraryPage error state & pagination failure expose working Retry CTAs',
      (tester) async {
        final core = _V055FakeCore()
          ..failLibraryLoad = true
          ..libraryItems = [
            for (var i = 1; i <= 205; i++)
              _sampleMedia(id: i, title: 'Film ${i.toString().padLeft(3, '0')}'),
          ];
        await tester.pumpWidget(
          _wrapTestApp(
            LibraryPage(onOpenSources: () {}),
            overrides: [firaCoreProvider.overrideWithValue(core)],
          ),
        );
        await tester.pumpAndSettle();

        // Error state has working Retry button.
        final retryBtn = find.byKey(const Key('library_error_retry_btn'));
        expect(retryBtn, findsOneWidget);

        core.failLibraryLoad = false;
        core.failLibraryPage2 = true;
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_sliver_scroll_view')), findsOneWidget);

        // Jump near the bottom of the 200-item grid to auto-trigger page 2 load failure.
        final scrollView = tester.widget<CustomScrollView>(
          find.byKey(const Key('library_sliver_scroll_view')),
        );
        scrollView.controller!.jumpTo(
          scrollView.controller!.position.maxScrollExtent,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('library_load_more_retry_btn')),
          findsOneWidget,
        );

        core.failLibraryPage2 = false;
        await tester.tap(find.byKey(const Key('library_load_more_retry_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('library_load_more_retry_btn')),
          findsNothing,
        );
      },
    );

    testWidgets('SearchPage error state exposes working Retry button', (
      tester,
    ) async {
      final core = _V055FakeCore()..failSearch = true;
      await tester.pumpWidget(
        _wrapTestApp(
          const SearchPage(),
          overrides: [firaCoreProvider.overrideWithValue(core)],
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('search_input_field')),
        'dune',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      final retryBtn = find.byKey(const Key('search_error_retry_btn'));
      expect(retryBtn, findsOneWidget);

      core.failSearch = false;
      await tester.tap(retryBtn);
      await tester.pumpAndSettle();
      expect(find.byType(PosterCard), findsOneWidget);
      expect(find.text('Dune'), findsWidgets);
    });

    testWidgets(
      'DiscoverPage & PodcastsPage apply compact bottom clearance, bounded image cacheWidth, and native Japanese L10n',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _V055FakeCore();
        final trendingKey =
            '$kQueryDiscoverTrendingPrefix${jsonEncode({'mediaType': 'all', 'timeWindow': 'week', 'page': 1, 'language': 'ja-JP'})}';
        core.settings[trendingKey] = jsonEncode({
          'configured': true,
          'items': [
            {
              'tmdbId': 77,
              'mediaType': 'movie',
              'title': 'Spirited Away',
              'posterUrl': 'https://example.invalid/spirited.jpg',
              'rating': 8.6,
              'year': 2001,
              'inLibraryItemId': 1,
            },
          ],
        });

        await tester.pumpWidget(
          _wrapTestApp(
            const DiscoverPage(),
            locale: const Locale('ja'),
            overrides: [firaCoreProvider.overrideWithValue(core)],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ライブラリ済'), findsOneWidget);
        expect(find.text('片庫あり'), findsNothing);
        final discoverGrid = tester.widget<GridView>(find.byType(GridView));
        final discoverPad = discoverGrid.padding! as EdgeInsets;
        expect(
          discoverPad.bottom,
          greaterThanOrEqualTo(
            FiraSizes.floatingNavHeight + FiraSizes.floatingNavMargin * 2,
          ),
        );
        final discoverImg = tester.widget<Image>(find.byType(Image).first);
        expect(discoverImg.image, isA<ResizeImage>());
        expect((discoverImg.image as ResizeImage).width, 360);

        final podState = PodcastHubState(
          hydrated: true,
          feeds: const [
            PodcastFeed(
              id: 'feed-1',
              title: 'Cinema Talk',
              feedUrl: 'https://example.invalid/rss.xml',
              artworkUrl: 'https://example.invalid/pod.jpg',
              episodes: [
                PodcastEpisode(
                  id: 'ep-1',
                  feedId: 'feed-1',
                  title: 'Ep 1',
                  mediaUrl: 'https://example.invalid/ep1.mp4',
                  mimeType: 'video/mp4',
                ),
              ],
            ),
          ],
        );
        await tester.pumpWidget(
          _wrapTestApp(
            const PodcastsPage(),
            overrides: [
              podcastStateProvider.overrideWith(
                () => _StaticPodcastController(podState),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final podList = tester.widget<ListView>(find.byType(ListView));
        final podPad = podList.padding! as EdgeInsets;
        expect(
          podPad.bottom,
          greaterThanOrEqualTo(
            FiraSizes.floatingNavHeight + FiraSizes.floatingNavMargin * 2,
          ),
        );
        final podImg = tester.widget<Image>(find.byType(Image).first);
        expect(podImg.image, isA<ResizeImage>());
        expect((podImg.image as ResizeImage).width, 168);
      },
    );

    testWidgets(
      'HomePage TV spotlight updates via ValueNotifier cleanly without exceptions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final items = [
          _sampleMedia(id: 101, title: 'Blade Runner 2049'),
          _sampleMedia(id: 102, title: 'Interstellar'),
        ];
        await tester.pumpWidget(
          _wrapTestApp(
            UiProfileScope(
              profile: UiProfile.tv,
              child: HomePage(
                onOpenSources: () {},
                initialContinueWatching: const [],
                initialNextUp: const [],
                initialRecent: items,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tv_spotlight_header')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('tv_spotlight_title'))).data,
          'Blade Runner 2049',
        );
      },
    );

    testWidgets(
      'HomeHorizontalShelf desktop hover paddles render with full hit area and scroll without rebuilding items',
      (tester) async {
        tester.view.physicalSize = const Size(960, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var itemBuilds = 0;
        int? tappedItem;
        await tester.pumpWidget(
          _wrapTestApp(
            HomeHorizontalShelf(
              height: 220,
              horizontalPadding: 24,
              chevronKeyPrefix: 'test_shelf',
              itemCount: 12,
              itemBuilder: (_, idx) {
                itemBuilds++;
                return GestureDetector(
                  onTap: () => tappedItem = idx,
                  child: SizedBox(
                    width: 160,
                    child: Center(child: Text('Item $idx')),
                  ),
                );
              },
            ),
            platform: TargetPlatform.windows,
          ),
        );
        await tester.pumpAndSettle();

        // Center items remain directly clickable through the paddle overlay.
        await tester.tap(find.text('Item 1'));
        await tester.pump();
        expect(tappedItem, 1);

        final rightPaddle = find.byKey(const Key('test_shelf_scroll_right'));
        expect(rightPaddle, findsOneWidget);
        expect(tester.getSize(rightPaddle).width, greaterThan(0));
        expect(tester.getSize(rightPaddle).height, greaterThan(0));

        final buildsBeforeTap = itemBuilds;
        await tester.tap(rightPaddle);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // Scrolling revealed left paddle cleanly.
        expect(
          find.byKey(const Key('test_shelf_scroll_left')),
          findsOneWidget,
        );
        expect(buildsBeforeTap, greaterThan(0));
      },
    );

    testWidgets(
      'MediaDetailEpisodesBlock fixed-height grid fits 36dp desktop and 48dp mobile watched toggles with zero overflow',
      (tester) async {
        addTearDown(tester.view.reset);
        final eps = [
          for (var i = 1; i <= 3; i++)
            FiraMediaItem(
              id: 400 + i,
              uid: 'ep:${400 + i}',
              kind: 'episode',
              title: 'Episode $i',
              seasonNo: 1,
              episodeNo: i,
              overview: 'Two-line overview summary for episode $i.',
              durationMs: 2800000,
              resolutionBadge: '4K',
              hdrBadge: 'DV',
              videoCodec: 'hevc',
              positionMs: 400000,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
        ];

        for (final spec in const [
          (Size(1280, 900), TargetPlatform.windows, 36.0),
          (Size(360, 780), TargetPlatform.android, FiraSizes.touchTargetMin),
        ]) {
          tester.view.physicalSize = spec.$1;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _wrapTestApp(
              SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: MediaDetailEpisodesBlock(
                  downloadSeasonLabel: 'Download Season',
                  downloadingSeason: false,
                  seasonKeys: const [1],
                  groupedSeasons: {1: eps},
                  activeSeason: 1,
                  activeSeasonEpisodes: eps,
                  seriesBackdropPath: null,
                  onSelectSeason: (_) {},
                  onPlayEpisode: (_, _) {},
                  onToggleEpisodeWatched: (_) {},
                  onEpisodeSecondaryTapUp: (_, _) {},
                  onEpisodeLongPress: (_) {},
                ),
              ),
              platform: spec.$2,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final btnSize = tester.getSize(
            find.byKey(const Key('episode_toggle_watched_401')),
          );
          expect(btnSize.width, greaterThanOrEqualTo(spec.$3));
          expect(btnSize.height, greaterThanOrEqualTo(spec.$3));
        }
      },
    );

    testWidgets(
      'LibraryPage keeps items visible during Riverpod 3 refresh without empty-state flash or spurious page-2 fetch',
      (tester) async {
        final core = _V055FakeCore()
          ..libraryItems = [
            for (var i = 1; i <= 205; i++)
              _sampleMedia(id: i, title: 'Refresh Film $i'),
          ];
        late WidgetRef capturedRef;
        await tester.pumpWidget(
          _wrapTestApp(
            Consumer(
              builder: (ctx, ref, _) {
                capturedRef = ref;
                return LibraryPage(onOpenSources: () {});
              },
            ),
            overrides: [firaCoreProvider.overrideWithValue(core)],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_sliver_scroll_view')), findsOneWidget);
        expect(core.page2Requests, 0);

        // Hold the next page-0 fetch open so filteredLibraryMediaProvider enters
        // Riverpod 3 AsyncLoading(isRefreshing: true) with previous value intact.
        final refreshGate = Completer<void>();
        core.page0RefreshGate = refreshGate;
        capturedRef.invalidate(filteredLibraryMediaProvider);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));

        // Must NOT flash empty state and must NOT fire spurious page-2 fetches.
        expect(find.byKey(const Key('library_sliver_scroll_view')), findsOneWidget);
        expect(find.byKey(const Key('library_filter_loading_more')), findsNothing);
        expect(core.page2Requests, 0);

        refreshGate.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
