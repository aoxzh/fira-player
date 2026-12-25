import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_player_bridge_ext.dart';
import 'package:fira_player/src/features/player/player_online_subtitle_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapSheet(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  );
}

FiraCoreService _offlineCore() => FiraCoreService(
  nativeInitializer: () => Future<int>.error(StateError('offline test stub')),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HanSub Multi-Provider Online Subtitle Sheet', () {
    testWidgets(
      'displays provider badges (SubtitleCat/Thunder/Shooter) and format badges',
      (tester) async {
        final core = _offlineCore();
        setFiraPlayerBridgeTestDelegate(
          core,
          FiraPlayerBridgeTestDelegate(
            onSearchOnlineSubtitles: ({
              int? itemId,
              String? title,
              String? imdbId,
              int? tmdbId,
              int? season,
              int? episode,
              required List<String> languages,
            }) async {
              return const [
                FiraOnlineSubtitleResult(
                  provider: 'thunder',
                  id: 'th-1',
                  fileId: 'https://subtitle.v.geilijiasu.com/1.ass',
                  fileName: 'Dune.2021.chs.ass',
                  language: 'zh-cn',
                  format: 'ass',
                  rating: 9.0,
                  downloadCount: 0,
                  moviehashMatch: true,
                ),
                FiraOnlineSubtitleResult(
                  provider: 'subtitlecat',
                  id: 'subcat-0-zh-cn',
                  fileId: 'subcat-f1',
                  fileName: 'Dune.2021 [简中].srt',
                  language: 'zh-cn',
                  format: 'srt',
                  downloadCount: 0,
                ),
                FiraOnlineSubtitleResult(
                  provider: 'shooter',
                  id: 'sh-0',
                  fileId: 'https://www.shooter.cn/api/subapi.php?fetch=abc',
                  fileName: 'Dune.2021.shooter_1.srt',
                  language: 'zh-cn',
                  format: 'srt',
                  downloadCount: 0,
                  moviehashMatch: true,
                ),
              ];
            },
            onDownloadOnlineSubtitle: ({
              required FiraOnlineSubtitleResult subtitle,
              int? saveNextToItemId,
            }) async {
              return FiraOnlineSubtitleDownload(
                provider: subtitle.provider,
                fileId: subtitle.fileId,
                fileName: subtitle.fileName,
                format: subtitle.format,
                contentUtf8: '1\n00:00:01,000 --> 00:00:03,000\n沙丘\n',
              );
            },
          ),
        );

        SubtitleTrack? mounted;
        await tester.pumpWidget(
          _wrapSheet(
            PlayerOnlineSubtitleSheet(
              core: core,
              itemId: 12,
              initialTitle: 'Dune',
              onSubtitleReady: (track, _) => mounted = track,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Online Subtitles'), findsOneWidget);
        expect(find.text('Thunder'), findsOneWidget);
        expect(find.text('SubtitleCat'), findsOneWidget);
        expect(find.text('Shooter'), findsOneWidget);
        expect(find.text('ASS'), findsOneWidget);
        expect(find.text('SRT'), findsNWidgets(2));
        expect(find.text('HASH MATCH'), findsNWidgets(2));

        await tester.tap(find.byKey(const Key('online_subtitle_dl_subcat-f1')));
        await tester.pumpAndSettle();
        expect(mounted, isNotNull);
        expect(mounted!.title, 'Dune.2021 [简中].srt');
      },
    );

    testWidgets(
      'shows Chinese provider badges (迅雷/射手/SubtitleCat) in zh locale',
      (tester) async {
        final core = _offlineCore();
        setFiraPlayerBridgeTestDelegate(
          core,
          FiraPlayerBridgeTestDelegate(
            onSearchOnlineSubtitles: ({
              int? itemId,
              String? title,
              String? imdbId,
              int? tmdbId,
              int? season,
              int? episode,
              required List<String> languages,
            }) async {
              return const [
                FiraOnlineSubtitleResult(
                  provider: 'thunder',
                  id: 'th-1',
                  fileId: 'th-f1',
                  fileName: '盗梦空间.ass',
                  language: 'zh-cn',
                  format: 'ass',
                  downloadCount: 0,
                  moviehashMatch: true,
                ),
                FiraOnlineSubtitleResult(
                  provider: 'shooter',
                  id: 'sh-1',
                  fileId: 'sh-f1',
                  fileName: '盗梦空间.srt',
                  language: 'zh-cn',
                  format: 'srt',
                  downloadCount: 0,
                ),
              ];
            },
          ),
        );

        await tester.pumpWidget(
          _wrapSheet(
            PlayerOnlineSubtitleSheet(
              core: core,
              itemId: 5,
              initialTitle: '盗梦空间',
              onSubtitleReady: (_, _) {},
            ),
            locale: const Locale('zh'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('在线字幕检索'), findsOneWidget);
        expect(find.text('迅雷'), findsOneWidget);
        expect(find.text('射手'), findsOneWidget);
        expect(find.text('哈希精确匹配'), findsOneWidget);
      },
    );

    testWidgets('shows actionable error only when all providers fail', (
      tester,
    ) async {
      final core = _offlineCore();
      setFiraPlayerBridgeTestDelegate(
        core,
        FiraPlayerBridgeTestDelegate(
          onSearchOnlineSubtitles: ({
            int? itemId,
            String? title,
            String? imdbId,
            int? tmdbId,
            int? season,
            int? episode,
            required List<String> languages,
          }) async {
            throw Exception('all subtitle providers failed (network offline)');
          },
        ),
      );

      await tester.pumpWidget(
        _wrapSheet(
          PlayerOnlineSubtitleSheet(
            core: core,
            itemId: 0,
            initialTitle: 'Inception',
            onSubtitleReady: (_, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('All subtitle providers failed'),
        findsOneWidget,
      );
    });
  });
}
