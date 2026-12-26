import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/features/sources/direct_item_detail_page.dart';
import 'package:fira_player/src/features/sources/direct_server_browser_page.dart';
import 'package:fira_player/src/features/sources/server_source_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DirectModeFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final List<String> calls = [];
  List<FiraSource> sources = [];
  final Map<int, String> scanModes = {};
  int nextSourceId = 200;

  bool failBrowseOnce = false;
  bool failWatched = false;
  bool failFavorite = false;

  List<FiraDirectLibraryView> libraries = const [
    FiraDirectLibraryView(
      sourceId: 1,
      libraryId: 'lib_movies',
      name: 'Movies 4K',
      collectionType: 'movies',
      itemCount: 420,
    ),
    FiraDirectLibraryView(
      sourceId: 1,
      libraryId: 'lib_tv',
      name: 'TV Shows',
      collectionType: 'tvshows',
      itemCount: 85,
    ),
    FiraDirectLibraryView(
      sourceId: 1,
      libraryId: 'lib_boxsets',
      name: 'Collections',
      collectionType: 'boxsets',
      itemCount: 18,
    ),
  ];

  FiraDirectHomeSections homeSections = const FiraDirectHomeSections(
    continueWatching: [
      FiraDirectMediaItem(
        sourceId: 1,
        remoteId: 'mov_dune',
        kind: 'movie',
        title: 'Dune: Part Two',
        year: 2024,
        rating: 8.8,
        runtimeMs: 9960000,
        positionMs: 3600000,
        resolutionBadge: '4K',
        hdrBadge: 'DV',
      ),
    ],
    nextUp: [
      FiraDirectMediaItem(
        sourceId: 1,
        remoteId: 'ep_sev_s02e01',
        kind: 'episode',
        title: 'Hello, Ms. Cobel',
        seriesId: 'ser_sev',
        seriesName: 'Severance',
        seasonNo: 2,
        episodeNo: 1,
        runtimeMs: 3300000,
      ),
    ],
    recentlyAdded: [
      FiraDirectMediaItem(
        sourceId: 1,
        remoteId: 'mov_blade',
        kind: 'movie',
        title: 'Blade Runner 2049',
        year: 2017,
        rating: 8.1,
        runtimeMs: 9840000,
        resolutionBadge: '4K',
      ),
    ],
  );

  int detailFetchCount = 0;
  FiraDirectItemDetail itemDetail = const FiraDirectItemDetail(
    sourceId: 1,
    remoteId: 'mov_dune',
    kind: 'movie',
    title: 'Dune: Part Two',
    originalTitle: 'Dune: Part Two',
    year: 2024,
    overview:
        'Paul Atreides unites with Chani and the Fremen while seeking revenge against the conspirators who destroyed his family.',
    rating: 8.8,
    genres: ['Sci-Fi', 'Adventure'],
    runtimeMs: 9960000,
    positionMs: 1800000,
    isWatched: false,
    isFavorite: false,
    container: 'mkv',
    fileSize: 64 * 1024 * 1024 * 1024,
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    streams: [
      FiraMediaStream(
        index: 0,
        kind: 'video',
        codec: 'hevc',
        title: '4K Dolby Vision',
        language: 'und',
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
      FiraMediaStream(
        index: 1,
        kind: 'audio',
        codec: 'truehd',
        title: 'English Atmos',
        language: 'eng',
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
    ],
    castAndCrew: [
      FiraDirectPerson(
        name: 'Timothée Chalamet',
        role: 'Paul Atreides',
        kind: 'actor',
      ),
      FiraDirectPerson(
        name: 'Zendaya',
        role: 'Chani',
        kind: 'actor',
      ),
    ],
    chapters: [
      FiraDirectChapter(title: 'Arrakis', startMs: 0, endMs: 600000),
    ],
    segments: [
      FiraDirectIntroSegment(
        kind: 'intro',
        startMs: 10000,
        endMs: 90000,
        source: 'jellyfin',
      ),
    ],
  );

  FiraDirectItemDetail seriesDetail = const FiraDirectItemDetail(
    sourceId: 1,
    remoteId: 'ser_sev',
    kind: 'series',
    title: 'Severance',
    year: 2022,
    overview: 'Mark leads a team of office workers whose memories are split.',
    rating: 8.7,
    genres: ['Thriller', 'Sci-Fi'],
    seasons: [
      FiraDirectSeason(
        remoteId: 'sea_1',
        title: 'Season 1',
        seasonNo: 1,
        episodeCount: 2,
        episodes: [
          FiraDirectMediaItem(
            sourceId: 1,
            remoteId: 'ep_s1e1',
            kind: 'episode',
            title: 'Good News About Hell',
            seasonNo: 1,
            episodeNo: 1,
            runtimeMs: 3420000,
            isWatched: true,
          ),
          FiraDirectMediaItem(
            sourceId: 1,
            remoteId: 'ep_s1e2',
            kind: 'episode',
            title: 'Half Loop',
            seasonNo: 1,
            episodeNo: 2,
            runtimeMs: 3300000,
            positionMs: 600000,
          ),
        ],
      ),
      FiraDirectSeason(
        remoteId: 'sea_2',
        title: 'Season 2',
        seasonNo: 2,
        episodeCount: 1,
        episodes: [
          FiraDirectMediaItem(
            sourceId: 1,
            remoteId: 'ep_s2e1',
            kind: 'episode',
            title: 'Hello, Ms. Cobel',
            seasonNo: 2,
            episodeNo: 1,
            runtimeMs: 3360000,
          ),
        ],
      ),
    ],
  );

  @override
  bool get nativeAvailable => true;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraSource>> listSources() async => [
    for (final s in sources)
      FiraSource(
        id: s.id,
        kind: s.kind,
        name: s.name,
        addresses: s.addresses,
        rootPath: s.rootPath,
        username: s.username,
        credentialRef: s.credentialRef,
        enabled: s.enabled,
        scanMode: scanModes[s.id] ?? s.scanMode,
        lastScannedAt: s.lastScannedAt,
        lastScanError: s.lastScanError,
      ),
  ];

  @override
  Future<String> loginServer({
    required String kind,
    required String address,
    required String username,
    required String password,
    bool allowInsecureTls = false,
  }) async {
    calls.add('loginServer:$kind:$address');
    return 'cred_ref_direct';
  }

  @override
  Future<int?> addSource({
    required String kind,
    required String name,
    required String address,
    List<String> extraAddresses = const [],
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    final id = nextSourceId++;
    calls.add('addSource:$id:$kind:$name');
    sources = [
      ...sources,
      FiraSource(
        id: id,
        kind: kind,
        name: name,
        addresses: [address, ...extraAddresses],
        rootPath: rootPath,
        username: username,
        credentialRef: credentialRef,
        enabled: true,
      ),
    ];
    return id;
  }

  @override
  Future<void> updateSource({
    required int sourceId,
    required String kind,
    required String name,
    required List<String> addresses,
    String rootPath = '',
    String? username,
    String? newPassword,
    String? existingCredentialRef,
    bool clearPassword = false,
    bool enabled = true,
    bool? allowInsecureTls,
  }) async {
    calls.add('updateSource:$sourceId:$name');
  }

  @override
  Future<(int, int)> scanSource(int sourceId, {bool probeHeaders = false}) async {
    calls.add('scanSource:$sourceId');
    return (0, 0);
  }

  @override
  Future<void>? onSetSourceScanMode(int sourceId, String scanMode) async {
    calls.add('setSourceScanMode:$sourceId:$scanMode');
    scanModes[sourceId] = scanMode;
  }

  @override
  Future<List<FiraDirectLibraryView>>? onDirectListLibraries(
    int sourceId,
  ) async {
    calls.add('directListLibraries:$sourceId');
    return libraries;
  }

  @override
  Future<FiraDirectHomeSections>? onDirectGetHomeSections(
    int sourceId, {
    int? limit,
  }) async {
    calls.add('directGetHomeSections:$sourceId');
    return homeSections;
  }

  @override
  Future<FiraDirectBrowsePage>? onDirectBrowseItems(
    int sourceId, {
    String? libraryId,
    String? parentId,
    String? searchTerm,
    String? sortBy,
    String? filter,
    int? limit,
    int? offset,
  }) async {
    calls.add(
      'directBrowseItems:$sourceId:lib=${libraryId ?? ""}:q=${searchTerm ?? ""}:sort=${sortBy ?? ""}:filter=${filter ?? ""}:offset=${offset ?? 0}',
    );
    if (failBrowseOnce) {
      failBrowseOnce = false;
      throw Exception('503 Server Busy');
    }
    if (searchTerm != null && searchTerm.isNotEmpty) {
      return FiraDirectBrowsePage(
        items: [
          FiraDirectMediaItem(
            sourceId: sourceId,
            remoteId: 'search_hit_1',
            kind: 'movie',
            title: 'Search Hit: $searchTerm',
            year: 2025,
            rating: 9.1,
            resolutionBadge: '4K',
          ),
        ],
        totalCount: 1,
        offset: offset ?? 0,
        limit: limit ?? 60,
        hasMore: false,
      );
    }
    final off = offset ?? 0;
    if (off == 0) {
      return const FiraDirectBrowsePage(
        items: [
          FiraDirectMediaItem(
            sourceId: 1,
            remoteId: 'mov_1',
            kind: 'movie',
            title: 'Interstellar',
            year: 2014,
            rating: 8.7,
            resolutionBadge: '4K',
            hdrBadge: 'HDR10',
          ),
          FiraDirectMediaItem(
            sourceId: 1,
            remoteId: 'mov_2',
            kind: 'movie',
            title: 'Arrival',
            year: 2016,
            rating: 7.9,
            resolutionBadge: '1080p',
          ),
        ],
        totalCount: 65,
        offset: 0,
        limit: 60,
        hasMore: true,
      );
    }
    return const FiraDirectBrowsePage(
      items: [
        FiraDirectMediaItem(
          sourceId: 1,
          remoteId: 'mov_61',
          kind: 'movie',
          title: 'Ex Machina',
          year: 2014,
          rating: 7.7,
          resolutionBadge: '4K',
        ),
      ],
      totalCount: 65,
      offset: 60,
      limit: 60,
      hasMore: false,
    );
  }

  @override
  Future<FiraDirectItemDetail>? onDirectGetItemDetail(
    int sourceId,
    String remoteId,
  ) async {
    detailFetchCount++;
    calls.add('directGetItemDetail:$sourceId:$remoteId');
    if (remoteId == 'ser_sev') return seriesDetail;
    return itemDetail;
  }

  @override
  Future<FiraDirectPlaybackSession>? onDirectResolvePlayback(
    int sourceId,
    String remoteId,
  ) async {
    calls.add('directResolvePlayback:$sourceId:$remoteId');
    return FiraDirectPlaybackSession(
      sourceId: sourceId,
      remoteId: remoteId,
      itemUid: 'direct:$sourceId:$remoteId',
      title: remoteId == 'ep_s1e2' ? 'Half Loop' : 'Dune: Part Two',
      uri: 'http://127.0.0.1:49152/direct/stream/token123',
      viaProxy: true,
      container: 'mkv',
      sizeBytes: 1024 * 1024 * 1024,
      resumePositionMs: 1800000,
      durationMs: 9960000,
    );
  }

  @override
  Future<void>? onDirectSetWatched(
    int sourceId,
    String remoteId, {
    required bool watched,
  }) async {
    calls.add('directSetWatched:$sourceId:$remoteId:$watched');
    if (failWatched) {
      throw Exception('Server rejected watched toggle');
    }
  }

  @override
  Future<void>? onDirectSetFavorite(
    int sourceId,
    String remoteId, {
    required bool favorite,
  }) async {
    calls.add('directSetFavorite:$sourceId:$remoteId:$favorite');
    if (failFavorite) {
      throw Exception('Server rejected favorite toggle');
    }
  }
}

Widget _wrapApp(
  Widget home, {
  required _DirectModeFakeCore core,
  Size? mediaSize,
  List<DisplayFeature> displayFeatures = const [],
}) {
  Widget app = ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      firaCoreStatusProvider.overrideWith((ref) async => (true, null)),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      theme: firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: home,
    ),
  );
  if (mediaSize != null || displayFeatures.isNotEmpty) {
    app = MediaQuery(
      data: MediaQueryData(
        size: mediaSize ?? const Size(1100, 800),
        displayFeatures: displayFeatures,
      ),
      child: app,
    );
  }
  return app;
}

const _jellyfinDirectSource = FiraSource(
  id: 1,
  kind: 'jellyfin',
  name: 'Cinema Jellyfin',
  addresses: ['http://192.168.1.20:8096'],
  rootPath: '',
  username: 'alice',
  credentialRef: 'cred_1',
  enabled: true,
  scanMode: 'direct',
);

const _plexLibrarySource = FiraSource(
  id: 2,
  kind: 'plex',
  name: 'Living Room Plex',
  addresses: ['http://192.168.1.30:32400'],
  rootPath: '',
  credentialRef: 'cred_2',
  enabled: true,
  scanMode: 'all',
);

const _smbSource = FiraSource(
  id: 3,
  kind: 'smb',
  name: 'NAS Movies',
  addresses: ['smb://192.168.1.50/Movies'],
  rootPath: '',
  enabled: true,
  scanMode: 'all',
);

void main() {
  group('1. ServerSourceDialog Direct Mode Toggle', () {
    testWidgets(
      'enabling Direct Mode sets scanMode=direct and notifies callback to skip scan',
      (tester) async {
        final core = _DirectModeFakeCore();
        bool? reportedDirectMode;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showServerSourceDialog(
                    ctx,
                    onDirectModeChanged: (v) => reportedDirectMode = v,
                  ),
                  child: const Text('Open Server Dialog'),
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Server Dialog'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('server_direct_mode_switch')), findsOneWidget);
        expect(find.text('Direct Mode (Zero-Index)'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('server_primary_address')),
          'http://192.168.1.20:8096',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Username'),
          'alice',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Password'),
          'secret',
        );

        final toggle = find.byKey(const Key('server_direct_mode_switch'));
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        expect(find.text('Add & Browse'), findsOneWidget);
        await tester.tap(find.text('Add & Browse'));
        await tester.pumpAndSettle();

        expect(reportedDirectMode, isTrue);
        expect(
          core.calls.any(
            (c) => c.startsWith('setSourceScanMode:') && c.endsWith(':direct'),
          ),
          isTrue,
        );
      },
    );

    testWidgets('editing a Direct Mode server initializes switch ON and can switch back to all', (
      tester,
    ) async {
      final core = _DirectModeFakeCore();
      bool? reportedDirectMode;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showServerSourceDialog(
                  ctx,
                  existing: _jellyfinDirectSource,
                  onDirectModeChanged: (v) => reportedDirectMode = v,
                ),
                child: const Text('Edit Direct Server'),
              ),
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit Direct Server'));
      await tester.pumpAndSettle();

      final sw = tester.widget<SwitchListTile>(
        find.byKey(const Key('server_direct_mode_switch')),
      );
      expect(sw.value, isTrue);

      await tester.ensureVisible(
        find.byKey(const Key('server_direct_mode_switch')),
      );
      await tester.tap(find.byKey(const Key('server_direct_mode_switch')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(reportedDirectMode, isFalse);
      expect(core.calls, contains('setSourceScanMode:1:all'));
    });
  });

  group('2. SourcesPage Direct Mode Entry & Tablet/Foldable 2-Pane Layout', () {
    testWidgets(
      'displays Direct Mode badge, Browse Direct button on media servers, and 2-pane layout on expanded tablet',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _DirectModeFakeCore()
          ..sources = const [
            _jellyfinDirectSource,
            _plexLibrarySource,
            _smbSource,
          ];

        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: SourcesPage()), core: core),
        );
        await tester.pumpAndSettle();

        // 2-pane active on expanded width
        expect(find.byKey(const Key('sources_two_pane')), findsOneWidget);
        expect(find.byKey(const Key('sources_left_pane')), findsOneWidget);
        expect(find.byKey(const Key('sources_right_pane')), findsOneWidget);

        // Direct Mode status + Browse Direct on BOTH Jellyfin (direct) & Plex (library), but NOT SMB
        expect(find.textContaining('Direct'), findsWidgets);
        expect(find.byKey(const Key('source_browse_direct_1')), findsOneWidget);
        expect(find.byKey(const Key('source_browse_direct_2')), findsOneWidget);
        expect(find.byKey(const Key('source_browse_direct_3')), findsNothing);

        // Speed test & scan mode live cleanly inside each source's ••• overflow menu
        await tester.tap(find.byKey(const Key('source_more_menu_1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('source_speed_test_1')), findsOneWidget);
        expect(find.byKey(const Key('source_scan_mode_1')), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const Key('source_scan_mode_1')))).pop();
        await tester.pumpAndSettle();

        // Switching Plex scan mode to 'direct' via overflow -> scan mode dialog
        await tester.tap(find.byKey(const Key('source_more_menu_2')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('source_scan_mode_2')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('source_scan_mode_opt_2_direct')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('setSourceScanMode:2:direct'));

        // Tapping Browse Direct opens DirectServerBrowserPage
        await tester.tap(find.byKey(const Key('source_browse_direct_1')));
        await tester.pumpAndSettle();
        expect(find.byType(DirectServerBrowserPage), findsOneWidget);
        expect(find.text('Continue Watching'), findsOneWidget);
      },
    );

    testWidgets(
      'activates 2-pane layout on vertical-hinge foldable and 2-column grid on wide desktop',
      (tester) async {
        final core = _DirectModeFakeCore()
          ..sources = const [_jellyfinDirectSource, _plexLibrarySource];

        // Foldable book posture at 780x840 (< 840dp, vertical hinge forces 2-pane)
        tester.view.physicalSize = const Size(780, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(body: SourcesPage()),
            core: core,
            mediaSize: const Size(780, 840),
            displayFeatures: const [
              DisplayFeature(
                bounds: Rect.fromLTWH(380, 0, 20, 840),
                type: DisplayFeatureType.hinge,
                state: DisplayFeatureState.postureHalfOpened,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sources_left_pane')), findsOneWidget);
        expect(find.byKey(const Key('sources_right_pane')), findsOneWidget);

        // Wide desktop renders 2-column responsive grid inside right pane
        tester.view.physicalSize = const Size(1500, 900);
        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: SourcesPage()), core: core),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sources_responsive_grid')), findsOneWidget);
      },
    );
  });

  group('3. DirectServerBrowserPage Hubs, Libraries, Search & Pagination', () {
    testWidgets(
      'renders Home shelves, switches library tabs, filters/sorts, paginates, searches, and recovers from errors',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _DirectModeFakeCore();
        await tester.pumpWidget(
          _wrapApp(
            const DirectServerBrowserPage(source: _jellyfinDirectSource),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Home shelves
        expect(find.text('Continue Watching'), findsOneWidget);
        expect(find.text('Next Up'), findsOneWidget);
        expect(find.text('Recently Added'), findsOneWidget);
        expect(find.text('Dune: Part Two'), findsOneWidget);
        expect(find.text('Hello, Ms. Cobel'), findsOneWidget);
        expect(find.text('Blade Runner 2049'), findsOneWidget);

        // Library tabs loaded dynamically
        expect(find.byKey(const Key('direct_tab_lib_lib_movies')), findsOneWidget);
        expect(find.byKey(const Key('direct_tab_lib_lib_tv')), findsOneWidget);
        expect(find.byKey(const Key('direct_tab_lib_lib_boxsets')), findsOneWidget);

        // Switch to Movies library tab -> first page + Load More button
        await tester.tap(find.byKey(const Key('direct_tab_lib_lib_movies')));
        await tester.pumpAndSettle();
        expect(find.text('Interstellar'), findsOneWidget);
        expect(find.text('Arrival'), findsOneWidget);
        expect(find.text('65 items'), findsOneWidget);

        // Pagination via Load More (offset += 60)
        final loadMore = find.byKey(const Key('direct_load_more_btn'));
        await tester.ensureVisible(loadMore);
        await tester.tap(loadMore);
        await tester.pumpAndSettle();
        expect(find.text('Ex Machina'), findsOneWidget);
        expect(
          core.calls.any(
            (c) => c.contains('lib=lib_movies') && c.contains('offset=60'),
          ),
          isTrue,
        );

        // Filter pill: Unwatched
        await tester.tap(find.byKey(const Key('direct_filter_unwatched')));
        await tester.pumpAndSettle();
        expect(
          core.calls.any((c) => c.contains('filter=unwatched')),
          isTrue,
        );

        // Sort selector: Rating
        await tester.tap(find.byKey(const Key('direct_sort_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rating').last);
        await tester.pumpAndSettle();
        expect(
          core.calls.any((c) => c.contains('sort=rating_desc')),
          isTrue,
        );

        // Error banner + Retry recovery
        core.failBrowseOnce = true;
        await tester.tap(find.byKey(const Key('direct_filter_favorites')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('direct_browser_error_banner')), findsOneWidget);
        await tester.tap(find.byKey(const Key('direct_browser_retry_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('direct_browser_error_banner')), findsNothing);
        expect(find.text('Interstellar'), findsOneWidget);

        // Debounced live server-side search
        await tester.enterText(
          find.byKey(const Key('direct_browser_search_field')),
          'Matrix',
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('Search Hit: Matrix'), findsOneWidget);
        expect(find.text('1 results'), findsOneWidget);

        // Clear search restores browse tab
        await tester.tap(find.byKey(const Key('direct_browser_search_clear_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Interstellar'), findsOneWidget);
      },
    );
  });

  group('4. DirectItemDetailPage Playback, Optimistic Toggles & 2-Pane Split', () {
    testWidgets(
      'supports optimistic watched/favorite with rollback, Resume/Start Over playback, and refreshes on return',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _DirectModeFakeCore();
        final launched = <VideoPlayerPage>[];

        await tester.pumpWidget(
          _wrapApp(
            DirectItemDetailPage(
              source: _jellyfinDirectSource,
              remoteId: 'mov_dune',
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Two-pane split active on tablet
        expect(find.byKey(const Key('direct_detail_left_pane')), findsOneWidget);
        expect(find.byKey(const Key('direct_detail_right_pane')), findsOneWidget);

        // Metadata, badges, cast rail rendered
        expect(find.text('Dune: Part Two'), findsOneWidget);
        expect(find.text('4K'), findsOneWidget);
        expect(find.text('DV'), findsOneWidget);
        expect(find.text('HEVC'), findsOneWidget);
        expect(find.text('Timothée Chalamet'), findsOneWidget);
        expect(find.byKey(const Key('direct_detail_cast_rail')), findsOneWidget);

        // Optimistic watched toggle succeeds
        await tester.tap(find.byKey(const Key('direct_detail_watched_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('directSetWatched:1:mov_dune:true'));
        expect(find.text('WATCHED'), findsOneWidget);

        // Optimistic favorite toggle rolls back on error
        core.failFavorite = true;
        await tester.tap(find.byKey(const Key('direct_detail_favorite_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('directSetFavorite:1:mov_dune:true'));
        expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);

        // Toggle watched off so Resume + Start Over appear
        await tester.tap(find.byKey(const Key('direct_detail_watched_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('direct_detail_start_over_btn')), findsOneWidget);

        final fetchesBeforePlay = core.detailFetchCount;
        await tester.tap(find.byKey(const Key('direct_detail_play_btn')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(1));
        expect(launched.first.startFromBeginning, isFalse);
        expect(
          launched.first.target.uri,
          'http://127.0.0.1:49152/direct/stream/token123',
        );
        expect(core.detailFetchCount, greaterThan(fetchesBeforePlay));

        await tester.tap(find.byKey(const Key('direct_detail_start_over_btn')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(2));
        expect(launched.last.startFromBeginning, isTrue);
      },
    );

    testWidgets(
      'renders series seasons dropdown, 16:9 episode cards, and compact phone hero cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _DirectModeFakeCore();
        final launched = <VideoPlayerPage>[];

        await tester.pumpWidget(
          _wrapApp(
            DirectItemDetailPage(
              source: _jellyfinDirectSource,
              remoteId: 'ser_sev',
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Compact mode: no two-pane left pane
        expect(find.byKey(const Key('direct_detail_left_pane')), findsNothing);
        expect(find.text('Severance'), findsOneWidget);

        // Scroll to seasons & episodes
        final seasonDropdown = find.byKey(
          const Key('direct_detail_season_dropdown'),
        );
        await tester.scrollUntilVisible(
          seasonDropdown,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Half Loop'), findsOneWidget);

        // Switch to Season 2
        await tester.tap(seasonDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Season 2').last);
        await tester.pumpAndSettle();
        expect(find.text('Hello, Ms. Cobel'), findsOneWidget);

        // Play episode directly
        await tester.tap(find.byKey(const Key('direct_episode_play_ep_s2e1')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('directResolvePlayback:1:ep_s2e1'));
        expect(launched, hasLength(1));
      },
    );
  });
}
