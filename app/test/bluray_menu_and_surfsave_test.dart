import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/nsfw/nsfw_l10n.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_panel.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_engine.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_store.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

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
  group('Blu-ray HDMV / BD-J Menu Bottom-Bar Obstruction Fix', () {
    testWidgets('VideoPlayerAuxOverlays hides Mark-Intro pill when isDiscMenuActive is true', (tester) async {
      final posVN = ValueNotifier<Duration>(const Duration(seconds: 25));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 19, seconds: 18));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 1));
      final buffVN = ValueNotifier<bool>(false);
      final teleVN = ValueNotifier<FiraLivePlaybackTelemetry>(const FiraLivePlaybackTelemetry());
      final playVN = ValueNotifier<bool>(true);
      final osdVN = ValueNotifier<bool>(true);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        buffVN.dispose();
        teleVN.dispose();
        playVN.dispose();
        osdVN.dispose();
      });

      final target = FiraPlaybackTarget.directFile('bd://menu');

      await tester.pumpWidget(
        _wrapApp(
          Stack(
            fit: StackFit.expand,
            children: [
              VideoPlayerAuxOverlays(
                topPad: 0,
                target: target,
                bufferingVN: buffVN,
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                telemetryVN: teleVN,
                locked: false,
                showLockHint: false,
                showStatsHud: false,
                speedBoostActive: false,
                boostSpeed: 2.0,
                speed: 1.0,
                volume: 100,
                brightness: 1.0,
                videoWidth: 1920,
                videoHeight: 1080,
                videoParams: const VideoParams(),
                activeTrack: const Track(),
                skipSegments: const [],
                queue: null,
                autoNextSecondsLeft: null,
                dragMode: FiraDragGestureMode.none,
                seekOrigin: Duration.zero,
                scrubPreviewPos: null,
                osdVisibleListenable: osdVN,
                transientFeedback: null,
                showOsd: true,
                autoSkipIntro: false,
                autoAdvanceOnOutro: false,
                onMarkIntroHere: () {},
                abRepeat: const PlayerAbRepeatState(),
                onClearAbRepeat: () {},
                playingListenable: playVN,
                playing: true,
                chapters: const [],
                isDiscMenuActive: true,
                onSkipTo: (_) {},
                onPlayNextEpisode: null,
                onCancelAutoNext: () {},
                onToggleStatsHud: () {},
                onUnlockScreen: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('标记当前段落为片头'), findsNothing);
    });

    test('VideoPlayerPage blocks bottom seekbar OSD during BD-J / pinned disc menu loops', () {
      final pageSrc = File('lib/src/features/player/video_player_page.dart').readAsStringSync();
      expect(pageSrc, contains('showOsd && !_locked && !_discMenuInteractive'));
      expect(pageSrc, contains('if (_locked || _discMenuInteractive) return;'));
      expect(pageSrc, contains('onMarkIntroHere: _hasOpticalDiscSupport ? null : _markCurrentAsIntro'));

      final backendSrc = File(
        'lib/src/features/player/video_player_page_native_backend.dart',
      ).readAsStringSync();
      expect(backendSrc, contains('if (!shouldAutoExitDiscMenu('));
      expect(backendSrc, contains('discMenuPinned: _discMenuPinned'));

      // BD-J, pinned menus, and short menu loops stay in interactive menu mode,
      // while standard HDMV/DVD feature titles (>=35 min) auto-exit cleanly.
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: true,
          discMenuPinned: false,
          duration: const Duration(minutes: 95),
        ),
        isFalse,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: true,
          duration: const Duration(minutes: 95),
        ),
        isFalse,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: false,
          duration: const Duration(minutes: 2),
        ),
        isFalse,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: false,
          duration: const Duration(minutes: 95),
        ),
        isTrue,
      );
    });
  });

  group('SurfSave Zero-Rule Web Video Sniffer & HLS Downloader', () {
    test('classifyMediaUrl accepts HLS/DASH/MP4/WebM and filters assets & raw .ts chunks', () {
      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/v/master.m3u8?t=1'), SurfSaveMediaKind.hls);
      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/v/stream.mpd'), SurfSaveMediaKind.dash);
      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/v/clip_1080p.mp4'), SurfSaveMediaKind.mp4);
      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/v/clip.webm'), SurfSaveMediaKind.webm);

      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/app.js'), isNull);
      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/poster.jpg'), isNull);
      expect(SurfSaveMediaSniffer.classifyMediaUrl('https://cdn.example.com/seg001.ts'), isNull);
    });

    test('extractFromHtml finds video/source, og:video, escaped JS m3u8, poster, title & iframes', () {
      const html = '''
      <html>
        <head>
          <title>Sample Clip - Demo</title>
          <meta property="og:image" content="https://cdn.example.com/thumb.jpg" />
          <meta property="og:video:secure_url" content="https://cdn.example.com/direct_720p.mp4" />
        </head>
        <body>
          <video><source src="/media/1080p.mp4" /></video>
          <script>var cfg = {"hlsUrl":"https:\\/\\/cdn.example.com\\/hls\\/master.m3u8?tok=abc"};</script>
          <iframe src="https://embed.example.com/player/42"></iframe>
        </body>
      </html>
      ''';
      final res = SurfSaveMediaSniffer.extractFromHtml(
        html: html,
        pageUrl: 'https://demo.example.com/watch/1',
      );
      expect(res.title, 'Sample Clip - Demo');
      expect(res.posterUrl, 'https://cdn.example.com/thumb.jpg');
      expect(res.iframes, ['https://embed.example.com/player/42']);
      final urls = res.media.map((e) => e.url).toList();
      expect(urls, contains('https://demo.example.com/media/1080p.mp4'));
      expect(urls, contains('https://cdn.example.com/direct_720p.mp4'));
      expect(urls, contains('https://cdn.example.com/hls/master.m3u8?tok=abc'));
      // 1080p ranks above 720p
      expect(res.media.first.qualityLabel, '1080p');
    });

    test('parseHlsMasterVariants & parseSegmentUrls expand resolutions and resolve relative segments', () {
      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=854x480
480p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5200000,RESOLUTION=1920x1080
1080p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
720p/index.m3u8
''';
      final variants = SurfSaveMediaSniffer.parseHlsMasterVariants(
        m3u8Content: master,
        masterUrl: 'https://cdn.example.com/hls/master.m3u8',
        title: 'Demo',
        pageUrl: 'https://example.com/v/1',
      );
      expect(variants.map((v) => v.qualityLabel).toList(), ['1080p', '720p', '480p']);
      expect(variants.first.url, 'https://cdn.example.com/hls/1080p/index.m3u8');

      const mediaPlaylist = '''
#EXTM3U
#EXTINF:4.0,
seg_000.ts
#EXTINF:4.0,
seg_001.ts
#EXT-X-ENDLIST
''';
      final segs = SurfSaveHlsDownloader.parseSegmentUrls(
        mediaPlaylist,
        'https://cdn.example.com/hls/1080p/index.m3u8',
      );
      expect(segs, [
        'https://cdn.example.com/hls/1080p/seg_000.ts',
        'https://cdn.example.com/hls/1080p/seg_001.ts',
      ]);
    });

    test('SurfSaveState starts with zero bundled bookmarks/history and NsfwL10n covers 4 locales', () {
      const fresh = SurfSaveState();
      expect(fresh.bookmarks, isEmpty);
      expect(fresh.history, isEmpty);

      for (final loc in const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('ja'),
      ]) {
        final l = NsfwL10n.fromLocale(loc);
        expect(l.tabSurfSave, isNotEmpty);
        expect(l.surfSaveGoSniff, isNotEmpty);
        expect(l.surfSaveSaveOffline, isNotEmpty);
      }
    });

    testWidgets('NsfwOnlinePanel exposes 5th SurfSave Web Save tab without requiring rule sources', (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          const NsfwOnlinePanel(blurThumbnails: true, gutter: 16),
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();

      final tabFinder = find.byKey(const Key('nsfw_online_subtab_surfsave'));
      expect(tabFinder, findsOneWidget);
      await tester.tap(tabFinder);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nsfw_surfsave_tab')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_surfsave_url_field')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_surfsave_go_btn')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_surfsave_detected_tray')), findsOneWidget);
    });
  });
}
