import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/search/pinyin_suggestion_bar.dart';
import 'package:fira_player/src/features/search/search_profile_helper.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

FiraMediaItem _item(int id, String title, {int? year}) => FiraMediaItem(
  id: id,
  uid: 'movie:$id',
  kind: 'movie',
  title: title,
  year: year,
  durationMs: 7200000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

Widget _wrap(Widget child) => MaterialApp(
  theme: firaDarkTheme(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  test('buildLocalPinyinSuggestions deduplicates, prioritizes local library, and suppresses redundant visible non-CJK titles', () {
    final suggestions = buildLocalPinyinSuggestions(
      query: 'll',
      libraryResults: [
        _item(1, '流浪地球', year: 2019),
        _item(2, '流浪地球', year: 2019),
        _item(3, '龙猫', year: 1988),
      ],
      recentHistory: ['流浪地球', 'll2', '星际穿越'],
      visibleLibraryIds: const {1, 2, 3},
      maxItems: 5,
    );

    expect(suggestions.map((s) => s.label).toList(), [
      '流浪地球',
      '龙猫',
      'll2',
    ]);
    expect(suggestions[0].source, PinyinSuggestionSource.localLibrary);
    expect(suggestions[0].subtitle, '2019');
    expect(suggestions[2].source, PinyinSuggestionSource.localHistory);

    // Non-CJK query matching non-CJK title already visible in the grid is suppressed.
    final nonCjkVisible = buildLocalPinyinSuggestions(
      query: 'dune',
      libraryResults: [
        _item(10, 'Dune: Part Two', year: 2024),
        _item(11, '沙丘', year: 2021),
      ],
      recentHistory: const ['dune messiah'],
      visibleLibraryIds: const {10, 11},
    );
    expect(nonCjkVisible.map((s) => s.label).toList(), ['沙丘', 'dune messiah']);

    // When grid is hidden (e.g. People/Remote tab -> visibleLibraryIds empty), title is preserved.
    final nonCjkHiddenGrid = buildLocalPinyinSuggestions(
      query: 'dune',
      libraryResults: [_item(10, 'Dune: Part Two', year: 2024)],
      recentHistory: const [],
      visibleLibraryIds: const {},
    );
    expect(nonCjkHiddenGrid.map((s) => s.label).toList(), ['Dune: Part Two']);
  });

  test('resolveRecentSearchQueriesSettingKey isolates Kids/non-owner profiles', () {
    const owner = FiraUserProfile.defaultOwner;
    const kids = FiraUserProfile(
      id: 2,
      uid: 'kids-2',
      name: 'Kids',
      avatarColor: '#34C759',
      isKids: true,
      hasPin: false,
    );

    expect(
      resolveRecentSearchQueriesSettingKey(null),
      searchRecentQueriesSettingKey,
    );
    expect(
      resolveRecentSearchQueriesSettingKey(owner),
      searchRecentQueriesSettingKey,
    );
    expect(
      resolveRecentSearchQueriesSettingKey(kids),
      '$searchRecentQueriesSettingKey.profile_2',
    );
  });

  testWidgets('PinyinSuggestionBar uses AnimatedSize, >=44dp tap target, collapses when empty, and invokes callback on tap', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        PinyinSuggestionBar(
          suggestions: const [],
          onSelectSuggestion: (_) {},
        ),
      ),
    );
    expect(find.byType(AnimatedSize), findsOneWidget);
    expect(find.byKey(const Key('pinyin_suggestion_bar')), findsNothing);

    PinyinSuggestionItem? picked;
    final items = const [
      PinyinSuggestionItem(
        label: '千与千寻',
        query: '千与千寻',
        source: PinyinSuggestionSource.localLibrary,
        itemId: 7,
        subtitle: '2001',
      ),
      PinyinSuggestionItem(
        label: 'qyqx',
        query: 'qyqx',
        source: PinyinSuggestionSource.localHistory,
      ),
    ];
    await tester.pumpWidget(
      _wrap(
        PinyinSuggestionBar(
          suggestions: items,
          onSelectSuggestion: (item) => picked = item,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('pinyin_suggestion_bar')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('pinyin_suggestion_bar'))).height,
      greaterThanOrEqualTo(44),
    );
    expect(
      tester
          .getSize(find.byKey(const Key('pinyin_suggestion_capsule_0')))
          .height,
      greaterThanOrEqualTo(44),
    );
    expect(find.text('千与千寻'), findsOneWidget);
    expect(find.text('2001'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pinyin_suggestion_capsule_0')));
    await tester.pump();
    expect(picked?.itemId, 7);
    expect(picked?.query, '千与千寻');
  });
}
