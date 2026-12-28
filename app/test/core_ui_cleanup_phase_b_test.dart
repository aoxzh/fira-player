import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/library/library_folder_view.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_hero.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_series_skip_sheet.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/settings/settings_search_index.dart';
import 'package:fira_player/src/features/settings/storage_cache_card.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/theme/theme_settings.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PhaseBFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks, FiraNsfwBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<String> calls = <String>[];
  final Map<int, bool> nsfwSources = <int, bool>{};
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig();

  List<FiraSource> sources = const [
    FiraSource(
      id: 1,
      kind: 'jellyfin',
      name: 'Home Jellyfin',
      addresses: ['https://jf.lan:8096'],
      rootPath: '',
      enabled: true,
      scanMode: 'direct',
    ),
    FiraSource(
      id: 2,
      kind: 'smb',
      name: 'Synology NAS',
      addresses: ['smb://192.168.1.10/Media', 'smb://10.0.0.10/Media'],
      rootPath: 'Movies/4K',
      enabled: true,
      scanMode: 'all',
      lastScannedAt: 1735000000,
    ),
    FiraSource(
      id: 3,
      kind: 'local',
      name: 'Local SSD',
      addresses: ['/media/ssd/Movies'],
      rootPath: '',
      enabled: true,
      scanMode: 'all',
      lastScannedAt: 1735000000,
    ),
  ];

  List<FiraMediaItem> items = const [
    FiraMediaItem(
      id: 101,
      uid: 'smb://192.168.1.10/Media/Movies/Sci-Fi/Dune.Part.Two.2024.mkv',
      kind: 'movie',
      title: 'Dune: Part Two',
      year: 2024,
      rating: 8.8,
      durationMs: 9960000,
      resolutionBadge: '4K',
      hdrBadge: 'DV',
      videoCodec: 'hevc',
      positionMs: 1200000,
      isWatched: false,
      isFavorite: true,
      childCount: 0,
    ),
    FiraMediaItem(
      id: 102,
      uid: 'smb://192.168.1.10/Media/Anime/Frieren/S01',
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
      uid: '/media/ssd/Movies/BladeRunner.mkv',
      kind: 'movie',
      title: 'Blade Runner 2049',
      year: 2017,
      rating: 8.1,
      durationMs: 9840000,
      resolutionBadge: '4K',
      hdrBadge: 'HDR10',
      positionMs: 0,
      isWatched: true,
      isFavorite: false,
      childCount: 0,
    ),
  ];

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
  Future<(int, int)> scanSource(
    int sourceId, {
    bool probeHeaders = false,
  }) async {
    calls.add('scanSource:$sourceId');
    return (1, 0);
  }

  @override
  Future<(int, int)> rescanSource(
    int sourceId, {
    bool force = true,
  }) async {
    calls.add('rescanSource:$sourceId:$force');
    return (0, 1);
  }

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<FiraSourceListing> browseSavedSource(
    int sourceId, {
    String path = '',
  }) async {
    calls.add('browseSavedSource:$sourceId:$path');
    if (path.endsWith('4K') || path.isEmpty) {
      return const FiraSourceListing(
        folders: ['Sci-Fi'],
        files: [
          FiraRemoteVideoEntry(
            name: 'Interstellar.2014.4K.mkv',
            path: 'Movies/4K/Interstellar.2014.4K.mkv',
            size: 18000000000,
            mtimeMs: 1700000000,
            imported: true,
          ),
        ],
      );
    }
    return const FiraSourceListing(
      files: [
        FiraRemoteVideoEntry(
          name: 'Arrival.2016.mkv',
          path: 'Movies/4K/Sci-Fi/Arrival.2016.mkv',
          size: 9500000000,
          mtimeMs: 1700000000,
          imported: true,
        ),
      ],
    );
  }

  @override
  Future<List<FiraGenreCount>> onListGenres() async => const [
    FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 2),
    FiraGenreCount(id: 2, name: 'Animation', itemCount: 1),
  ];

  @override
  Future<List<FiraMediaItem>> onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => applyClientLibraryFilter(items, filter);

  @override
  Future<List<FiraPluginInfo>> onListPluginsForChannel(String channel) async =>
      const [
        FiraPluginInfo(
          id: 'org.fira.community.sample',
          name: 'Community Sample',
          version: '1.2.0',
          author: 'Community',
          kinds: ['source'],
          runtime: 'rule',
          enabled: true,
          capabilities: ['search'],
          domains: ['example.invalid'],
          verified: true,
          installedAt: 1000,
        ),
      ];

  @override
  Future<FiraNsfwPluginConfig> onGetNsfwPluginConfig() async => nsfwConfig;

  @override
  Future<bool> onGetSourceNsfw(int sourceId) async =>
      nsfwSources[sourceId] ?? false;

  @override
  Future<int> onSetSourceNsfw(int sourceId, bool isNsfw) async {
    nsfwSources[sourceId] = isNsfw;
    calls.add('setSourceNsfw:$sourceId:$isNsfw');
    return 1;
  }
}

Widget _wrapApp(
  Widget child, {
  required _PhaseBFakeCore core,
  GlobalKey? boundaryKey,
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: theme ?? firaDarkTheme(),
    home: child,
  );
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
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
  group('Pure unit tests: GAP-04 Folder Grouping & GAP-01 Series Skip', () {
    test('extractParentFolderPath & groupLibraryItemsByFolder group SMB/local/fallback items cleanly', () {
      const items = [
        FiraMediaItem(
          id: 1,
          uid: 'smb://192.168.1.10/Media/Movies/Sci-Fi/Dune.mkv',
          kind: 'movie',
          title: 'Dune',
          durationMs: 9000000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        FiraMediaItem(
          id: 2,
          uid: 'smb://192.168.1.10/Media/Movies/Sci-Fi/Arrival.mkv',
          kind: 'movie',
          title: 'Arrival',
          durationMs: 7000000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        FiraMediaItem(
          id: 3,
          uid: 'file:/media/Anime/Frieren/S01',
          kind: 'anime',
          title: 'Frieren',
          durationMs: 1440000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 28,
        ),
        FiraMediaItem(
          id: 4,
          uid: 'movie:opaque_id',
          kind: 'movie',
          title: 'Fallback Film',
          durationMs: 6000000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ];

      expect(extractParentFolderPath(items[0]), '/Media/Movies/Sci-Fi');
      expect(extractParentFolderPath(items[2]), '/media/Anime/Frieren');
      expect(extractParentFolderPath(items[3]), '/Movies');

      final buckets = groupLibraryItemsByFolder(items);
      expect(buckets.map((b) => b.path), [
        '/Media/Movies/Sci-Fi',
        '/Movies',
        '/media/Anime/Frieren',
      ]);
      expect(buckets.first.name, 'Sci-Fi');
      expect(buckets.first.items, hasLength(2));
    });

    test('SeriesSkipConfig serializes, parses, clamps bounds, and uses shared key format', () {
      expect(seriesSkipSettingKey(42), 'series_skip.42');

      const cfg = SeriesSkipConfig(introSec: 90, outroSec: 120, autoSkip: true);
      final encoded = cfg.toJsonString();
      final decodedMap = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decodedMap, {'introSec': 90, 'outroSec': 120, 'autoSkip': true});

      final roundTrip = SeriesSkipConfig.fromJsonString(encoded);
      expect(roundTrip.introSec, 90);
      expect(roundTrip.outroSec, 120);
      expect(roundTrip.autoSkip, isTrue);

      final clamped = SeriesSkipConfig.fromJsonString(
        '{"introSec":999,"outroSec":-10,"autoSkip":false}',
      );
      expect(clamped.introSec, kMaxIntroSkipSec);
      expect(clamped.outroSec, 0);
      expect(clamped.autoSkip, isFalse);

      final fallback = SeriesSkipConfig.fromJsonString('not-json');
      expect(fallback.introSec, 0);
      expect(fallback.outroSec, 0);
      expect(fallback.autoSkip, isTrue);
    });

    test('MediaDetailTechBadges.curateBadgeLabels caps strictly at max 5 curated badges', () {
      const detail = FiraMediaDetail(
        summary: FiraMediaItem(
          id: 1,
          uid: 'm:1',
          kind: 'movie',
          title: 'Dune',
          durationMs: 9000000,
          resolutionBadge: '4K',
          hdrBadge: 'DV',
          videoCodec: 'hevc',
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        container: 'mkv',
        fileSize: 25000000000,
        streams: [
          FiraMediaStream(
            index: 0,
            kind: 'audio',
            codec: 'truehd',
            title: 'TrueHD Atmos 7.1',
            channels: 8,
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
          FiraMediaStream(
            index: 2,
            kind: 'subtitle',
            codec: 'pgs',
            isDefault: false,
            isForced: false,
            isExternal: false,
          ),
        ],
      );
      final labels = MediaDetailTechBadges.curateBadgeLabels(detail);
      expect(labels.length, 5);
      expect(labels, ['4K', 'DV', 'HEVC', 'ATMOS', 'TRUEHD']);
      expect(labels, isNot(contains('MKV')));
    });
  });

  group('Phase B Track 2 Widget Verification & AFTER Screenshots', () {
    testWidgets('SourcesPage decluttered header, Add Source sheet, card overflow NSFW toggle, and zero overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _PhaseBFakeCore()
        ..nsfwConfig = const FiraNsfwPluginConfig(enabled: true);
      final shotKey = GlobalKey();

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(body: SourcesPage()),
          core: core,
          boundaryKey: shotKey,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _maybeSaveShot(tester, shotKey, 'after_sources_desktop.png');

      // Chaotic old add-source panel is gone; clean header actions exist
      expect(find.byKey(const Key('sources_add_panel')), findsNothing);
      expect(find.byKey(const Key('sources_add_source_btn')), findsOneWidget);
      expect(find.byKey(const Key('sources_scan_all_btn')), findsOneWidget);
      expect(find.byKey(const Key('sources_more_menu_btn')), findsOneWidget);

      // Open Add Media Source sheet -> grouped sections present
      await tester.tap(find.byKey(const Key('sources_add_source_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sources_add_sheet')), findsOneWidget);
      expect(find.text('Media Servers'), findsOneWidget);
      expect(find.text('NAS & Network Protocols'), findsOneWidget);
      expect(find.text('Local Storage'), findsOneWidget);
      expect(find.text('Quick Tools'), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('sources_add_sheet')))).pop();
      await tester.pumpAndSettle();

      // Card ••• menu exposes Re-scan Source & NSFW Toggle when official NSFW plugin is ON
      await tester.tap(find.byKey(const Key('source_more_menu_2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('source_rescan_2')), findsOneWidget);
      expect(find.byKey(const Key('source_nsfw_toggle_2')), findsOneWidget);
      await tester.tap(find.byKey(const Key('source_nsfw_toggle_2')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('setSourceNsfw:2:true'));

      // Header ••• menu exposes Force Rescan All
      await tester.tap(find.byKey(const Key('sources_more_menu_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sources_menu_force_rescan_all')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sources_menu_force_rescan_all')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('rescanSource:2:true'));
      expect(core.calls, contains('rescanSource:3:true'));
      expect(core.calls, isNot(contains('scanSource:2')));
      expect(core.calls, isNot(contains('scanSource:3')));
    });

    testWidgets('LibraryPage 2-row declutter + GAP-04 Folder View browsing (indexed & live source)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _PhaseBFakeCore();
      final shotKey = GlobalKey();

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(body: LibraryPage(onOpenSources: () {})),
          core: core,
          boundaryKey: shotKey,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _maybeSaveShot(tester, shotKey, 'after_library_desktop.png');

      // Desktop 8-button wide strip is gone; unified overflow & Filters sheet button exist
      expect(find.byKey(const Key('library_wide_tool_collections')), findsNothing);
      expect(find.byKey(const Key('library_tools_overflow_btn')), findsOneWidget);
      expect(find.byKey(const Key('library_filters_sheet_btn')), findsOneWidget);

      // LibraryPage ••• menu exposes Re-scan All Sources
      await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_tool_rescan_all')), findsOneWidget);
      await tester.tap(find.byKey(const Key('library_tool_rescan_all')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('scanSource:2'));

      // Switch to Folder View (GAP-04)
      await tester.tap(find.byKey(const Key('library_view_mode_folder')));
      await tester.pumpAndSettle();
      expect(core.settings[libraryViewModeSettingKey], 'folder');
      expect(find.byKey(const Key('library_folder_view')), findsOneWidget);
      expect(find.text('Media Source Folders'), findsOneWidget);
      expect(find.text('Library Folders'), findsOneWidget);
      await _maybeSaveShot(tester, shotKey, 'after_library_folder_view_desktop.png');

      // Drill into indexed folder bucket "Sci-Fi" -> shows Dune: Part Two -> Up returns
      await tester.tap(find.byKey(const Key('library_folder_bucket_Sci-Fi')));
      await tester.pumpAndSettle();
      expect(find.text('/Media/Movies/Sci-Fi'), findsOneWidget);
      expect(find.text('Dune: Part Two'), findsWidgets);

      await tester.tap(find.byKey(const Key('library_folder_up_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Media Source Folders'), findsOneWidget);

      // Drill into live NAS source "Synology NAS" via browseSavedSource
      await tester.tap(find.byKey(const Key('library_folder_source_2')));
      await tester.pumpAndSettle();
      expect(core.calls, contains('browseSavedSource:2:Movies/4K'));
      expect(find.text('Interstellar.2014.4K.mkv'), findsOneWidget);
      expect(find.text('Sci-Fi'), findsOneWidget);
    });

    testWidgets('MediaDetailPage removes duplicate favorite, caps badges at 5, and saves GAP-01 series skip JSON', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _PhaseBFakeCore();
      final shotKey = GlobalKey();
      const series = FiraMediaItem(
        id: 200,
        uid: 'series:200',
        kind: 'series',
        title: 'Frieren: Beyond Journey End',
        year: 2023,
        rating: 9.2,
        overview: 'An elf mage journeys after the defeat of the Demon King.',
        durationMs: 1440000,
        resolutionBadge: '4K',
        hdrBadge: 'DV',
        videoCodec: 'hevc',
        positionMs: 360000,
        isWatched: false,
        isFavorite: false,
        childCount: 2,
      );
      const detail = FiraMediaDetail(
        summary: series,
        container: 'mkv',
        fileSize: 24800000000,
        episodes: [
          FiraMediaItem(
            id: 201,
            uid: 'ep:201',
            kind: 'episode',
            parentId: 200,
            seasonNo: 1,
            episodeNo: 1,
            title: 'The Journey End',
            durationMs: 1440000,
            positionMs: 360000,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          ),
        ],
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
            title: 'TrueHD Atmos 7.1',
            language: 'jpn',
            channels: 8,
            isDefault: true,
            isForced: false,
            isExternal: false,
          ),
          FiraMediaStream(
            index: 2,
            kind: 'subtitle',
            codec: 'ass',
            language: 'zho',
            isDefault: true,
            isForced: false,
            isExternal: false,
          ),
          FiraMediaStream(
            index: 3,
            kind: 'subtitle',
            codec: 'pgs',
            language: 'eng',
            isDefault: false,
            isForced: false,
            isExternal: false,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapApp(
          const MediaDetailPage(initialItem: series, initialDetail: detail),
          core: core,
          boundaryKey: shotKey,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _maybeSaveShot(tester, shotKey, 'after_media_detail_desktop.png');

      // Favorite icon appears ONLY ONCE (no duplicate top-right favorite button)
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);

      // Tech badges capped strictly at 5 while container/filesize live in metadata line
      final badgeWrap = tester.widget<Wrap>(
        find.byKey(const Key('detail_tech_badges')),
      );
      expect(badgeWrap.children.length, lessThanOrEqualTo(5));
      expect(find.text('MKV'), findsOneWidget);
      expect(find.text('23.1 GB'), findsOneWidget);

      // Uniform 40dp action bar heights
      final playH = tester.getSize(find.byKey(const Key('detail_primary_play_cta'))).height;
      final favH = tester.getSize(find.byKey(const Key('detail_favorite_btn'))).height;
      final watchH = tester.getSize(find.byKey(const Key('detail_watched_btn'))).height;
      final moreH = tester.getSize(find.byKey(const Key('detail_more_actions_btn'))).height;
      expect(playH, FiraSizes.buttonHeight);
      expect(favH, FiraSizes.buttonHeight);
      expect(watchH, FiraSizes.buttonHeight);
      expect(moreH, FiraSizes.buttonHeight);

      // Open series ••• -> Intro & Outro Skip sheet -> configure & persist JSON
      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail_menu_series_skip')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('series_skip_config_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('series_skip_intro_preset_90')));
      await tester.tap(find.byKey(const Key('series_skip_outro_preset_60')));
      await tester.tap(find.byKey(const Key('series_skip_auto_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('series_skip_save_btn')));
      await tester.pumpAndSettle();

      expect(
        core.settings['series_skip.200'],
        '{"introSec":90,"outroSec":60,"autoSkip":false}',
      );
    });

    testWidgets('PluginsPage uses FiraPageHeader (no AppBar) and strips redundant ON/OFF badges', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _PhaseBFakeCore();
      final shotKey = GlobalKey();

      await tester.pumpWidget(
        _wrapApp(
          const PluginsPage(),
          core: core,
          boundaryKey: shotKey,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _maybeSaveShot(tester, shotKey, 'after_plugins_desktop.png');

      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(FiraPageHeader), findsOneWidget);
      // Redundant ON/OFF & Official status badges next to Switches are gone
      expect(find.text('OFF'), findsNothing);
      expect(find.text('ON'), findsNothing);
      expect(find.text('Official'), findsNothing);
      expect(find.text('18+'), findsOneWidget);
    });

    testWidgets('Settings GAP-06 Storage & Cache card is searchable and clears cache with confirmation', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final q in const ['cache', 'storage', 'reset', '缓存', '存储', '清除']) {
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.storageCache,
            query: q,
          ),
          isTrue,
        );
      }

      final core = _PhaseBFakeCore();
      await tester.pumpWidget(
        _wrapApp(const Scaffold(body: SettingsPage()), core: core),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('settings_quick_search_field')),
        'cache',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_storage_cache_card')), findsOneWidget);

      // Direct widget test with deterministic cache stats + clear/purge/reset hooks
      var cleared = false;
      var orphansPurged = false;
      var dataReset = false;
      final shotKey = GlobalKey();
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: StorageCacheSettingsCard(
                loadCacheStats: () async => const FiraCacheStats(
                  imageMemoryBytes: 12 * 1024 * 1024,
                  diskCacheBytes: 30 * 1024 * 1024,
                  diskFileCount: 84,
                ),
                clearCache: () async {
                  cleared = true;
                  return 42 * 1024 * 1024;
                },
                onPurgeOrphans: () async {
                  orphansPurged = true;
                  return 3;
                },
                onResetAllAppData: () async {
                  dataReset = true;
                },
              ),
            ),
          ),
          core: core,
          boundaryKey: shotKey,
        ),
      );
      await tester.pumpAndSettle();
      await _maybeSaveShot(tester, shotKey, 'after_settings_storage_cache.png');

      expect(find.text('42.0 MB'), findsOneWidget);

      // Select 5 GB quota -> persisted
      await tester.tap(find.byKey(const Key('settings_cache_quota_5gb')));
      await tester.pumpAndSettle();
      expect(core.settings[kPlaybackCacheMaxGbKey], '5');

      // Row 1: Clear Cache -> confirmation dialog -> clears + updates badge to 0 B
      await tester.tap(find.byKey(const Key('settings_clear_cache_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_clear_cache_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_clear_cache_confirm_btn')));
      await tester.pumpAndSettle();

      expect(cleared, isTrue);
      expect(find.text('0 B'), findsWidgets);
      expect(find.byType(SnackBar), findsOneWidget);
      ScaffoldMessenger.of(
        tester.element(find.byKey(const Key('settings_storage_cache_card'))),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Row 2: Clean Orphaned Library Items
      await tester.tap(find.byKey(const Key('settings_purge_orphans_btn')));
      await tester.pumpAndSettle();
      expect(orphansPurged, isTrue);
      expect(find.textContaining('3 orphaned'), findsOneWidget);
      ScaffoldMessenger.of(
        tester.element(find.byKey(const Key('settings_storage_cache_card'))),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Row 3: Clear All App Data (2-step danger confirmation with mandatory checkbox)
      await tester.tap(find.byKey(const Key('settings_reset_all_data_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_reset_data_step1_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('settings_reset_data_step1_continue_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_reset_data_step2_dialog')), findsOneWidget);
      final resetConfirmFinder = find.byKey(
        const Key('settings_reset_data_confirm_btn'),
      );
      expect(tester.widget<FilledButton>(resetConfirmFinder).onPressed, isNull);

      await tester.tap(find.byKey(const Key('settings_reset_data_confirm_checkbox')));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(resetConfirmFinder).onPressed, isNotNull);

      await tester.tap(resetConfirmFinder);
      await tester.pumpAndSettle();
      expect(dataReset, isTrue);
      expect(find.textContaining('All app data cleared'), findsOneWidget);
    });

    testWidgets('default Clear All App Data wipes local Dart data dirs and resets theme/vault/plugin providers', (
      tester,
    ) async {
      final tmp = Directory.systemTemp.createTempSync('fira_reset_data_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      for (final dirName in const ['fira_kazumi', 'fira_nsfw_online', 'fira_iptv', 'iptv']) {
        final d = Directory('${tmp.path}${Platform.pathSeparator}$dirName')
          ..createSync(recursive: true);
        File('${d.path}${Platform.pathSeparator}data.json').writeAsStringSync('{}');
      }
      final commFile = File('${tmp.path}${Platform.pathSeparator}fira_community_sources.json')
        ..writeAsStringSync('[]');

      final core = _PhaseBFakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      // Mutate state before reset
      container.read(themeModeProvider.notifier).set(ThemeMode.light);
      container.read(oledBlackProvider.notifier).set(true);
      container.read(nsfwVaultUnlockedProvider.notifier).unlock();
      await container.read(officialOnlineAnimePluginProvider.notifier).setEnabled(true);
      await container.read(officialIptvPluginProvider.notifier).setEnabled(true);
      core.settings.clear();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: firaDarkTheme(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: StorageCacheSettingsCard(
                  loadCacheStats: () async => const FiraCacheStats(),
                  clearCache: () async => 0,
                  appSupportDirOverride: tmp,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings_reset_all_data_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_reset_data_step1_continue_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_reset_data_confirm_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_reset_data_confirm_btn')));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(core.settings[kResetAllDataCmdKey], '1');
      for (final dirName in const ['fira_kazumi', 'fira_nsfw_online', 'fira_iptv', 'iptv']) {
        expect(Directory('${tmp.path}${Platform.pathSeparator}$dirName').existsSync(), isFalse);
      }
      expect(commFile.existsSync(), isFalse);
      expect(container.read(nsfwVaultUnlockedProvider), isFalse);
      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(container.read(oledBlackProvider), isFalse);
      expect(container.read(officialOnlineAnimePluginProvider), isFalse);
      expect(container.read(officialIptvPluginProvider), isFalse);
    });
  });
}
