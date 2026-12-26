import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/backdrop_wall_card.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/adaptive_layout.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shared/widgets/shimmer_skeleton.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FacetsFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _FacetsFakeCore({
    this.items = const [],
    this.genres = const [],
    this.detailsById = const {},
    this.pendingItemsCompleter,
    this.pendingDetailCompleter,
  });

  final Map<String, String> settings = <String, String>{};
  List<FiraMediaItem> items;
  List<FiraGenreCount> genres;
  Map<int, FiraMediaDetail> detailsById;
  Completer<List<FiraMediaItem>>? pendingItemsCompleter;
  Completer<FiraMediaDetail?>? pendingDetailCompleter;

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
    int limit = 100,
    int offset = 0,
  }) async {
    if (pendingItemsCompleter != null) return pendingItemsCompleter!.future;
    if (kind == null || kind == 'all') return items;
    return items.where((m) => m.kind == kind).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>> onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async {
    if (pendingItemsCompleter != null) return pendingItemsCompleter!.future;
    return applyClientLibraryFilter(items, filter);
  }

  @override
  Future<List<FiraGenreCount>> onListGenres() async => genres;

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 100,
  }) async => const [];

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async {
    if (pendingDetailCompleter != null) return pendingDetailCompleter!.future;
    return detailsById[itemId];
  }

  @override
  Future<List<FiraMatchWorkbenchItem>>? onListUnmatchedOrLowConfidenceItems({
    int? sourceId,
    String filter = 'all',
    int limit = 100,
    int offset = 0,
  }) async => const [];
}

Widget _wrapApp(
  Widget child, {
  Key? scopeKey,
  FiraCoreService? core,
  UiProfile? uiProfile,
  bool disableAnimations = false,
  ThemeData? theme,
}) {
  return ProviderScope(
    key: scopeKey,
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: theme ?? firaDarkTheme(),
      builder: (context, widget) {
        Widget out = widget ?? const SizedBox.shrink();
        if (disableAnimations) {
          out = MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: out,
          );
        }
        if (uiProfile != null) {
          out = UiProfileScope(profile: uiProfile, child: out);
        }
        return out;
      },
      home: Scaffold(body: child),
    ),
  );
}

List<FiraMediaItem> _sampleCatalog() => const [
  FiraMediaItem(
    id: 101,
    uid: 'tmdb:movie:693134',
    kind: 'movie',
    title: 'Dune: Part Two',
    year: 2024,
    rating: 8.8,
    overview: 'Paul Atreides unites with the Fremen.',
    durationMs: 10000000,
    resolutionBadge: '4K',
    hdrBadge: 'Dolby Vision',
    videoCodec: 'hevc',
    positionMs: 4200000,
    isWatched: false,
    isFavorite: true,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 102,
    uid: 'tmdb:movie:335984',
    kind: 'movie',
    title: 'Blade Runner 2049',
    year: 2017,
    rating: 8.1,
    overview: 'A young blade runner unearths a long-buried secret.',
    durationMs: 9800000,
    resolutionBadge: '4K',
    hdrBadge: 'HDR10+',
    videoCodec: 'av1',
    positionMs: 9800000,
    isWatched: true,
    isFavorite: false,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 103,
    uid: 'tmdb:tv:209867',
    kind: 'anime',
    title: 'Frieren',
    year: 2023,
    rating: 9.1,
    overview: 'An elf mage reflects on mortality.',
    durationMs: 1440000,
    resolutionBadge: '1080p',
    hdrBadge: 'HDR10',
    videoCodec: 'h264',
    positionMs: 0,
    isWatched: false,
    isFavorite: true,
    childCount: 28,
  ),
  FiraMediaItem(
    id: 104,
    uid: 'local:file:404',
    kind: 'movie',
    title: 'Home Camcorder Clip',
    year: 2008,
    durationMs: 600000,
    resolutionBadge: '480p',
    videoCodec: 'vp9',
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  ),
];

Map<int, FiraMediaDetail> _sampleDetails(List<FiraMediaItem> items) => {
  101: FiraMediaDetail(
    summary: items[0],
    container: 'mkv',
    streams: const [
      FiraMediaStream(
        index: 1,
        kind: 'audio',
        codec: 'truehd',
        title: 'English TrueHD Dolby Atmos 7.1',
        channels: 8,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
    ],
  ),
  102: FiraMediaDetail(
    summary: items[1],
    container: 'mkv',
    streams: const [
      FiraMediaStream(
        index: 1,
        kind: 'audio',
        codec: 'dts-hd ma',
        title: 'DTS-HD Master Audio 5.1',
        channels: 6,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
    ],
  ),
  103: FiraMediaDetail(
    summary: items[2],
    container: 'mkv',
    streams: const [
      FiraMediaStream(
        index: 1,
        kind: 'audio',
        codec: 'aac',
        title: 'Japanese Stereo',
        channels: 2,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
    ],
  ),
  104: FiraMediaDetail(summary: items[3], container: 'mp4'),
};

void main() {
  group('Deliverable 1: 16:9 Horizontal Backdrop Wall View Mode', () {
    test('LibraryViewMode persists and parses backdrop mode cleanly', () {
      expect(LibraryViewMode.backdrop.settingValue, 'backdrop');
      expect(LibraryViewMode.fromSetting('backdrop'), LibraryViewMode.backdrop);
      expect(
        LibraryViewMode.fromSetting('horizontal'),
        LibraryViewMode.backdrop,
      );
      expect(LibraryViewMode.fromSetting('grid'), LibraryViewMode.grid);
      expect(LibraryViewMode.fromSetting('list'), LibraryViewMode.list);
      expect(LibraryViewMode.fromSetting('folder'), LibraryViewMode.folder);
      expect(LibraryViewMode.fromSetting(null), LibraryViewMode.grid);
    });

    test('resolveAdaptiveBackdropGridExtent scales across classes and densities', () {
      FiraAdaptiveInfo infoFor(WindowWidthClass cls) => FiraAdaptiveInfo(
        widthClass: cls,
        heightClass: WindowHeightClass.medium,
        posture: FoldablePosture.flat,
        size: const Size(1280, 800),
      );

      final compactStd = resolveAdaptiveBackdropGridExtent(
        infoFor(WindowWidthClass.compact),
        LibraryGridDensity.standard,
      );
      final largeCompact = resolveAdaptiveBackdropGridExtent(
        infoFor(WindowWidthClass.large),
        LibraryGridDensity.compact,
      );
      final largeBig = resolveAdaptiveBackdropGridExtent(
        infoFor(WindowWidthClass.large),
        LibraryGridDensity.large,
      );
      expect(compactStd, greaterThan(200));
      expect(largeBig, greaterThan(largeCompact));
    });

    testWidgets(
      'LibraryPage switches to 16:9 Backdrop Wall, persists setting, shows card overlays & activates via DPAD Enter',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = _sampleCatalog();
        final core = _FacetsFakeCore(
          items: catalog,
          detailsById: _sampleDetails(catalog),
        );

        await tester.pumpWidget(
          _wrapApp(
            LibraryPage(onOpenSources: () {}),
            core: core,
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        // Tap 16:9 Backdrop Wall view-mode segment
        await tester.tap(find.byKey(const Key('library_view_mode_backdrop')));
        await tester.pumpAndSettle();

        expect(core.settings[libraryViewModeSettingKey], 'backdrop');
        expect(find.byKey(const Key('library_backdrop_grid')), findsOneWidget);
        expect(find.byType(LibraryBackdropCard), findsNWidgets(4));
        expect(find.byType(TvFocusableCard), findsNWidgets(4));

        // Card overlays: title, rating/year, format badges, watched/unwatched, progress bar, fallback placeholder
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(find.text('8.8'), findsWidgets);
        expect(find.byKey(const Key('backdrop_badge_101_0')), findsOneWidget);
        expect(find.byKey(const Key('backdrop_badge_101_1')), findsOneWidget);
        expect(find.byKey(const Key('backdrop_progress_101')), findsOneWidget);
        expect(
          find.byKey(const Key('backdrop_watched_badge_102')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('backdrop_unwatched_pill_103')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('backdrop_placeholder_101')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'LibraryBackdropCard activates on DPAD Enter when focused',
      (tester) async {
        var activated = false;
        final item = _sampleCatalog().first;

        await tester.pumpWidget(
          _wrapApp(
            Center(
              child: SizedBox(
                width: 320,
                child: LibraryBackdropCard(
                  item: item,
                  autofocus: true,
                  onTap: () => activated = true,
                ),
              ),
            ),
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(activated, isTrue);
      },
    );
  });

  group('Deliverable 2: Expanded Filter Facets & Smart Collection Rule Builder', () {
    test('facet classifiers map real metadata accurately', () {
      expect(classifyResolutionTier('4K'), LibraryResolutionTier.uhd4k);
      expect(classifyResolutionTier('2160p'), LibraryResolutionTier.uhd4k);
      expect(classifyResolutionTier('8K UHD'), LibraryResolutionTier.uhd4k);
      expect(classifyResolutionTier('1080p'), LibraryResolutionTier.fhd1080p);
      expect(classifyResolutionTier('720p'), LibraryResolutionTier.hd720p);
      expect(classifyResolutionTier('480p'), LibraryResolutionTier.sd);
      expect(classifyResolutionTier('SD'), LibraryResolutionTier.sd);
      expect(classifyResolutionTier(null), isNull);

      expect(
        classifyDynamicRange('Dolby Vision'),
        LibraryDynamicRange.dolbyVision,
      );
      expect(classifyDynamicRange('DV'), LibraryDynamicRange.dolbyVision);
      expect(classifyDynamicRange('HDR10+'), LibraryDynamicRange.hdr10Plus);
      expect(classifyDynamicRange('HDR10'), LibraryDynamicRange.hdr10);
      expect(classifyDynamicRange('HLG'), LibraryDynamicRange.hlg);
      expect(classifyDynamicRange('SDR'), LibraryDynamicRange.sdr);
      expect(classifyDynamicRange(null), LibraryDynamicRange.sdr);

      expect(classifyVideoCodec('HEVC'), LibraryVideoCodec.hevc);
      expect(classifyVideoCodec('H.265'), LibraryVideoCodec.hevc);
      expect(classifyVideoCodec('av01'), LibraryVideoCodec.av1);
      expect(classifyVideoCodec('H.264'), LibraryVideoCodec.h264);
      expect(classifyVideoCodec('VP9'), LibraryVideoCodec.vp9);
      expect(classifyVideoCodec(null), isNull);

      final catalog = _sampleCatalog();
      final details = _sampleDetails(catalog);
      expect(
        extractAudioSpecsFromStreams(details[101]!.streams),
        containsAll(<LibraryAudioSpec>[
          LibraryAudioSpec.atmos,
          LibraryAudioSpec.truehd,
          LibraryAudioSpec.surround,
        ]),
      );
      expect(
        extractAudioSpecsFromStreams(details[102]!.streams),
        containsAll(<LibraryAudioSpec>[
          LibraryAudioSpec.dtsHd,
          LibraryAudioSpec.dts,
          LibraryAudioSpec.surround,
        ]),
      );
      expect(extractAudioSpecsFromStreams(details[103]!.streams), isEmpty);

      // Match status uses real UID + metadata and authoritative unmatched IDs
      expect(isMediaItemMatched(catalog[0]), isTrue);
      expect(isMediaItemMatched(catalog[3]), isFalse);
      expect(
        isMediaItemMatched(catalog[0], knownUnmatchedIds: const {101}),
        isFalse,
      );
    });

    test('LibrarySmartCollectionRule JSON serialization roundtrip & resilience', () {
      const rule = LibrarySmartCollectionRule(
        id: 'sc_cinema',
        name: '4K Atmos Sci-Fi',
        kind: 'movie',
        genre: 'Sci-Fi',
        yearRange: LibraryYearRange.decade2020s,
        favoritesOnly: true,
        facets: LibraryFacetFilter(
          resolutions: {LibraryResolutionTier.uhd4k},
          dynamicRanges: {LibraryDynamicRange.dolbyVision},
          audioSpecs: {LibraryAudioSpec.atmos, LibraryAudioSpec.truehd},
          videoCodecs: {LibraryVideoCodec.hevc},
          matchStatus: LibraryMatchStatusFilter.matched,
          watchStatus: LibraryWatchStatusFilter.inProgress,
          minRating: 8.0,
        ),
      );

      final encoded = LibrarySmartCollectionRule.encodeListJson([rule]);
      final decoded = LibrarySmartCollectionRule.decodeListJson(encoded);
      expect(decoded, [rule]);
      expect(LibrarySmartCollectionRule.decodeListJson('not-json'), isEmpty);

      final catalog = _sampleCatalog();
      final audioMap = {
        for (final entry in _sampleDetails(catalog).entries)
          entry.key: extractAudioSpecsFromStreams(entry.value.streams),
      };
      expect(
        rule.matchesItem(catalog[0], itemAudioSpecs: audioMap[101]),
        isTrue,
      );
      expect(
        rule.matchesItem(catalog[1], itemAudioSpecs: audioMap[102]),
        isFalse,
      );
    });

    testWidgets(
      'Expanded Filters sheet filters by Resolution, Dynamic Range, Video Codec, Audio Spec, Match Status, shows active chips & 1-tap reset',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = _sampleCatalog();
        final core = _FacetsFakeCore(
          items: catalog,
          detailsById: _sampleDetails(catalog),
          genres: const [FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 2)],
        );

        await tester.pumpWidget(
          _wrapApp(LibraryPage(onOpenSources: () {}), core: core),
        );
        await tester.pumpAndSettle();

        // Open expanded Filters sheet
        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();

        // Filter by Video Codec = AV1 -> only Blade Runner 2049
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_codec_av1')),
        );
        await tester.tap(find.byKey(const Key('library_facet_codec_av1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('library_active_facets_strip')), findsOneWidget);
        expect(find.byKey(const Key('active_facet_chip_codec_av1')), findsOneWidget);
        expect(find.text('Blade Runner 2049'), findsWidgets);
        expect(find.text('Dune: Part Two'), findsNothing);

        // 1-tap Reset clears all facets and restores full catalog
        await tester.tap(find.byKey(const Key('library_active_facets_reset_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_active_facets_strip')), findsNothing);
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(find.text('Home Camcorder Clip'), findsWidgets);

        // Filter by Audio Spec = Atmos (backed by real getMediaDetail streams!)
        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_audio_atmos')),
        );
        await tester.tap(find.byKey(const Key('library_facet_audio_atmos')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('active_facet_chip_audio_atmos')), findsOneWidget);
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(find.text('Blade Runner 2049'), findsNothing);
        expect(find.text('Frieren'), findsNothing);

        // Reset, then filter by Match Status = Unmatched -> only Home Camcorder Clip
        await tester.tap(find.byKey(const Key('library_active_facets_reset_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('library_facet_match_unmatched')),
        );
        await tester.tap(find.byKey(const Key('library_facet_match_unmatched')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('active_facet_chip_match_unmatched')),
          findsOneWidget,
        );
        expect(find.text('Home Camcorder Clip'), findsWidgets);
        expect(find.text('Dune: Part Two'), findsNothing);
      },
    );

    testWidgets(
      'Smart Collection Rule Builder creates, persists, applies, edits, and deletes rules via library.smart_collections_json',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final catalog = _sampleCatalog();
        final core = _FacetsFakeCore(
          items: catalog,
          detailsById: _sampleDetails(catalog),
        );

        await tester.pumpWidget(
          _wrapApp(LibraryPage(onOpenSources: () {}), core: core),
        );
        await tester.pumpAndSettle();

        // 1. Create a Smart Collection via the Builder sheet
        await tester.tap(find.byKey(const Key('library_new_smart_collection_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('smart_collection_builder_sheet')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('smart_collection_name_field')),
          '4K DV Vault',
        );
        await tester.tap(find.byKey(const Key('sc_builder_res_4k')));
        await tester.tap(find.byKey(const Key('sc_builder_dr_dv')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('smart_collection_save_btn')),
        );
        await tester.tap(find.byKey(const Key('smart_collection_save_btn')));
        await tester.pumpAndSettle();

        // Persisted under library.smart_collections_json and applied immediately
        final savedJson = core.settings[kLibrarySmartCollectionsSettingKey];
        expect(savedJson, isNotNull);
        final persisted = LibrarySmartCollectionRule.decodeListJson(savedJson);
        expect(persisted.length, 1);
        expect(persisted.first.name, '4K DV Vault');
        expect(
          find.byKey(Key('smart_collection_pill_${persisted.first.id}')),
          findsOneWidget,
        );
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(find.text('Blade Runner 2049'), findsNothing);

        // 2. Edit ACTIVE rule -> stays active and immediately applies updated facets
        //    (regression guard: must NOT toggle off / clear filters on save).
        final activeEditIcon = find.descendant(
          of: find.byKey(Key('smart_collection_pill_${persisted.first.id}')),
          matching: find.byIcon(Icons.edit_outlined),
        );
        await tester.tap(activeEditIcon);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('smart_collection_name_field')),
          '4K HDR10+ Cinema',
        );
        await tester.tap(find.byKey(const Key('sc_builder_dr_dv')));
        await tester.tap(find.byKey(const Key('sc_builder_dr_hdr10plus')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('smart_collection_save_btn')),
        );
        await tester.tap(find.byKey(const Key('smart_collection_save_btn')));
        await tester.pumpAndSettle();

        expect(find.text('4K HDR10+ Cinema'), findsOneWidget);
        expect(find.text('Blade Runner 2049'), findsWidgets);
        expect(find.text('Dune: Part Two'), findsNothing);
        expect(
          find.byKey(const Key('active_facet_chip_dr_hdr10plus')),
          findsOneWidget,
        );

        // 3. Tap active pill to deactivate -> restores full catalog
        await tester.tap(
          find.byKey(Key('smart_collection_pill_${persisted.first.id}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(find.text('Blade Runner 2049'), findsWidgets);

        // 4. Delete rule via builder sheet
        final editIcon2 = find.descendant(
          of: find.byKey(Key('smart_collection_pill_${persisted.first.id}')),
          matching: find.byIcon(Icons.edit_outlined),
        );
        await tester.tap(editIcon2);
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('smart_collection_delete_btn')),
        );
        await tester.tap(find.byKey(const Key('smart_collection_delete_btn')));
        await tester.pumpAndSettle();

        expect(
          LibrarySmartCollectionRule.decodeListJson(
            core.settings[kLibrarySmartCollectionsSettingKey],
          ),
          isEmpty,
        );
        expect(find.text('4K HDR10+ Cinema'), findsNothing);

        // 5. Save current HDR/DV filter as Smart Collection seeds HDR dynamic ranges
        await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library_hdr_chip')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('library_save_smart_collection_btn')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('smart_collection_name_field')),
          'All HDR',
        );
        await tester.ensureVisible(
          find.byKey(const Key('smart_collection_save_btn')),
        );
        await tester.tap(find.byKey(const Key('smart_collection_save_btn')));
        await tester.pumpAndSettle();

        final hdrSaved = LibrarySmartCollectionRule.decodeListJson(
          core.settings[kLibrarySmartCollectionsSettingKey],
        );
        expect(hdrSaved.length, 1);
        expect(
          hdrSaved.first.facets.dynamicRanges,
          containsAll(<LibraryDynamicRange>[
            LibraryDynamicRange.dolbyVision,
            LibraryDynamicRange.hdr10Plus,
            LibraryDynamicRange.hdr10,
            LibraryDynamicRange.hlg,
          ]),
        );
      },
    );
  });

  group('Deliverable 3: Layout-Matched Shimmer Skeletons & Reduced Motion', () {
    testWidgets(
      'LibraryPage renders layout-matched skeletons for Grid, 16:9 Backdrop Wall, and List modes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final entry in <(String, Key)>[
          ('grid', const Key('library_skeleton_grid')),
          ('backdrop', const Key('library_skeleton_backdrop')),
          ('list', const Key('library_skeleton_list')),
        ]) {
          final completer = Completer<List<FiraMediaItem>>();
          final core = _FacetsFakeCore(pendingItemsCompleter: completer)
            ..settings[libraryViewModeSettingKey] = entry.$1;

          await tester.pumpWidget(
            _wrapApp(
              LibraryPage(onOpenSources: () {}),
              scopeKey: ValueKey('skeleton_scope_${entry.$1}'),
              core: core,
              disableAnimations: true,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));

          expect(find.byKey(entry.$2), findsOneWidget);
          completer.complete(const []);
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'MediaDetailPage renders layout-matched shimmer skeleton with hero & episode grid while loading',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final series = _sampleCatalog()[2];
        final completer = Completer<FiraMediaDetail?>();
        final core = _FacetsFakeCore(pendingDetailCompleter: completer);

        await tester.pumpWidget(
          _wrapApp(
            MediaDetailPage(initialItem: series),
            core: core,
            disableAnimations: true,
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('media_detail_skeleton_split')), findsOneWidget);
        expect(
          find.byKey(const Key('media_detail_skeleton_episodes')),
          findsOneWidget,
        );

        completer.complete(FiraMediaDetail(summary: series));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('media_detail_skeleton_split')), findsNothing);
        expect(find.text('Frieren'), findsWidgets);

        // Regression guard: refreshing mediaDetailProvider (e.g. toggling watched)
        // must NOT flash/unmount back to the skeleton while previous value exists.
        final refreshCompleter = Completer<FiraMediaDetail?>();
        core.pendingDetailCompleter = refreshCompleter;
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MediaDetailPage)),
        );
        container.invalidate(mediaDetailProvider(series.id));
        await tester.pump();

        expect(find.byKey(const Key('media_detail_skeleton_split')), findsNothing);
        expect(find.text('Frieren'), findsWidgets);

        refreshCompleter.complete(FiraMediaDetail(summary: series));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'FiraShimmerScope strictly respects MediaQuery.disableAnimationsOf (zero running controller)',
      (tester) async {
        Animation<double>? reducedAnim;
        Animation<double>? activeAnim;

        // Reduced motion ON -> animation is null and pumpAndSettle completes immediately
        await tester.pumpWidget(
          _wrapApp(
            FiraShimmerScope(
              child: Builder(
                builder: (context) {
                  reducedAnim = FiraShimmerScope.maybeAnimationOf(context);
                  return const FiraShimmerBox(width: 120, height: 24);
                },
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(reducedAnim, isNull);

        // Reduced motion OFF -> active shimmer animation controller is provided
        await tester.pumpWidget(
          _wrapApp(
            FiraShimmerScope(
              child: Builder(
                builder: (context) {
                  activeAnim = FiraShimmerScope.maybeAnimationOf(context);
                  return const FiraShimmerBox(width: 120, height: 24);
                },
              ),
            ),
            disableAnimations: false,
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(activeAnim, isNotNull);
      },
    );
  });
}
