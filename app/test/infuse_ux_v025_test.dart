import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/fix_match_dialog.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_info_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _InfuseUxFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  final List<String> calls = [];
  final List<FiraLibraryFilter> recordedFilters = [];
  bool throwOnSettings = false;

  List<FiraMediaItem> mediaItems = const [];
  List<FiraEnrichCandidate> candidates = const [];
  Map<int, FiraMediaDetail> details = {};
  Map<int, FiraPlaybackTarget> playbackTargets = {};
  Map<int, List<FiraMediaVersion>> versionsByItem = {};

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async {
    calls.add('getSetting:$key');
    if (throwOnSettings) throw StateError('storage unavailable');
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    calls.add('setSetting:$key=$value');
    if (throwOnSettings) throw StateError('storage unavailable');
    settings[key] = value;
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async {
    return kind == null
        ? mediaItems
        : mediaItems.where((m) => m.kind == kind).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [
    FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 2),
  ];

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(FiraLibraryFilter filter) async {
    recordedFilters.add(filter);
    return applyClientLibraryFilter(mediaItems, filter);
  }

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async {
    calls.add('getMediaDetail:$itemId');
    return details[itemId];
  }

  @override
  Future<FiraEnrichStats> enrichMediaItem(int itemId) async {
    calls.add('enrichMediaItem:$itemId');
    return const FiraEnrichStats(processed: 1, pendingReview: 1);
  }

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 50,
  }) async {
    calls.add('listEnrichCandidates');
    return candidates;
  }

  @override
  Future<void> resolveEnrichCandidate(
    int candidateId, {
    required bool accept,
  }) async {
    calls.add('resolveEnrichCandidate:$candidateId:$accept');
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    calls.add('resolvePlayback:$itemId');
    return playbackTargets[itemId];
  }

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async {
    return versionsByItem[itemId] ?? const [];
  }

  @override
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async => const [];

  @override
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 12,
  }) async => const [];
}

Widget _wrapApp(
  Widget child, {
  required FiraCoreService core,
  Locale locale = const Locale('en'),
  bool disableAnimations = false,
}) {
  final app = MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    builder: disableAnimations
        ? (context, inner) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: inner!,
          )
        : null,
    home: child,
  );
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
    ],
    child: app,
  );
}

const _sampleMovie = FiraMediaItem(
  id: 101,
  uid: 'movie:dune2',
  kind: 'movie',
  title: 'Dune: Part Two',
  originalTitle: 'Dune: Part Two',
  year: 2024,
  overview: 'Paul Atreides unites with Chani and the Fremen.',
  rating: 8.6,
  durationMs: 9960000,
  resolutionBadge: '4K',
  hdrBadge: 'DOLBY VISION',
  videoCodec: 'hevc',
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

const _sampleWatchedMovie = FiraMediaItem(
  id: 102,
  uid: 'movie:blade_runner',
  kind: 'movie',
  title: 'Blade Runner 2049',
  year: 2017,
  rating: 8.1,
  durationMs: 9840000,
  resolutionBadge: '4K',
  hdrBadge: 'HDR10',
  videoCodec: 'hevc',
  positionMs: 9840000,
  isWatched: true,
  isFavorite: true,
  childCount: 0,
);

const _sampleSeries = FiraMediaItem(
  id: 201,
  uid: 'series:frieren',
  kind: 'series',
  title: 'Frieren: Beyond Journey End',
  year: 2023,
  rating: 9.1,
  durationMs: 1440000,
  resolutionBadge: '1080p',
  videoCodec: 'hevc',
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 2,
);

const _sampleEpisode1 = FiraMediaItem(
  id: 202,
  uid: 'ep:frieren:s1e1',
  kind: 'episode',
  parentId: 201,
  seasonNo: 1,
  episodeNo: 1,
  title: 'The Journey End',
  year: 2023,
  durationMs: 1440000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

final _sampleMovieDetail = FiraMediaDetail(
  summary: _sampleMovie,
  container: 'mkv',
  fileSize: 52183842816,
  streams: const [
    FiraMediaStream(
      index: 0,
      kind: 'video',
      codec: 'hevc',
      width: 3840,
      height: 2160,
      title: 'Main 4K DV Profile 7',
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
      title: 'Dolby TrueHD Atmos',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 2,
      kind: 'audio',
      codec: 'eac3',
      language: 'zho',
      channels: 6,
      title: 'Mandarin DD+',
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 3,
      kind: 'subtitle',
      codec: 'pgs',
      language: 'eng',
      title: 'English SDH',
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 4,
      kind: 'subtitle',
      codec: 'ass',
      language: 'zho',
      title: 'Simplified Chinese Effects',
      isDefault: true,
      isForced: false,
      isExternal: true,
    ),
  ],
);

const _sampleVersions = [
  FiraMediaVersion(
    itemId: 101,
    fileId: 1,
    sourceId: 10,
    sourceName: 'Synology NAS',
    sourceKind: 'smb',
    isLocal: false,
    isLanDirect: true,
    path: '/Movies/Dune.Part.Two.2024.2160p.UHD.Remux.mkv',
    versionLabel: '4K UHD Remux',
    qualityScore: 98,
    container: 'mkv',
    width: 3840,
    height: 2160,
    resolution: '4K',
    hdrType: 'Dolby Vision',
    videoCodec: 'hevc',
    sizeBytes: 52183842816,
    durationMs: 9960000,
    bitrateBps: 64200000,
  ),
  FiraMediaVersion(
    itemId: 101,
    fileId: 2,
    sourceId: 11,
    sourceName: 'Local Drive',
    sourceKind: 'local',
    isLocal: true,
    isLanDirect: true,
    path: '/media/Dune.Part.Two.2024.1080p.WEB-DL.mp4',
    versionLabel: '1080p Mobile Copy',
    qualityScore: 70,
    container: 'mp4',
    width: 1920,
    height: 1080,
    resolution: '1080p',
    hdrType: 'SDR',
    videoCodec: 'h264',
    sizeBytes: 6442450944,
    durationMs: 9960000,
    bitrateBps: 8500000,
  ),
];

void main() {
  group('Task 1: FixMatchDialog & MediaDetailPage Fix Match wiring', () {
    test('parseDirectMatchId parses TMDB, Bangumi, IMDb IDs and URLs cleanly', () {
      expect(
        parseDirectMatchId('tt1375666'),
        const ParsedExternalMatchId(provider: 'imdb', providerId: 'tt1375666'),
      );
      expect(
        parseDirectMatchId('https://www.imdb.com/title/tt15239678/'),
        const ParsedExternalMatchId(provider: 'imdb', providerId: 'tt15239678'),
      );
      expect(
        parseDirectMatchId('27205', preferredProvider: 'tmdb'),
        const ParsedExternalMatchId(provider: 'tmdb', providerId: '27205'),
      );
      expect(
        parseDirectMatchId('tmdb:693134'),
        const ParsedExternalMatchId(provider: 'tmdb', providerId: '693134'),
      );
      expect(
        parseDirectMatchId('https://www.themoviedb.org/tv/1399-game-of-thrones'),
        const ParsedExternalMatchId(provider: 'tmdb', providerId: '1399'),
      );
      expect(
        parseDirectMatchId('400602', preferredProvider: 'bangumi'),
        const ParsedExternalMatchId(provider: 'bangumi', providerId: '400602'),
      );
      expect(
        parseDirectMatchId('https://bgm.tv/subject/400602'),
        const ParsedExternalMatchId(provider: 'bangumi', providerId: '400602'),
      );
      expect(parseDirectMatchId(''), isNull);
      expect(parseDirectMatchId('not-a-valid-id'), isNull);
    });

    testWidgets('MediaDetailPage wires Fix Match button on both Movie and Series and binds searched candidate', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore()
        ..details[101] = _sampleMovieDetail
        ..details[201] = const FiraMediaDetail(
          summary: _sampleSeries,
          episodes: [_sampleEpisode1],
        )
        ..candidates = const [
          FiraEnrichCandidate(
            id: 501,
            mediaItemId: 101,
            mediaTitle: 'Dune Part 2',
            mediaKind: 'movie',
            provider: 'tmdb',
            providerId: '693134',
            title: 'Dune: Part Two',
            originalTitle: 'Dune: Part Two',
            year: 2024,
            overview: 'Follow the mythic journey of Paul Atreides.',
            rating: 8.6,
            confidence: 0.96,
            status: 'pending',
          ),
          FiraEnrichCandidate(
            id: 502,
            mediaItemId: 101,
            mediaTitle: 'Dune Part 2',
            mediaKind: 'movie',
            provider: 'bangumi',
            providerId: '400602',
            title: 'Dune Alternate Entry',
            year: 2021,
            confidence: 0.62,
            status: 'pending',
          ),
        ];

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1) Series detail also displays Fix Match inside the overflow menu.
      await tester.pumpWidget(
        _wrapApp(
          const MediaDetailPage(initialItem: _sampleSeries),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail_fix_match_btn')), findsOneWidget);
      Navigator.of(
        tester.element(find.byKey(const Key('detail_fix_match_btn'))),
      ).pop();
      await tester.pumpAndSettle();

      // 2) Movie detail opens Fix Match dialog, searches by title+year, and binds candidate.
      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: _sampleMovie,
            initialDetail: _sampleMovieDetail,
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail_fix_match_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fix_match_title_field')), findsOneWidget);
      expect(find.byKey(const Key('fix_match_year_field')), findsOneWidget);
      expect(find.byKey(const Key('fix_match_candidate_501')), findsOneWidget);
      expect(find.text('TMDB'), findsOneWidget);
      expect(find.text('96%'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('fix_match_title_field')),
        'Dune: Part Two',
      );
      await tester.enterText(
        find.byKey(const Key('fix_match_year_field')),
        '2024',
      );
      await tester.tap(find.byKey(const Key('fix_match_search_btn')));
      await tester.pumpAndSettle();

      expect(core.calls, contains('enrichMediaItem:101'));
      expect(
        core.settings['enrich.manual_query.101'],
        contains('Dune: Part Two'),
      );

      final detailCallsBeforeBind = core.calls
          .where((c) => c == 'getMediaDetail:101')
          .length;

      await tester.tap(find.byKey(const Key('fix_match_bind_501')));
      await tester.pumpAndSettle();

      expect(core.calls, contains('resolveEnrichCandidate:501:true'));
      final detailCallsAfterBind = core.calls
          .where((c) => c == 'getMediaDetail:101')
          .length;
      expect(detailCallsAfterBind, greaterThan(detailCallsBeforeBind));
      expect(tester.takeException(), isNull);
    });

    testWidgets('FixMatchDialog Direct ID mode binds IMDb tt... ID and stays overflow-free at 360px', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore()..details[101] = _sampleMovieDetail;

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      FixMatchResult? result;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showFixMatchDialog(
                      context,
                      item: _sampleMovie,
                    );
                  },
                  child: const Text('Open Fix Match'),
                ),
              ),
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Fix Match'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fix_match_mode_id')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('fix_match_id_field')),
        'tt15239678',
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fix_match_parsed_id_badge')), findsOneWidget);
      expect(find.text('IMDB · tt15239678'), findsOneWidget);

      await tester.tap(find.byKey(const Key('fix_match_bind_id_btn')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.provider, 'imdb');
      expect(result!.providerId, 'tt15239678');
      expect(
        core.settings['enrich.manual_match.101'],
        contains('tt15239678'),
      );
      expect(core.calls, contains('enrichMediaItem:101'));
      expect(tester.takeException(), isNull);
    });
  });

  group('Task 2: Infuse-Style MediaInfoSheet', () {
    testWidgets('MediaDetailPage opens MediaInfoSheet with versions, streams, embedded/external subs, and Copy Path', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore()
        ..details[101] = _sampleMovieDetail
        ..versionsByItem[101] = _sampleVersions;

      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: _sampleMovie,
            initialDetail: _sampleMovieDetail,
            initialVersions: _sampleVersions,
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      final infoBtn = find.byKey(const Key('detail_media_info_btn'));
      expect(infoBtn, findsOneWidget);
      await tester.tap(infoBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('media_info_versions_section')), findsOneWidget);
      expect(find.text('4K UHD Remux'), findsOneWidget);
      expect(find.text('1080p Mobile Copy'), findsOneWidget);
      expect(find.text('3840×2160'), findsWidgets);
      expect(find.text('DOLBY VISION'), findsWidgets);

      final copyBtn = find.byKey(const Key('media_info_copy_path_0'));
      await tester.ensureVisible(copyBtn);
      await tester.tap(copyBtn);
      await tester.pumpAndSettle();

      expect(
        copiedText,
        '/Movies/Dune.Part.Two.2024.2160p.UHD.Remux.mkv',
      );
      expect(find.text('Copied'), findsOneWidget);

      final sheetScrollable = find
          .descendant(
            of: find.byType(MediaInfoSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('media_info_subtitle_section')),
        220,
        scrollable: sheetScrollable,
      );
      await tester.pumpAndSettle();

      expect(find.text('TRUEHD'), findsWidgets);
      expect(find.text('7.1'), findsWidgets);
      expect(find.text('EMBEDDED'), findsOneWidget);
      expect(find.text('EXTERNAL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MediaInfoSheet renders cleanly at 360px mobile and resolves fallback playback path', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore()
        ..playbackTargets[101] = const FiraPlaybackTarget(
          itemId: 101,
          itemUid: 'movie:dune2',
          title: 'Dune: Part Two',
          uri: '/nas/films/Dune2.mkv',
          viaProxy: false,
          container: 'mkv',
          sizeBytes: 52183842816,
          resumePositionMs: 0,
          durationMs: 9960000,
          externalSubtitles: [
            FiraExternalSubtitle(
              title: 'Dune2.zh.srt',
              language: 'zho',
              format: 'srt',
              uri: '/nas/films/Dune2.zh.srt',
            ),
          ],
        );

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: MediaInfoSheet(
              detail: _sampleMovieDetail,
              primaryPlayItem: _sampleMovie,
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('/nas/films/Dune2.mkv'), findsOneWidget);
      final sheetScrollable = find
          .descendant(
            of: find.byType(MediaInfoSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Dune2.zh.srt'),
        220,
        scrollable: sheetScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('Dune2.zh.srt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Task 3: LibraryPage Poster Wall Density Switcher & Hide Watched Filter', () {
    testWidgets('switches Compact / Standard / Large density smoothly, persists setting, and filters Hide Watched', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore()
        ..mediaItems = const [_sampleMovie, _sampleWatchedMovie];

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(body: LibraryPage(onOpenSources: () {})),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      double currentExtent() {
        final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
        return delegate.maxCrossAxisExtent;
      }

      expect(currentExtent(), LibraryGridDensity.standard.maxCrossAxisExtent);

      await tester.tap(find.byKey(const Key('library_density_compact')));
      await tester.pumpAndSettle();
      expect(currentExtent(), LibraryGridDensity.compact.maxCrossAxisExtent);
      expect(core.settings['library.grid_density'], 'compact');

      await tester.tap(find.byKey(const Key('library_density_large')));
      await tester.pumpAndSettle();
      expect(currentExtent(), LibraryGridDensity.large.maxCrossAxisExtent);
      expect(core.settings['library.grid_density'], 'large');

      // Quick "Hide Watched" filter hides watched Blade Runner 2049.
      expect(find.text('Blade Runner 2049'), findsWidgets);
      await tester.tap(find.byKey(const Key('library_hide_watched_chip')));
      await tester.pumpAndSettle();
      expect(core.recordedFilters.last.watchedState, 'unwatched');
      expect(find.text('Dune: Part Two'), findsWidgets);
      expect(find.text('Blade Runner 2049'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('LibraryPage hydrates saved density and handles 360px mobile & settings fallback with zero overflow', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore()
        ..settings['library.grid_density'] = 'large'
        ..mediaItems = const [_sampleMovie, _sampleWatchedMovie];

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(body: LibraryPage(onOpenSources: () {})),
          core: core,
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
      expect(delegate.maxCrossAxisExtent, LibraryGridDensity.large.maxCrossAxisExtent);

      // In-memory fallback still works cleanly even if setting persistence throws.
      core.throwOnSettings = true;
      await tester.tap(find.byKey(const Key('library_density_compact')));
      await tester.pumpAndSettle();
      final updatedGrid = tester.widget<SliverGrid>(find.byType(SliverGrid));
      final updatedDelegate =
          updatedGrid.gridDelegate as SliverGridDelegateWithMaxCrossAxisExtent;
      expect(
        updatedDelegate.maxCrossAxisExtent,
        LibraryGridDensity.compact.maxCrossAxisExtent,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Task 4: HomePage Cinema Setup Quick-Start Hero', () {
    testWidgets('empty HomePage renders all 4 quick-start cards and wires callbacks at 1280px & 360px', (
      tester,
    ) async {
      final core = _InfuseUxFakeCore();
      var openSourcesCount = 0;
      var openAnimeCount = 0;
      var openIptvCount = 0;

      for (final viewport in const [Size(1280, 900), Size(360, 780)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: HomePage(
                onOpenSources: () => openSourcesCount++,
                onOpenAnime: () => openAnimeCount++,
                onOpenIptv: () => openIptvCount++,
                initialContinueWatching: const [],
                initialNextUp: const [],
                initialRecent: const [],
              ),
            ),
            core: core,
            disableAnimations: viewport.width < 600,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('home_cinema_setup_hero')), findsOneWidget);
        expect(find.byKey(const Key('home_quickstart_lan_nas')), findsOneWidget);
        expect(
          find.byKey(const Key('home_quickstart_media_server')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('home_quickstart_local_folder')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('home_quickstart_bluray_file')),
          findsOneWidget,
        );
        // Existing keys preserved for backward compatibility.
        expect(find.byKey(const Key('home_open_disc_btn')), findsOneWidget);
        expect(find.byKey(const Key('home_open_url_btn')), findsOneWidget);
        expect(find.byKey(const Key('home_auto_scan_btn')), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      addTearDown(tester.view.reset);

      final lanCard = find.byKey(const Key('home_quickstart_lan_nas'));
      await tester.ensureVisible(lanCard);
      await tester.tap(lanCard);
      await tester.pumpAndSettle();
      expect(openSourcesCount, 1);

      final serverCard = find.byKey(const Key('home_quickstart_media_server'));
      await tester.ensureVisible(serverCard);
      await tester.tap(serverCard);
      await tester.pumpAndSettle();
      expect(openSourcesCount, 2);
      expect(openAnimeCount, 0);
      expect(openIptvCount, 0);
    });
  });
}
