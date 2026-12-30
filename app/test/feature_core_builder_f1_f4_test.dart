// Comprehensive unit & widget test suite for feature-core-builder:
// - H1: SettingsBackupService v0.4.1-v0.4.2 keys & rollback deletion,
//       LibraryFolderView Kids Mode / rating guard, AutoSyncController Trakt
//       hydration race fix, applyClientLibraryFilter 8K/1080p/720p, profileId propagation.
// - F1: LibraryBatchController (toggle, shift-range, selectAll, invert, RPC + fallback)
//       & LibraryBatchActionBar (including Play Selected as Queue).
// - F2: BookmarksHubPage (search, kind filter, edit, delete, Markdown/JSON export, jump)
//       & MediaDetailBookmarksSection.
// - F3: ViewingStatsPage (Analytics tab heatmap/monthly/breakdowns + Watch History tab
//       search/filter/remove).
// - F4: LocalPlaylistOpener (parse M3U/XSPF/PLS, CUE/empty error toast, multi-file queue,
//       M3U8 export fallback), FiraPlaybackQueue.removeAt/appendItems, PlayerQueueDrawer
//       Queue Studio (remove, add files, save collection, export M3U8), and CollectionsPage
//       (edit manual/smart collection via updateCollection + import library smart filters).

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/bookmarks_hub_page.dart';
import 'package:fira_player/src/features/library/collections_page.dart';
import 'package:fira_player/src/features/library/library_batch_bar.dart';
import 'package:fira_player/src/features/library/library_batch_controller.dart';
import 'package:fira_player/src/features/library/library_facets.dart';
import 'package:fira_player/src/features/library/library_folder_view.dart';
import 'package:fira_player/src/features/library/library_state.dart';
import 'package:fira_player/src/features/library/media_detail_bookmarks_section.dart';
import 'package:fira_player/src/features/player/player_bookmarks_sheet.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_queue_drawer.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/features/settings/auto_sync_controller.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/features/settings/settings_backup_service.dart';
import 'package:fira_player/src/features/sources/local_playlist_opener.dart';
import 'package:fira_player/src/features/stats/viewing_stats_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DelayedScrobblerStore extends ScrobblerSettingsStore {
  _DelayedScrobblerStore(this.gate, {this.traktConnected = true})
    : super(memoryOnly: true, useNativeKeychain: false);

  final Completer<void> gate;
  final bool traktConnected;

  @override
  Future<ScrobblerSettings> load() async {
    await gate.future;
    return ScrobblerSettings(
      autoScrobble: true,
      hasTraktClientId: traktConnected,
      hasTraktAccessToken: traktConnected,
    );
  }
}

class _TestCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _TestCore({
    Map<String, String>? initialSettings,
    List<FiraSource>? sources,
    List<FiraCollectionSummary>? collections,
    FiraUserProfile? activeProfile,
    this.failSetSettingOnKey,
    this.handleBatchRpc = true,
  }) : settings = Map<String, String>.from(initialSettings ?? const {}),
       _sources = List<FiraSource>.from(sources ?? const []),
       _collections = List<FiraCollectionSummary>.from(collections ?? const []),
       activeProfile = activeProfile ?? FiraUserProfile.defaultOwner;

  final Map<String, String> settings;
  final List<String> deletedSettingKeys = [];
  final List<Map<String, dynamic>> batchCommands = [];
  final List<String> removedHistoryPayloads = [];
  final List<int> favoriteFallbackIds = [];
  int traktPlaybackSyncCalls = 0;
  final List<(int, int)> addedToCollectionPairs = [];
  final List<(int, String, String, String?)> updatedCollections = [];
  final List<FiraSource> _sources;
  final List<FiraCollectionSummary> _collections;
  FiraUserProfile activeProfile;
  String? failSetSettingOnKey;
  final bool handleBatchRpc;
  int _nextColId = 100;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async {
    const listPrefix = '__fira_query__:setting:list_prefix:';
    if (key.startsWith(listPrefix)) {
      final p = key.substring(listPrefix.length);
      final matches = settings.keys.where((k) => k.startsWith(p)).toList()
        ..sort();
      return jsonEncode(matches);
    }
    return settings[key];
  }

  @override
  Future<FiraTraktPlaybackSyncReport>? onTraktSyncPlaybackProgress({
    int? limit,
  }) async {
    traktPlaybackSyncCalls++;
    return const FiraTraktPlaybackSyncReport(
      pulled: 2,
      matched: 1,
      updated: 1,
      skipped: 0,
    );
  }

  @override
  Future<void> setSetting(String key, String value) async {
    if (failSetSettingOnKey != null && key == failSetSettingOnKey) {
      throw StateError('Simulated write failure on $key');
    }
    if (key == '__fira_cmd__:setting:delete') {
      deletedSettingKeys.add(value);
      settings.remove(value);
      return;
    }
    if (key == kFiraCmdLibraryBatchAction) {
      final decoded = jsonDecode(value) as Map<String, dynamic>;
      batchCommands.add(decoded);
      if (handleBatchRpc) {
        final reqId = decoded['req_id'] as String;
        final ids = (decoded['item_ids'] as List).cast<num>();
        settings['$kFiraCmdResultLibraryBatchPrefix$reqId'] = jsonEncode({
          'action': decoded['action'],
          'requested': ids.length,
          'succeeded': ids.length,
          'skipped': 0,
          'failed': 0,
          'errors': const <String>[],
        });
      }
      return;
    }
    if (key == kFiraCmdStatsRemoveHistory) {
      removedHistoryPayloads.add(value);
      return;
    }
    settings[key] = value;
  }

  @override
  Future<void> setFavorite(int itemId, bool favorite) async {
    if (favorite) favoriteFallbackIds.add(itemId);
  }

  @override
  Future<List<FiraSource>> listSources() async => List.of(_sources);

  @override
  Future<List<FiraPluginInfo>> pluginList() async => const [];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async =>
      List.of(_collections);

  @override
  Future<int> createCollection({
    required String name,
    String description = '',
    bool isSmart = false,
    String? smartRulesJson,
  }) async {
    final id = _nextColId++;
    _collections.add(
      FiraCollectionSummary(
        id: id,
        uid: 'col-$id',
        name: name,
        description: description,
        isSmart: isSmart,
        smartRulesJson: smartRulesJson,
        itemCount: 0,
        updatedAt: 0,
      ),
    );
    return id;
  }

  @override
  Future<void> updateCollection({
    required int id,
    required String name,
    String description = '',
    String? smartRulesJson,
  }) async {
    updatedCollections.add((id, name, description, smartRulesJson));
    final idx = _collections.indexWhere((c) => c.id == id);
    if (idx >= 0) {
      final old = _collections[idx];
      _collections[idx] = FiraCollectionSummary(
        id: old.id,
        uid: old.uid,
        name: name,
        description: description,
        isSmart: old.isSmart,
        smartRulesJson: smartRulesJson ?? old.smartRulesJson,
        itemCount: old.itemCount,
        coverPosterPath: old.coverPosterPath,
        updatedAt: old.updatedAt + 1,
      );
    }
  }

  @override
  Future<void> addToCollection({
    required int collectionId,
    required int itemId,
  }) async {
    addedToCollectionPairs.add((collectionId, itemId));
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async =>
      FiraPlaybackTarget(
        itemId: itemId,
        itemUid: 'tmdb:movie:$itemId',
        title: 'Movie $itemId',
        uri: '/videos/movie_$itemId.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 1024,
        resumePositionMs: 0,
        durationMs: 7200000,
      );

  @override
  Future<FiraSyncConfig> getSyncConfig() async => const FiraSyncConfig(
    enabled: false,
    channel: 'nas',
    deviceId: 'dev-1',
  );
}

FiraMediaItem _media(
  int id, {
  String title = 'Item',
  String kind = 'movie',
  String? resolutionBadge,
  String? hdrBadge,
  String? videoCodec,
  bool isWatched = false,
  int durationMs = 5400000,
  int positionMs = 0,
}) => FiraMediaItem(
  id: id,
  uid: 'tmdb:$kind:$id',
  kind: kind,
  title: title,
  year: 2024,
  durationMs: durationMs,
  resolutionBadge: resolutionBadge,
  hdrBadge: hdrBadge,
  videoCodec: videoCodec,
  positionMs: positionMs,
  isWatched: isWatched,
  isFavorite: false,
  childCount: 0,
);

Widget _wrapApp(
  Widget child, {
  required _TestCore core,
  Locale locale = const Locale('en'),
}) => ProviderScope(
  overrides: [
    firaCoreProvider.overrideWithValue(core),
    activeFamilyProfileProvider.overrideWith((_) async => core.activeProfile),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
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

void main() {
  group('H1: Backup Keys, Rollback Deletion, Profile Guards & Trakt Sync Race', () {
    test(
      'exportSettingsBackup includes v0.4.1-v0.4.2 keys and rollback deletes previously unset keys',
      () async {
        final core = _TestCore(
          initialSettings: {
            'library.smart_collections_json': '[{"id":"r1","name":"4K DV"}]',
            'collections.custom_order': '[3,1,2]',
            'player.subtitle.encoding': 'gb18030',
            'player.subtitle_encoding': 'utf-8',
            'player.video_eq': '{"brightness":5}',
            'player.mouse_bindings': '{"leftClick":"togglePlay"}',
            'series_skip.42': '{"introStart":10}',
          },
        );

        final payload = await exportSettingsBackup(core: core);
        expect(
          payload.settings.keys,
          containsAll(<String>[
            'library.smart_collections_json',
            'collections.custom_order',
            'player.subtitle.encoding',
            'player.subtitle_encoding',
            'player.video_eq',
            'player.mouse_bindings',
            'series_skip.42',
          ]),
        );

        // Rollback when a mid-import write fails: previously unset key must be DELETED, not set to ''.
        final targetCore = _TestCore(
          initialSettings: {'locale': 'en'},
          failSetSettingOnKey: 'theme.oled_black',
        );

        final failingPayload = SettingsBackupPayload(
          schemaVersion: kSettingsBackupSchemaVersion,
          exportedAt: DateTime.utc(2026, 12, 28),
          appVersion: '0.4.3',
          settings: const {
            'collections.custom_order': '[9,8]',
            'locale': 'ja',
            'theme.oled_black': 'true',
          },
        );

        await expectLater(
          restoreSettingsBackup(
            core: targetCore,
            payload: failingPayload,
            selectedCategories: SettingsBackupCategory.values.toSet(),
          ),
          throwsStateError,
        );
        expect(targetCore.settings['locale'], 'en');
        expect(
          targetCore.deletedSettingKeys,
          contains('collections.custom_order'),
        );
        expect(
          targetCore.settings.containsKey('collections.custom_order'),
          isFalse,
        );
      },
    );

    testWidgets(
      'LibraryFolderView hides raw Media Source Folders under Kids Mode profile',
      (tester) async {
        const kidsProfile = FiraUserProfile(
          id: 2,
          uid: 'kids-1',
          name: 'Kids',
          avatarColor: '#34C759',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        );
        final core = _TestCore(
          activeProfile: kidsProfile,
          sources: const [
            FiraSource(
              id: 1,
              kind: 'smb',
              name: 'Private NAS',
              addresses: ['192.168.1.5'],
              rootPath: '/Movies',
              enabled: true,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: LibraryFolderView(
                items: [_media(10, title: 'Toy Story')],
                gutter: 16,
                bottomClearance: 24,
                density: LibraryGridDensity.standard,
                adaptiveMaxExtent: 180,
                onOpenItem: (_) {},
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Private NAS'), findsNothing);
        expect(find.text('Media Source Folders'), findsNothing);
        expect(
          find.textContaining('Direct folder browsing is restricted'),
          findsOneWidget,
        );
      },
    );

    test(
      'AutoSyncController awaits ScrobblerSettingsNotifier hydration before startup Trakt sync',
      () async {
        final gate = Completer<void>();
        final core = _TestCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(core),
            autoSyncCooldownProvider.overrideWithValue(Duration.zero),
            scrobblerSettingsStoreProvider.overrideWithValue(
              _DelayedScrobblerStore(gate, traktConnected: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Start startup sync BEFORE scrobbler settings finish hydrating.
        final syncFuture = container
            .read(autoSyncControllerProvider.notifier)
            .triggerAutoSync(reason: 'startup', bypassCooldown: true);

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(core.traktPlaybackSyncCalls, 0);

        gate.complete();
        final ok = await syncFuture;
        expect(ok, isTrue);
        expect(core.traktPlaybackSyncCalls, 1);
        final state = container.read(autoSyncControllerProvider);
        expect(state.lastTraktSyncAt, isNotNull);
        expect(state.lastTrigger, 'startup');
      },
    );

    test('applyClientLibraryFilter supports 8K, 4K, 1080p, and 720p tiers', () {
      final items = [
        _media(1, title: 'EightK', resolutionBadge: '8K'),
        _media(2, title: 'FourK', resolutionBadge: '4K'),
        _media(3, title: 'FullHD', resolutionBadge: '1080p'),
        _media(4, title: 'HD', resolutionBadge: '720p'),
        _media(5, title: 'SD', resolutionBadge: '480p'),
      ];

      expect(
        applyClientLibraryFilter(
          items,
          const FiraLibraryFilter(minResolutionHeight: 4320),
        ).map((e) => e.id),
        [1],
      );
      expect(
        applyClientLibraryFilter(
          items,
          const FiraLibraryFilter(minResolutionHeight: 2160),
        ).map((e) => e.id),
        [1, 2],
      );
      expect(
        applyClientLibraryFilter(
          items,
          const FiraLibraryFilter(minResolutionHeight: 1080),
        ).map((e) => e.id),
        [1, 2, 3],
      );
      expect(
        applyClientLibraryFilter(
          items,
          const FiraLibraryFilter(minResolutionHeight: 720),
        ).map((e) => e.id),
        [1, 2, 3, 4],
      );
    });
  });

  group('F1: Batch Multi-Select Library Management', () {
    test(
      'LibraryBatchController supports toggle, shift-range, selectAll, invert, RPC & fallback',
      () async {
        final items = [
          _media(10, title: 'A'),
          _media(20, title: 'B'),
          _media(30, title: 'C'),
          _media(40, title: 'D'),
        ];

        final core = _TestCore();
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(core),
            activeFamilyProfileProvider.overrideWith(
              (_) async => core.activeProfile,
            ),
          ],
        );
        addTearDown(container.dispose);
        // Prime active profile before batch RPC.
        await container.read(activeFamilyProfileProvider.future);

        final ctrl = container.read(libraryBatchControllerProvider.notifier);
        ctrl.enter(initialItemId: 10);
        expect(container.read(libraryBatchControllerProvider).selectedIds, {10});

        // Shift-range from anchor 10 -> 30 selects 10, 20, 30.
        ctrl.toggleItem(30, visibleItems: items, shiftRange: true);
        expect(
          container.read(libraryBatchControllerProvider).selectedIds,
          {10, 20, 30},
        );

        ctrl.invertSelection(items);
        expect(container.read(libraryBatchControllerProvider).selectedIds, {40});

        ctrl.selectAll(items);
        expect(
          container.read(libraryBatchControllerProvider).selectedIds,
          {10, 20, 30, 40},
        );

        final report = await ctrl.executeAction(
          FiraBatchActionKind.markWatched,
        );
        expect(report?.succeeded, 4);
        expect(core.batchCommands, hasLength(1));
        expect(core.batchCommands.first['action'], 'mark_watched');
        expect(core.batchCommands.first['profile_id'], 1);
        expect(container.read(libraryBatchControllerProvider).active, isFalse);

        // Verify sequential pure-Dart fallback when native RPC result is absent.
        final fallbackCore = _TestCore(handleBatchRpc: false);
        final fbContainer = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(fallbackCore),
            activeFamilyProfileProvider.overrideWith(
              (_) async => fallbackCore.activeProfile,
            ),
          ],
        );
        addTearDown(fbContainer.dispose);
        await fbContainer.read(activeFamilyProfileProvider.future);
        final fbCtrl = fbContainer.read(libraryBatchControllerProvider.notifier);
        fbCtrl.enter(initialItemId: 10);
        fbCtrl.toggleItem(20);
        final fbReport = await fbCtrl.executeAction(
          FiraBatchActionKind.setFavorite,
        );
        expect(fbReport?.succeeded, 2);
        expect(fallbackCore.favoriteFallbackIds, containsAll([10, 20]));
      },
    );

    testWidgets(
      'LibraryBatchActionBar triggers Mark Watched and Play Selected as Queue with profileId',
      (tester) async {
        final core = _TestCore();
        final items = [
          _media(11, title: 'Dune'),
          _media(12, title: 'Arrival'),
        ];
        VideoPlayerPage? launched;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) {
                  ref.watch(activeFamilyProfileProvider);
                  return Column(
                    children: [
                      ElevatedButton(
                        key: const Key('start_batch'),
                        onPressed: () {
                          ref
                              .read(libraryBatchControllerProvider.notifier)
                              .selectAll(items);
                        },
                        child: const Text('Start'),
                      ),
                      LibraryBatchActionBar(
                        visibleItems: items,
                        onLaunchPlayerForTest: (p) => launched = p,
                      ),
                    ],
                  );
                },
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('start_batch')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_batch_action_bar')), findsOneWidget);
        expect(find.text('2 selected'), findsOneWidget);

        await tester.tap(find.byKey(const Key('batch_play_queue_btn')));
        await tester.pumpAndSettle();

        expect(launched, isNotNull);
        expect(launched!.queue?.items.map((e) => e.id).toList(), [11, 12]);
        expect(launched!.target.profileId, 1);
      },
    );
  });

  group('F2: Global Video Bookmarks Hub & Media Detail Scene Strip', () {
    test('Markdown and JSON bookmark export produce structured output', () {
      const list = [
        FiraGlobalVideoBookmark(
          id: 1,
          itemUid: 'tmdb:movie:7',
          profileId: 1,
          positionMs: 3665000,
          label: 'Docking Scene',
          note: 'Hans Zimmer organ peak',
          createdAtMs: 1000,
          itemId: 7,
          mediaTitle: 'Interstellar',
          mediaKind: 'movie',
          year: 2014,
          durationMs: 10140000,
        ),
      ];

      final md = formatBookmarksAsMarkdown(list);
      expect(md, contains('**Interstellar (2014)** `@ 01:01:05` — Docking Scene'));
      expect(md, contains('> Hans Zimmer organ peak'));

      final decoded = jsonDecode(formatBookmarksAsJson(list)) as List;
      expect(decoded, hasLength(1));
      expect((decoded.first as Map)['media_title'], 'Interstellar');
    });

    testWidgets(
      'BookmarksHubPage searches, filters by kind, jumps at timestamp, and MediaDetailBookmarksSection fires callback',
      (tester) async {
        final core = _TestCore();
        FiraGlobalVideoBookmark? jumped;
        String? exportedText;
        final sample = [
          const FiraGlobalVideoBookmark(
            id: 1,
            itemUid: 'tmdb:movie:1',
            profileId: 1,
            positionMs: 125000,
            label: 'Intro Drop',
            note: 'Amazing bass',
            createdAtMs: 1000,
            itemId: 1,
            mediaTitle: 'Blade Runner 2049',
            mediaKind: 'movie',
            year: 2017,
            durationMs: 9800000,
          ),
          const FiraGlobalVideoBookmark(
            id: 2,
            itemUid: 'tmdb:episode:2',
            profileId: 1,
            positionMs: 420000,
            label: 'Boss Fight',
            note: 'Sakuga cut',
            createdAtMs: 2000,
            itemId: 2,
            mediaTitle: 'Frieren',
            mediaKind: 'episode',
            seasonNo: 1,
            episodeNo: 9,
            durationMs: 1440000,
          ),
        ];

        await tester.pumpWidget(
          _wrapApp(
            BookmarksHubPage(
              initialBookmarks: sample,
              onJumpBookmarkForTest: (bm) => jumped = bm,
              onWriteClipboardForTest: (txt) async => exportedText = txt,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Blade Runner 2049'), findsOneWidget);
        expect(find.textContaining('Frieren'), findsOneWidget);

        // Filter to Movies only.
        await tester.tap(find.byKey(const Key('bookmarks_filter_movie')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Blade Runner 2049'), findsOneWidget);
        expect(find.textContaining('Frieren'), findsNothing);

        // Switch back to All and search by note.
        await tester.tap(find.byKey(const Key('bookmarks_filter_all')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('bookmarks_hub_search_field')),
          'Sakuga',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Frieren'), findsOneWidget);
        expect(find.textContaining('Blade Runner 2049'), findsNothing);

        // Edit bookmark dialog safely updates label without disposed controller error.
        await tester.tap(find.byKey(const Key('bookmark_hub_edit_2')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('bookmark_hub_label_field')),
          'Final Climax',
        );
        await tester.tap(find.byKey(const Key('bookmark_hub_save_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Final Climax'), findsOneWidget);

        // Tap bookmark to jump.
        await tester.tap(find.textContaining('Frieren'));
        await tester.pumpAndSettle();
        expect(jumped?.id, 2);
        expect(jumped?.positionMs, 420000);

        // Export Markdown via popup menu.
        await tester.tap(find.byKey(const Key('bookmarks_hub_export_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy as Markdown'));
        await tester.pumpAndSettle();
        expect(exportedText, contains('Frieren'));
        expect(exportedText, contains('Final Climax'));

        // Verify MediaDetailBookmarksSection horizontal strip jump callback.
        int? jumpedPosMs;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: MediaDetailBookmarksSection(
                itemUid: 'tmdb:movie:1',
                initialBookmarks: const [
                  FiraVideoBookmark(
                    id: 9,
                    itemUid: 'tmdb:movie:1',
                    profileId: 1,
                    positionMs: 95000,
                    label: 'Opening Crawl',
                    note: '',
                    createdAtMs: 1000,
                  ),
                ],
                onJumpToPositionMs: (ms) => jumpedPosMs = ms,
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail_bookmark_card_9')));
        await tester.pumpAndSettle();
        expect(jumpedPosMs, 95000);
      },
    );
  });

  group('F3: Rich Viewing Analytics & Watch History Timeline', () {
    testWidgets(
      'ViewingStatsPage renders Analytics charts and Watch History tab supports search & remove',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _TestCore();
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final detailed = FiraDetailedViewingStats(
          profileId: 1,
          profileName: 'Owner',
          summary: const FiraViewingStats(
            totalMovies: 24,
            totalSeries: 6,
            totalEpisodes: 72,
            watchedCount: 18,
            favoriteCount: 9,
            totalWatchMs: 36 * 3600 * 1000,
            totalLibraryBytes: 250 * 1024 * 1024 * 1024,
            uhd4kCount: 14,
            hdrCount: 11,
          ),
          dailyActivity: const [
            FiraDailyWatchActivity(
              date: '2026-12-27',
              watchMs: 7200000,
              itemsCount: 2,
            ),
            FiraDailyWatchActivity(
              date: '2026-12-28',
              watchMs: 3600000,
              itemsCount: 1,
            ),
          ],
          monthlyWatchMs: const [
            StatsMonthlyWatchBucket(
              month: '2026-11',
              watchMs: 18 * 3600 * 1000,
              itemsCount: 8,
            ),
            StatsMonthlyWatchBucket(
              month: '2026-12',
              watchMs: 18 * 3600 * 1000,
              itemsCount: 10,
            ),
          ],
          topGenres: const [
            FiraStatBreakdownBucket(label: 'Sci-Fi', count: 12),
            FiraStatBreakdownBucket(label: 'Animation', count: 8),
          ],
          decades: const [FiraStatBreakdownBucket(label: '2020s', count: 16)],
          codecs: const [FiraStatBreakdownBucket(label: 'HEVC', count: 20)],
          hdrFormats: const [
            FiraStatBreakdownBucket(label: 'Dolby Vision', count: 9),
          ],
          watchHistory: [
            FiraWatchHistoryEntry(
              item: _media(
                101,
                title: 'Oppenheimer',
                resolutionBadge: '4K',
                isWatched: true,
              ),
              lastPlayedAt: nowMs - 1000 * 60 * 30,
              playCount: 1,
              progressPercent: 100.0,
            ),
            FiraWatchHistoryEntry(
              item: _media(
                102,
                title: 'Severance',
                kind: 'episode',
                isWatched: false,
                positionMs: 1800000,
              ),
              lastPlayedAt: nowMs - 1000 * 60 * 120,
              playCount: 0,
              progressPercent: 45.0,
            ),
          ],
          currentStreakDays: 3,
          longestStreakDays: 7,
        );

        await tester.pumpWidget(
          _wrapApp(
            ViewingStatsPage(initialDetailedStats: detailed),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Owner'), findsOneWidget);
        expect(find.byType(WatchActivityHeatmapCard), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Sci-Fi'),
          250,
          scrollable: find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.byType(MonthlyWatchTimeBarChartCard), findsOneWidget);
        expect(find.text('Sci-Fi'), findsOneWidget);

        // Switch to Watch History tab.
        await tester.tap(find.byKey(const Key('stats_tab_history')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watch_history_timeline_view')),
          findsOneWidget,
        );
        expect(find.text('Oppenheimer'), findsOneWidget);
        expect(find.text('Severance'), findsOneWidget);

        // Search narrows to Severance.
        await tester.enterText(
          find.byKey(const Key('watch_history_search_field')),
          'Sever',
        );
        await tester.pumpAndSettle();
        expect(find.text('Severance'), findsOneWidget);
        expect(find.text('Oppenheimer'), findsNothing);

        // Remove Severance from history and verify RPC command sent.
        await tester.tap(
          find.byKey(const Key('watch_history_remove_102')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Severance'), findsNothing);
        expect(core.removedHistoryPayloads, hasLength(1));
        expect(core.removedHistoryPayloads.first, contains('tmdb:episode:102'));
      },
    );
  });

  group('F4: Playlist Opener, Queue Studio & Editable Unified Collections', () {
    test(
      'LocalPlaylistOpener parses M3U/XSPF/PLS, rejects CUE/empty, builds multi-file queues & exports M3U8 fallback',
      () async {
        final core = _TestCore(
          initialSettings: {
            '${kPlaylistParseQueryPrefix}C:/videos/anime.m3u8': jsonEncode([
              {
                'uri': 'C:/videos/ep01.mkv',
                'title': 'Episode 1',
                'duration_ms': 1440000,
                'is_remote': false,
              },
              {
                'uri': 'https://cdn.example.com/ep02.mp4',
                'title': 'Episode 2',
                'duration_ms': 1450000,
                'is_remote': true,
              },
            ]),
            '${kPlaylistParseQueryPrefix}C:/videos/empty.pls': '[]',
          },
        );

        final parsed = await parseLocalVideoPlaylist(
          core,
          'C:/videos/anime.m3u8',
        );
        expect(parsed, hasLength(2));
        expect(parsed.first.title, 'Episode 1');
        expect(parsed.last.isRemote, isTrue);

        await expectLater(
          parseLocalVideoPlaylist(core, 'C:/music/album.cue'),
          throwsA(
            isA<FiraPlaylistParseException>().having(
              (e) => e.kind,
              'kind',
              'unsupported_cue',
            ),
          ),
        );
        await expectLater(
          parseLocalVideoPlaylist(core, 'C:/videos/empty.pls'),
          throwsA(
            isA<FiraPlaylistParseException>().having(
              (e) => e.kind,
              'kind',
              'empty',
            ),
          ),
        );

        final multiQueue = buildPlaybackQueueFromVideoFiles([
          'C:/movies/Part 1.mkv',
          'C:/movies/Part 2.mp4',
        ]);
        expect(multiQueue.items, hasLength(2));
        expect(multiQueue.items.first.title, 'Part 1');
        expect(multiQueue.items.first.uid, 'direct:C:/movies/Part 1.mkv');

        // Export M3U8 falls back cleanly to local serializer when RPC isn't registered.
        final exported = await exportQueueAsM3u8(
          core: core,
          items: multiQueue.items,
          playlistTitle: 'Movie Night',
        );
        expect(exported, startsWith('#EXTM3U'));
        expect(exported, contains('#PLAYLIST:Movie Night'));
        expect(exported, contains('C:/movies/Part 1.mkv'));
        expect(exported, contains('C:/movies/Part 2.mp4'));
      },
    );

    test(
      'FiraPlaybackQueue removeAt and appendItems maintain currentIndex & shuffle restoration',
      () {
        final q = FiraPlaybackQueue(
          items: [_media(1, title: 'A'), _media(2, title: 'B'), _media(3, title: 'C')],
          currentIndex: 1,
        );
        final removedBefore = q.removeAt(0);
        expect(removedBefore.currentIndex, 0);
        expect(removedBefore.currentItem?.id, 2);

        final appended = removedBefore.appendItems([_media(4, title: 'D')]);
        expect(appended.items.map((e) => e.id).toList(), [2, 3, 4]);
        expect(appended.currentIndex, 0);

        final shuffled = appended.toggleShuffle(random: math.Random(42));
        final withExtra = shuffled.appendItems([_media(5, title: 'E')]);
        final unshuffled = withExtra.toggleShuffle();
        expect(unshuffled.items.map((e) => e.id).toList(), [2, 3, 4, 5]);
      },
    );

    testWidgets(
      'pickAndOpenLocalPlaylist shows error toast on CUE and launches VideoPlayerPage on valid playlist',
      (tester) async {
        final core = _TestCore(
          initialSettings: {
            '${kPlaylistParseQueryPrefix}C:/videos/watch.xspf': jsonEncode([
              {
                'uri': 'C:/videos/a.mkv',
                'title': 'Alpha',
                'duration_ms': 600000,
                'is_remote': false,
              },
              {
                'uri': 'C:/videos/b.mkv',
                'title': 'Beta',
                'duration_ms': 700000,
                'is_remote': false,
              },
            ]),
          },
        );
        VideoPlayerPage? launched;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Consumer(
                builder: (ctx, ref, _) {
                  ref.watch(activeFamilyProfileProvider);
                  return Column(
                    children: [
                      ElevatedButton(
                        key: const Key('open_cue'),
                        onPressed: () => pickAndOpenLocalPlaylist(
                          ctx,
                          ref,
                          onPickFileForTest: () async => 'C:/audio/disc.cue',
                          onLaunchPlayerForTest: (p) => launched = p,
                        ),
                        child: const Text('CUE'),
                      ),
                      ElevatedButton(
                        key: const Key('open_valid'),
                        onPressed: () => pickAndOpenLocalPlaylist(
                          ctx,
                          ref,
                          onPickFileForTest: () async => 'C:/videos/watch.xspf',
                          onLaunchPlayerForTest: (p) => launched = p,
                        ),
                        child: const Text('Valid'),
                      ),
                    ],
                  );
                },
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_cue')));
        await tester.pumpAndSettle();
        expect(launched, isNull);
        expect(find.textContaining('CUE audio sheets are not supported'), findsOneWidget);

        await tester.tap(find.byKey(const Key('open_valid')));
        await tester.pumpAndSettle();
        expect(launched, isNotNull);
        expect(launched!.target.uri, 'C:/videos/a.mkv');
        expect(launched!.target.profileId, 1);
        expect(launched!.queue?.items, hasLength(2));
      },
    );

    testWidgets(
      'PlayerQueueDrawer supports remove item, add files, save collection, and export M3U8',
      (tester) async {
        tester.view.physicalSize = const Size(520, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _TestCore();
        var queue = FiraPlaybackQueue(
          items: [_media(1, title: 'First'), _media(2, title: 'Second')],
          currentIndex: 0,
        );
        String? exportedM3u8;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: StatefulBuilder(
                builder: (_, setState) => PlayerQueueDrawer(
                  queue: queue,
                  core: core,
                  onJumpToIndex: (i) =>
                      setState(() => queue = queue.jumpToIndex(i)),
                  onToggleShuffle: () =>
                      setState(() => queue = queue.toggleShuffle()),
                  onCycleLoopMode: () =>
                      setState(() => queue = queue.cycleLoopMode()),
                  onRemoveItem: (i) =>
                      setState(() => queue = queue.removeAt(i)),
                  onAppendItems: (extra) =>
                      setState(() => queue = queue.appendItems(extra)),
                  onExportM3u8: (txt) async => exportedM3u8 = txt,
                  onPickAdditionalPathsForTest: () async => [
                    'C:/clips/bonus.mkv',
                  ],
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Remove second item.
        await tester.tap(find.byKey(const Key('queue_remove_item_1')));
        await tester.pumpAndSettle();
        expect(queue.items, hasLength(1));

        // Add local file.
        await tester.tap(find.byKey(const Key('queue_add_files_btn')));
        await tester.pumpAndSettle();
        expect(queue.items, hasLength(2));
        expect(queue.items.last.title, 'bonus');

        // Save queue library items as a collection.
        await tester.tap(find.byKey(const Key('queue_save_collection_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('queue_save_collection_name_field')),
          'Weekend Queue',
        );
        await tester.tap(
          find.byKey(const Key('queue_save_collection_confirm_btn')),
        );
        await tester.pumpAndSettle();
        final cols = await core.listCollections();
        expect(cols.any((c) => c.name == 'Weekend Queue'), isTrue);
        expect(core.addedToCollectionPairs, isNotEmpty);

        // Export M3U8.
        await tester.tap(find.byKey(const Key('queue_export_m3u8_btn')));
        await tester.pumpAndSettle();
        expect(exportedM3u8, isNotNull);
        expect(exportedM3u8, startsWith('#EXTM3U'));
        expect(exportedM3u8, contains('C:/clips/bonus.mkv'));
      },
    );

    testWidgets(
      'CollectionsPage edits existing manual & smart collections and imports library smart filters',
      (tester) async {
        final smartRuleJson = LibrarySmartCollectionRule.encodeListJson([
          const LibrarySmartCollectionRule(
            id: 'sc_1',
            name: '4K Dolby Vision',
            kind: 'movie',
            facets: LibraryFacetFilter(
              resolutions: {LibraryResolutionTier.uhd4k},
              dynamicRanges: {LibraryDynamicRange.dolbyVision},
              minRating: 8.0,
            ),
          ),
        ]);
        final core = _TestCore(
          initialSettings: {kLibrarySmartCollectionsSettingKey: smartRuleJson},
          collections: [
            const FiraCollectionSummary(
              id: 10,
              uid: 'col-10',
              name: 'Old Name',
              description: 'Old Desc',
              isSmart: false,
              itemCount: 3,
              updatedAt: 1,
            ),
            FiraCollectionSummary(
              id: 11,
              uid: 'col-11',
              name: 'Top Sci-Fi',
              description: '',
              isSmart: true,
              smartRulesJson: jsonEncode({
                'unwatched_only': true,
                'min_rating': 8.0,
              }),
              itemCount: 5,
              updatedAt: 2,
            ),
          ],
        );

        await tester.pumpWidget(_wrapApp(const CollectionsPage(), core: core));
        await tester.pumpAndSettle();

        // Import library.smart_collections_json bridge banner is shown & works.
        expect(
          find.byKey(const Key('collections_import_smart_filters_btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('collections_import_smart_filters_btn')),
        );
        await tester.pumpAndSettle();
        expect(find.text('4K Dolby Vision'), findsOneWidget);

        // Edit manual collection #10.
        await tester.tap(find.byKey(const Key('collection_edit_btn_10')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('manual_collection_name_field')),
          'Renamed Classics',
        );
        await tester.enterText(
          find.byKey(const Key('manual_collection_desc_field')),
          'Updated description',
        );
        await tester.tap(find.byKey(const Key('manual_collection_save_btn')));
        await tester.pumpAndSettle();

        expect(core.updatedCollections, hasLength(1));
        expect(core.updatedCollections.first.$1, 10);
        expect(core.updatedCollections.first.$2, 'Renamed Classics');
        expect(core.updatedCollections.first.$3, 'Updated description');

        // Edit smart collection #11.
        await tester.tap(find.byKey(const Key('collection_edit_btn_11')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('smart_collection_name_field')),
          'Top Unwatched 8+',
        );
        await tester.tap(find.byKey(const Key('smart_collection_save_btn')));
        await tester.pumpAndSettle();

        expect(core.updatedCollections, hasLength(2));
        expect(core.updatedCollections.last.$1, 11);
        expect(core.updatedCollections.last.$2, 'Top Unwatched 8+');
        final updatedRules =
            jsonDecode(core.updatedCollections.last.$4!) as Map<String, dynamic>;
        expect(updatedRules['unwatched_only'], isTrue);
        expect(updatedRules['min_rating'], 8.0);
      },
    );
  });
}
