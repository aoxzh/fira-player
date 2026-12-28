import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/search/pinyin_suggestion_bar.dart';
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
  test('buildLocalPinyinSuggestions deduplicates and prioritizes local library', () {
    final suggestions = buildLocalPinyinSuggestions(
      query: 'll',
      libraryResults: [
        _item(1, '流浪地球', year: 2019),
        _item(2, '流浪地球', year: 2019),
        _item(3, '龙猫', year: 1988),
      ],
      recentHistory: ['流浪地球', 'll2', '星际穿越'],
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
  });

  testWidgets('PinyinSuggestionBar collapses when empty and invokes callback on tap', (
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

    expect(find.byKey(const Key('pinyin_suggestion_bar')), findsOneWidget);
    expect(find.text('千与千寻'), findsOneWidget);
    expect(find.text('2001'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pinyin_suggestion_capsule_0')));
    await tester.pump();
    expect(picked?.itemId, 7);
    expect(picked?.query, '千与千寻');
  });
}
