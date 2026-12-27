import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/settings/media_integrations_card.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/features/sources/dlna_browser_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _V023FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final List<String> calls = [];
  final Map<String, String> settings = {};
  final List<FiraLibraryFilter> recordedFilters = [];

  List<FiraGenreCount> genres = const [
    FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 4),
    FiraGenreCount(id: 2, name: 'Animation', itemCount: 3),
  ];

  List<FiraMediaItem> allItems = const [
    FiraMediaItem(
      id: 101,
      uid: 'movie:dune2',
      kind: 'movie',
      title: 'Dune: Part Two',
      year: 2024,
      rating: 8.8,
      durationMs: 9960000,
      resolutionBadge: '4K',
      hdrBadge: 'HDR10',
      positionMs: 0,
      isWatched: false,
      isFavorite: true,
      childCount: 0,
    ),
    FiraMediaItem(
      id: 102,
      uid: 'anime:frieren',
      kind: 'anime',
      title: 'Frieren: Beyond Journey End',
      year: 2023,
      rating: 9.2,
      durationMs: 1440000,
      resolutionBadge: '1080p',
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 28,
    ),
    FiraMediaItem(
      id: 103,
      uid: 'movie:blade',
      kind: 'movie',
      title: 'Blade Runner',
      year: 1982,
      rating: 8.1,
      durationMs: 7020000,
      resolutionBadge: '4K',
      positionMs: 0,
      isWatched: true,
      isFavorite: false,
      childCount: 0,
    ),
  ];

  final Map<int, List<String>> itemGenres = const {
    101: ['Sci-Fi'],
    102: ['Animation'],
    103: ['Sci-Fi'],
  };

  bool nfoExistsFirst = false;
  List<int> plannedEpisodeIds = const [202, 203, 204];
  List<FiraOfflineDownload> downloads = const [
    FiraOfflineDownload(
      itemId: 501,
      itemUid: 'movie:watched',
      title: 'Watched Film',
      container: 'mkv',
      localPath: '/offline/501.mkv',
      status: 'completed',
      bytesDone: 1024 * 1024 * 500,
      bytesTotal: 1024 * 1024 * 500,
      updatedAt: 1000,
    ),
  ];

  List<FiraPluginInfo> openSourcePlugins = [
    const FiraPluginInfo(
      id: 'org.fira.community.sample',
      name: 'Community Sample',
      version: '1.0.0',
      author: 'Community',
      kinds: ['source'],
      runtime: 'rule',
      enabled: true,
      capabilities: ['search'],
      domains: ['example.org'],
      verified: false,
      installedAt: 1000,
    ),
  ];

  int pollAttempt = 0;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    calls.add('setSetting:$key=$value');
    settings[key] = value;
  }

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 50,
  }) async => const [];

  @override
  Future<List<FiraSource>> listSources() async => const [];

  @override
  Future<FiraNetworkStatus> networkStatus() async => const FiraNetworkStatus(
    isAway: false,
    manualAway: false,
    homeSsids: '',
  );

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => downloads;

  @override
  Future<FiraOfflineStorage> offlineStorage() async => FiraOfflineStorage(
    usedBytes: downloads.fold(0, (a, b) => a + b.bytesDone),
    quotaMb: 20480,
    completedCount: downloads.length,
    activeCount: 0,
  );

  @override
  Future<FiraOfflineDownload?> offlineEnqueue(int itemId) async {
    calls.add('offlineEnqueue:$itemId');
    return FiraOfflineDownload(
      itemId: itemId,
      itemUid: 'ep:$itemId',
      title: 'Episode $itemId',
      container: 'mkv',
      localPath: '/offline/$itemId.mkv',
      status: 'queued',
      bytesDone: 0,
      bytesTotal: 0,
      updatedAt: 2000,
    );
  }

  @override
  Future<List<FiraPluginInfo>> pluginImportRule(String rawText) async {
    calls.add('pluginImportRule:${rawText.length}');
    const imported = FiraPluginInfo(
      id: 'org.fira.public_domain.archive',
      name: 'Internet Archive Public Domain',
      version: '1.0.0',
      author: 'Fira',
      kinds: ['source'],
      runtime: 'rule',
      enabled: true,
      capabilities: ['search'],
      domains: ['archive.org'],
      verified: true,
      installedAt: 2000,
    );
    openSourcePlugins = [...openSourcePlugins, imported];
    return const [imported];
  }

  // ---- FiraLibraryBridgeHooks overrides ----

  @override
  Future<List<FiraGenreCount>> onListGenres() async {
    calls.add('listGenres');
    return genres;
  }

  @override
  Future<List<FiraMediaItem>> onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async {
    calls.add('listItemsFiltered:${filter.kind}:${filter.genre ?? '*'}');
    recordedFilters.add(filter);
    var res = applyClientLibraryFilter(allItems, filter);
    if (filter.genre != null) {
      res = res
          .where((m) => (itemGenres[m.id] ?? const []).contains(filter.genre))
          .toList();
    }
    return res;
  }

  @override
  Future<FiraNfoWriteReport> onWriteNfoForItem(
    int itemId, {
    required bool overwrite,
  }) async {
    calls.add('writeNfo:$itemId:$overwrite');
    if (nfoExistsFirst && !overwrite) {
      return const FiraNfoWriteReport(
        path: '/media/Dune.nfo',
        outcome: 'skipped_existing',
      );
    }
    return const FiraNfoWriteReport(
      path: '/media/Dune.nfo',
      outcome: 'written',
    );
  }

  @override
  Future<List<int>> onPlanNextUnwatchedEpisodes(
    int seriesOrEpisodeId, {
    required int count,
  }) async {
    calls.add('planNextUnwatched:$seriesOrEpisodeId:$count');
    return plannedEpisodeIds.take(count).toList();
  }

  @override
  Future<List<int>> onAutoCleanWatchedDownloads() async {
    calls.add('autoCleanWatched');
    final ids = downloads.map((d) => d.itemId).toList();
    downloads = const [];
    return ids;
  }

  @override
  Future<FiraDlnaMediaServer> onInspectDlnaMediaServer(
    String descriptionUrl,
  ) async {
    calls.add('inspectDlna:$descriptionUrl');
    return const FiraDlnaMediaServer(
      udn: 'uuid:test-dlna-1',
      friendlyName: 'Living Room NAS DLNA',
      manufacturer: 'MiniDLNA',
      modelName: 'ReadyMedia',
      baseUrl: 'http://192.168.1.2:8200',
      contentDirectoryControlUrl:
          'http://192.168.1.2:8200/ctl/ContentDir',
    );
  }

  @override
  Future<FiraDlnaBrowsePage> onBrowseDlnaMediaServer({
    required String controlUrl,
    required String objectId,
    required int start,
    required int count,
  }) async {
    calls.add('browseDlna:$objectId');
    if (objectId == '0') {
      return const FiraDlnaBrowsePage(
        numberReturned: 1,
        totalMatches: 1,
        items: [
          FiraDlnaBrowseItem(
            objectId: 'folder_movies',
            parentId: '0',
            title: 'Movies',
            isContainer: true,
            childCount: 2,
          ),
        ],
      );
    }
    return const FiraDlnaBrowsePage(
      numberReturned: 1,
      totalMatches: 1,
      items: [
        FiraDlnaBrowseItem(
          objectId: 'vid_1',
          parentId: 'folder_movies',
          title: 'Big Buck Bunny 4K.mkv',
          isContainer: false,
          streamUrl: 'http://192.168.1.2:8200/MediaItems/1.mkv',
          mimeType: 'video/x-matroska',
          sizeBytes: 1500 * 1024 * 1024,
          width: 3840,
          height: 2160,
        ),
      ],
    );
  }

  @override
  Future<void> onSetOpensubtitlesApiKey(String? apiKey) async {
    calls.add('setOpensubtitlesApiKey:${apiKey ?? '<null>'}');
  }

  @override
  Future<void> onSetDandanplayCredentials({
    String? appId,
    String? appSecret,
  }) async {
    calls.add(
      'setDandanplayCredentials:${appId ?? '<null>'}:${appSecret ?? '<null>'}',
    );
  }

  @override
  Future<void> onSetAiTranslatorApiKey(String? apiKey) async {
    calls.add('setAiTranslatorApiKey:${apiKey ?? '<null>'}');
  }

  @override
  Future<FiraTraktDeviceCode> onTraktRequestDeviceCode() async {
    calls.add('traktRequestDeviceCode');
    return const FiraTraktDeviceCode(
      deviceCode: 'dev_code_xyz',
      userCode: 'ABCD-1234',
      verificationUrl: 'https://trakt.tv/activate',
      expiresIn: 600,
      interval: 5,
    );
  }

  @override
  Future<FiraTraktDevicePoll> onTraktPollDeviceToken(String deviceCode) async {
    calls.add('traktPollDeviceToken:$deviceCode');
    pollAttempt++;
    if (pollAttempt == 1) {
      return const FiraTraktDevicePoll(status: 'pending', authorized: false);
    }
    return const FiraTraktDevicePoll(status: 'authorized', authorized: true);
  }

  @override
  Future<void> onSetSimklCredentials({
    String? clientId,
    String? accessToken,
  }) async {
    calls.add(
      'setSimklCredentials:${clientId ?? '<null>'}:${accessToken ?? '<null>'}',
    );
  }

  @override
  Future<List<FiraPluginInfo>> onListPluginsForChannel(String channel) async {
    calls.add('listPluginsForChannel:$channel');
    if (channel == 'app_store') return const [];
    return List.of(openSourcePlugins);
  }

  @override
  Future<String> onBuiltinPublicDomainRuleJson() async {
    calls.add('builtinPublicDomainRuleJson');
    return '{"id":"org.fira.public_domain.archive","name":"Internet Archive Public Domain"}';
  }
}

Widget _wrapApp(
  Widget child, {
  required _V023FakeCore core,
  List<Override> extraOverrides = const [],
}) {
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      ...extraOverrides,
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      theme: firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: child,
    ),
  );
}

void main() {
  group('LIB-06 Library Genre, Year & Anime Tab Wiring', () {
    testWidgets('filters by Anime tab, Genre menu, and Year preset via listItemsFiltered', (
      tester,
    ) async {
      final core = _V023FakeCore();
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(body: LibraryPage(onOpenSources: () {})),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(core.calls, contains('listGenres'));
      expect(find.text('Dune: Part Two'), findsWidgets);
      expect(find.text('Frieren: Beyond Journey End'), findsWidgets);

      // Switch to dedicated Anime tab
      await tester.tap(find.text('Anime'));
      await tester.pumpAndSettle();
      expect(core.recordedFilters.last.kind, 'anime');
      expect(find.text('Frieren: Beyond Journey End'), findsWidgets);
      expect(find.text('Dune: Part Two'), findsNothing);

      // Switch back to All (LibraryTopHeader kind tab, first before CustomLibrarySwitcherBar), open Filters sheet and filter by Genre = Sci-Fi
      await tester.tap(find.text('All').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('library_filters_sheet_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sci-Fi (4)'));
      await tester.pumpAndSettle();
      expect(core.recordedFilters.last.genre, 'Sci-Fi');

      // Filter by Year = 2024 inside Filters sheet, then close sheet
      await tester.tap(find.text('2024'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(core.recordedFilters.last.yearMin, 2024);
      expect(core.recordedFilters.last.yearMax, 2024);
      expect(find.text('Dune: Part Two'), findsWidgets);
      expect(find.text('Blade Runner'), findsNothing);
      expect(find.text('Frieren: Beyond Journey End'), findsNothing);
    });
  });

  group('ENR-03 NFO Write-Back & OFF-01/02 Series Preload + Downloads Auto-Clean', () {
    testWidgets('Write NFO writes sidecar and supports overwrite prompt on existing NFO', (
      tester,
    ) async {
      final core = _V023FakeCore()..nfoExistsFirst = true;
      const movie = FiraMediaItem(
        id: 101,
        uid: 'movie:dune2',
        kind: 'movie',
        title: 'Dune: Part Two',
        year: 2024,
        durationMs: 9960000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: movie,
            initialDetail: const FiraMediaDetail(summary: movie),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      final moreBtn = find.byKey(const Key('detail_more_actions_btn'));
      expect(moreBtn, findsOneWidget);
      await tester.ensureVisible(moreBtn);
      await tester.tap(moreBtn);
      await tester.pumpAndSettle();

      final nfoBtn = find.byKey(const Key('detail_write_nfo_btn'));
      expect(nfoBtn, findsOneWidget);
      await tester.tap(nfoBtn);
      await tester.pumpAndSettle();

      expect(core.calls, contains('writeNfo:101:false'));
      expect(find.textContaining('NFO already exists'), findsOneWidget);

      await tester.tap(find.text('Overwrite'));
      await tester.pumpAndSettle();
      expect(core.calls, contains('writeNfo:101:true'));
      expect(find.textContaining('NFO written: /media/Dune.nfo'), findsOneWidget);
    });

    testWidgets('Series detail preloads next 3 unwatched episodes via planNextUnwatchedEpisodes', (
      tester,
    ) async {
      final core = _V023FakeCore();
      const series = FiraMediaItem(
        id: 200,
        uid: 'series:expanse',
        kind: 'series',
        title: 'The Expanse',
        year: 2015,
        durationMs: 0,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 4,
      );
      const episodes = [
        FiraMediaItem(
          id: 201,
          uid: 'ep:201',
          kind: 'episode',
          parentId: 200,
          seasonNo: 1,
          episodeNo: 1,
          title: 'Dulcinea',
          durationMs: 2800000,
          positionMs: 2800000,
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
          title: 'The Big Empty',
          durationMs: 2700000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: series,
            initialDetail: const FiraMediaDetail(
              summary: series,
              episodes: episodes,
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      final preloadBtn = find.byKey(const Key('preload_next_episodes_btn'));
      await tester.scrollUntilVisible(
        preloadBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(preloadBtn);
      await tester.pumpAndSettle();

      expect(core.calls, contains('planNextUnwatched:200:3'));
      expect(core.calls, contains('offlineEnqueue:202'));
      expect(core.calls, contains('offlineEnqueue:203'));
      expect(core.calls, contains('offlineEnqueue:204'));
      expect(find.textContaining('Queued 3 unwatched episodes'), findsOneWidget);
    });

    testWidgets('DownloadsPage toggles Wi-Fi-only preference and auto-cleans watched cache', (
      tester,
    ) async {
      final core = _V023FakeCore();
      await tester.pumpWidget(
        _wrapApp(const DownloadsPage(), core: core),
      );
      await tester.pumpAndSettle();

      expect(find.text('Watched Film'), findsOneWidget);

      // Toggle Wi-Fi-only switch off
      await tester.tap(find.byKey(const Key('downloads_wifi_only_switch')));
      await tester.pumpAndSettle();
      expect(core.settings[OfflineWifiOnlyNotifier.settingKey], 'false');

      // Tap Auto-clean watched
      await tester.tap(find.byKey(const Key('downloads_autoclean_btn')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('autoCleanWatched'));
      expect(find.textContaining('Cleaned 1 watched downloads'), findsOneWidget);
      expect(find.text('No offline downloads yet'), findsOneWidget);
    });
  });

  group('SRC-07 DLNA Media Server Inspect & Browse', () {
    testWidgets('SourcesPage exposes Browse DLNA and dialog inspects, drills in, and plays item', (
      tester,
    ) async {
      final core = _V023FakeCore();
      await tester.pumpWidget(
        _wrapApp(const Scaffold(body: SourcesPage()), core: core),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('sources_more_menu_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sources_dlna_browse_btn')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('sources_dlna_browse_btn')))).pop();
      await tester.pumpAndSettle();

      FiraDlnaBrowseItem? played;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: DlnaBrowserDialog(
              initialDescriptionUrl: 'http://192.168.1.2:8200/rootDesc.xml',
              onPlayItem: (item) => played = item,
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('dlna_inspect_btn')));
      await tester.pumpAndSettle();

      expect(
        core.calls,
        contains('inspectDlna:http://192.168.1.2:8200/rootDesc.xml'),
      );
      expect(core.calls, contains('browseDlna:0'));
      expect(find.text('Living Room NAS DLNA'), findsOneWidget);
      expect(find.text('Movies'), findsOneWidget);

      // Drill into Movies container
      await tester.tap(find.byKey(const Key('dlna_entry_folder_movies')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('browseDlna:folder_movies'));
      expect(find.text('Big Buck Bunny 4K.mkv'), findsOneWidget);

      // Tap playable item
      await tester.tap(find.byKey(const Key('dlna_entry_vid_1')));
      await tester.pumpAndSettle();
      expect(played?.objectId, 'vid_1');
      expect(played?.streamUrl, 'http://192.168.1.2:8200/MediaItems/1.mkv');

      // Navigate back up to root
      await tester.tap(find.byKey(const Key('dlna_nav_up_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Movies'), findsOneWidget);
    });
  });

  group('ENR-05/06/07 Media Integrations & SYN-05 Trakt Device OAuth + Simkl', () {
    testWidgets('MediaIntegrationsCard saves OpenSubtitles, DanDanPlay, and AI Translator credentials', (
      tester,
    ) async {
      final core = _V023FakeCore();
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: SingleChildScrollView(child: MediaIntegrationsCard()),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      // OpenSubtitles
      await tester.tap(find.byKey(const Key('settings_opensubtitles_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('integration_secret_input')),
        'test_os_key_5678',
      );
      await tester.tap(find.byKey(const Key('integration_secret_save_btn')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('setOpensubtitlesApiKey:test_os_key_5678'));

      // DanDanPlay
      await tester.tap(find.byKey(const Key('settings_dandanplay_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('dandanplay_appid_input')),
        'dd_app_01',
      );
      await tester.enterText(
        find.byKey(const Key('dandanplay_secret_input')),
        'dd_secret_99',
      );
      await tester.tap(find.byKey(const Key('dandanplay_save_btn')));
      await tester.pumpAndSettle();
      expect(
        core.calls,
        contains('setDandanplayCredentials:dd_app_01:dd_secret_99'),
      );

      // AI Translator
      await tester.tap(find.byKey(const Key('settings_ai_translator_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('integration_secret_input')),
        'test_ai_translator_key_1234',
      );
      await tester.tap(find.byKey(const Key('integration_secret_save_btn')));
      await tester.pumpAndSettle();
      expect(
        core.calls,
        contains('setAiTranslatorApiKey:test_ai_translator_key_1234'),
      );

      // Verify zero plaintext secret persisted in settings map
      for (final v in core.settings.values) {
        expect(v, isNot(contains('test_os_key')));
        expect(v, isNot(contains('dd_secret')));
        expect(v, isNot(contains('test_ai_translator')));
      }
      expect(find.text('CONFIGURED'), findsNWidgets(3));
    });

    testWidgets('ScrobblerSettingsCard completes Trakt Device OAuth and saves Simkl credentials', (
      tester,
    ) async {
      final core = _V023FakeCore();
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(core),
          scrobblerSettingsStoreProvider.overrideWithValue(
            const ScrobblerSettingsStore(
              memoryOnly: true,
              useNativeKeychain: false,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: const Scaffold(
              body: SingleChildScrollView(child: ScrobblerSettingsCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Request Trakt Device Code
      await tester.tap(
        find.byKey(const Key('scrobbler_trakt_device_auth_btn')),
      );
      await tester.pumpAndSettle();
      expect(core.calls, contains('traktRequestDeviceCode'));
      expect(find.text('ABCD-1234'), findsOneWidget);
      expect(find.text('https://trakt.tv/activate'), findsOneWidget);

      // First poll -> pending
      await tester.tap(find.byKey(const Key('scrobbler_trakt_poll_btn')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('traktPollDeviceToken:dev_code_xyz'));
      expect(find.textContaining('Waiting for approval'), findsOneWidget);

      // Second poll -> authorized
      await tester.tap(find.byKey(const Key('scrobbler_trakt_poll_btn')));
      await tester.pumpAndSettle();
      expect(container.read(scrobblerSettingsProvider).hasTraktAccessToken, isTrue);
      expect(find.text('OAUTH LINKED'), findsOneWidget);

      // Clear SnackBar so bottom Save button is unobstructed
      ScaffoldMessenger.of(
        tester.element(find.byType(ScrobblerSettingsCard)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Save Simkl credentials
      final simklIdField = find.byKey(const Key('scrobbler_simkl_client_id'));
      await tester.ensureVisible(simklIdField);
      await tester.enterText(simklIdField, 'simkl_client_abcd');
      final simklTokField = find.byKey(const Key('scrobbler_simkl_token'));
      await tester.ensureVisible(simklTokField);
      await tester.enterText(simklTokField, 'simkl_tok_efgh9012');
      final saveBtn = find.byKey(const Key('scrobbler_save_btn'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(
        core.calls,
        contains('setSimklCredentials:simkl_client_abcd:simkl_tok_efgh9012'),
      );
      final saved = container.read(scrobblerSettingsProvider);
      expect(saved.hasSimklClientId, isTrue);
      expect(saved.hasSimklAccessToken, isTrue);
      expect(saved.toString(), isNot(contains('simkl_tok_efgh9012')));
      expect(saved.toJson().toString(), isNot(contains('simkl_client_abcd')));
    });
  });

  group('Plugins 4.8 Channel Filter & Public Domain Example', () {
    testWidgets('switches channels and installs Internet Archive Public Domain rule', (
      tester,
    ) async {
      final core = _V023FakeCore();
      await tester.pumpWidget(
        _wrapApp(const PluginsPage(), core: core),
      );
      await tester.pumpAndSettle();

      expect(core.calls, contains('listPluginsForChannel:open_source'));
      expect(find.text('Community Sample v1.0.0'), findsOneWidget);

      // Install 1-click Internet Archive Public Domain example
      final pdBtn = find.byKey(const Key('plugins_install_pd_example_btn'));
      await tester.ensureVisible(pdBtn);
      await tester.tap(pdBtn);
      await tester.pumpAndSettle();
      expect(core.calls, contains('builtinPublicDomainRuleJson'));
      expect(
        find.text('Internet Archive Public Domain v1.0.0'),
        findsOneWidget,
      );

      // Switch to App Store channel -> third-party plugins hidden
      await tester.ensureVisible(find.text('App Store'));
      await tester.tap(find.text('App Store'));
      await tester.pumpAndSettle();
      expect(core.calls, contains('listPluginsForChannel:app_store'));
      expect(find.text('Community Sample v1.0.0'), findsNothing);
      expect(find.textContaining('App Store channel policy'), findsOneWidget);
    });
  });
}
