import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ExtrasFakeCore extends FiraCoreService {
  _ExtrasFakeCore({required this.details, required this.targets});

  final Map<int, FiraMediaDetail> details;
  final Map<int, FiraPlaybackTarget> targets;

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async => details[itemId];

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async =>
      targets[itemId];
}

Widget _wrapTestApp(
  Widget child, {
  required FiraCoreService core,
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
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
}

FiraMediaDetail _movieWithExtrasDetail() {
  const movie = FiraMediaItem(
    id: 10,
    uid: 'movie:dune-2021',
    kind: 'movie',
    title: 'Dune',
    year: 2021,
    overview: 'A mythic and emotionally charged hero journey.',
    rating: 8.1,
    durationMs: 9300000,
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  );
  return const FiraMediaDetail(
    summary: movie,
    container: 'mkv',
    fileSize: 20000000000,
    episodes: [
      FiraMediaItem(
        id: 11,
        uid: 'extra:behind_the_scenes:abc1',
        kind: 'other',
        parentId: 10,
        seasonNo: 0,
        title: 'Behind the Scenes',
        durationMs: 840000,
        resolutionBadge: '1080p',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 12,
        uid: 'extra:trailer:abc2',
        kind: 'other',
        parentId: 10,
        seasonNo: 0,
        title: 'Official',
        durationMs: 150000,
        resolutionBadge: '4K',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 13,
        uid: 'extra:bonus:abc3',
        kind: 'other',
        parentId: 10,
        seasonNo: 0,
        title: 'Making Of',
        durationMs: 1200000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ],
  );
}

FiraMediaDetail _seriesWithExtrasDetail() {
  const series = FiraMediaItem(
    id: 20,
    uid: 'series:frieren',
    kind: 'series',
    title: 'Frieren',
    year: 2023,
    overview: 'An elf mage journeys after defeating the Demon King.',
    rating: 9.2,
    durationMs: 1440000,
    resolutionBadge: '1080p',
    videoCodec: 'av1',
    positionMs: 0,
    isWatched: false,
    isFavorite: true,
    childCount: 1,
  );
  return const FiraMediaDetail(
    summary: series,
    container: 'mkv',
    fileSize: 4000000000,
    episodes: [
      FiraMediaItem(
        id: 21,
        uid: 'ep:frieren-s01e01',
        kind: 'episode',
        parentId: 20,
        seasonNo: 1,
        episodeNo: 1,
        title: 'The Journey Ends',
        durationMs: 1440000,
        resolutionBadge: '1080p',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 22,
        uid: 'extra:ncop_nced:def1',
        kind: 'other',
        parentId: 20,
        seasonNo: 0,
        title: 'NCOP01',
        durationMs: 90000,
        resolutionBadge: '1080p',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 23,
        uid: 'extra:trailer:def2',
        kind: 'other',
        parentId: 20,
        seasonNo: 0,
        title: 'PV01',
        durationMs: 105000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ],
  );
}

void main() {
  group('MediaDetailPage Extras & Specials shelf', () {
    testWidgets(
      'Movie detail renders Extras shelf with category pills and launches playback on tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final detail = _movieWithExtrasDetail();
        final launched = <VideoPlayerPage>[];
        final core = _ExtrasFakeCore(
          details: {detail.summary.id: detail},
          targets: const {
            11: FiraPlaybackTarget(
              itemId: 11,
              itemUid: 'extra:behind_the_scenes:abc1',
              title: 'Behind the Scenes',
              uri: '/media/Dune (2021)/Extras/Behind the Scenes.mkv',
              viaProxy: false,
              container: 'mkv',
              sizeBytes: 1024,
              resumePositionMs: 0,
              durationMs: 840000,
            ),
          },
        );

        await tester.pumpWidget(
          _wrapTestApp(
            MediaDetailPage(
              initialItem: detail.summary,
              initialDetail: detail,
              initialSimilarItems: const [],
              initialVersions: const [],
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('media_detail_extras_section')), findsOneWidget);
        expect(find.text('Extras & Specials'), findsOneWidget);
        // Movie with extras must NOT be misclassified as a TV series with Episodes section
        expect(find.text('Episodes'), findsNothing);

        // Category pills & titles
        expect(find.byKey(const Key('extra_category_pill_11')), findsOneWidget);
        expect(find.byKey(const Key('extra_category_pill_12')), findsOneWidget);
        expect(find.text('Trailer'), findsOneWidget);
        expect(find.text('Official'), findsOneWidget);
        expect(find.text('Making Of'), findsOneWidget);

        // 1-tap launches VideoPlayerPage for that extra
        await tester.ensureVisible(find.byKey(const Key('extra_card_11')));
        await tester.tap(find.byKey(const Key('extra_card_11')));
        await tester.pumpAndSettle();

        expect(launched, hasLength(1));
        expect(launched.single.target.itemId, 11);
        expect(launched.single.target.title, 'Behind the Scenes');
      },
    );

    testWidgets(
      'Series detail separates regular episodes from Extras shelf and launches extra playback',
      (tester) async {
        tester.view.physicalSize = const Size(520, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final detail = _seriesWithExtrasDetail();
        final launched = <VideoPlayerPage>[];
        final core = _ExtrasFakeCore(
          details: {detail.summary.id: detail},
          targets: const {
            22: FiraPlaybackTarget(
              itemId: 22,
              itemUid: 'extra:ncop_nced:def1',
              title: 'NCOP01',
              uri: '/media/Frieren/Extras/NCOP01.mkv',
              viaProxy: false,
              container: 'mkv',
              sizeBytes: 1024,
              resumePositionMs: 0,
              durationMs: 90000,
            ),
          },
        );

        await tester.pumpWidget(
          _wrapTestApp(
            MediaDetailPage(
              initialItem: detail.summary,
              initialDetail: detail,
              initialSimilarItems: const [],
              initialVersions: const [],
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Regular episode renders in Season 1, while Extras render in their own shelf
        expect(find.text('The Journey Ends'), findsOneWidget);
        final extrasFinder = find.byKey(
          const Key('media_detail_extras_section'),
        );
        await tester.scrollUntilVisible(
          extrasFinder,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(extrasFinder, findsOneWidget);
        expect(find.text('NCOP / NCED'), findsOneWidget);
        expect(find.text('NCOP01'), findsOneWidget);
        expect(find.text('PV01'), findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('extra_card_22')));
        await tester.tap(find.byKey(const Key('extra_card_22')));
        await tester.pumpAndSettle();

        expect(launched, hasLength(1));
        expect(launched.single.target.itemId, 22);
        expect(launched.single.target.title, 'NCOP01');
      },
    );

    test('4-locale extras copy covers en, zh-Hans, zh-Hant, and ja', () {
      expect(extrasSectionTitle(const Locale('en')), 'Extras & Specials');
      expect(extrasSectionTitle(const Locale('zh')), '特典与花絮');
      expect(
        extrasSectionTitle(
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ),
        '特典與花絮',
      );
      expect(extrasSectionTitle(const Locale('ja')), '特典・映像特典');

      expect(
        extraKindBadgeLabel(const Locale('zh'), 'behind_the_scenes'),
        '幕后花絮',
      );
      expect(
        extraKindBadgeLabel(const Locale('ja'), 'trailer'),
        '予告編',
      );
      expect(
        extraKindBadgeLabel(const Locale('en'), 'ncop_nced'),
        'NCOP / NCED',
      );
    });
  });
}
