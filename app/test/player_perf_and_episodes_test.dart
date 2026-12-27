import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/media_detail_hero.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('zh')}) {
  return MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Windows libmpv A/V Sync, Zero-Copy HW Decode & Cinema Quality Config', () {
    test('Windows defaults maximize HW decode, balanced GPU scaling, auto deinterlace, HDR & 4K remux cache', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.renderProfile, FiraRenderProfile.balanced);
      expect(defaults.deinterlaceMode, FiraDeinterlaceMode.auto);
      expect(defaults.hwdecMode, FiraHwdecMode.auto);
      expect(defaults.bufferSizeMb, 256);
      expect(defaults.deband, isTrue);
      expect(defaults.autoFrameRateMatching, isTrue);

      final winProps = defaults.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );

      // Zero-copy D3D11 hardware decode with safe fallback chain on Windows
      expect(winProps['hwdec'], 'd3d11va,d3d11va-copy,auto-safe');
      expect(winProps['hwdec-codecs'], 'all');

      // Explicit A/V sync & smooth frame pacing
      expect(winProps['video-sync'], 'audio');
      expect(winProps['autosync'], '30');
      expect(winProps['initial-audio-sync'], 'yes');
      expect(winProps['audio-buffer'], '0.2');
      expect(winProps['framedrop'], 'vo');
      expect(winProps['hr-seek'], 'yes');

      // Generous 4K UHD Blu-ray remux cache & readahead
      expect(winProps['cache'], 'yes');
      expect(winProps['demuxer-max-bytes'], '256MiB');
      expect(winProps['demuxer-max-back-bytes'], '85MiB');
      expect(winProps['demuxer-readahead-secs'], '60');

      // Balanced 4K60 GPU scaling (prevents mobile/iGPU thermal throttle) + auto deinterlace
      expect(winProps['scale'], 'spline36');
      expect(winProps['dscale'], 'mitchell');
      expect(winProps['cscale'], 'spline36');
      expect(winProps['correct-downscaling'], 'yes');
      expect(winProps['fbo-format'], 'auto');
      expect(winProps['dither'], 'fruit');
      expect(winProps['dither-depth'], 'auto');
      expect(winProps['deinterlace'], 'auto');
      expect(winProps['deband'], 'yes');
      expect(winProps['hdr-compute-peak'], 'no');
      expect(winProps['target-colorspace-hint'], 'no');

      // Heavy third-party GLSL shaders OFF by default; high-precision audio & pitch protection ON
      expect(winProps['glsl-shaders'], '');
      expect(winProps['af'], 'scaletempo2=max-speed=8');
      expect(winProps['audio-pitch-correction'], 'yes');
      expect(winProps['audio-channels'], 'auto-safe');
      expect(winProps['audio-normalize-downmix'], 'no');
      expect(winProps['audio-resample-filter-size'], '32');
      expect(winProps['blend-subtitles'], 'no');

      // Hardware acceleration enabled on VideoControllerConfiguration
      final vcCfg = MpvEngineConfigurator.createVideoControllerConfiguration(defaults);
      expect(vcCfg.enableHardwareAcceleration, isTrue);
    });
  });

  group('Player Rebuild Isolation & Hidden OSD / HUD Zero-Overhead', () {
    testWidgets('ValueNotifier position/slider/OSD updates NEVER rebuild the Video surface', (
      tester,
    ) async {
      final positionVN = ValueNotifier<Duration>(Duration.zero);
      final durationVN = ValueNotifier<Duration>(const Duration(minutes: 45));
      final bufferVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final osdVisibleVN = ValueNotifier<bool>(true);
      final sliderDragVN = ValueNotifier<double?>(null);
      final playingVN = ValueNotifier<bool>(true);
      final volumeVN = ValueNotifier<double>(100.0);
      final timeline = Listenable.merge([positionVN, durationVN, bufferVN]);
      addTearDown(() {
        positionVN.dispose();
        durationVN.dispose();
        bufferVN.dispose();
        osdVisibleVN.dispose();
        sliderDragVN.dispose();
        playingVN.dispose();
        volumeVN.dispose();
      });

      var videoBuildCount = 0;

      await tester.pumpWidget(
        _wrapApp(
          Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: Builder(
                  builder: (_) {
                    videoBuildCount++;
                    return const ColoredBox(color: Colors.black);
                  },
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: VideoPlayerBottomBar(
                  timelineListenable: timeline,
                  positionVN: positionVN,
                  durationVN: durationVN,
                  bufferVN: bufferVN,
                  osdVisibleListenable: osdVisibleVN,
                  sliderDragMsListenable: sliderDragVN,
                  playingListenable: playingVN,
                  volumeListenable: volumeVN,
                  playing: true,
                  volume: 100.0,
                  speed: 1.0,
                  speedSteps: const [1.0, 1.5, 2.0],
                  onSliderStart: () {},
                  onSliderChange: (v) => sliderDragVN.value = v,
                  onSliderEnd: (_) => sliderDragVN.value = null,
                  onSeekRelative: (_) {},
                  onPlayOrPause: () {},
                  onToggleMute: () {},
                  onSelectSpeed: (_) {},
                  onOpenAudioTracks: () {},
                  onOpenSubtitleTracks: () {},
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(videoBuildCount, 1);

      // Simulate 60 rapid position ticks + slider drags + playing/volume toggles
      for (var i = 1; i <= 60; i++) {
        positionVN.value = Duration(seconds: i);
        bufferVN.value = Duration(seconds: i + 30);
        sliderDragVN.value = i * 1000.0;
        await tester.pump();
      }
      playingVN.value = false;
      volumeVN.value = 65.0;
      await tester.pump();

      // Video surface MUST have built exactly once!
      expect(videoBuildCount, 1);

      // Hiding OSD detaches the seekbar Slider so position ticks do zero slider work
      osdVisibleVN.value = false;
      await tester.pump();
      expect(find.byType(ChapterSeekbarTrack), findsNothing);
      expect(videoBuildCount, 1);
    });

    testWidgets('VideoPlayerAuxOverlays does not mount Stats HUD when hidden', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 1));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 40));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final bufferingVN = ValueNotifier<bool>(false);
      final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(hwdecCurrent: 'd3d11va'),
      );
      final timeline = Listenable.merge([posVN, durVN, bufVN]);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        bufferingVN.dispose();
        telemetryVN.dispose();
      });

      const target = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'video:1',
        title: 'Test Movie',
        uri: 'https://example.invalid/movie.mkv',
        viaProxy: true,
        container: 'mkv',
        sizeBytes: 1024 * 1024 * 1024,
        resumePositionMs: 0,
        durationMs: 2400000,
      );

      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerAuxOverlays(
            topPad: 0,
            target: target,
            bufferingVN: bufferingVN,
            positionVN: posVN,
            durationVN: durVN,
            bufferVN: bufVN,
            timelineListenable: timeline,
            telemetryVN: telemetryVN,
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
            transientFeedback: null,
            onSkipTo: (_) {},
            onPlayNextEpisode: null,
            onCancelAutoNext: () {},
            onToggleStatsHud: () {},
            onUnlockScreen: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.text('媒体实时统计 HUD'), findsNothing);
      expect(find.text('Media Stats HUD'), findsNothing);
    });
  });

  group('TV Episode 16:9 Still Thumbnails & Overview Cards', () {
    testWidgets('MediaDetailEpisodesSection renders 16:9 still cards, SxxEyy badge, duration, progress & overview', (
      tester,
    ) async {
      FiraMediaItem? tapped;
      const episodes = [
        FiraMediaItem(
          id: 101,
          uid: 'ep:101',
          kind: 'episode',
          seasonNo: 1,
          episodeNo: 1,
          title: '冒险的终点',
          overview: '打倒魔王后凯旋归来，精灵魔法使与勇者约定五十年后共赏流星雨。',
          durationMs: 1440000,
          positionMs: 720000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
          resolutionBadge: '4K',
          hdrBadge: 'HDR10',
        ),
        FiraMediaItem(
          id: 102,
          uid: 'ep:102',
          kind: 'episode',
          seasonNo: 1,
          episodeNo: 2,
          title: '没必要是魔法',
          overview: '芙莉莲收下菲伦作为弟子，踏上收集民间魔法的新旅程。',
          durationMs: 1440000,
          positionMs: 1440000,
          isWatched: true,
          isFavorite: false,
          childCount: 0,
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: MediaDetailEpisodesSection(
              seasonKeys: const [1],
              groupedSeasons: const {1: episodes},
              activeSeason: 1,
              onSelectSeason: (_) {},
              onPlayEpisode: (ep, _) => tapped = ep,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 16:9 still cards rendered
      expect(find.byType(MediaDetailEpisodeCard), findsNWidgets(2));
      expect(find.byType(AspectRatio), findsNWidgets(2));
      expect(find.text('S01 · E01'), findsOneWidget);
      expect(find.text('S01 · E02'), findsOneWidget);
      expect(find.text('冒险的终点'), findsOneWidget);
      expect(find.textContaining('五十年后共赏流星雨'), findsOneWidget);
      // Progress bar on partially watched episode
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      // Watched checkmark on completed episode
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      await tester.tap(find.text('冒险的终点'));
      await tester.pumpAndSettle();
      expect(tapped?.id, 101);
    });
  });
}
