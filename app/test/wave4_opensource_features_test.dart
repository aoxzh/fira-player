import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/online_anime_detail_page.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/player/bluray_menu_overlay.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  List<Override> overrides = const [],
}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('IPTV Extended M3U8 & XMLTV EPG parser', () {
    test('parses #EXTM3U url-tvg, #EXTINF, #EXTVLCOPT, #KODIPROP, and blocks non-HTTP', () {
      const sampleM3u = '''
#EXTM3U url-tvg="https://epg.example.invalid/guide.xml"
#EXTINF:-1 tvg-id="ch.news" tvg-name="News HD" tvg-logo="https://img.example.invalid/news.png" tvg-chno="101" group-title="News" catchup="append" catchup-days="7",Global News HD
#EXTVLCOPT:http-user-agent=FiraTV/1.0
#EXTVLCOPT:http-referrer=https://portal.example.invalid/live
https://stream.example.invalid/news/index.m3u8
#EXTINF:-1 tvg-id="ch.sports" group-title="Sports",Arena Sports
#KODIPROP:inputstream.adaptive.stream_headers=User-Agent=KodiClient&Referer=https://sports.example.invalid/
https://stream.example.invalid/sports/live.m3u8
#EXTINF:-1 group-title="Blocked",Unsafe Local File
file:///etc/passwd
''';
      final parsed = parseIptvM3u(sampleM3u, playlistId: 'pl1');
      expect(parsed.discoveredEpgUrl, 'https://epg.example.invalid/guide.xml');
      expect(parsed.channels.length, 2);

      final news = parsed.channels[0];
      expect(news.name, 'Global News HD');
      expect(news.tvgId, 'ch.news');
      expect(news.tvgChno, '101');
      expect(news.group, 'News');
      expect(news.catchup, 'append');
      expect(news.catchupDays, 7);
      expect(news.httpHeaders['User-Agent'], 'FiraTV/1.0');
      expect(news.httpHeaders['Referer'], 'https://portal.example.invalid/live');

      final sports = parsed.channels[1];
      expect(sports.group, 'Sports');
      expect(sports.httpHeaders['User-Agent'], 'KodiClient');
      expect(sports.httpHeaders['Referer'], 'https://sports.example.invalid/');
    });

    test('parses XMLTV EPG timezones and computes now/next & progress', () {
      const sampleXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="ch.news">
    <display-name>Global News HD</display-name>
  </channel>
  <programme start="20260501200000 +0800" stop="20260501210000 +0800" channel="ch.news">
    <title>Evening Headline &amp; Analysis</title>
    <desc>Live coverage</desc>
  </programme>
  <programme start="20260501210000 +0800" stop="20260501220000 +0800" channel="ch.news">
    <title>Nightly Documentary</title>
  </programme>
</tv>
''';
      final schedule = parseXmltvEpg(sampleXml);
      // 20:30 +0800 == 12:30 UTC
      final now = DateTime.utc(2026, 5, 1, 12, 30);
      final (current, next) = schedule.nowAndNext('ch.news', now);
      expect(current, isNotNull);
      expect(current!.title, 'Evening Headline & Analysis');
      expect(current.progressAt(now), closeTo(0.5, 0.001));
      expect(next, isNotNull);
      expect(next!.title, 'Nightly Documentary');

      // Display-name fallback lookup also works
      final (byName, _) = schedule.nowAndNext('Global News HD', now);
      expect(byName?.title, 'Evening Headline & Analysis');
    });
  });

  group('IptvPage widget rendering & interactions', () {
    testWidgets('shows zero-source empty state when no playlists exist', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const IptvPage(),
          overrides: [
            iptvStoreProvider.overrideWithValue(
              const IptvStore(memoryOnly: true),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No IPTV Playlists Imported Yet'), findsOneWidget);
      expect(find.text('Import M3U Playlist'), findsOneWidget);
    });

    testWidgets('renders channels, EPG now/next, group filters & launches with headers', (
      tester,
    ) async {
      IptvChannel? launched;
      final fixedNow = DateTime.utc(2026, 5, 1, 12, 30);
      final container = ProviderContainer(
        overrides: [
          iptvStoreProvider.overrideWithValue(
            const IptvStore(memoryOnly: true),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(iptvStateProvider.notifier).importM3uText(
        name: 'Home NAS TV',
        content: '''
#EXTM3U
#EXTINF:-1 tvg-id="ch.news" tvg-chno="1" group-title="News",News One
#EXTVLCOPT:http-user-agent=CustomUA
https://stream.example.invalid/1.m3u8
#EXTINF:-1 tvg-id="ch.doc" tvg-chno="2" group-title="Docs",Science Channel
https://stream.example.invalid/2.m3u8
''',
      );
      container.read(iptvStateProvider.notifier).loadEpgXml('''
<tv>
  <programme start="20260501200000 +0800" stop="20260501210000 +0800" channel="ch.news">
    <title>Prime Bulletin</title>
  </programme>
  <programme start="20260501210000 +0800" stop="20260501220000 +0800" channel="ch.news">
    <title>Late Edition</title>
  </programme>
</tv>
''');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: IptvPage(
                clock: () => fixedNow,
                onPlayChannel: (ch) => launched = ch,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('News One'), findsOneWidget);
      expect(find.text('Science Channel'), findsOneWidget);
      expect(find.textContaining('Prime Bulletin'), findsOneWidget);
      expect(find.textContaining('Late Edition'), findsOneWidget);

      // Filter by group "Docs"
      await tester.tap(find.widgetWithText(ChoiceChip, 'Docs'));
      await tester.pumpAndSettle();
      expect(find.text('Science Channel'), findsOneWidget);
      expect(find.text('News One'), findsNothing);

      // Switch back to All and tap News One
      await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('News One'));
      await tester.pumpAndSettle();

      expect(launched, isNotNull);
      expect(launched!.name, 'News One');
      expect(launched!.httpHeaders['User-Agent'], 'CustomUA');
    });
  });

  group('SubtitleStyleConfig & SubtitleStyleSheet', () {
    test('maps all unified libmpv properties accurately and persists to JSON without timeOffsetSec', () async {
      final cfg = const SubtitleStyleConfig().copyWith(
        fontFamily: 'Noto Sans CJK SC',
        fontSize: 60,
        bold: true,
        colorPreset: SubtitleColorPreset.warmYellow,
        outlineWidth: 3.5,
        shadowOffset: 2.0,
        bgOpacity: 0.5,
        verticalPos: 88,
        assOverride: SubtitleAssOverrideMode.scale,
      );
      final props = cfg.toMpvProperties();
      expect(props['sub-font'], 'Noto Sans CJK SC');
      expect(props['sub-font-size'], '60');
      expect(props['sub-bold'], 'yes');
      expect(props['sub-color'], formatMpvColor(FiraPalette.darkFlameGold));
      expect(props['sub-border-size'], '3.5');
      expect(props['sub-shadow-offset'], '2.0');
      expect(props['sub-back-color'], '#80000000');
      expect(props['sub-pos'], '88');
      expect(props['sub-ass-override'], 'scale');
      expect(props.containsKey('sub-delay'), isFalse);
      expect(cfg.toJson().containsKey('timeOffsetSec'), isFalse);

      final tmpDir = await Directory.systemTemp.createTemp('fira_sub_test_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final store = SubtitleStyleStore(directoryProvider: () async => tmpDir);
      await store.save(cfg);
      final restored = await store.load();
      expect(restored.fontFamily, 'Noto Sans CJK SC');
      expect(restored.fontSize, 60);
      expect(restored.bold, isTrue);
      expect(restored.colorPreset, SubtitleColorPreset.warmYellow);
      expect(restored.outlineWidth, 3.5);
      expect(restored.shadowOffset, closeTo(2.0, 0.001));
      expect(restored.bgOpacity, closeTo(0.5, 0.001));
      expect(restored.verticalPos, 88);
      expect(restored.assOverride, SubtitleAssOverrideMode.scale);
    });

    testWidgets('SubtitleStyleSheet renders live preview & updates config', (
      tester,
    ) async {
      SubtitleStyleConfig current = const SubtitleStyleConfig();
      var resetCalled = false;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (ctx, setState) => SubtitleStyleSheet(
              config: current,
              onChanged: (next) => setState(() => current = next),
              onReset: () {
                resetCalled = true;
                setState(() => current = const SubtitleStyleConfig());
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('subtitle_style_preview_box')), findsOneWidget);
      expect(find.text('Fira Player — Live Subtitle Preview'), findsOneWidget);

      await tester.tap(find.text('Cyan'));
      await tester.pumpAndSettle();
      expect(current.colorPreset, SubtitleColorPreset.cyan);

      await tester.tap(find.text('Reset Defaults'));
      await tester.pumpAndSettle();
      expect(resetCalled, isTrue);
      expect(current.colorPreset, SubtitleColorPreset.white);
    });
  });

  group('Enhanced Kazumi JS player_aaaa extractor & iframe follow', () {
    test('decodes player_aaaa encrypt=0, encrypt=1, encrypt=2 and escaped m3u8', () {
      const target = 'https://cdn.example.invalid/hls/ep01/master.m3u8?token=abc';

      // encrypt = 0 (plain)
      final html0 =
          '<script>var player_aaaa = {"url":"$target","encrypt":0};</script>';
      final r0 = extractDirectVideoStreamFromHtml(
        html: html0,
        pageUrl: 'https://anime.example.invalid/play/1',
        headers: const {},
      );
      expect(r0.streamUrl, target);

      // encrypt = 1 (Uri.encodeComponent)
      final enc1 = Uri.encodeComponent(target);
      final html1 =
          '<script>var player_aaaa = {"url":"$enc1","encrypt":1};</script>';
      final r1 = extractDirectVideoStreamFromHtml(
        html: html1,
        pageUrl: 'https://anime.example.invalid/play/1',
        headers: const {},
      );
      expect(r1.streamUrl, target);

      // encrypt = 2 (base64 + Uri.encodeComponent)
      final enc2 = base64Encode(utf8.encode(Uri.encodeComponent(target)));
      final html2 =
          '<script>var player_aaaa = {"url":"$enc2","encrypt":2};</script>';
      final r2 = extractDirectVideoStreamFromHtml(
        html: html2,
        pageUrl: 'https://anime.example.invalid/play/1',
        headers: const {},
      );
      expect(r2.streamUrl, target);

      // Escaped JSON m3u8 URL outside player_aaaa
      const htmlEscaped =
          r'''<script>const cfg = { url: "https:\/\/media.example.invalid\/v\/index.m3u8" };</script>''';
      final rEsc = extractDirectVideoStreamFromHtml(
        html: htmlEscaped,
        pageUrl: 'https://anime.example.invalid/play/2',
        headers: const {},
      );
      expect(rEsc.streamUrl, 'https://media.example.invalid/v/index.m3u8');
    });

    test('follows 2-hop same-origin iframes in resolveEpisodeStream', () async {
      final pages = <String, String>{
        'https://anime.example.invalid/play/1':
            '<html><body><iframe src="/embed/hop1"></iframe></body></html>',
        'https://anime.example.invalid/embed/hop1':
            '<html><body><iframe src="/embed/hop2"></iframe></body></html>',
        'https://anime.example.invalid/embed/hop2':
            '<script>var player_aaaa={"url":"https://cdn.example.invalid/hop2/video.m3u8","encrypt":0};</script>',
      };
      final engine = KazumiRuleEngine(
        fetcher: (url, {usePost = false, headers = const {}}) async =>
            pages[url] ?? '',
      );
      const rule = KazumiRuleModel(
        name: 'TestRule',
        baseURL: 'https://anime.example.invalid',
        searchURL: 'https://anime.example.invalid/s?q=@keyword',
        searchList: '//li',
        searchName: './/a',
        searchResult: './/a/@href',
        chapterRoads: '//ul',
        chapterResult: './/a',
      );
      final res = await engine.resolveEpisodeStream(
        rule,
        'https://anime.example.invalid/play/1',
      );
      expect(res.isPlayable, isTrue);
      expect(res.streamUrl, 'https://cdn.example.invalid/hop2/video.m3u8');
    });

    testWidgets('OnlineAnimeDetailPage opens browser/paste fallback when sniff needed', (
      tester,
    ) async {
      final engine = KazumiRuleEngine(
        fetcher: (url, {usePost = false, headers = const {}}) async {
          if (url.endsWith('/detail/1')) {
            return '<ul><li><a href="/watch/ep1">EP 1</a></li></ul>';
          }
          return '<html><body><div>JS only player</div></body></html>';
        },
      );
      const rule = KazumiRuleModel(
        name: 'SniffRule',
        baseURL: 'https://anime.example.invalid',
        searchURL: 'https://anime.example.invalid/s?q=@keyword',
        searchList: '//li',
        searchName: './/a',
        searchResult: './/a/@href',
        chapterRoads: '//ul',
        chapterResult: './/a',
      );
      const item = KazumiSearchItem(
        ruleName: 'SniffRule',
        title: 'Sample Show',
        detailUrl: 'https://anime.example.invalid/detail/1',
      );

      await tester.pumpWidget(
        _wrapApp(
          const OnlineAnimeDetailPage(rule: rule, item: item),
          overrides: [
            kazumiEngineProvider.overrideWithValue(engine),
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('EP 1'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('anime_stream_error_dialog')), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(find.text('Paste Stream URL (Optional)'), findsOneWidget);
      await tester.tap(find.text('Paste Stream URL (Optional)'));
      await tester.pumpAndSettle();
      expect(find.text('Paste Stream URL'), findsOneWidget);
    });
  });

  group('ScrobblerSettingsCard & keychain-only persistence', () {
    test('masks secrets, redacts toString, and NEVER writes plaintext tokens to JSON', () async {
      expect(maskScrobblerSecret(''), '');
      expect(maskScrobblerSecret('abcd'), '••••');
      expect(maskScrobblerSecret('secret_token_9876'), '••••••••9876');

      const rawBgmToken = 'pat_very_secret_value_1234';
      const rawTraktId = 'trakt_client_secret_5678';
      final settings = ScrobblerSettings(
        autoScrobble: true,
        bangumiUsername: 'demo_user',
        hasBangumiToken: true,
        hasTraktClientId: true,
        bangumiTokenMask: maskScrobblerSecret(rawBgmToken),
        traktClientIdMask: maskScrobblerSecret(rawTraktId),
      );
      expect(settings.toString(), isNot(contains(rawBgmToken)));
      expect(settings.toString(), isNot(contains(rawTraktId)));

      final tmpDir = await Directory.systemTemp.createTemp('fira_scrob_test_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final store = ScrobblerSettingsStore(
        directoryProvider: () async => tmpDir,
        useNativeKeychain: false,
      );
      await store.setBangumiToken(rawBgmToken);
      await store.setTraktClientId(rawTraktId);
      await store.saveConfig(settings);

      final rawFile = File(
        '${tmpDir.path}${Platform.pathSeparator}scrobbler_settings.json',
      );
      expect(await rawFile.exists(), isTrue);
      final rawJsonText = await rawFile.readAsString();
      expect(rawJsonText, isNot(contains(rawBgmToken)));
      expect(rawJsonText, isNot(contains(rawTraktId)));
      expect(rawJsonText, isNot(contains('bangumiToken')));
      expect(rawJsonText, isNot(contains('traktClientId')));

      final loaded = await store.load();
      expect(loaded.bangumiUsername, 'demo_user');
      expect(loaded.autoScrobble, isTrue);
    });

    testWidgets('renders Bangumi & Trakt fields, auto-scrobble toggle, and saves', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          scrobblerSettingsStoreProvider.overrideWithValue(
            const ScrobblerSettingsStore(
              memoryOnly: true,
              useNativeKeychain: false,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: SingleChildScrollView(child: ScrobblerSettingsCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Trakt & Bangumi Watch Sync'), findsOneWidget);
      expect(find.text('Auto-scrobble when watched ≥ 85%'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('scrobbler_bgm_username')),
        'cinema_fan',
      );
      await tester.enterText(
        find.byKey(const Key('scrobbler_bgm_token')),
        'bgm_pat_abcd1234',
      );
      await tester.enterText(
        find.byKey(const Key('scrobbler_trakt_client_id')),
        'trakt_id_wxyz9999',
      );
      await tester.tap(find.byKey(const Key('scrobbler_save_btn')));
      await tester.pumpAndSettle();

      final saved = container.read(scrobblerSettingsProvider);
      expect(saved.bangumiUsername, 'cinema_fan');
      expect(saved.hasBangumiToken, isTrue);
      expect(saved.hasTraktClientId, isTrue);
      expect(saved.bangumiTokenMask, '••••••••1234');
      expect(saved.traktClientIdMask, '••••••••9999');
      expect(find.text('CONFIGURED'), findsOneWidget);
    });
  });

  group('Blu-ray Disc Menu Overlay (Mode A Interactive + Mode B discnav)', () {
    const sampleMenu = BlurayDiscMenuData(
      discTitle: 'Cinema Reference 4K UHD',
      hasHdmvMenu: true,
      hasBdjMenu: true,
      isNativeBdUri: true,
      playlists: [
        BlurayPlaylistItem(
          playlistId: 800,
          title: 'Main Feature (Theatrical)',
          duration: Duration(hours: 2, minutes: 15),
          isMainFeature: true,
          videoSpec: 'HEVC 2160p HDR10',
          audioTracks: [
            BlurayAudioTrack(
              codec: 'TrueHD Atmos',
              language: 'eng',
              channelsLabel: '7.1',
            ),
            BlurayAudioTrack(
              codec: 'DTS-HD MA',
              language: 'jpn',
              channelsLabel: '5.1',
            ),
          ],
          subtitleTracks: [
            BluraySubtitleTrack(codec: 'PGS', language: 'zho'),
            BluraySubtitleTrack(codec: 'PGS', language: 'eng'),
          ],
          chapters: [
            BlurayChapterItem(
              index: 1,
              title: 'Chapter 1 — Opening',
              start: Duration.zero,
            ),
            BlurayChapterItem(
              index: 2,
              title: 'Chapter 2 — Finale',
              start: Duration(minutes: 95),
            ),
          ],
        ),
        BlurayPlaylistItem(
          playlistId: 801,
          title: 'Director Cut Edition',
          duration: Duration(hours: 2, minutes: 32),
          videoSpec: 'HEVC 2160p HDR10',
        ),
        BlurayPlaylistItem(
          playlistId: 900,
          title: 'Behind the Scenes Featurette',
          duration: Duration(minutes: 24),
          isExtra: true,
        ),
      ],
    );

    testWidgets('Mode A switches tabs and triggers playlist, chapter & track callbacks', (
      tester,
    ) async {
      BlurayPlaylistItem? selectedPl;
      BlurayChapterItem? selectedCh;
      int? selectedAudio;
      int? selectedSub;

      await tester.pumpWidget(
        _wrapApp(
          BlurayMenuOverlay(
            data: sampleMenu,
            onSelectPlaylist: (p) => selectedPl = p,
            onSelectChapter: (c) => selectedCh = c,
            onSelectAudioIndex: (i) => selectedAudio = i,
            onSelectSubtitleIndex: (i) => selectedSub = i,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Titles tab
      expect(find.text('Cinema Reference 4K UHD'), findsOneWidget);
      expect(find.text('HDMV'), findsOneWidget);
      expect(find.text('BD-J'), findsOneWidget);
      await tester.tap(find.text('Director Cut Edition'));
      await tester.pumpAndSettle();
      expect(selectedPl?.playlistId, 801);

      // Chapters tab
      await tester.tap(find.text('Chapters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chapter 2 — Finale'));
      await tester.pumpAndSettle();
      expect(selectedCh?.index, 2);

      // Extras tab
      await tester.tap(find.text('Extras'));
      await tester.pumpAndSettle();
      expect(find.text('Behind the Scenes Featurette'), findsOneWidget);

      // Audio / PGS Setup tab
      await tester.tap(find.text('Audio / PGS'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('DTS-HD MA'));
      await tester.tap(find.textContaining('PGS · ENG'));
      await tester.pumpAndSettle();
      expect(selectedAudio, 1);
      expect(selectedSub, 1);
    });

    testWidgets('Mode B dispatches native libmpv discnav commands via tap & keyboard', (
      tester,
    ) async {
      final commands = <BlurayDiscNavCommand>[];

      await tester.pumpWidget(
        _wrapApp(
          BlurayMenuOverlay(
            data: sampleMenu,
            initialMode: BlurayMenuMode.discNavRemote,
            onDiscNav: commands.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('discnav_up')));
      await tester.tap(find.byKey(const Key('discnav_select')));
      await tester.tap(find.byKey(const Key('discnav_menu')));
      await tester.tap(find.byKey(const Key('discnav_prev')));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(commands, [
        BlurayDiscNavCommand.up,
        BlurayDiscNavCommand.select,
        BlurayDiscNavCommand.menu,
        BlurayDiscNavCommand.prev,
        BlurayDiscNavCommand.right,
      ]);
    });

    testWidgets('VideoPlayerTopBar shows Disc Menu trigger when Blu-ray is active', (
      tester,
    ) async {
      var opened = false;
      final target = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'bd:1',
        title: 'Disc',
        uri: 'bd:///mnt/disc',
        viaProxy: false,
        container: 'bdmv',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 0,
      );
      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerTopBar(
            target: target,
            hasChapters: false,
            showStatsHud: false,
            hasBlurayMenu: true,
            onBack: () {},
            onOpenChapters: () {},
            onOpenDanmaku: () {},
            onCaptureScreenshot: () {},
            onOpenBlurayMenu: () => opened = true,
            onOpenEngineSettings: () {},
            onOpenCast: () {},
            onToggleStatsHud: () {},
            onToggleLock: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('osd_bluray_menu_btn'));
      expect(btn, findsOneWidget);
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    });
  });
}
