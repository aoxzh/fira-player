import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/settings/app_updater.dart';
import 'package:fira_player/src/features/stats/viewing_stats_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DesktopFakeCore extends FiraCoreService {
  @override
  Future<FiraViewingStats> viewingStats({int recentLimit = 12}) async =>
      const FiraViewingStats(
        totalMovies: 12,
        totalSeries: 3,
        totalEpisodes: 48,
        watchedCount: 9,
        favoriteCount: 4,
        totalWatchMs: 9000000,
        totalLibraryBytes: 120 * 1024 * 1024 * 1024,
        uhd4kCount: 5,
        hdrCount: 4,
        recentWatched: [
          FiraMediaItem(
            id: 1,
            uid: 'tmdb:movie:1',
            kind: 'movie',
            title: 'Blade Runner 2049',
            year: 2017,
            durationMs: 9000000,
            resolutionBadge: '4K',
            hdrBadge: 'HDR10',
            positionMs: 9000000,
            isWatched: true,
            isFavorite: true,
            childCount: 0,
          ),
        ],
      );

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 60,
  }) async {
    if (query.toLowerCase().contains('dune')) {
      return const [
        FiraMediaItem(
          id: 7,
          uid: 'tmdb:movie:7',
          kind: 'movie',
          title: 'Dune',
          year: 2021,
          durationMs: 9300000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ];
    }
    return const [];
  }
}

void main() {
  test('compareSemVer orders pre-releases and stable releases accurately', () {
    expect(compareSemVer('0.1.0', '0.1.0-alpha.1'), greaterThan(0));
    expect(compareSemVer('v0.2.0', '0.1.9'), greaterThan(0));
    expect(compareSemVer('0.1.0-alpha.2', '0.1.0-alpha.1'), greaterThan(0));
    expect(compareSemVer('1.0.0', 'v1.0.0'), 0);
  });

  testWidgets('viewing stats page displays aggregated metrics and history', (
    tester,
  ) async {
    final fake = _DesktopFakeCore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: firaDarkTheme(),
          home: const ViewingStatsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Viewing Stats'), findsOneWidget);
    expect(find.text('2h 30m'), findsOneWidget);
    expect(find.text('5 / 4'), findsOneWidget);
    expect(find.text('Blade Runner 2049'), findsOneWidget);
  });

  testWidgets('command palette searches media and filters quick actions', (
    tester,
  ) async {
    final fake = _DesktopFakeCore();
    int? navigatedTab;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          theme: firaDarkTheme(),
          home: Scaffold(
            body: CommandPaletteDialog(
              onNavigateTab: (idx) => navigatedTab = idx,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'dune');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(find.text('Dune'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Settings');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Settings'));
    await tester.pumpAndSettle();
    expect(navigatedTab, 4);
  });
}