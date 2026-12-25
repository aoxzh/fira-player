import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/adaptive_layout.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _AdaptivePagesFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  List<FiraMediaItem> items = const [];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => items;

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => items;

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [
    FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 4),
  ];

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 200,
  }) async => const [];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => const [];

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async => const [];

  @override
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async => const [];

  @override
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 10,
  }) async => const [];
}

Widget _wrapAdaptiveApp(
  Widget child, {
  required Size mediaSize,
  List<DisplayFeature> displayFeatures = const [],
  FiraCoreService? core,
  TargetPlatform platform = TargetPlatform.android,
}) {
  final app = MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme().copyWith(platform: platform),
    builder: (context, inner) {
      final mq = MediaQuery.of(context);
      return MediaQuery(
        data: mq.copyWith(size: mediaSize, displayFeatures: displayFeatures),
        child: inner ?? const SizedBox.shrink(),
      );
    },
    home: child,
  );
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: app,
  );
}

List<FiraMediaItem> _sampleCatalog() => const [
  FiraMediaItem(
    id: 1,
    uid: 'movie:1',
    kind: 'movie',
    title: 'Dune: Part Two',
    year: 2024,
    rating: 8.8,
    overview: 'Paul Atreides unites with the Fremen across Arrakis.',
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    durationMs: 9960000,
    positionMs: 1200000,
    isWatched: false,
    isFavorite: true,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 2,
    uid: 'series:2',
    kind: 'series',
    title: 'Frieren: Beyond Journey\'s End',
    year: 2023,
    rating: 9.2,
    overview: 'An elven mage reflects on humanity after the quest ends.',
    resolutionBadge: '1080p',
    hdrBadge: 'HDR10',
    videoCodec: 'av1',
    durationMs: 1440000,
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 12,
  ),
  FiraMediaItem(
    id: 3,
    uid: 'movie:3',
    kind: 'movie',
    title: 'Blade Runner 2049',
    year: 2017,
    rating: 8.1,
    resolutionBadge: '4K',
    hdrBadge: 'HDR10',
    videoCodec: 'hevc',
    durationMs: 9840000,
    positionMs: 0,
    isWatched: true,
    isFavorite: false,
    childCount: 0,
  ),
];

FiraMediaDetail _sampleSeriesDetail() {
  final series = _sampleCatalog()[1];
  return FiraMediaDetail(
    summary: series,
    container: 'mkv',
    fileSize: 8589934592,
    streams: const [
      FiraMediaStream(
        index: 0,
        kind: 'video',
        codec: 'av1',
        width: 1920,
        height: 1080,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
      FiraMediaStream(
        index: 1,
        kind: 'audio',
        codec: 'flac',
        language: 'jpn',
        channels: 6,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
      FiraMediaStream(
        index: 2,
        kind: 'subtitle',
        codec: 'ass',
        language: 'eng',
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
    ],
    episodes: const [
      FiraMediaItem(
        id: 201,
        uid: 'ep:201',
        kind: 'episode',
        parentId: 2,
        seasonNo: 1,
        episodeNo: 1,
        title: 'The Journey\'s End',
        durationMs: 1440000,
        positionMs: 1440000,
        isWatched: true,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 202,
        uid: 'ep:202',
        kind: 'episode',
        parentId: 2,
        seasonNo: 1,
        episodeNo: 2,
        title: 'It Didn\'t Have to Be Magic',
        durationMs: 1440000,
        positionMs: 360000,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ],
  );
}

void main() {
  group('HomePage & HomeHeroBanner adaptive layouts', () {
    test('resolveHomeHeroHeight & resolveHomePosterCardWidth match width and height classes', () {
      final compactPhone = FiraAdaptiveInfo.fromMedia(
        size: const Size(390, 844),
      );
      expect(resolveHomeHeroHeight(compactPhone), inInclusiveRange(300, 380));
      expect(resolveHomePosterCardWidth(compactPhone), 144.0);

      final mediumFoldable = FiraAdaptiveInfo.fromMedia(
        size: const Size(720, 820),
      );
      expect(resolveHomeHeroHeight(mediumFoldable), inInclusiveRange(280, 360));
      expect(resolveHomePosterCardWidth(mediumFoldable), 160.0);

      final expandedTablet = FiraAdaptiveInfo.fromMedia(
        size: const Size(1100, 860),
      );
      expect(resolveHomeHeroHeight(expandedTablet), inInclusiveRange(340, 480));
      expect(resolveHomePosterCardWidth(expandedTablet), 172.0);

      final compactHeightLandscape = FiraAdaptiveInfo.fromMedia(
        size: const Size(920, 420),
      );
      expect(
        resolveHomeHeroHeight(compactHeightLandscape),
        inInclusiveRange(220, 280),
      );
    });

    testWidgets(
      'HomePage renders Liquid Glass top capsule, scales hero height, and opens adaptive Customize sheet on phone/tablet/foldable',
      (tester) async {
        final core = _AdaptivePagesFakeCore()..items = _sampleCatalog();
        addTearDown(tester.view.reset);

        // 1. Compact phone (390x844) -> collapsed icon capsule + bottom sheet
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            Scaffold(
              body: HomePage(
                onOpenSources: () {},
                initialContinueWatching: _sampleCatalog().take(1).toList(),
                initialRecent: _sampleCatalog(),
              ),
            ),
            mediaSize: const Size(390, 844),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('home_top_actions_capsule')), findsOneWidget);
        expect(tester.getSize(find.byKey(const Key('home_hero_stage'))).height,
            inInclusiveRange(300, 380));
        expect(
          tester.widget<IconButton>(
            find.byKey(const Key('home_customize_shelves_btn')),
          ),
          isNotNull,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('home_customize_shelves_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('fira_adaptive_bottom_sheet')), findsOneWidget);
        Navigator.of(tester.element(find.byType(HomeShelvesSheet))).pop();
        await tester.pumpAndSettle();

        // 2. Expanded tablet (1100x840) -> labeled glass capsule + side sheet
        tester.view.physicalSize = const Size(1100, 840);
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            Scaffold(
              body: HomePage(
                onOpenSources: () {},
                initialContinueWatching: _sampleCatalog().take(1).toList(),
                initialRecent: _sampleCatalog(),
              ),
            ),
            mediaSize: const Size(1100, 840),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byKey(const Key('home_hero_stage'))).height,
          inInclusiveRange(340, 480),
        );
        await tester.tap(find.byKey(const Key('home_customize_shelves_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('fira_adaptive_side_sheet')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('HomeHeroBanner renders cleanly with zero overflow in short landscape heightClass.compact', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(860, 420);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapAdaptiveApp(
          Scaffold(
            body: SingleChildScrollView(
              child: HomeHeroBanner(
                items: _sampleCatalog(),
                onPlay: (_) {},
                onOpenDetail: (_) {},
              ),
            ),
          ),
          mediaSize: const Size(860, 420),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byKey(const Key('home_hero_stage'))).height,
        inInclusiveRange(220, 280),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('LibraryPage & PosterCard adaptive density and overflow menu', () {
    test('resolveAdaptiveLibraryGridExtent scales columns cleanly across width classes', () {
      final compact = FiraAdaptiveInfo.fromMedia(size: const Size(390, 844));
      final medium = FiraAdaptiveInfo.fromMedia(size: const Size(720, 820));
      final expanded = FiraAdaptiveInfo.fromMedia(size: const Size(1024, 820));
      final large = FiraAdaptiveInfo.fromMedia(size: const Size(1440, 900));

      expect(
        resolveAdaptiveLibraryGridExtent(compact, LibraryGridDensity.standard),
        152.0,
      );
      expect(
        resolveAdaptiveLibraryGridExtent(medium, LibraryGridDensity.standard),
        168.0,
      );
      expect(
        resolveAdaptiveLibraryGridExtent(expanded, LibraryGridDensity.standard),
        184.0,
      );
      expect(
        resolveAdaptiveLibraryGridExtent(large, LibraryGridDensity.standard),
        LibraryGridDensity.standard.maxCrossAxisExtent,
      );
    });

    testWidgets(
      'LibraryPage collapses secondary tools into Liquid Glass menu on <960dp and expands on >=960dp',
      (tester) async {
        final core = _AdaptivePagesFakeCore()..items = _sampleCatalog();
        addTearDown(tester.view.reset);

        // Medium unfolded foldable (740x820): single-row header + glass tools menu
        tester.view.physicalSize = const Size(740, 820);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            mediaSize: const Size(740, 820),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('library_medium_single_row_header')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('library_tools_overflow_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Tap overflow tools menu and verify all 5 tools exist
        await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_tool_collections')), findsOneWidget);
        expect(find.byKey(const Key('library_tool_downloads')), findsOneWidget);
        expect(find.byKey(const Key('library_tool_health')), findsOneWidget);
        expect(find.byKey(const Key('library_tool_stats')), findsOneWidget);
        expect(find.byKey(const Key('library_tool_scrape')), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const Key('library_tool_stats')))).pop();
        await tester.pumpAndSettle();

        // Large desktop (1280x900): direct action buttons, no overflow menu
        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            mediaSize: const Size(1280, 900),
            core: core,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('library_tools_overflow_btn')),
          findsNothing,
        );
        expect(find.text('Lists & Collections'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('PosterCard renders concentric glass badges without BackdropFilter in scrolling grids', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 160,
                height: 280,
                child: PosterCard(
                  item: _sampleCatalog()[1],
                  onTap: () {},
                ),
              ),
            ),
          ),
          mediaSize: const Size(720, 800),
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('poster_unwatched_pill_2')), findsOneWidget);
      expect(find.byType(FiraGlassSurface), findsWidgets);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('MediaDetailPage hinge-aware two-pane split layout', () {
    testWidgets('uses vertical cinema scroll on compact phone & flat medium, and FiraTwoPane split on expanded tablet', (
      tester,
    ) async {
      final core = _AdaptivePagesFakeCore();
      final detail = _sampleSeriesDetail();
      addTearDown(tester.view.reset);

      // 1. Compact phone (390x844) -> vertical cinema flow
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
            initialCredits: const [MediaCreditPerson(name: 'Atsumi Tanezaki')],
            initialSimilarItems: [_sampleCatalog().first],
          ),
          mediaSize: const Size(390, 844),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('media_detail_split_layout')), findsNothing);
      expect(tester.takeException(), isNull);

      // 2. Flat medium (720x820, no hinge) -> vertical cinema flow
      tester.view.physicalSize = const Size(720, 820);
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
            initialCredits: const [MediaCreditPerson(name: 'Atsumi Tanezaki')],
          ),
          mediaSize: const Size(720, 820),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('media_detail_split_layout')), findsNothing);
      expect(tester.takeException(), isNull);

      // 3. Expanded tablet (1120x820) -> two-pane split layout
      tester.view.physicalSize = const Size(1120, 820);
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
            initialCredits: const [MediaCreditPerson(name: 'Atsumi Tanezaki')],
            initialSimilarItems: [_sampleCatalog().first],
          ),
          mediaSize: const Size(1120, 820),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('media_detail_split_layout')), findsOneWidget);
      expect(find.byKey(const Key('media_detail_left_pane')), findsOneWidget);
      expect(find.byKey(const Key('media_detail_right_pane')), findsOneWidget);
      expect(find.byKey(const Key('detail_primary_play_cta')), findsOneWidget);
      expect(find.byKey(const Key('preplay_audio_chip')), findsOneWidget);
      expect(find.byKey(const Key('preplay_sub_chip')), findsOneWidget);
      expect(find.text('Episodes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('respects vertical hinge bounds in Book and SpannedVertical foldable postures', (
      tester,
    ) async {
      final core = _AdaptivePagesFakeCore();
      final detail = _sampleSeriesDetail();
      addTearDown(tester.view.reset);

      // Book posture (760x740 with 20dp hinge at x=370..390)
      const bookHinge = DisplayFeature(
        bounds: Rect.fromLTWH(370, 0, 20, 740),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.postureHalfOpened,
      );
      tester.view.physicalSize = const Size(760, 740);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
          ),
          mediaSize: const Size(760, 740),
          displayFeatures: const [bookHinge],
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('media_detail_split_layout')), findsOneWidget);
      final leftRect = tester.getRect(
        find.byKey(const Key('media_detail_left_pane')),
      );
      final rightRect = tester.getRect(
        find.byKey(const Key('media_detail_right_pane')),
      );
      expect(leftRect.right, lessThanOrEqualTo(370.1));
      expect(rightRect.left, greaterThanOrEqualTo(389.9));
      expect(tester.takeException(), isNull);

      // SpannedVertical foldable (760x800 with zero-width fold at x=380)
      const verticalFold = DisplayFeature(
        bounds: Rect.fromLTWH(380, 0, 0, 800),
        type: DisplayFeatureType.fold,
        state: DisplayFeatureState.postureFlat,
      );
      tester.view.physicalSize = const Size(760, 800);
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
          ),
          mediaSize: const Size(760, 800),
          displayFeatures: const [verticalFold],
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('media_detail_split_layout')), findsOneWidget);
      final foldLeft = tester.getRect(
        find.byKey(const Key('media_detail_left_pane')),
      );
      final foldRight = tester.getRect(
        find.byKey(const Key('media_detail_right_pane')),
      );
      expect(foldLeft.right, lessThanOrEqualTo(380.0));
      expect(foldRight.left, greaterThanOrEqualTo(380.0));
      expect(tester.takeException(), isNull);
    });
  });

  group('SearchPage & SettingsPage tablet and foldable layouts', () {
    testWidgets('SearchPage centers floating Liquid Glass bar <= 680dp on tablets and scales grid', (
      tester,
    ) async {
      final core = _AdaptivePagesFakeCore();
      addTearDown(tester.view.reset);

      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        _wrapAdaptiveApp(
          Scaffold(
            body: SearchPage(
              initialQuery: 'dune',
              initialResults: _sampleCatalog(),
            ),
          ),
          mediaSize: const Size(1280, 860),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      final barRect = tester.getRect(find.byKey(const Key('search_glass_bar')));
      expect(barRect.width, lessThanOrEqualTo(kSearchBarMaxWidth + 0.5));
      expect((barRect.center.dx - 640).abs(), lessThan(2.0));
      expect(find.byKey(const Key('search_section_movies')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'SettingsPage activates FiraTwoPane at >=720dp and on vertical-hinge foldables, constraining right panel <=760dp',
      (tester) async {
        addTearDown(tester.view.reset);

        // 1. Medium tablet at 740px (>= 720dp) -> FiraTwoPane active!
        tester.view.physicalSize = const Size(740, 820);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            const Scaffold(body: SettingsPage()),
            mediaSize: const Size(740, 820),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_two_pane_layout')), findsOneWidget);
        expect(find.byKey(const Key('settings_glass_rail')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. Large desktop (1400x900) -> detail panel never exceeds 760dp!
        tester.view.physicalSize = const Size(1400, 900);
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            const Scaffold(body: SettingsPage()),
            mediaSize: const Size(1400, 900),
          ),
        );
        await tester.pumpAndSettle();
        final panelRect = tester.getRect(
          find.byKey(const Key('settings_detail_panel_constraint')),
        );
        expect(panelRect.width, lessThanOrEqualTo(760.5));
        expect(tester.takeException(), isNull);

        // 3. Vertical-hinge foldable below 720dp (680x760, hinge 330..350) -> hinge-safe two-pane!
        const hinge = DisplayFeature(
          bounds: Rect.fromLTWH(330, 0, 20, 760),
          type: DisplayFeatureType.hinge,
          state: DisplayFeatureState.postureHalfOpened,
        );
        tester.view.physicalSize = const Size(680, 760);
        await tester.pumpWidget(
          _wrapAdaptiveApp(
            const Scaffold(body: SettingsPage()),
            mediaSize: const Size(680, 760),
            displayFeatures: const [hinge],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_two_pane_layout')), findsOneWidget);
        final railRect = tester.getRect(
          find.byKey(const Key('settings_two_pane_layout')),
        );
        final detailRect = tester.getRect(
          find.byKey(const Key('settings_detail_panel_constraint')),
        );
        expect(railRect.right, lessThanOrEqualTo(330.1));
        expect(detailRect.left, greaterThanOrEqualTo(349.9));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
