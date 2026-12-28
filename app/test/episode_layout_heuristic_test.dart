import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/episode_layout_heuristic.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('computeVisualTextWidth weights CJK as 2 and ASCII as 1', () {
    expect(computeVisualTextWidth(''), 0);
    expect(computeVisualTextWidth('Pilot'), 5);
    expect(computeVisualTextWidth('葬送的芙莉莲'), 12);
    expect(computeVisualTextWidth('第01集 A'), 8);
  });

  test('analyzeEpisodeTitleStrings selects compact, standard, and wide modes', () {
    final compact = analyzeEpisodeTitleStrings(['E01', 'E02', '第3集', '4']);
    expect(compact.mode, EpisodeAdaptiveLayoutMode.compactNumberGrid);
    expect(compact.hasLongTitles, isFalse);
    expect(compact.recommendedColumns(1200), 12);
    // Card fallback must never crush 16:9 thumbnail cards into 12 columns.
    expect(compact.recommendedCardColumns(1200), 3);
    expect(compact.recommendedCardColumns(720), 2);
    expect(compact.recommendedCardColumns(380), 1);

    final standard = analyzeEpisodeTitleStrings([
      'Pilot',
      'Broken Mirror',
      'Signal Lost',
    ]);
    expect(standard.mode, EpisodeAdaptiveLayoutMode.standardCards);
    expect(standard.recommendedColumns(1200), 3);

    final longCjk = analyzeEpisodeTitleStrings([
      '关于在地下城寻求邂逅是否搞错了什么 特别篇',
      '第02话 即使是在遥远的异世界也要认真工作',
    ]);
    expect(longCjk.mode, EpisodeAdaptiveLayoutMode.wideTitleCards);
    expect(longCjk.hasLongTitles, isTrue);
    expect(longCjk.recommendedColumns(1200), 2);
    expect(longCjk.recommendedColumns(520), 1);
    expect(longCjk.recommendedTitleMaxLines, 3);
  });

  testWidgets('WideTitleEpisodeCard renders full multi-line episode title', (
    tester,
  ) async {
    const ep = FiraMediaItem(
      id: 99,
      uid: 'ep:99',
      kind: 'episode',
      episodeNo: 7,
      title: 'A Very Long Documentary Episode Title About Deep Ocean Exploration',
      durationMs: 3600000,
      positionMs: 1200000,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: firaDarkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: WideTitleEpisodeCard(
              episode: ep,
              fallbackIndex: 7,
              maxTitleLines: 3,
              isTv: false,
              onTap: () => tapped = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('E07'), findsOneWidget);
    expect(find.text(ep.title), findsOneWidget);
    await tester.tap(find.byKey(const Key('episode_wide_title_card_99')));
    await tester.pump();
    expect(tapped, isTrue);
  });
}
