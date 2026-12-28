import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/media_detail_episode_card.dart';
import 'package:fira_player/src/features/library/media_detail_episodes_section.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/settings/storage_cache_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ParityFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _ParityFakeCore({
    this.localHits = const [],
    this.sources = const [],
    this.remoteHandler,
  });

  final Map<String, String> settings = {};
  List<FiraMediaItem> localHits;
  List<FiraSource> sources;
  bool throwOnListSources = false;
  Future<FiraDirectBrowsePage> Function(int sourceId, String? searchTerm)?
  remoteHandler;
  final List<String> searchCalls = [];
  final List<(int, String?)> remoteSearchCalls = [];

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraMediaItem>> searchMedia(String query, {int limit = 80}) async {
    searchCalls.add(query);
    final q = query.trim().toLowerCase();
    return localHits
        .where((m) => m.title.toLowerCase().contains(q) || q == 'fll')
        .toList(growable: false);
  }

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => const [];

  @override
  Future<int?> findPersonByName(String name) async => null;

  @override
  Future<List<FiraSource>> listSources() async {
    if (throwOnListSources) {
      throw StateError('sources db unavailable');
    }
    return sources;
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
    remoteSearchCalls.add((sourceId, searchTerm));
    if (remoteHandler != null) {
      return remoteHandler!(sourceId, searchTerm);
    }
    return const FiraDirectBrowsePage();
  }
}

Widget _wrapTestApp(
  Widget child, {
  FiraCoreService? core,
  UiProfile? uiProfile,
  Locale locale = const Locale('en'),
}) {
  Widget home = Scaffold(body: child);
  if (uiProfile != null) {
    home = UiProfileScope(profile: uiProfile, child: home);
  }
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: home,
    ),
  );
}

List<FiraMediaItem> _makeEpisodes(int count, {int watchedCount = 0}) {
  return List<FiraMediaItem>.generate(count, (i) {
    final epNo = i + 1;
    final watched = epNo <= watchedCount;
    final inProgress = !watched && epNo == watchedCount + 1 && watchedCount > 0;
    return FiraMediaItem(
      id: 1000 + epNo,
      uid: 'ep:${1000 + epNo}',
      kind: 'episode',
      seasonNo: 1,
      episodeNo: epNo,
      title: 'Episode $epNo',
      overview: 'Synopsis for episode $epNo in long-running anime.',
      durationMs: 1440000,
      positionMs: watched ? 1440000 : (inProgress ? 720000 : 0),
      isWatched: watched,
      isFavorite: false,
      childCount: 0,
      resolutionBadge: '1080p',
    );
  });
}

void main() {
  group('Task 1: Playback Cache Stats/Clear & PlaybackCacheConfig', () {
    test(
      'defaultLoadFiraCacheStats & defaultClearFiraCache include mpv, shader, and Media3 disk caches without double-counting',
      () async {
        final tempRoot = Directory.systemTemp.createTempSync('fira_cache_tmp_');
        final appCacheRoot = Directory.systemTemp.createTempSync(
          'fira_cache_app_',
        );
        addTearDown(() {
          if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
          if (appCacheRoot.existsSync()) {
            appCacheRoot.deleteSync(recursive: true);
          }
        });

        File writeCacheFile(Directory root, String folder, String name, int n) {
          final dir = Directory('${root.path}${Platform.pathSeparator}$folder')
            ..createSync(recursive: true);
          final file = File('${dir.path}${Platform.pathSeparator}$name')
            ..writeAsBytesSync(List<int>.filled(n, 7));
          return file;
        }

        writeCacheFile(tempRoot, 'fira_cache', 'poster.jpg', 1000);
        writeCacheFile(tempRoot, 'fira_mpv_cache', 'demux.bin', 4000);
        writeCacheFile(appCacheRoot, 'fira_mpv_shaders', 'vk.cache', 2500);
        writeCacheFile(appCacheRoot, 'fira_media3_cache', 'chunk.exo', 3500);

        // Non-cache sibling files and directories that must NEVER be touched.
        final keepTempFile = File(
          '${tempRoot.path}${Platform.pathSeparator}user_notes.txt',
        )..writeAsStringSync('keep-me');
        final keepSiblingDirFile = writeCacheFile(
          appCacheRoot,
          'other_plugin_data',
          'keep.dat',
          128,
        );

        final stats = await defaultLoadFiraCacheStats(
          tempDirOverride: tempRoot,
          appCacheDirOverride: appCacheRoot,
        );
        expect(stats.diskCacheBytes, 11000);
        expect(stats.diskFileCount, 4);

        // Deduplicates when tempDir and appCacheDir point to the same path.
        final dedupStats = await defaultLoadFiraCacheStats(
          tempDirOverride: tempRoot,
          appCacheDirOverride: tempRoot,
        );
        expect(dedupStats.diskCacheBytes, 5000);
        expect(dedupStats.diskFileCount, 2);

        final freed = await defaultClearFiraCache(
          tempDirOverride: tempRoot,
          appCacheDirOverride: appCacheRoot,
        );
        expect(freed, greaterThanOrEqualTo(11000));
        expect(
          Directory(
            '${tempRoot.path}${Platform.pathSeparator}fira_mpv_cache',
          ).existsSync(),
          isFalse,
        );
        expect(
          Directory(
            '${appCacheRoot.path}${Platform.pathSeparator}fira_mpv_shaders',
          ).existsSync(),
          isFalse,
        );
        expect(
          Directory(
            '${appCacheRoot.path}${Platform.pathSeparator}fira_media3_cache',
          ).existsSync(),
          isFalse,
        );
        // Non-cache siblings remain intact.
        expect(keepTempFile.existsSync(), isTrue);
        expect(keepTempFile.readAsStringSync(), 'keep-me');
        expect(keepSiblingDirFile.existsSync(), isTrue);
        expect(keepSiblingDirFile.lengthSync(), 128);

        final after = await defaultLoadFiraCacheStats(
          tempDirOverride: tempRoot,
          appCacheDirOverride: appCacheRoot,
        );
        expect(after.diskCacheBytes, 0);
        expect(after.diskFileCount, 0);
      },
    );

    test('PlaybackCacheConfig parses, defaults, loads, and saves cleanly', () async {
      // Defaults when unset
      const def = PlaybackCacheConfig();
      expect(def.enabled, isTrue);
      expect(def.maxGb, 2);
      expect(def.maxBytes, 2 * (1 << 30));
      expect(def.maxMiB, 2048);

      // Disabled reports 0 effective bytes/MiB
      final disabled = PlaybackCacheConfig.fromRaw(
        enabledRaw: 'false',
        maxGbRaw: '10',
      );
      expect(disabled.enabled, isFalse);
      expect(disabled.maxGb, 10);
      expect(disabled.maxBytes, 0);
      expect(disabled.maxMiB, 0);

      // Invalid quota falls back to default 2 GB
      final invalid = PlaybackCacheConfig.fromRaw(
        enabledRaw: 'true',
        maxGbRaw: '999',
      );
      expect(invalid.maxGb, kDefaultPlaybackCacheMaxGb);

      // Roundtrip via FiraCoreService
      final core = _ParityFakeCore();
      expect(await PlaybackCacheConfig.load(core), const PlaybackCacheConfig());
      await const PlaybackCacheConfig(enabled: true, maxGb: 5).save(core);
      expect(core.settings[kPlaybackCacheEnabledKey], 'true');
      expect(core.settings[kPlaybackCacheMaxGbKey], '5');
      expect(
        await PlaybackCacheConfig.load(core),
        const PlaybackCacheConfig(enabled: true, maxGb: 5),
      );
    });
  });

  group('Task 2: Long-Series Episode Range Grouping & Compact Grid', () {
    test('buildEpisodeRangeChunks & resolveInitialEpisodeRangeIndex', () {
      expect(buildEpisodeRangeChunks(const []), isEmpty);
      expect(resolveInitialEpisodeRangeIndex(const []), 0);
      expect(buildEpisodeRangeChunks(_makeEpisodes(36)), isEmpty);

      // Boundary: 37 episodes triggers 2 range tabs (1–30, 31–37)
      final chunks37 = buildEpisodeRangeChunks(_makeEpisodes(37));
      expect(chunks37.map((c) => c.label).toList(), ['1–30', '31–37']);
      expect(chunks37.last.episodes.length, 7);

      final eps100 = _makeEpisodes(100, watchedCount: 45);
      final chunks = buildEpisodeRangeChunks(eps100);
      expect(chunks.map((c) => c.label).toList(), [
        '1–30',
        '31–60',
        '61–90',
        '91–100',
      ]);
      expect(chunks.first.episodes.length, 30);
      expect(chunks.last.episodes.length, 10);
      // First unwatched is episode 46 -> range 31–60 (index 1)
      expect(resolveInitialEpisodeRangeIndex(chunks), 1);

      // All watched returns 0
      final allWatchedChunks = buildEpisodeRangeChunks(
        _makeEpisodes(100, watchedCount: 100),
      );
      expect(resolveInitialEpisodeRangeIndex(allWatchedChunks), 0);
    });

    testWidgets(
      '100-episode season shows range tabs, switches pages, and toggles Cards / Compact Grid with DPAD activation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        FiraMediaItem? played;
        final eps100 = _makeEpisodes(100, watchedCount: 2);

        await tester.pumpWidget(
          _wrapTestApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MediaDetailEpisodesSection(
                seasonKeys: const [1],
                groupedSeasons: {1: eps100},
                activeSeason: 1,
                onSelectSeason: (_) {},
                onPlayEpisode: (ep, _) => played = ep,
              ),
            ),
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        // Range tabs rendered for >36 episodes
        expect(find.byKey(const Key('episode_range_tabs')), findsOneWidget);
        expect(find.text('1–30'), findsOneWidget);
        expect(find.text('31–60'), findsOneWidget);
        expect(find.text('61–90'), findsOneWidget);
        expect(find.text('91–100'), findsOneWidget);

        // Lazy GridView.builder renders Cards mode by default for range 1–30
        expect(find.byKey(const Key('episode_cards_grid_view')), findsOneWidget);
        expect(find.byType(MediaDetailEpisodeCard), findsWidgets);
        expect(find.text('Episode 1'), findsOneWidget);
        expect(find.text('Episode 31'), findsNothing);

        // Switch range tab to 31–60
        await tester.tap(find.byKey(const Key('episode_range_tab_1')));
        await tester.pumpAndSettle();
        expect(find.text('Episode 31'), findsOneWidget);
        expect(find.text('Episode 1'), findsNothing);

        // Toggle to Compact Number-Grid mode
        await tester.tap(find.byKey(const Key('episode_view_mode_compact')));
        await tester.pumpAndSettle();
        expect(find.byType(MediaDetailEpisodeCard), findsNothing);
        expect(
          find.byKey(const Key('episode_compact_tile_1031')),
          findsOneWidget,
        );

        // Switch back to range 1–30 in compact mode and verify watched + progress indicators
        await tester.tap(find.byKey(const Key('episode_range_tab_0')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('episode_compact_watched_1001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('episode_compact_progress_1003')),
          findsOneWidget,
        );

        // Tap compact tile -> plays episode 3
        await tester.tap(find.byKey(const Key('episode_compact_tile_1003')));
        await tester.pumpAndSettle();
        expect(played?.episodeNo, 3);

        // DPAD Enter activation on focused compact tile
        final tileFinder = find.byKey(const Key('episode_compact_tile_1004'));
        final focusWidget = find.ancestor(
          of: tileFinder,
          matching: find.byType(Focus),
        );
        final focusNode = tester.widget<Focus>(focusWidget.first).focusNode;
        focusNode?.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(played?.episodeNo, 4);
      },
    );

    testWidgets('short season (<=36 eps) hides range tabs', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapTestApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: MediaDetailEpisodesSection(
              seasonKeys: const [1],
              groupedSeasons: {1: _makeEpisodes(12)},
              activeSeason: 1,
              onSelectSeason: (_) {},
              onPlayEpisode: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('episode_range_tabs')), findsNothing);
      expect(find.byKey(const Key('episode_cards_grid_view')), findsOneWidget);
    });
  });

  group('Task 3: TV 6×6 DPAD Keyboard & Federated Direct-Mode Search', () {
    testWidgets(
      'TV SearchPage renders 6×6 DPAD keyboard, supports key/space/backspace/clear & System IME toggle',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const frieren = FiraMediaItem(
          id: 501,
          uid: 's:501',
          kind: 'anime',
          title: '葬送的芙莉莲',
          durationMs: 1440000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 28,
        );
        final core = _ParityFakeCore(localHits: const [frieren]);

        await tester.pumpWidget(
          _wrapTestApp(
            const SearchPage(),
            core: core,
            uiProfile: UiProfile.tv,
            locale: const Locale('zh'),
          ),
        );
        await tester.pumpAndSettle();

        // Embedded 6×6 keyboard is present with 36 keys
        expect(find.byKey(const Key('tv_dpad_keyboard')), findsOneWidget);
        expect(kTvSearchKeyboardKeys.length, 36);
        expect(find.byKey(const Key('tv_key_F')), findsOneWidget);
        expect(find.byKey(const Key('tv_key_9')), findsOneWidget);

        // Type Pinyin initials F L L
        await tester.tap(find.byKey(const Key('tv_key_F')));
        await tester.tap(find.byKey(const Key('tv_key_L')));
        await tester.tap(find.byKey(const Key('tv_key_L')));
        await tester.pump(const Duration(milliseconds: 160));
        await tester.pumpAndSettle();

        final tf = tester.widget<TextField>(
          find.byKey(const Key('search_input_field')),
        );
        expect(tf.controller?.text, 'FLL');
        expect(core.searchCalls, contains('FLL'));
        expect(find.text('葬送的芙莉莲'), findsWidgets);

        // Backspace trims last character
        await tester.tap(find.byKey(const Key('tv_keyboard_backspace')));
        await tester.pump();
        expect(tf.controller?.text, 'FL');

        // Space appends space
        await tester.tap(find.byKey(const Key('tv_keyboard_space')));
        await tester.pump();
        expect(tf.controller?.text, 'FL ');

        // Clear empties input
        await tester.tap(find.byKey(const Key('tv_keyboard_clear')));
        await tester.pumpAndSettle();
        expect(tf.controller?.text, isEmpty);

        // Toggle to System IME hides 6×6 keyboard and shows return button
        await tester.tap(find.byKey(const Key('tv_keyboard_ime_toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tv_dpad_keyboard')), findsNothing);
        expect(find.byKey(const Key('tv_keyboard_dpad_toggle')), findsOneWidget);

        // Switch back to DPAD keyboard
        await tester.tap(find.byKey(const Key('tv_keyboard_dpad_toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tv_dpad_keyboard')), findsOneWidget);
      },
    );

    testWidgets(
      'non-TV SearchPage hides TV keyboard and federates Direct Mode remote server results with non-blocking loading & error fallback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const localMovie = FiraMediaItem(
          id: 11,
          uid: 'm:11',
          kind: 'movie',
          title: 'Dune Local',
          durationMs: 9000000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const directJellyfin = FiraSource(
          id: 42,
          kind: 'jellyfin',
          name: 'LivingRoom Jellyfin',
          addresses: ['http://192.168.1.5:8096'],
          rootPath: '/',
          enabled: true,
          scanMode: 'direct',
        );
        const brokenPlex = FiraSource(
          id: 43,
          kind: 'plex',
          name: 'Offline Plex',
          addresses: ['http://192.168.1.9:32400'],
          rootPath: '/',
          enabled: true,
          scanMode: 'direct',
        );
        const remoteCompleterItem = FiraDirectMediaItem(
          sourceId: 42,
          remoteId: 'jf-900',
          kind: 'movie',
          title: 'Dune Remote 4K',
          year: 2024,
          resolutionBadge: '4K',
        );

        final remoteCompleter = Completer<FiraDirectBrowsePage>();
        final core = _ParityFakeCore(
          localHits: const [localMovie],
          sources: const [directJellyfin, brokenPlex],
          remoteHandler: (sourceId, searchTerm) {
            if (sourceId == 42) return remoteCompleter.future;
            return Future<FiraDirectBrowsePage>.error('connection refused');
          },
        );

        await tester.pumpWidget(
          _wrapTestApp(
            const SearchPage(),
            core: core,
            uiProfile: UiProfile.desktop,
          ),
        );
        await tester.pumpAndSettle();

        // Desktop profile does not render TV keyboard
        expect(find.byKey(const Key('tv_dpad_keyboard')), findsNothing);

        // Submit query -> local results show immediately while remote is loading
        await tester.enterText(
          find.byKey(const Key('search_input_field')),
          'Dune',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byKey(const Key('search_section_movies')), findsOneWidget);
        expect(find.text('Dune Local'), findsWidgets);
        expect(find.byKey(const Key('search_section_remote')), findsOneWidget);
        expect(find.byKey(const Key('search_remote_loading')), findsOneWidget);

        // Complete remote search -> remote item renders, offline server degrades gracefully
        remoteCompleter.complete(
          const FiraDirectBrowsePage(
            items: [remoteCompleterItem],
            totalCount: 1,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('search_remote_loading')), findsNothing);
        expect(
          find.byKey(const Key('search_remote_server_header_42')),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('search_remote_server_header_43')),
          160,
          scrollable: find.descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          ).first,
        );
        expect(
          find.byKey(const Key('search_remote_server_header_43')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('direct_item_jf-900')), findsOneWidget);
        expect(find.text('Dune Remote 4K'), findsOneWidget);
        expect(find.textContaining('Offline Plex · Unavailable'), findsOneWidget);

        // Remote filter chip filters to Remote Servers only
        expect(find.byKey(const Key('search_chip_remote')), findsOneWidget);
        await tester.tap(find.byKey(const Key('search_chip_remote')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('search_section_movies')), findsNothing);
        expect(find.byKey(const Key('direct_item_jf-900')), findsOneWidget);
      },
    );

    testWidgets(
      'stale federated remote search results are discarded on rapid query change / clear, and listSources() errors clear spinner & stale results',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const directJellyfin = FiraSource(
          id: 42,
          kind: 'jellyfin',
          name: 'LivingRoom Jellyfin',
          addresses: ['http://192.168.1.5:8096'],
          rootPath: '/',
          enabled: true,
          scanMode: 'direct',
        );
        const alphaMovie = FiraMediaItem(
          id: 21,
          uid: 'm:21',
          kind: 'movie',
          title: 'Alpha Local',
          durationMs: 7200000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const betaMovie = FiraMediaItem(
          id: 22,
          uid: 'm:22',
          kind: 'movie',
          title: 'Beta Local',
          durationMs: 7200000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );

        final alphaCompleter = Completer<FiraDirectBrowsePage>();
        final betaCompleter = Completer<FiraDirectBrowsePage>();
        final core = _ParityFakeCore(
          localHits: const [alphaMovie, betaMovie],
          sources: const [directJellyfin],
          remoteHandler: (sourceId, searchTerm) {
            if (searchTerm == 'Alpha') return alphaCompleter.future;
            if (searchTerm == 'Beta') return betaCompleter.future;
            return Future.value(const FiraDirectBrowsePage());
          },
        );

        await tester.pumpWidget(
          _wrapTestApp(
            const SearchPage(),
            core: core,
            uiProfile: UiProfile.desktop,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Start query "Alpha" (remote pending)
        await tester.enterText(
          find.byKey(const Key('search_input_field')),
          'Alpha',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('search_remote_loading')), findsOneWidget);

        // 2. Rapidly switch to "Beta" while "Alpha" remote is still in-flight
        await tester.enterText(
          find.byKey(const Key('search_input_field')),
          'Beta',
        );
        // Complete stale "Alpha" response during the 120ms debounce window
        alphaCompleter.complete(
          const FiraDirectBrowsePage(
            items: [
              FiraDirectMediaItem(
                sourceId: 42,
                remoteId: 'stale-alpha',
                kind: 'movie',
                title: 'Stale Alpha Remote',
              ),
            ],
            totalCount: 1,
          ),
        );
        await tester.pump(const Duration(milliseconds: 160));
        await tester.pump();

        // Stale Alpha remote hit must be discarded!
        expect(find.byKey(const Key('direct_item_stale-alpha')), findsNothing);
        expect(find.text('Beta Local'), findsWidgets);

        // Complete Beta remote response -> displayed cleanly
        betaCompleter.complete(
          const FiraDirectBrowsePage(
            items: [
              FiraDirectMediaItem(
                sourceId: 42,
                remoteId: 'fresh-beta',
                kind: 'movie',
                title: 'Fresh Beta Remote',
              ),
            ],
            totalCount: 1,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('direct_item_fresh-beta')), findsOneWidget);

        // 3. Subsequent query where listSources() throws must clear spinner & stale remote hits
        core.throwOnListSources = true;
        await tester.enterText(
          find.byKey(const Key('search_input_field')),
          'Alpha',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('search_remote_loading')), findsNothing);
        expect(find.byKey(const Key('direct_item_fresh-beta')), findsNothing);
        expect(find.text('Alpha Local'), findsWidgets);
      },
    );
  });
}
