import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/danmaku_engine.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/subtitle_tools.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('zh')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  test('Danmaku parses Bilibili XML and Dandanplay JSON cleanly', () {
    const xml = '''
<i>
  <d p="12.5,1,25,16777215,0,0,0,0">高能预警 &amp; 来了！</d>
  <d p="5.0,5,25,16711680,0,0,0,0">顶部红字</d>
</i>
''';
    final xmlItems = parseBilibiliXmlDanmaku(xml);
    expect(xmlItems.length, 2);
    expect(xmlItems[0].timeSec, 5.0);
    expect(xmlItems[0].mode, DanmakuMode.top);
    expect(xmlItems[1].text, '高能预警 & 来了！');

    const json = '{"comments":[{"p":"3.2,4,65280","m":"底部弹幕"}]}';
    final jsonItems = parseJsonDanmaku(json);
    expect(jsonItems.length, 1);
    expect(jsonItems[0].mode, DanmakuMode.bottom);
    expect(jsonItems[0].text, '底部弹幕');
  });

  test('OP/ED chapter skip detector recognizes English, Chinese, and Japanese chapters', () {
    const chapters = [
      FiraPlayerChapter(index: 0, title: '片头 OP', start: Duration.zero),
      FiraPlayerChapter(index: 1, title: '正片 Part A', start: Duration(seconds: 90)),
      FiraPlayerChapter(index: 2, title: 'Ending Credits', start: Duration(minutes: 22)),
    ];
    final segs = detectChapterSkipSegments(chapters, const Duration(minutes: 24));
    expect(segs.length, 2);
    expect(segs[0].kind, FiraSkipSegmentKind.intro);
    expect(segs[0].contains(const Duration(seconds: 45)), isTrue);
    expect(segs[1].kind, FiraSkipSegmentKind.outro);
    expect(segs[1].contains(const Duration(minutes: 22, seconds: 30)), isTrue);
  });

  test('Anime4K shader guard auto-bypasses 4K and activates for 1080p', () {
    expect(
      FiraShaderManager.shouldActivateForResolution(
        preset: FiraShaderPreset.anime4kBalanced,
        onlySub4k: true,
        videoWidth: 3840,
        videoHeight: 2160,
      ),
      isFalse,
    );
    expect(
      FiraShaderManager.shouldActivateForResolution(
        preset: FiraShaderPreset.anime4kBalanced,
        onlySub4k: true,
        videoWidth: 1920,
        videoHeight: 1080,
      ),
      isTrue,
    );
  });

  test('Bilingual SRT parser & builder merges original and translated cues', () {
    const raw = '''
1
00:00:01,000 --> 00:00:04,000
Hello world!

2
00:00:05,000 --> 00:00:08,000
Let's go.
''';
    final cues = parseSrtOrVtt(raw);
    expect(cues.length, 2);
    final srt = buildBilingualSrt(cues, ['你好世界！', '我们出发吧。']);
    expect(srt, contains('你好世界！\nHello world!'));
    expect(srt, contains('我们出发吧。\nLet\'s go.'));
  });

  testWidgets('HomeHeroBanner renders featured cinema title, overview, and play/detail CTAs', (
    tester,
  ) async {
    var played = false;
    var opened = false;
    const item = FiraMediaItem(
      id: 1,
      uid: 'movie:interstellar',
      kind: 'movie',
      title: '星际穿越',
      year: 2014,
      overview: '人类穿越虫洞寻找新家园的史诗科幻之旅。',
      rating: 9.4,
      durationMs: 10140000,
      resolutionBadge: '4K',
      hdrBadge: 'HDR10',
      positionMs: 0,
      isWatched: false,
      isFavorite: true,
      childCount: 0,
    );

    await tester.pumpWidget(
      _wrapApp(
        Padding(
          padding: const EdgeInsets.all(16),
          child: HomeHeroBanner(
            items: const [item],
            onPlay: (_) => played = true,
            onOpenDetail: (_) => opened = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('星际穿越'), findsOneWidget);
    expect(find.textContaining('人类穿越虫洞'), findsOneWidget);
    expect(find.text('4K'), findsOneWidget);
    expect(find.text('HDR10'), findsOneWidget);

    await tester.tap(find.text('查看详情'));
    await tester.pump();
    expect(opened, isTrue);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(played, isTrue);
  });

  testWidgets('MediaDetailPage displays per-episode plot synopsis on episode cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const detail = FiraMediaDetail(
      summary: FiraMediaItem(
        id: 500,
        uid: 'series:frieren',
        kind: 'series',
        title: '葬送的芙莉莲',
        year: 2023,
        durationMs: 1440000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 1,
      ),
      episodes: [
        FiraMediaItem(
          id: 501,
          uid: 'ep:frieren-s01e01',
          kind: 'episode',
          parentId: 500,
          seasonNo: 1,
          episodeNo: 1,
          title: '冒险的终点',
          overview: '打倒魔王后，精灵魔法使芙莉莲与勇者辛美尔一行人凯旋归来，并约定五十年后再共赏流星雨。',
          durationMs: 1440000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ],
    );

    await tester.pumpWidget(
      _wrapApp(
        MediaDetailPage(initialItem: detail.summary, initialDetail: detail),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('冒险的终点'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('冒险的终点'), findsOneWidget);
    expect(find.textContaining('约定五十年后再共赏流星雨'), findsOneWidget);
  });
}
