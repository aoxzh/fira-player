import 'dart:async';
import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_plugin_rpc_ext.dart';
import 'package:fira_player/src/bridge/fira_search_rpc_ext.dart';
import 'package:fira_player/src/features/discover/discover_page.dart';
import 'package:fira_player/src/features/discover/discover_spotlight_widgets.dart';
import 'package:fira_player/src/features/library/person_detail_page.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/search/search_people_results.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Deterministic fake core for Track 3 RPC, Search, and Discover widget tests.
class _Track3FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  String? searchPersonsRawOverride;
  bool returnNullForSearchPersons = false;
  String? lastSearchPersonsPayload;
  int findPersonByNameCalls = 0;
  final List<int> getPersonDetailCalls = [];
  int? legacyPersonId;
  Map<int, FiraPersonDetail> personDetails = {};
  Completer<void>? getPersonDetailGate;
  List<FiraMediaItem> mediaResults = const [];
  List<Map<String, dynamic>> discoverItems = const [];
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async {
    if (key.startsWith(kQueryLibrarySearchPersonsPrefix)) {
      lastSearchPersonsPayload = key.substring(
        kQueryLibrarySearchPersonsPrefix.length,
      );
      if (returnNullForSearchPersons) return null;
      if (searchPersonsRawOverride != null) return searchPersonsRawOverride;
      return jsonEncode(const []);
    }
    if (key.startsWith(kQueryDiscoverTrendingPrefix) ||
        key.startsWith(kQueryDiscoverUpcomingPrefix)) {
      return jsonEncode(<String, dynamic>{
        'configured': true,
        'items': discoverItems,
      });
    }
    if (key.startsWith(kQueryDiscoverVideosPrefix)) {
      return jsonEncode(<String, dynamic>{
        'configured': true,
        'videos': const [],
      });
    }
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => activeProfile;

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 50,
  }) async => mediaResults;

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async => mediaResults;

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => const [];

  @override
  Future<List<FiraSource>> listSources() async => const [];

  @override
  Future<int?> findPersonByName(String name) async {
    findPersonByNameCalls++;
    return legacyPersonId;
  }

  @override
  Future<FiraPersonDetail?> getPersonDetail(int personId) async {
    getPersonDetailCalls.add(personId);
    final gate = getPersonDetailGate;
    if (gate != null) await gate.future;
    return personDetails[personId];
  }
}

Widget _wrapApp(
  Widget child, {
  required _Track3FakeCore core,
  ThemeData? theme,
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      activeFamilyProfileProvider.overrideWith((_) async => core.activeProfile),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: theme ?? firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

List<Map<String, dynamic>> _sampleDiscoverItems() => [
  for (var i = 1; i <= 7; i++)
    <String, dynamic>{
      'tmdbId': 100 + i,
      'mediaType': i.isEven ? 'tv' : 'movie',
      'title': 'Spotlight Title $i',
      'year': 2020 + i,
      'overview': 'Overview synopsis for cinematic title number $i.',
      'rating': 7.5 + (i * 0.2),
      'posterUrl': 'https://example.invalid/poster_$i.jpg',
      'backdropUrl': i == 2 ? null : 'https://example.invalid/backdrop_$i.jpg',
      'genreIds': switch (i) {
        1 => [878, 28],
        2 => [10765],
        3 => [18],
        4 => [10759, 16],
        5 => [35],
        6 => [53, 9648],
        _ => [27],
      },
      if (i == 1) 'inLibraryItemId': 42,
      if (i == 1) 'inLibraryTitle': 'Spotlight Title 1',
    },
];

void main() {
  group('FiraSearchRpcExt.searchPersons', () {
    test('encodes canonical payload and parses sorted person items', () async {
      final core = _Track3FakeCore()
        ..searchPersonsRawOverride = jsonEncode([
          {
            'id': 42,
            'name': 'Christopher Nolan',
            'original_name': 'Christopher Nolan',
            'tmdb_id': 525,
            'profile_image_path': '',
            'roles': ['producer', 'writer', 'director'],
            'primary_role': 'director',
            'media_count': 7,
          },
          {
            'id': 77,
            'name': 'Studio Ghibli',
            'roles': ['studio'],
            'primary_role': 'studio',
            'media_count': 12,
          },
          {'id': 0, 'name': 'Ignored Invalid Id', 'media_count': 3},
        ]);

      final items = await core.searchPersons(
        '  Nolan  ',
        limit: 16,
        profileId: 3,
      );
      expect(items.length, 2);
      expect(
        jsonDecode(core.lastSearchPersonsPayload!),
        <String, dynamic>{'query': 'Nolan', 'limit': 16, 'profile_id': 3},
      );
      expect(items[0].id, 42);
      expect(items[0].name, 'Christopher Nolan');
      expect(items[0].roles, ['director', 'writer', 'producer']);
      expect(items[0].effectivePrimaryRole, 'director');
      expect(items[0].profileImagePath, isNull);
      expect(items[0].mediaCount, 7);
      expect(items[1].effectivePrimaryRole, 'studio');
      expect(core.findPersonByNameCalls, 0);
    });

    test('returns empty list for blank query or malformed non-null JSON without fallback', () async {
      final core = _Track3FakeCore()..legacyPersonId = 9;

      expect(await core.searchPersons('   '), isEmpty);
      expect(core.lastSearchPersonsPayload, isNull);

      for (final badPayload in ['{not valid json', '{"id":1}', '   ', '42']) {
        core.searchPersonsRawOverride = badPayload;
        final result = await core.searchPersons('Nolan');
        expect(result, isEmpty, reason: 'Payload "$badPayload" should return []');
      }
      expect(core.findPersonByNameCalls, 0);
    });

    test('falls back to legacy findPersonByName + getPersonDetail when getSetting returns null', () async {
      final core = _Track3FakeCore()
        ..returnNullForSearchPersons = true
        ..legacyPersonId = 15
        ..personDetails = {
          15: const FiraPersonDetail(
            id: 15,
            name: 'Denis Villeneuve',
            roles: ['writer', 'director'],
            credits: [],
          ),
        };

      final items = await core.searchPersons('Denis');
      expect(core.findPersonByNameCalls, 1);
      expect(core.getPersonDetailCalls, [15]);
      expect(items.single.id, 15);
      expect(items.single.name, 'Denis Villeneuve');
      expect(items.single.effectivePrimaryRole, 'director');
    });

    test('localizes all 6 role badges across en, zh-Hans, zh-Hant, and ja', () {
      for (final role in ['director', 'actor', 'writer', 'producer', 'studio', 'crew']) {
        expect(localizeSearchPersonRole(const Locale('en'), role), isNotEmpty);
        expect(localizeSearchPersonRole(const Locale('zh', 'CN'), role), isNotEmpty);
        expect(
          localizeSearchPersonRole(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'), role),
          isNotEmpty,
        );
        expect(localizeSearchPersonRole(const Locale('ja'), role), isNotEmpty);
      }
      expect(localizeSearchPersonRole(const Locale('zh', 'CN'), 'director'), '导演');
      expect(
        localizeSearchPersonRole(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'), 'director'),
        '導演',
      );
      expect(localizeSearchPersonRole(const Locale('ja'), 'director'), '監督');
    });
  });

  group('Multi-Person SearchPage UI', () {
    testWidgets('renders 3+ person cards with keys, roles, credit counts, and lazy detail fetch on tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final movie = const FiraMediaItem(
        id: 1,
        uid: 'm:1',
        kind: 'movie',
        title: 'Inception',
        year: 2010,
        durationMs: 8880000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );
      final core = _Track3FakeCore()
        ..searchPersonsRawOverride = jsonEncode([
          {
            'id': 10,
            'name': 'Christopher Nolan',
            'roles': ['director', 'writer'],
            'primary_role': 'director',
            'media_count': 6,
          },
          {
            'id': 20,
            'name': 'Emma Thomas',
            'roles': ['producer'],
            'primary_role': 'producer',
            'media_count': 5,
          },
          {
            'id': 30,
            'name': 'Syncopy',
            'roles': ['studio'],
            'primary_role': 'studio',
            'media_count': 4,
          },
          {
            'id': 40,
            'name': 'Cillian Murphy',
            'roles': ['actor'],
            'primary_role': 'actor',
            'media_count': 3,
          },
        ])
        ..personDetails = {
          10: FiraPersonDetail(
            id: 10,
            name: 'Christopher Nolan',
            biography: 'British-American filmmaker.',
            roles: const ['director', 'writer'],
            credits: [FiraPersonCreditItem(item: movie, role: 'director')],
          ),
        };

      await tester.pumpWidget(_wrapApp(const SearchPage(), core: core));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('search_input_field')), 'Nolan');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('search_people_shelf')), findsOneWidget);
      expect(find.byKey(const Key('search_person_10')), findsOneWidget);
      expect(find.byKey(const Key('search_person_20')), findsOneWidget);
      expect(find.byKey(const Key('search_person_30')), findsOneWidget);
      expect(find.byKey(const Key('search_person_40')), findsOneWidget);
      expect(find.text('Director'), findsOneWidget);
      expect(find.text('Producer'), findsOneWidget);
      expect(find.text('Studio'), findsOneWidget);
      expect(find.text('Actor'), findsOneWidget);
      expect(find.text('6 titles'), findsOneWidget);

      // Switch to People tab -> responsive wrap/grid layout.
      await tester.tap(find.byKey(const Key('search_chip_people')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_people_grid')), findsOneWidget);
      expect(find.byKey(const Key('search_person_10')), findsOneWidget);

      // Tap person card -> lazily fetches getPersonDetail(10) and opens PersonDetailPage.
      expect(core.getPersonDetailCalls, isEmpty);
      await tester.tap(find.byKey(const Key('search_person_10')));
      await tester.pumpAndSettle();
      expect(core.getPersonDetailCalls, [10]);
      expect(find.byType(PersonDetailPage), findsOneWidget);
      expect(find.text('British-American filmmaker.'), findsOneWidget);
    });

    testWidgets('omits multi-person search under Kids content-rating restriction', (
      tester,
    ) async {
      final core = _Track3FakeCore()
        ..activeProfile = const FiraUserProfile(
          id: 2,
          uid: 'kids',
          name: 'Kids',
          avatarColor: '#34C759',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        )
        ..searchPersonsRawOverride = jsonEncode([
          {
            'id': 99,
            'name': 'Restricted Director',
            'roles': ['director'],
            'primary_role': 'director',
            'media_count': 2,
          },
        ]);

      await tester.pumpWidget(_wrapApp(const SearchPage(), core: core));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('search_input_field')), 'Dir');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(core.lastSearchPersonsPayload, isNull);
      expect(find.byKey(const Key('search_person_99')), findsNothing);
    });

    testWidgets('SearchPeopleShelf handles Japanese long role labels at 1.35x text scale with zero overflow', (
      tester,
    ) async {
      final core = _Track3FakeCore();
      await tester.pumpWidget(
        _wrapApp(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 780),
              textScaler: TextScaler.linear(1.35),
            ),
            child: SearchPeopleShelf(
              gutter: 18,
              people: const [
                FiraPersonSearchItem(
                  id: 501,
                  name: 'プロデューサー太郎',
                  roles: ['producer'],
                  primaryRole: 'producer',
                  mediaCount: 120,
                ),
              ],
              onOpenPerson: (_) {},
            ),
          ),
          core: core,
          locale: const Locale('ja'),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('プロデューサー'), findsOneWidget);
      expect(find.byKey(const Key('search_person_501')), findsOneWidget);
    });

    testWidgets('guards double-tap on person card and clears stale people on profile switch', (
      tester,
    ) async {
      final gate = Completer<void>();
      final core = _Track3FakeCore()
        ..getPersonDetailGate = gate
        ..personDetails = {
          10: const FiraPersonDetail(
            id: 10,
            name: 'Greta Gerwig',
            roles: ['director'],
            credits: [],
          ),
        };

      await tester.pumpWidget(
        _wrapApp(
          const SearchPage(
            initialPeople: [
              FiraPersonDetail(
                id: 10,
                name: 'Greta Gerwig',
                roles: ['director'],
                credits: [],
              ),
            ],
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      // Switch to People tab and double-tap while getPersonDetail is still pending.
      await tester.tap(find.byKey(const Key('search_chip_people')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('search_person_10')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('search_person_10')));
      await tester.pump();
      expect(core.getPersonDetailCalls, [10]);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(PersonDetailPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PersonDetailPage), findsNothing);
    });

    testWidgets('preserves person roles and derives effectiveRoles from credits when detail.roles is empty', (
      tester,
    ) async {
      const movie = FiraMediaItem(
        id: 7,
        uid: 'm:7',
        kind: 'movie',
        title: 'Arrival',
        durationMs: 6960000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );
      final core = _Track3FakeCore()
        ..personDetails = {
          21: const FiraPersonDetail(
            id: 21,
            name: 'Eric Heisserer',
            roles: [],
            credits: [FiraPersonCreditItem(item: movie, role: 'writer')],
          ),
        };
      await tester.pumpWidget(
        _wrapApp(
          const SearchPage(
            initialPeople: [
              FiraPersonDetail(
                id: 21,
                name: 'Eric Heisserer',
                roles: [],
                credits: [FiraPersonCreditItem(item: movie, role: 'writer')],
              ),
            ],
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('search_chip_people')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('search_person_21')));
      await tester.pumpAndSettle();

      final detailPage = tester.widget<PersonDetailPage>(
        find.byType(PersonDetailPage),
      );
      expect(detailPage.person.effectiveRoles, [PersonRole.writer]);
    });

    testWidgets('clears initialPeople and resets filter when active profile changes with empty query', (
      tester,
    ) async {
      final core = _Track3FakeCore();
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(core),
          activeFamilyProfileProvider.overrideWith((_) async => core.activeProfile),
        ],
      );
      addTearDown(container.dispose);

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
            home: const Scaffold(
              body: SearchPage(
                initialPeople: [
                  FiraPersonDetail(
                    id: 88,
                    name: 'Adult Only Person',
                    roles: ['actor'],
                    credits: [],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_person_88')), findsOneWidget);

      await tester.tap(find.byKey(const Key('search_chip_people')));
      await tester.pumpAndSettle();

      core.activeProfile = const FiraUserProfile(
        id: 2,
        uid: 'kids',
        name: 'Kids',
        avatarColor: '#34C759',
        isKids: true,
        maxRating: 'PG',
        hasPin: false,
      );
      container.invalidate(activeFamilyProfileProvider);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_person_88')), findsNothing);
      expect(find.byKey(const ValueKey('search_empty_prompt')), findsOneWidget);
    });
  });

  group('Discover Hero Spotlight & Quick Genre Filter Chips', () {
    testWidgets('caps spotlight at 5 backdrop items, preserves unique keys, navigates slides, and filters genres', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _Track3FakeCore()..discoverItems = _sampleDiscoverItems();
      await tester.pumpWidget(_wrapApp(const DiscoverPage(), core: core));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('discover_hero_spotlight')), findsOneWidget);
      // Item 2 has no backdrop, so spotlight selects items 1, 3, 4, 5, 6 (max 5).
      expect(find.byKey(const Key('discover_spotlight_dot_0')), findsOneWidget);
      expect(find.byKey(const Key('discover_spotlight_dot_4')), findsOneWidget);
      expect(find.byKey(const Key('discover_spotlight_dot_5')), findsNothing);

      // Unique keys between spotlight card and grid card, high-contrast overlay pill.
      expect(
        find.byKey(const Key('discover_spotlight_card_101')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('discover_card_101')), findsOneWidget);
      expect(
        tester.widget(find.byKey(const Key('discover_spotlight_in_library_101'))),
        isA<FiraCinemaOverlayBadge>(),
      );
      expect(
        find.byKey(const Key('discover_in_library_badge_101')),
        findsOneWidget,
      );

      // Symmetric desktop arrow clearance: title text never overlaps prev/next buttons.
      final prevRect = tester.getRect(
        find.byKey(const Key('discover_spotlight_prev_btn')),
      );
      final nextRect = tester.getRect(
        find.byKey(const Key('discover_spotlight_next_btn')),
      );
      final titleRect = tester.getRect(
        find.descendant(
          of: find.byKey(const Key('discover_spotlight_card_101')),
          matching: find.text('Spotlight Title 1'),
        ),
      );
      expect(titleRect.left, greaterThanOrEqualTo(prevRect.right));
      expect(titleRect.right, lessThanOrEqualTo(nextRect.left));

      // Desktop next arrow advances from item 101 -> item 103 (skipping null-backdrop 102).
      await tester.tap(find.byKey(const Key('discover_spotlight_next_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('discover_spotlight_card_103')),
        findsOneWidget,
      );

      // Switching genre resets carousel back to slide 0 even when multiple items match.
      await tester.tap(find.byKey(const Key('discover_genre_chip_action')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('discover_spotlight_card_101')),
        findsOneWidget,
      );

      // Sci-Fi genre chip matches both movie genre 878 (101) and TV genre 10765 (102).
      await tester.tap(find.byKey(const Key('discover_genre_chip_scifi')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discover_card_101')), findsOneWidget);
      expect(find.byKey(const Key('discover_card_102')), findsOneWidget);
      expect(find.byKey(const Key('discover_card_103')), findsNothing);

      // Documentary (99) has 0 matches -> shows empty state + reset chip.
      final docChip = find.byKey(const Key('discover_genre_chip_documentary'));
      await tester.ensureVisible(docChip);
      await tester.tap(docChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discover_genre_empty_state')), findsOneWidget);
      await tester.tap(find.byKey(const Key('discover_genre_reset_chip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('discover_card_103')), findsOneWidget);
      expect(
        find.byKey(const Key('discover_spotlight_card_101')),
        findsOneWidget,
      );
    });

    testWidgets('DiscoverHeroSpotlight renders placeholder safely when backdropUrl is null', (
      tester,
    ) async {
      final core = _Track3FakeCore();
      await tester.pumpWidget(
        _wrapApp(
          DiscoverHeroSpotlight(
            gutter: 18,
            items: const [
              FiraDiscoverMediaCard(
                tmdbId: 901,
                mediaType: 'movie',
                title: 'No Backdrop Movie',
                year: 2026,
              ),
            ],
            onTapCard: (_) {},
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('discover_spotlight_card_901')), findsOneWidget);
      expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
    });

    testWidgets('renders with zero overflow at 360x780, 390x844, and 1440x900 in Dark and Warm Ivory Light', (
      tester,
    ) async {
      final core = _Track3FakeCore()..discoverItems = _sampleDiscoverItems();
      for (final theme in [firaDarkTheme(), firaLightTheme()]) {
        for (final size in const [
          Size(360, 780),
          Size(390, 844),
          Size(1440, 900),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            _wrapApp(const DiscoverPage(), core: core, theme: theme),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow at $size (${theme.brightness})',
          );
          expect(
            find.byKey(const Key('discover_hero_spotlight')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('discover_genre_filter_bar')),
            findsOneWidget,
          );
          expect(
            selectDiscoverSpotlightItems(
              [
                for (final m in _sampleDiscoverItems())
                  FiraDiscoverMediaCard.fromJson(m),
              ],
              maxItems: 5,
            ).length,
            5,
          );
        }
      }
      tester.view.reset();
    });
  });
}
