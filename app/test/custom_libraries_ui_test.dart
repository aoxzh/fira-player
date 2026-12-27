import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_custom_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/backdrop_wall_card.dart';
import 'package:fira_player/src/features/library/custom_library_editor_sheet.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Pure-Dart fake exercising the raw `getSetting` / `setSetting` JSON RPC wire
/// contract (no `FiraCustomLibraryBridgeHooks`) to verify exact snake_case keys.
class _RpcWireFakeCore extends FiraCoreService {
  final Map<String, String> settings = <String, String>{};
  final List<String> getKeys = <String>[];
  final List<(String key, String value)> setCalls = <(String, String)>[];
  String? Function(String key)? dynamicResponder;
  void Function(String key, String value)? onSetCommand;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async {
    getKeys.add(key);
    final dynamicVal = dynamicResponder?.call(key);
    if (dynamicVal != null) return dynamicVal;
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    setCalls.add((key, value));
    settings[key] = value;
    onSetCommand?.call(key, value);
  }
}

/// Hook-backed fake for rich UI widget tests across Home, Library, Editor & Shell.
class _CustomLibrariesFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks, FiraCustomLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<String> calls = <String>[];
  List<FiraSource> sources = const <FiraSource>[];
  List<FiraUserProfile> profiles = const <FiraUserProfile>[
    FiraUserProfile.defaultOwner,
  ];
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;
  List<FiraMediaItem> globalItems = const <FiraMediaItem>[];
  List<FiraGenreCount> globalGenres = const <FiraGenreCount>[
    FiraGenreCount(id: 1, name: 'Action', itemCount: 5),
  ];
  List<FiraCustomLibrary> libraries = <FiraCustomLibrary>[];
  final Map<int, List<FiraMediaItem>> itemsByLibraryId =
      <int, List<FiraMediaItem>>{};
  final Map<int, List<FiraGenreCount>> genresByLibraryId =
      <int, List<FiraGenreCount>>{};
  final Map<String, FiraSourceListing> listingsByKey =
      <String, FiraSourceListing>{};

  FiraCustomLibraryInput? lastCreatedInput;
  FiraCustomLibraryInput? lastUpdatedInput;
  int? lastUpdatedId;
  int? lastDeletedId;
  final List<int> rescannedLibraryIds = <int>[];
  int _nextId = 100;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<FiraSourceListing> browseSavedSource(
    int sourceId, {
    String path = '',
  }) async {
    calls.add('browse:$sourceId:$path');
    return listingsByKey['$sourceId:$path'] ??
        const FiraSourceListing(folders: <String>['4K', 'Anime'], videoFiles: 3);
  }

  @override
  Future<List<FiraUserProfile>>? onListProfiles() async => profiles;

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => activeProfile;

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => globalItems;

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async =>
      const <FiraMediaItem>[];

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const <FiraMediaItem>[];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async =>
      const <FiraCollectionSummary>[];

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => globalGenres;

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => applyClientLibraryFilter(globalItems, filter);

  @override
  Future<List<FiraCustomLibrary>>? onListCustomLibraries({
    int? profileId,
  }) async {
    calls.add('listCustomLibraries:${profileId ?? 'all'}');
    return List<FiraCustomLibrary>.of(libraries);
  }

  @override
  Future<List<FiraMediaItem>>? onListCustomLibraryItems(
    int libraryId,
    FiraLibraryFilter filter, {
    int? profileId,
  }) async {
    calls.add('listCustomLibraryItems:$libraryId:${filter.genre ?? ''}');
    final base = itemsByLibraryId[libraryId] ?? const <FiraMediaItem>[];
    return applyClientLibraryFilter(base, filter);
  }

  @override
  Future<List<FiraGenreCount>>? onListCustomLibraryGenres(int libraryId) async {
    calls.add('listCustomLibraryGenres:$libraryId');
    return genresByLibraryId[libraryId] ?? const <FiraGenreCount>[];
  }

  @override
  Future<FiraCustomLibrary>? onCreateCustomLibrary(
    FiraCustomLibraryInput input,
  ) async {
    calls.add('createCustomLibrary:${input.name}');
    lastCreatedInput = input;
    final created = FiraCustomLibrary(
      id: ++_nextId,
      uid: 'custom_lib_$_nextId',
      name: input.name,
      contentType: input.contentType,
      icon: input.icon,
      accentColor: input.accentColor,
      coverMode: input.coverMode,
      customCoverPath: input.customCoverPath,
      defaultViewMode: input.defaultViewMode,
      showOnHome: input.showOnHome,
      strictKind: input.strictKind,
      hideForKids: input.hideForKids,
      allowedProfileIds: input.allowedProfileIds,
      folders: input.folders,
      itemCount: 0,
    );
    libraries = [...libraries, created];
    return created;
  }

  @override
  Future<FiraCustomLibrary>? onUpdateCustomLibrary(
    int id,
    FiraCustomLibraryInput input,
  ) async {
    calls.add('updateCustomLibrary:$id:${input.name}');
    lastUpdatedId = id;
    lastUpdatedInput = input;
    final existing = libraries.firstWhere((l) => l.id == id);
    final updated = existing.copyWith(
      name: input.name,
      contentType: input.contentType,
      icon: input.icon,
      accentColor: input.accentColor,
      clearAccentColor: input.accentColor == null,
      coverMode: input.coverMode,
      customCoverPath: input.customCoverPath,
      clearCustomCoverPath: input.customCoverPath == null,
      defaultViewMode: input.defaultViewMode,
      clearDefaultViewMode: input.defaultViewMode == null,
      showOnHome: input.showOnHome,
      strictKind: input.strictKind,
      hideForKids: input.hideForKids,
      allowedProfileIds: input.allowedProfileIds,
      folders: input.folders,
    );
    libraries = [
      for (final l in libraries) l.id == id ? updated : l,
    ];
    return updated;
  }

  @override
  Future<bool>? onDeleteCustomLibrary(int id) async {
    calls.add('deleteCustomLibrary:$id');
    lastDeletedId = id;
    libraries = libraries.where((l) => l.id != id).toList(growable: false);
    return true;
  }

  @override
  Future<void>? onReorderCustomLibraries(List<int> ids) async {
    calls.add('reorderCustomLibraries:${ids.join(",")}');
  }

  @override
  Future<FiraCustomLibraryRescanReport>? onRescanCustomLibrary(
    int id, {
    bool probeHeaders = true,
  }) async {
    calls.add('rescanCustomLibrary:$id');
    rescannedLibraryIds.add(id);
    return FiraCustomLibraryRescanReport(
      libraryId: id,
      sourcesScanned: 2,
      added: 3,
      updated: 1,
      removed: 0,
    );
  }
}

Widget _wrapTestApp(
  Widget child, {
  required FiraCoreService core,
  UiProfile uiProfile = UiProfile.desktop,
  Locale locale = const Locale('en'),
  ProviderContainer? container,
}) {
  final app = UiProfileScope(
    profile: uiProfile,
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme().copyWith(platform: TargetPlatform.windows),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: app,
  );
}

FiraMediaItem _media(int id, String title, {String kind = 'movie'}) =>
    FiraMediaItem(
      id: id,
      uid: 'item:$id',
      kind: kind,
      title: title,
      year: 2024,
      rating: 8.5,
      durationMs: 7200000,
      resolutionBadge: '4K',
      hdrBadge: 'DV',
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: kind == 'series' ? 12 : 0,
    );

void main() {
  group('Custom Libraries JSON RPC Bridge Contract', () {
    test('normalizes VFS folder paths safely', () {
      expect(normalizeCustomLibraryFolderPath(''), '');
      expect(normalizeCustomLibraryFolderPath('/'), '');
      expect(normalizeCustomLibraryFolderPath(r'\Movies\4K Remux\'), 'Movies/4K Remux');
      expect(normalizeCustomLibraryFolderPath('/Anime/../Kids/./Pixar/'), 'Anime/Kids/Pixar');
    });

    test('queries list, items, and genres over frozen __fira_query__ keys', () async {
      final wire = _RpcWireFakeCore();
      wire.dynamicResponder = (key) {
        if (key == '__fira_query__:custom_libraries:list') {
          return jsonEncode([
            {
              'id': 7,
              'uid': 'lib_4k',
              'name': '4K Remux',
              'content_type': 'movie',
              'icon': 'high_quality',
              'accent_color': '#FFC14D',
              'cover_mode': 'auto_collage',
              'custom_cover_path': null,
              'default_view_mode': 'backdrop',
              'sort_order': 0,
              'show_on_home': true,
              'strict_kind': false,
              'hide_for_kids': false,
              'last_scanned_at': 1700000000,
              'folders': [
                {
                  'id': 1,
                  'source_id': 2,
                  'source_name': 'Main NAS',
                  'source_kind': 'smb',
                  'folder_path': 'Movies/4K',
                },
              ],
              'allowed_profile_ids': [1],
              'item_count': 42,
              'preview_posters': ['/tmp/p1.jpg', '/tmp/p2.jpg'],
            },
          ]);
        }
        if (key == '__fira_query__:custom_libraries:list:3') {
          return jsonEncode([]);
        }
        if (key.startsWith('__fira_query__:custom_libraries:items:')) {
          final payload =
              jsonDecode(key.substring('__fira_query__:custom_libraries:items:'.length))
                  as Map<String, dynamic>;
          expect(payload['library_id'], 7);
          expect(payload['profile_id'], 2);
          final filter = payload['filter'] as Map<String, dynamic>;
          expect(filter['kind'], 'movie');
          expect(filter['genre'], 'Sci-Fi');
          expect(filter['hdr_only'], true);
          expect(filter['min_resolution_height'], 2160);
          return jsonEncode([
            {
              'id': 91,
              'uid': 'm91',
              'kind': 'movie',
              'title': 'Dune: Part Two',
              'year': 2024,
              'duration_ms': 9960000,
              'position_ms': 0,
              'is_watched': false,
              'is_favorite': true,
              'child_count': 0,
            },
          ]);
        }
        if (key == '__fira_query__:custom_libraries:genres:7') {
          return jsonEncode([
            {'id': 10, 'name': 'Sci-Fi', 'item_count': 18},
          ]);
        }
        return null;
      };

      final libs = await wire.listCustomLibraries();
      expect(libs, hasLength(1));
      expect(libs.first.name, '4K Remux');
      expect(libs.first.defaultViewMode, 'backdrop');
      expect(libs.first.folders.single.folderPath, 'Movies/4K');
      expect(libs.first.itemCount, 42);
      expect(libs.first.previewPosters, ['/tmp/p1.jpg', '/tmp/p2.jpg']);

      final scopedProfileLibs = await wire.listCustomLibraries(profileId: 3);
      expect(scopedProfileLibs, isEmpty);

      final items = await wire.listCustomLibraryItems(
        7,
        profileId: 2,
        filter: const FiraLibraryFilter(
          kind: 'movie',
          genre: 'Sci-Fi',
          hdrOnly: true,
          minResolutionHeight: 2160,
        ),
      );
      expect(items, hasLength(1));
      expect(items.first.title, 'Dune: Part Two');
      expect(items.first.isFavorite, isTrue);

      final genres = await wire.listCustomLibraryGenres(7);
      expect(genres, hasLength(1));
      expect(genres.first.name, 'Sci-Fi');
      expect(genres.first.itemCount, 18);
    });

    test('mutations send __fira_cmd__ with req_id and read __fira_cmd_result__', () async {
      final wire = _RpcWireFakeCore();
      wire.onSetCommand = (key, rawValue) {
        final req = jsonDecode(rawValue) as Map<String, dynamic>;
        final reqId = req['req_id'] as String;
        final resultKey = '$kFiraCmdResultCustomLibrariesPrefix$reqId';
        if (key == kFiraCmdCustomLibrariesCreate) {
          wire.settings[resultKey] = jsonEncode({
            'id': 15,
            'uid': 'uid_15',
            'name': req['name'],
            'content_type': req['content_type'],
            'icon': req['icon'],
            'cover_mode': req['cover_mode'],
            'show_on_home': req['show_on_home'],
            'strict_kind': req['strict_kind'],
            'hide_for_kids': req['hide_for_kids'],
            'folders': req['folders'],
            'allowed_profile_ids': req['allowed_profile_ids'],
            'item_count': 0,
            'preview_posters': [],
          });
        } else if (key == kFiraCmdCustomLibrariesUpdate) {
          wire.settings[resultKey] = jsonEncode({
            'id': req['id'],
            'uid': 'uid_15',
            'name': req['name'],
            'content_type': req['content_type'],
            'icon': req['icon'],
            'cover_mode': req['cover_mode'],
            'show_on_home': req['show_on_home'],
            'strict_kind': req['strict_kind'],
            'hide_for_kids': req['hide_for_kids'],
            'folders': req['folders'],
            'allowed_profile_ids': req['allowed_profile_ids'],
            'item_count': 5,
            'preview_posters': [],
          });
        } else if (key == kFiraCmdCustomLibrariesRescan) {
          wire.settings[resultKey] = jsonEncode({
            'library_id': req['id'],
            'sources_scanned': 2,
            'added': 6,
            'updated': 2,
            'removed': 1,
          });
        } else if (key == kFiraCmdCustomLibrariesReorder) {
          wire.settings[resultKey] = jsonEncode({'ok': true});
        } else if (key == kFiraCmdCustomLibrariesDelete) {
          wire.settings[resultKey] = jsonEncode({'deleted': true});
        }
      };

      final created = await wire.createCustomLibrary(
        const FiraCustomLibraryInput(
          name: 'Anime Vault',
          contentType: 'anime',
          icon: 'animation',
          folders: [FiraCustomLibraryFolder(sourceId: 1, folderPath: '/Anime/')],
        ),
      );
      expect(created.id, 15);
      expect(created.name, 'Anime Vault');
      expect(created.folders.single.folderPath, 'Anime');

      final updated = await wire.updateCustomLibrary(
        15,
        const FiraCustomLibraryInput(
          name: 'Anime 4K',
          contentType: 'anime',
          icon: 'animation',
          folders: [FiraCustomLibraryFolder(sourceId: 1, folderPath: 'Anime/4K')],
        ),
      );
      expect(updated.name, 'Anime 4K');
      expect(updated.itemCount, 5);

      final report = await wire.rescanCustomLibrary(15);
      expect(report.sourcesScanned, 2);
      expect(report.added, 6);
      expect(report.removed, 1);

      await wire.reorderCustomLibraries([15, 7]);
      expect(await wire.deleteCustomLibrary(15), isTrue);
    });
  });

  group('Home "My Media" Shelf & HomeShelvesSheet', () {
    testWidgets('defaultHomeShelves enables myMediaLibraries and HomeShelvesSheet toggles it', (
      tester,
    ) async {
      final core = _CustomLibrariesFakeCore();
      expect(
        defaultHomeShelves().any(
          (s) => s.kind == HomeShelfKind.myMediaLibraries && s.enabled,
        ),
        isTrue,
      );

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          const HomeShelvesSheet(),
          core: core,
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(
        const Key('home_shelf_toggle_my_media_libraries'),
      );
      expect(toggle, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      final entry = container
          .read(homeShelvesConfigProvider)
          .firstWhere((s) => s.kind == HomeShelfKind.myMediaLibraries);
      expect(entry.enabled, isFalse);
    });

    testWidgets('HomePage renders 16:9 My Media cards, opens Library on tap, and supports Rescan/Delete', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _CustomLibrariesFakeCore()
        ..globalItems = [_media(1, 'Interstellar')]
        ..libraries = const [
          FiraCustomLibrary(
            id: 10,
            uid: 'lib_4k',
            name: '4K Remux',
            contentType: 'movie',
            icon: 'high_quality',
            accentColor: '#FFC14D',
            showOnHome: true,
            itemCount: 28,
          ),
          FiraCustomLibrary(
            id: 11,
            uid: 'lib_hidden',
            name: 'Hidden Archive',
            showOnHome: false,
            itemCount: 4,
          ),
        ];

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      FiraCustomLibrary? openedLibrary;
      await tester.pumpWidget(
        _wrapTestApp(
          HomePage(
            onOpenSources: () {},
            onOpenCustomLibrary: (lib) => openedLibrary = lib,
            initialContinueWatching: const [],
            initialNextUp: const [],
            initialRecent: core.globalItems,
          ),
          core: core,
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_custom_libraries_shelf')), findsOneWidget);
      expect(find.byKey(const Key('home_custom_library_card_10')), findsOneWidget);
      expect(find.byKey(const Key('home_custom_library_card_11')), findsNothing);
      expect(find.byKey(const Key('home_custom_library_create_card')), findsOneWidget);
      expect(find.text('28'), findsOneWidget);

      // Tap card -> activates custom library & invokes onOpenCustomLibrary
      await tester.tap(find.byKey(const Key('home_custom_library_card_10')));
      await tester.pumpAndSettle();
      expect(openedLibrary?.id, 10);
      expect(container.read(activeCustomLibraryIdProvider), 10);

      // Open overflow actions -> Rescan
      await tester.tap(find.byKey(const Key('home_custom_library_more_10')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('custom_library_menu_rescan_10')));
      await tester.pumpAndSettle();
      expect(core.rescannedLibraryIds, contains(10));

      // Open overflow actions -> Delete (safe confirmation mentions files never deleted)
      await tester.tap(find.byKey(const Key('home_custom_library_more_10')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('custom_library_menu_delete_10')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('custom_library_delete_confirm_dialog')),
        findsOneWidget,
      );
      expect(find.textContaining('never be deleted'), findsOneWidget);
      await tester.tap(find.byKey(const Key('custom_library_delete_confirm_btn')));
      await tester.pumpAndSettle();
      expect(core.lastDeletedId, 10);
      expect(container.read(activeCustomLibraryIdProvider), isNull);
    });

    testWidgets('Home card tap inside FiraAppShell switches directly to Library tab scoped to that library', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _CustomLibrariesFakeCore()
        ..globalItems = [_media(1, 'Global Movie')]
        ..libraries = const [
          FiraCustomLibrary(
            id: 21,
            uid: 'lib_anime',
            name: 'Anime Vault',
            contentType: 'anime',
            icon: 'animation',
            showOnHome: true,
            itemCount: 1,
          ),
        ]
        ..itemsByLibraryId[21] = [_media(201, 'Frieren', kind: 'series')]
        ..genresByLibraryId[21] = const [
          FiraGenreCount(id: 9, name: 'Fantasy', itemCount: 1),
        ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [firaCoreProvider.overrideWithValue(core)],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme().copyWith(platform: TargetPlatform.windows),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const FiraAppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('home_custom_library_card_21')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('library_custom_switcher_bar')), findsOneWidget);
      expect(find.text('Frieren'), findsWidgets);
      expect(find.text('Global Movie'), findsNothing);
    });
  });

  group('Custom Library Editor & Multi-Source Folder Picker', () {
    testWidgets('creates a multi-source library (whole source + subfolder) and rescans on save', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _CustomLibrariesFakeCore()
        ..sources = const [
          FiraSource(
            id: 1,
            kind: 'local',
            name: 'Local SSD',
            addresses: ['/media'],
            rootPath: '',
            enabled: true,
          ),
          FiraSource(
            id: 2,
            kind: 'smb',
            name: 'Home NAS',
            addresses: ['smb://nas.local/media'],
            rootPath: '',
            enabled: true,
          ),
        ]
        ..profiles = const [
          FiraUserProfile.defaultOwner,
          FiraUserProfile(
            id: 2,
            uid: 'kids',
            name: 'Kids',
            avatarColor: '#34C759',
            isKids: true,
            hasPin: false,
          ),
        ]
        ..listingsByKey['2:'] = const FiraSourceListing(
          folders: <String>['Anime', 'Docs'],
          videoFiles: 0,
        )
        ..listingsByKey['2:Anime'] = const FiraSourceListing(
          folders: <String>['4K'],
          videoFiles: 12,
        );

      CustomLibraryEditorResult? result;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                key: const Key('open_editor_btn'),
                onPressed: () async {
                  result = await showCustomLibraryEditorSheet(
                    ctx,
                    onPickCustomCoverForTest: () async => '/covers/anime.jpg',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_editor_btn')));
      await tester.pumpAndSettle();

      // Validation check: empty name -> shows error
      await tester.tap(find.byKey(const Key('custom_library_editor_save_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('custom_library_validation_error')),
        findsOneWidget,
      );

      // Enter name & select content type
      await tester.enterText(
        find.byKey(const Key('custom_library_name_field')),
        'Anime & 4K',
      );
      await tester.tap(find.byKey(const Key('custom_library_content_type_anime')));
      await tester.pumpAndSettle();

      // Bind Source 1 as whole source
      await tester.tap(find.byKey(const Key('custom_library_source_chip_1')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('custom_library_add_whole_source_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('custom_library_bound_folder_1_')),
        findsOneWidget,
      );

      // Switch to Source 2 -> Pick Subfolder via RemoteFolderPicker -> navigate into Anime
      await tester.tap(find.byKey(const Key('custom_library_source_chip_2')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('custom_library_pick_subfolder_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Anime').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check_rounded).last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('custom_library_bound_folder_2_Anime')),
        findsOneWidget,
      );

      // Pick custom cover, default view mode = backdrop, strictKind = true, hideForKids = true
      await tester.ensureVisible(
        find.byKey(const Key('custom_library_cover_custom')),
      );
      await tester.tap(find.byKey(const Key('custom_library_cover_custom')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('custom_library_pick_cover_btn')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('custom_library_view_mode_backdrop')),
      );
      await tester.tap(
        find.byKey(const Key('custom_library_view_mode_backdrop')),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('custom_library_strict_kind_switch')),
      );
      await tester.tap(
        find.byKey(const Key('custom_library_strict_kind_switch')),
      );
      await tester.ensureVisible(
        find.byKey(const Key('custom_library_hide_for_kids_switch')),
      );
      await tester.tap(
        find.byKey(const Key('custom_library_hide_for_kids_switch')),
      );
      await tester.pumpAndSettle();

      // Save -> creates library + rescans on save
      await tester.tap(find.byKey(const Key('custom_library_editor_save_btn')));
      await tester.pumpAndSettle();

      expect(result?.savedLibrary?.name, 'Anime & 4K');
      expect(core.lastCreatedInput?.contentType, 'anime');
      expect(core.lastCreatedInput?.coverMode, 'custom');
      expect(core.lastCreatedInput?.customCoverPath, '/covers/anime.jpg');
      expect(core.lastCreatedInput?.defaultViewMode, 'backdrop');
      expect(core.lastCreatedInput?.strictKind, isTrue);
      expect(core.lastCreatedInput?.hideForKids, isTrue);
      expect(core.lastCreatedInput?.folders, hasLength(2));
      expect(core.lastCreatedInput?.folders[0].sourceId, 1);
      expect(core.lastCreatedInput?.folders[0].folderPath, '');
      expect(core.lastCreatedInput?.folders[1].sourceId, 2);
      expect(core.lastCreatedInput?.folders[1].folderPath, 'Anime');
      expect(core.rescannedLibraryIds, contains(result!.savedLibrary!.id));
    });
  });

  group('LibraryPage Switcher, Scoped Browsing & TV DPAD Focus', () {
    testWidgets('switches between All and Custom Library, honors defaultViewMode, and supports Rescan/Delete', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _CustomLibrariesFakeCore()
        ..globalItems = [_media(1, 'Global Sci-Fi')]
        ..libraries = const [
          FiraCustomLibrary(
            id: 30,
            uid: 'lib_docs',
            name: 'Documentaries',
            contentType: 'mixed',
            icon: 'video_library',
            defaultViewMode: 'backdrop',
            itemCount: 1,
          ),
          FiraCustomLibrary(
            id: 31,
            uid: 'lib_empty',
            name: 'Empty Shelf',
            itemCount: 0,
          ),
        ]
        ..itemsByLibraryId[30] = [_media(301, 'Planet Earth III')]
        ..genresByLibraryId[30] = const [
          FiraGenreCount(id: 50, name: 'Documentary', itemCount: 1),
        ]
        ..itemsByLibraryId[31] = const [];

      await tester.pumpWidget(
        _wrapTestApp(LibraryPage(onOpenSources: () {}), core: core),
      );
      await tester.pumpAndSettle();

      // Initially showing All
      expect(find.text('Global Sci-Fi'), findsWidgets);
      expect(find.text('Planet Earth III'), findsNothing);

      // Switch to Documentaries -> scoped items + defaultViewMode = backdrop
      await tester.tap(find.byKey(const Key('library_switcher_lib_30')));
      await tester.pumpAndSettle();

      expect(find.text('Planet Earth III'), findsWidgets);
      expect(find.text('Global Sci-Fi'), findsNothing);
      expect(find.byType(LibraryBackdropCard), findsOneWidget);
      expect(core.calls, contains('listCustomLibraryGenres:30'));

      // Quick Rescan button
      await tester.tap(find.byKey(const Key('library_active_rescan_btn')));
      await tester.pumpAndSettle();
      expect(core.rescannedLibraryIds, contains(30));

      // Switch to Empty Shelf -> renders CustomLibraryEmptyState
      await tester.tap(find.byKey(const Key('library_switcher_lib_31')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('custom_library_empty_31')), findsOneWidget);

      // Quick Delete button -> safe confirmation -> returns to All
      await tester.tap(find.byKey(const Key('library_active_delete_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('custom_library_delete_confirm_btn')));
      await tester.pumpAndSettle();
      expect(core.lastDeletedId, 31);
      expect(find.text('Global Sci-Fi'), findsWidgets);
    });

    testWidgets('TV DPAD focus activates Home My Media cards & context menu key opens actions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _CustomLibrariesFakeCore()
        ..globalItems = [_media(1, 'Dune')]
        ..libraries = const [
          FiraCustomLibrary(
            id: 40,
            uid: 'lib_tv',
            name: '4K Cinema',
            showOnHome: true,
            itemCount: 12,
          ),
        ];

      FiraCustomLibrary? opened;
      await tester.pumpWidget(
        _wrapTestApp(
          HomePage(
            onOpenSources: () {},
            onOpenCustomLibrary: (lib) => opened = lib,
            initialContinueWatching: const [],
            initialNextUp: const [],
            initialRecent: core.globalItems,
          ),
          core: core,
          uiProfile: UiProfile.tv,
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('home_custom_library_card_40'));
      expect(card, findsOneWidget);
      final focusNode = tester
          .widget<Focus>(
            find.descendant(of: card, matching: find.byType(Focus)).first,
          )
          .focusNode!;
      focusNode.requestFocus();
      await tester.pumpAndSettle();

      // Pressing Enter activates the card
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened?.id, 40);

      // Pressing contextMenu opens the TV action sheet (Rescan / Edit / Delete)
      focusNode.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('custom_library_menu_rescan_40')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('custom_library_menu_edit_40')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('custom_library_menu_delete_40')),
        findsOneWidget,
      );
    });
  });
}
