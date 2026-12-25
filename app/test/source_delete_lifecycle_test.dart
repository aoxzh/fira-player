import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SourceDeleteFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _SourceDeleteFakeCore({
    required this.sources,
    required this.mediaBySource,
  });

  List<FiraSource> sources;
  final Map<int, List<FiraMediaItem>> mediaBySource;
  final List<int> deletedSourceIds = [];
  Completer<void>? deleteCompleter;
  bool throwOnDelete = false;

  @override
  bool get nativeAvailable => true;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraSource>> listSources() async => List.unmodifiable(sources);

  List<FiraMediaItem> get _allRemainingItems => [
    for (final s in sources) ...(mediaBySource[s.id] ?? const []),
  ];

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async {
    final items = _allRemainingItems;
    if (kind == null) return items;
    return items.where((m) => m.kind == kind).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(FiraLibraryFilter filter) async {
    final items = _allRemainingItems;
    if (filter.kind == 'all') return items;
    return items.where((m) => m.kind == filter.kind).toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 20}) async =>
      _allRemainingItems.where((m) => m.positionMs > 0).toList(growable: false);

  @override
  Future<FiraViewingStats> viewingStats({int recentLimit = 10}) async =>
      FiraViewingStats(
        totalMovies: _allRemainingItems.where((m) => m.kind == 'movie').length,
        totalSeries: _allRemainingItems.where((m) => m.kind == 'series').length,
      );

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => [
    FiraCollectionSummary(
      id: 1,
      uid: 'col-1',
      name: 'All Indexed',
      description: '',
      isSmart: true,
      itemCount: _allRemainingItems.length,
      updatedAt: 0,
    ),
  ];

  @override
  Future<FiraNetworkStatus> networkStatus() async => const FiraNetworkStatus(
    isAway: false,
    manualAway: false,
    homeSsids: '',
  );

  @override
  Future<void> deleteSource(int sourceId) async {
    deletedSourceIds.add(sourceId);
    if (deleteCompleter != null) {
      await deleteCompleter!.future;
    }
    if (throwOnDelete) {
      throw Exception('SQLite database busy');
    }
    sources = sources.where((s) => s.id != sourceId).toList();
    mediaBySource.remove(sourceId);
  }
}

FiraMediaItem _media(int id, String title, {String kind = 'movie', int pos = 0}) =>
    FiraMediaItem(
      id: id,
      uid: 'uid-$id',
      kind: kind,
      title: title,
      durationMs: 7200000,
      positionMs: pos,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

void main() {
  testWidgets(
    'deleting a source shows confirmation, loading state, prevents double delete, and immediately refreshes all library providers',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final core = _SourceDeleteFakeCore(
        sources: const [
          FiraSource(
            id: 1,
            kind: 'smb',
            name: 'Living Room NAS',
            addresses: ['smb://nas/movies'],
            rootPath: '',
            enabled: true,
          ),
          FiraSource(
            id: 2,
            kind: 'local',
            name: 'Local SSD',
            addresses: ['/media/ssd'],
            rootPath: '',
            enabled: true,
          ),
        ],
        mediaBySource: {
          1: [
            _media(101, 'Blade Runner 2049', pos: 1200000),
            _media(102, 'Severance', kind: 'series'),
          ],
          2: [
            _media(201, 'Arrival'),
          ],
        },
      );
      final deleteGate = Completer<void>();
      core.deleteCompleter = deleteGate;

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      // Prime library, home, stats, and collections providers BEFORE deletion
      expect((await container.read(sourcesProvider.future)).length, 2);
      expect((await container.read(libraryMediaProvider(null).future)).length, 3);
      expect(
        (await container.read(
          filteredLibraryMediaProvider(const FiraLibraryFilter()).future,
        )).length,
        3,
      );
      expect((await container.read(continueWatchingProvider.future)).length, 1);
      expect((await container.read(viewingStatsProvider.future)).totalMovies, 2);
      expect((await container.read(collectionsProvider.future)).first.itemCount, 3);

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
            home: const Scaffold(body: SourcesPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open overflow menu and tap Delete on Living Room NAS (id=1)
      await tester.tap(find.byKey(const Key('source_more_menu_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('source_delete_1')));
      await tester.pumpAndSettle();

      // Confirmation dialog warns about indexed library entries without deleting disk files
      expect(find.byKey(const Key('sources_delete_confirm_dialog')), findsOneWidget);
      expect(find.textContaining('indexed library entries'), findsOneWidget);
      expect(find.textContaining('never deleted'), findsOneWidget);

      // Confirm deletion -> enters loading state while deleteSource is in-flight
      await tester.tap(find.byKey(const Key('sources_delete_confirm_btn')));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('source_deleting_indicator_1')), findsOneWidget);
      // Overflow menu is replaced by progress indicator so double-delete is impossible
      expect(find.byKey(const Key('source_more_menu_1')), findsNothing);
      expect(core.deletedSourceIds, [1]);

      // Complete deletion
      deleteGate.complete();
      await tester.pumpAndSettle();

      // Source 1 is gone from UI, Source 2 remains
      expect(find.text('Living Room NAS'), findsNothing);
      expect(find.text('Local SSD'), findsOneWidget);

      // ALL downstream library, home, stats, and collections providers reflect deletion immediately
      final remainingSources = await container.read(sourcesProvider.future);
      expect(remainingSources.map((s) => s.id), [2]);

      final remainingLibrary = await container.read(libraryMediaProvider(null).future);
      expect(remainingLibrary.map((m) => m.title), ['Arrival']);

      final remainingFiltered = await container.read(
        filteredLibraryMediaProvider(const FiraLibraryFilter()).future,
      );
      expect(remainingFiltered.map((m) => m.title), ['Arrival']);

      final remainingCw = await container.read(continueWatchingProvider.future);
      expect(remainingCw, isEmpty);

      final statsAfter = await container.read(viewingStatsProvider.future);
      expect(statsAfter.totalMovies, 1);
      expect(statsAfter.totalSeries, 0);

      final colsAfter = await container.read(collectionsProvider.future);
      expect(colsAfter.first.itemCount, 1);
    },
  );

  testWidgets(
    'failed delete surfaces error SnackBar and restores delete button',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final core = _SourceDeleteFakeCore(
        sources: const [
          FiraSource(
            id: 7,
            kind: 'smb',
            name: 'Faulty NAS',
            addresses: ['smb://nas/broken'],
            rootPath: '',
            enabled: true,
          ),
        ],
        mediaBySource: {
          7: [_media(701, 'Test Movie')],
        },
      )..throwOnDelete = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [firaCoreProvider.overrideWithValue(core)],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: const Scaffold(body: SourcesPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('source_more_menu_7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('source_delete_7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sources_delete_confirm_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('SQLite database busy'), findsOneWidget);
      expect(find.text('Faulty NAS'), findsOneWidget);
      expect(find.byKey(const Key('source_deleting_indicator_7')), findsNothing);
      expect(find.byKey(const Key('source_more_menu_7')), findsOneWidget);
    },
  );
}
