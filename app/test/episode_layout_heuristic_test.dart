import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/episode_layout_heuristic.dart';
import 'package:fira_player/src/features/library/media_detail_episode_card.dart';
import 'package:fira_player/src/features/library/media_detail_episodes_section.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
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

    // A single moderately long title in an otherwise normal season must keep 16:9 stills.
    final singleLongTitleSeason = analyzeEpisodeTitleStrings([
      'Pilot',
      'Broken Mirror',
      'Signal Lost',
      'Shadows in the Deep',
      'The Long Journey Through the Endless Winter Night',
    ]);
    expect(singleLongTitleSeason.mode, EpisodeAdaptiveLayoutMode.standardCards);
    expect(singleLongTitleSeason.hasLongTitles, isFalse);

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

  testWidgets('WideTitleEpisodeCard renders full title, >=48dp watched toggle, and ExcludeFocus on TV', (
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
    var toggledWatched = false;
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
              onToggleWatched: () => toggledWatched = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('E07'), findsOneWidget);
    expect(find.text(ep.title), findsOneWidget);
    final toggleFinder = find.byKey(const Key('wide_episode_toggle_watched_99'));
    expect(toggleFinder, findsOneWidget);
    final toggleSize = tester.getSize(toggleFinder);
    expect(toggleSize.width, greaterThanOrEqualTo(44));
    expect(toggleSize.height, greaterThanOrEqualTo(44));

    await tester.tap(toggleFinder);
    await tester.pump();
    expect(toggledWatched, isTrue);

    await tester.tap(find.text('E07'));
    await tester.pump();
    expect(tapped, isTrue);

    // On TV, the watched toggle is wrapped in ExcludeFocus(excluding: true) to avoid double stops.
    await tester.pumpWidget(
      MaterialApp(
        theme: firaDarkTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 520,
            child: WideTitleEpisodeCard(
              episode: ep,
              fallbackIndex: 7,
              maxTitleLines: 3,
              isTv: true,
              onTap: () {},
              onToggleWatched: () {},
            ),
          ),
        ),
      ),
    );
    final excludeFocus = tester.widget<ExcludeFocus>(
      find.ancestor(
        of: find.byKey(const Key('wide_episode_toggle_watched_99')),
        matching: find.byType(ExcludeFocus),
      ).first,
    );
    expect(excludeFocus.excluding, isTrue);
  });

  testWidgets('MediaDetailEpisodesSection does not overflow at textScale 1.5 with wide titles + progress and respects zh_Hant & ja locales', (
    tester,
  ) async {
    const longEpisodes = [
      FiraMediaItem(
        id: 201,
        uid: 'ep:201',
        kind: 'episode',
        seasonNo: 1,
        episodeNo: 1,
        title: '关于在地下城寻求邂逅是否搞错了什么 超长副标题剧场特别篇第一回',
        durationMs: 3600000,
        positionMs: 1800000,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 202,
        uid: 'ep:202',
        kind: 'episode',
        seasonNo: 1,
        episodeNo: 2,
        title: '即使是在遥远的异世界也要认真工作并且探索深海奥秘的奇妙大冒险',
        durationMs: 3600000,
        positionMs: 3600000,
        isWatched: true,
        isFavorite: false,
        childCount: 0,
      ),
    ];

    // 1) Wide title grid at 1.5x text scale with progress bar — zero overflow.
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: firaDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 800),
            textScaler: TextScaler.linear(1.5),
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MediaDetailEpisodesSection(
                seasonKeys: const [1],
                groupedSeasons: const {1: longEpisodes},
                activeSeason: 1,
                onSelectSeason: (_) {},
                onPlayEpisode: (_, _) {},
                onToggleEpisodeWatched: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('episode_wide_title_grid_view')), findsOneWidget);
    expect(find.text('未觀看 (1)'), findsOneWidget); // zh_Hant, not Simplified 未观看
    expect(tester.takeException(), isNull);

    // 2) Japanese locale on 16:9 card — no English leaks.
    const jaEp = FiraMediaItem(
      id: 301,
      uid: 'ep:301',
      kind: 'episode',
      seasonNo: 1,
      episodeNo: 1,
      title: '旅立ち',
      durationMs: 1440000,
      positionMs: 720000,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ja'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: firaDarkTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: MediaDetailEpisodeCard(
              episode: jaEp,
              fallbackIndex: 1,
              zh: false,
              onTap: () {},
              onToggleWatched: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('残り'), findsOneWidget);
    expect(find.textContaining('left'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
