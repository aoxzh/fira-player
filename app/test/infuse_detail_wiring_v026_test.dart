import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/edit_metadata_dialog.dart';
import 'package:fira_player/src/features/library/media_context_menu.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DetailWiringFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<String> calls = <String>[];
  final List<int> enqueuedIds = <int>[];
  final List<(int, FiraManualMetadataOverride)> metadataOverrides = [];
  int autoCleanCount = 0;
  bool throwOnAutoClean = false;
  int? failMeteredAfterCount;
  FiraPlaybackTarget? playbackTarget;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    calls.add('resolvePlayback:$itemId');
    return playbackTarget;
  }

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
    return 3;
  }

  @override
  Future<List<int>>? onAutoCleanWatchedDownloads() async {
    autoCleanCount++;
    calls.add('autoCleanWatchedDownloads');
    if (throwOnAutoClean) {
      throw Exception('simulated auto-clean failure');
    }
    return const [101];
  }

  @override
  Future<List<int>>? onPlanNextUnwatchedEpisodes(
    int seriesOrEpisodeId, {
    required int count,
  }) async {
    calls.add('planNextUnwatched:$seriesOrEpisodeId:$count');
    return [for (var i = 0; i < count; i++) 301 + i];
  }

  @override
  Future<FiraOfflineDownload?> offlineEnqueue(int itemId) async {
    if (failMeteredAfterCount != null &&
        enqueuedIds.length >= failMeteredAfterCount!) {
      throw Exception('wifi_only_metered: cellular network blocked');
    }
    enqueuedIds.add(itemId);
    calls.add('offlineEnqueue:$itemId');
    return FiraOfflineDownload(
      itemId: itemId,
      itemUid: 'item:$itemId',
      title: 'Item $itemId',
      status: 'queued',
      localPath: '/offline/item_$itemId.mkv',
      container: 'mkv',
      bytesDone: 0,
      bytesTotal: 1024,
      updatedAt: 1700000000,
    );
  }

  @override
  Future<void>? onApplyManualMetadataOverride(
    int itemId,
    FiraManualMetadataOverride overrideData,
  ) async {
    metadataOverrides.add((itemId, overrideData));
    calls.add('applyManualMetadataOverride:$itemId');
  }
}

Widget _wrapApp(
  Widget child, {
  required _DetailWiringFakeCore core,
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
      home: child,
    ),
  );
}

const FiraMediaItem _sampleMovie = FiraMediaItem(
  id: 101,
  uid: 'movie:101',
  kind: 'movie',
  title: 'Dune: Part Two',
  originalTitle: 'Dune: Part Two',
  year: 2024,
  overview: 'Paul Atreides unites with the Fremen.',
  rating: 8.6,
  durationMs: 9960000,
  resolutionBadge: '4K',
  hdrBadge: 'DV',
  videoCodec: 'hevc',
  positionMs: 1200000,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

const FiraMediaDetail _sampleMovieDetail = FiraMediaDetail(
  summary: _sampleMovie,
  container: 'mkv',
  fileSize: 12000000000,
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
    FiraMediaStream(
      index: 2,
      kind: 'audio',
      codec: 'flac',
      language: 'jpn',
      channels: 6,
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 3,
      kind: 'subtitle',
      codec: 'ass',
      language: 'zho',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 4,
      kind: 'subtitle',
      codec: 'srt',
      language: 'eng',
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
  ],
);

const FiraMediaItem _sampleSeries = FiraMediaItem(
  id: 200,
  uid: 'series:200',
  kind: 'series',
  title: 'Frieren',
  originalTitle: '葬送のフリーレン',
  year: 2023,
  rating: 9.2,
  durationMs: 1440000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 4,
);

const List<FiraMediaItem> _sampleEpisodes = [
  FiraMediaItem(
    id: 201,
    uid: 'ep:201',
    kind: 'episode',
    parentId: 200,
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
    parentId: 200,
    seasonNo: 1,
    episodeNo: 2,
    title: 'It Didn\'t Have to Be Magic',
    durationMs: 1440000,
    positionMs: 300000,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 203,
    uid: 'ep:203',
    kind: 'episode',
    parentId: 200,
    seasonNo: 1,
    episodeNo: 3,
    title: 'Killing Magic',
    durationMs: 1440000,
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  ),
  FiraMediaItem(
    id: 204,
    uid: 'ep:204',
    kind: 'episode',
    parentId: 200,
    seasonNo: 2,
    episodeNo: 1,
    title: 'Season 2 Premiere',
    durationMs: 1440000,
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  ),
];

const FiraMediaDetail _sampleSeriesDetail = FiraMediaDetail(
  summary: _sampleSeries,
  episodes: _sampleEpisodes,
  container: 'mkv',
);

void main() {
  group('Task 1: Reliable Watch/Unwatch FFI & Auto-Clean Watched', () {
    testWidgets(
      'Movie detail calls setItemWatched for watch & unwatch and triggers autoCleanWatchedDownloads when enabled',
      (tester) async {
        final core = _DetailWiringFakeCore()
          ..settings['offline.auto_clean_watched'] = 'true';

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            const MediaDetailPage(
              initialItem: _sampleMovie,
              initialDetail: _sampleMovieDetail,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Mark watched -> setItemWatched(101, watched: true) + autoCleanWatchedDownloads
        await tester.tap(find.text('Mark Watched'));
        await tester.pumpAndSettle();

        expect(core.calls, contains('setItemWatched:101:true'));
        expect(
          core.calls.where((c) => c.startsWith('saveWatchProgress')),
          isEmpty,
        );
        expect(core.autoCleanCount, 1);
        expect(find.text('Watched'), findsOneWidget);

        // Unwatch -> setItemWatched(101, watched: false) without re-triggering autoClean
        await tester.tap(find.text('Watched'));
        await tester.pumpAndSettle();

        expect(core.calls, contains('setItemWatched:101:false'));
        expect(core.autoCleanCount, 1);
      },
    );

    testWidgets(
      'Series season marking uses setSeasonWatched, respects offline.auto_clean_watched=1, and swallows auto-clean errors',
      (tester) async {
        final core = _DetailWiringFakeCore()
          ..settings['offline.auto_clean_watched'] = '1'
          ..throwOnAutoClean = true;

        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            const MediaDetailPage(
              initialItem: _sampleSeries,
              initialDetail: _sampleSeriesDetail,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('mark_season_watched_btn')),
          260,
          scrollable: find.byType(Scrollable).first,
        );

        await tester.tap(find.byKey(const Key('mark_season_watched_btn')));
        await tester.pumpAndSettle();

        expect(core.calls, contains('setSeasonWatched:200:1:true'));
        expect(
          core.calls.where((c) => c.startsWith('saveWatchProgress')),
          isEmpty,
        );
        expect(core.autoCleanCount, 1);
        expect(tester.takeException(), isNull);

        // Mark Season Unwatched -> setSeasonWatched(200, seasonNumber: 1, watched: false)
        await tester.tap(find.byKey(const Key('mark_season_unwatched_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('setSeasonWatched:200:1:false'));
        expect(core.autoCleanCount, 1);
      },
    );

    testWidgets(
      'Context menu toggleWatched uses setItemWatched and skips autoClean when disabled',
      (tester) async {
        final core = _DetailWiringFakeCore()
          ..settings['offline.auto_clean_watched'] = 'false';

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: GestureDetector(
                    key: const Key('ctx_target'),
                    behavior: HitTestBehavior.opaque,
                    onSecondaryTapUp: (d) => handleMediaCardSecondaryTap(
                      context: context,
                      ref: ref,
                      item: _sampleMovie,
                      globalPosition: d.globalPosition,
                    ),
                    child: const SizedBox(width: 120, height: 80),
                  ),
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        final center = tester.getCenter(find.byKey(const Key('ctx_target')));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.addPointer(location: center);
        await gesture.down(center);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('media_ctx_toggleWatched')), findsOneWidget);
        await tester.tap(find.byKey(const Key('media_ctx_toggleWatched')));
        await tester.pumpAndSettle();

        expect(core.calls, contains('setItemWatched:101:true'));
        expect(core.autoCleanCount, 0);
      },
    );
  });

  group('Task 2: Pre-Selected Audio/Subtitle Chips & Start Over Wiring', () {
    testWidgets(
      'forwards selected audio index, subtitle index (including -1 Off), and startFromBeginning into VideoPlayerPage',
      (tester) async {
        final core = _DetailWiringFakeCore()
          ..playbackTarget = const FiraPlaybackTarget(
            itemId: 101,
            itemUid: 'movie:101',
            title: 'Dune: Part Two',
            uri: '/movies/dune2.mkv',
            viaProxy: false,
            container: 'mkv',
            sizeBytes: 12000000000,
            resumePositionMs: 1200000,
            durationMs: 9960000,
          );
        final launched = <VideoPlayerPage>[];

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            MediaDetailPage(
              initialItem: _sampleMovie,
              initialDetail: _sampleMovieDetail,
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Cycle audio chip: ENG (0) -> JPN (1)
        expect(find.text('Audio: ENG'), findsOneWidget);
        await tester.tap(find.byKey(const Key('preplay_audio_chip')));
        await tester.pumpAndSettle();
        expect(find.text('Audio: JPN'), findsOneWidget);

        // Cycle sub chip: ZHO (0) -> ENG (1)
        expect(find.text('Sub: ZHO'), findsOneWidget);
        await tester.tap(find.byKey(const Key('preplay_sub_chip')));
        await tester.pumpAndSettle();
        expect(find.text('Sub: ENG'), findsOneWidget);

        // Normal Play / Resume forwards audio=1, sub=1, startFromBeginning=false
        await tester.tap(find.byKey(const Key('detail_primary_play_cta')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(1));
        expect(launched.last.initialAudioIndex, 1);
        expect(launched.last.initialSubtitleIndex, 1);
        expect(launched.last.startFromBeginning, isFalse);
        expect(launched.last.target.resumePositionMs, 1200000);

        // Cycle sub chip again: ENG (1) -> Off (-1)
        await tester.tap(find.byKey(const Key('preplay_sub_chip')));
        await tester.pumpAndSettle();
        expect(find.text('Sub: Off'), findsOneWidget);

        // Start Over (in ••• overflow menu) forwards audio=1, sub=-1, startFromBeginning=true, resumePositionMs=0
        await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail_start_over_btn')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(2));
        expect(launched.last.initialAudioIndex, 1);
        expect(launched.last.initialSubtitleIndex, -1);
        expect(launched.last.startFromBeginning, isTrue);
        expect(launched.last.target.resumePositionMs, 0);
      },
    );
  });

  group('Task 3: Full-Season Download & Configurable Auto-Download Count', () {
    test('parseAutoDownloadCount defaults to 3 on invalid/unset and clamps valid values', () {
      expect(parseAutoDownloadCount(null), 3);
      expect(parseAutoDownloadCount(''), 3);
      expect(parseAutoDownloadCount('not-a-number'), 3);
      expect(parseAutoDownloadCount('0'), 3);
      expect(parseAutoDownloadCount('-4'), 3);
      expect(parseAutoDownloadCount('5'), 5);
      expect(parseAutoDownloadCount(' 12 '), 12);
      expect(parseAutoDownloadCount('999'), 50);
    });

    testWidgets(
      'Download Entire Season enqueues active season episodes and handles wifi_only_metered warning',
      (tester) async {
        final core = _DetailWiringFakeCore();

        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            const MediaDetailPage(
              initialItem: _sampleSeries,
              initialDetail: _sampleSeriesDetail,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Trigger Download Entire Season from hero overflow menu (Season 1 has 3 episodes: 201, 202, 203).
        await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('detail_menu_download_season')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('detail_menu_download_season')));
        await tester.pumpAndSettle();

        expect(core.enqueuedIds, [201, 202, 203]);
        expect(
          find.textContaining('Queued 3 episodes from Season 1'),
          findsOneWidget,
        );

        // Switch to Season 2 and trigger via season header button with wifi_only_metered error.
        core.enqueuedIds.clear();
        core.failMeteredAfterCount = 0;

        await tester.scrollUntilVisible(
          find.byKey(const Key('download_entire_season_btn')),
          260,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Season 2'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('download_entire_season_btn')));
        await tester.pumpAndSettle();

        expect(core.enqueuedIds, isEmpty);
        expect(
          find.textContaining('Wi-Fi-only download blocked on metered network'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Preload Next Episodes reads offline.auto_download_count setting with fallback to 3',
      (tester) async {
        final core = _DetailWiringFakeCore()
          ..settings['offline.auto_download_count'] = '5';

        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            const MediaDetailPage(
              initialItem: _sampleSeries,
              initialDetail: _sampleSeriesDetail,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('preload_next_episodes_btn')),
          260,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('preload_next_episodes_btn')));
        await tester.pumpAndSettle();

        expect(core.calls, contains('planNextUnwatched:200:5'));
        expect(core.enqueuedIds, hasLength(5));

        // Invalid setting falls back to 3.
        core.calls.clear();
        core.enqueuedIds.clear();
        core.settings['offline.auto_download_count'] = 'abc';

        await tester.tap(find.byKey(const Key('preload_next_episodes_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('planNextUnwatched:200:3'));
        expect(core.enqueuedIds, hasLength(3));
      },
    );
  });

  group('Task 4: Inline Edit Metadata Modal & Entry Points', () {
    testWidgets(
      'EditMetadataDialog validates inputs, applies override with external IDs, and supports clear toggles',
      (tester) async {
        final core = _DetailWiringFakeCore();

        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            const MediaDetailPage(
              initialItem: _sampleMovie,
              initialDetail: _sampleMovieDetail,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Open Edit Metadata from MediaDetailHeroBanner overflow menu.
        await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('detail_edit_metadata_btn')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('detail_edit_metadata_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(EditMetadataDialog), findsOneWidget);

        // Validation check: invalid rating (> 10.0) blocks save.
        await tester.enterText(
          find.byKey(const Key('edit_meta_rating_field')),
          '12.5',
        );
        await tester.tap(find.byKey(const Key('edit_meta_save_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('edit_meta_error_banner')), findsOneWidget);
        expect(core.metadataOverrides, isEmpty);

        // Enter valid fields + TMDB ID & IMDb ID + toggle Clear on Bangumi ID.
        await tester.enterText(
          find.byKey(const Key('edit_meta_title_field')),
          'Dune: Part Two (IMAX)',
        );
        await tester.enterText(
          find.byKey(const Key('edit_meta_original_title_field')),
          'Dune II',
        );
        await tester.enterText(
          find.byKey(const Key('edit_meta_year_field')),
          '2024',
        );
        await tester.enterText(
          find.byKey(const Key('edit_meta_rating_field')),
          '9.1',
        );
        await tester.enterText(
          find.byKey(const Key('edit_meta_overview_field')),
          'Custom edited synopsis.',
        );
        await tester.enterText(
          find.byKey(const Key('edit_meta_tmdb_field')),
          '693134',
        );
        await tester.enterText(
          find.byKey(const Key('edit_meta_imdb_field')),
          'TT15239678',
        );
        await tester.ensureVisible(
          find.byKey(const Key('edit_meta_clear_bangumi')),
        );
        await tester.tap(find.byKey(const Key('edit_meta_clear_bangumi')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('edit_meta_save_btn')));
        await tester.pumpAndSettle();

        expect(find.byType(EditMetadataDialog), findsNothing);
        expect(core.metadataOverrides, hasLength(1));
        final (itemId, payload) = core.metadataOverrides.single;
        expect(itemId, 101);
        expect(payload.title, 'Dune: Part Two (IMAX)');
        expect(payload.originalTitle, 'Dune II');
        expect(payload.year, 2024);
        expect(payload.rating, 9.1);
        expect(payload.overview, 'Custom edited synopsis.');
        expect(payload.tmdbId, 693134);
        expect(payload.clearTmdbId, isFalse);
        expect(payload.imdbId, 'tt15239678');
        expect(payload.clearImdbId, isFalse);
        expect(payload.bangumiId, isNull);
        expect(payload.clearBangumiId, isTrue);
        expect(find.text('Metadata changes saved'), findsOneWidget);
      },
    );

    testWidgets(
      'Context menu surfaces Edit Metadata and emptying a typed external ID auto-enables clear toggle',
      (tester) async {
        final core = _DetailWiringFakeCore();

        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: GestureDetector(
                    key: const Key('ctx_edit_target'),
                    behavior: HitTestBehavior.opaque,
                    onSecondaryTapUp: (d) => handleMediaCardSecondaryTap(
                      context: context,
                      ref: ref,
                      item: _sampleMovie,
                      globalPosition: d.globalPosition,
                    ),
                    child: const SizedBox(width: 120, height: 80),
                  ),
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        final center = tester.getCenter(
          find.byKey(const Key('ctx_edit_target')),
        );
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.addPointer(location: center);
        await gesture.down(center);
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('media_ctx_editMetadata')), findsOneWidget);
        await tester.tap(find.byKey(const Key('media_ctx_editMetadata')));
        await tester.pumpAndSettle();

        expect(find.byType(EditMetadataDialog), findsOneWidget);

        // Type TMDB ID then empty it -> clearTmdbId becomes true automatically.
        await tester.enterText(
          find.byKey(const Key('edit_meta_tmdb_field')),
          '27205',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('edit_meta_tmdb_field')),
          '',
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('edit_meta_save_btn')));
        await tester.pumpAndSettle();

        expect(core.metadataOverrides, hasLength(1));
        expect(core.metadataOverrides.single.$2.clearTmdbId, isTrue);
        expect(core.metadataOverrides.single.$2.tmdbId, isNull);
      },
    );
  });
}
