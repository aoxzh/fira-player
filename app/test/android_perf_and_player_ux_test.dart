import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(
  Widget child, {
  TargetPlatform platform = TargetPlatform.android,
  Locale locale = const Locale('zh'),
}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme().copyWith(platform: platform),
      home: child,
    ),
  );
}

void main() {
  group('Android Native 120Hz, Manifest & Zero-Jank Glass Surface', () {
    test('MainActivity delegates high refresh-rate & AFR to FiraFrameRateController and forwards sniffed Referer/UA', () {
      final mainKt = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/MainActivity.kt',
      ).readAsStringSync();
      final channelsKt = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/FiraMainActivityChannels.kt',
      ).readAsStringSync();
      final afrKt = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/FiraFrameRateController.kt',
      ).readAsStringSync();
      expect(mainKt, contains('FiraFrameRateController('));
      expect(mainKt, contains('activity = this'));
      expect(mainKt, contains('videoSurfaceProvider'));
      expect(mainKt, contains('enableHighRefreshRate()'));
      expect(channelsKt, contains('"referer" to sniffer.lastSniffedReferer'));
      expect(channelsKt, contains('"userAgent" to sniffer.lastSniffedUserAgent'));
      expect(afrKt, contains('fun enableHighRefreshRate()'));
      expect(afrKt, contains('preferredDisplayModeId'));
      expect(afrKt, contains('supportedModes'));
      expect(afrKt, contains('setFrameRate('));
    });

    test('AndroidManifest configures cleartext traffic, largeHeap, predictive back & LAN/wakelock permissions', () {
      final xml = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(xml, contains('android:usesCleartextTraffic="true"'));
      expect(xml, contains('android:largeHeap="true"'));
      expect(xml, contains('android:enableOnBackInvokedCallback="true"'));
      expect(xml, contains('android.permission.ACCESS_NETWORK_STATE'));
      expect(xml, contains('android.permission.ACCESS_WIFI_STATE'));
      expect(xml, contains('android.permission.CHANGE_WIFI_MULTICAST_STATE'));
      expect(xml, contains('android.permission.WAKE_LOCK'));
    });

    testWidgets('FiraGlassSurface disables BackdropFilter on Android and allows optional desktop blur', (
      tester,
    ) async {
      expect(
        FiraGlassSurface.shouldUseBlur(
          enableDesktopBlur: true,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
      expect(
        FiraGlassSurface.shouldUseBlur(
          enableDesktopBlur: true,
          platform: TargetPlatform.windows,
        ),
        isTrue,
      );

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: FiraGlassSurface(
              enableDesktopBlur: true,
              child: Text('Android Glass'),
            ),
          ),
          platform: TargetPlatform.android,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('Android Glass'), findsOneWidget);

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            key: Key('desktop_glass_scaffold'),
            body: FiraGlassSurface(
              enableDesktopBlur: true,
              child: Text('Desktop Glass'),
            ),
          ),
          platform: TargetPlatform.windows,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('PosterCard skips hover MouseRegion/BoxShadow overhead on Android', (
      tester,
    ) async {
      const sample = FiraMediaItem(
        id: 1,
        uid: 'movie:1',
        kind: 'movie',
        title: 'Spirited Away',
        year: 2001,
        durationMs: 7500000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SizedBox(
              width: 160,
              height: 280,
              child: PosterCard(item: sample, onTap: () {}),
            ),
          ),
          platform: TargetPlatform.android,
        ),
      );
      expect(find.text('Spirited Away'), findsWidgets);
      expect(find.byType(AnimatedScale), findsNothing);
      expect(find.byType(RepaintBoundary), findsWidgets);
    });

    testWidgets('FiraAppShell lazily mounts tabs instead of eagerly mounting all 7 pages on boot', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        _wrapApp(const FiraAppShell(), platform: TargetPlatform.android),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      // Only Home tab (index 0) mounted on boot; unvisited tabs are SizedBox.shrink
      expect(
        stack.children.whereType<SizedBox>().length,
        stack.children.length - 1,
      );
    });
  });

  group('Android libmpv Hardware Decoding & Mobile Player UX', () {
    test('Android mpv config uses zero-copy mediacodec chain, 128 MiB cap, cinema GPU scaling & surface timing', () {
      const settings = PlayerEngineSettings();
      final props = settings.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );

      expect(props['hwdec'], 'mediacodec,mediacodec-copy,auto-safe');
      expect(props.containsKey('vo'), isFalse,
          reason: 'vo must be managed by VideoControllerConfiguration after --wid attach');
      expect(props.containsKey('opengl-es'), isFalse,
          reason: 'Android 14+ gpu-next uses Vulkan/OpenGL managed by AndroidVideoController');
      expect(props['framedrop'], 'vo');
      expect(props['video-sync'], 'audio');
      expect(props['scale'], 'spline36');
      expect(props['dscale'], 'mitchell');
      expect(props['cscale'], 'spline36');
      expect(props['fbo-format'], 'auto');
      expect(props['hdr-compute-peak'], 'no');
      expect(props['deinterlace'], 'auto');
      expect(props['demuxer-max-bytes'], '${128 * 1024 * 1024}');
      expect(props['demuxer-readahead-secs'], '30');
      expect(props['sub-ass'], 'yes');
      expect(props['sub-fonts-dir'], '/system/fonts');
      expect(props['sub-font'], 'Noto Sans CJK SC');

      final smoothProps = settings
          .copyWith(renderProfile: FiraRenderProfile.smooth)
          .buildMpvProperties(
            isWindows: false,
            isAndroid: true,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(smoothProps['scale'], 'bilinear');
      expect(smoothProps['vd-lavc-fast'], 'yes');

      final playerCfg = MpvEngineConfigurator.createPlayerConfiguration(
        settings,
        isAndroidOverride: true,
      );
      expect(playerCfg.bufferSize, 128 * 1024 * 1024);
      expect(playerCfg.libass, isTrue);

      final playerCfgNoAss = MpvEngineConfigurator.createPlayerConfiguration(
        settings.copyWith(enableLibass: false),
        isAndroidOverride: true,
      );
      expect(playerCfgNoAss.libass, isFalse);

      final vcCfg = MpvEngineConfigurator.createVideoControllerConfiguration(
        settings,
        isAndroidOverride: true,
        androidSdkVersionOverride: 34,
      );
      expect(vcCfg.enableHardwareAcceleration, isTrue);
      expect(vcCfg.enableAndroidSurfaceProducer, isFalse);
      expect(vcCfg.vo, 'gpu-next');
      expect(vcCfg.hwdec, 'mediacodec,mediacodec-copy,auto-safe');
      expect(vcCfg.androidAttachSurfaceAfterVideoParameters, isFalse);

      // Android 10+ (API 29+) selects gpu-next (libplacebo) so HDR & DV P5 reshaping works;
      // legacy Android 9 (API 28) falls back safely to gpu.
      expect(settings.resolveAndroidVo(androidSdkVersion: 29), 'gpu-next');
      expect(settings.resolveAndroidVo(androidSdkVersion: 33), 'gpu-next');
      expect(settings.resolveAndroidVo(androidSdkVersion: 28), 'gpu');

      // Android SDR tone-mapping modes must NOT force target-colorspace-hint=yes into
      // Flutter's 8-bit SDR SurfaceTexture; explicit passthrough still opts in.
      expect(props['target-colorspace-hint'], 'no');
      final androidPassthroughProps = settings
          .copyWith(hdrToneMapping: FiraHdrToneMapping.passthrough)
          .buildMpvProperties(
            isWindows: false,
            isAndroid: true,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(androidPassthroughProps['target-colorspace-hint'], 'yes');

      // Dolby Vision Profile 5 (IPTPQc2, no HDR10 fallback) requires gpu-next + SW HEVC on Android
      // because FFmpeg's hevc_mediacodec wrapper strips AV_FRAME_DATA_DOVI_METADATA.
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: 5,
          hwdecCurrent: 'mediacodec',
          voCurrent: 'gpu-next',
        ),
        isTrue,
      );
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: 5,
          hwdecCurrent: 'mediacodec-copy',
          voCurrent: 'gpu',
        ),
        isTrue,
      );
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: 5,
          hwdecCurrent: 'no',
          voCurrent: 'gpu',
        ),
        isTrue,
      );
      // Already fixed (gpu-next + SW decode): no redundant re-init
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: 5,
          hwdecCurrent: 'no',
          voCurrent: 'gpu-next',
        ),
        isFalse,
      );
      // Profile 8.1 has an HDR10 base layer: keep full MediaCodec HW acceleration
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: 8,
          hwdecCurrent: 'mediacodec',
          voCurrent: 'gpu-next',
        ),
        isFalse,
      );
      // Desktop hwaccel (d3d11va/videotoolbox) preserves DOVI side data: untouched
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: false,
          dolbyVisionProfile: 5,
          hwdecCurrent: 'd3d11va',
          voCurrent: 'libmpv',
        ),
        isFalse,
      );
      // Explicit user mpv.conf overrides are respected
      expect(
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: 5,
          hwdecCurrent: 'mediacodec',
          voCurrent: 'gpu-next',
          customMpvConf: 'hwdec=mediacodec\nvo=gpu-next',
        ),
        isFalse,
      );

      // Anime4K sub-4K guard skips 4K and activates on 1080p
      expect(
        FiraShaderManager.shouldActivateForResolution(
          preset: FiraShaderPreset.anime4kFast,
          onlySub4k: true,
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        isTrue,
      );
      expect(
        FiraShaderManager.shouldActivateForResolution(
          preset: FiraShaderPreset.anime4kFast,
          onlySub4k: true,
          videoWidth: 3840,
          videoHeight: 2160,
        ),
        isFalse,
      );
    });

    testWidgets('OSD provides +85s Skip OP button and long-press 2.0x speed boost badge', (
      tester,
    ) async {
      Duration? seekedDelta;
      final posVN = ValueNotifier<Duration>(const Duration(seconds: 30));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final bufferingVN = ValueNotifier<bool>(false);
      final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(),
      );
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        bufferingVN.dispose();
        telemetryVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Stack(
              children: [
                Align(
                  alignment: Alignment.bottomCenter,
                  child: VideoPlayerBottomBar(
                    timelineListenable: posVN,
                    positionVN: posVN,
                    durationVN: durVN,
                    bufferVN: bufVN,
                    playing: true,
                    volume: 100,
                    speed: 1.0,
                    speedSteps: const [1.0, 2.0],
                    onSliderStart: () {},
                    onSliderChange: (_) {},
                    onSliderEnd: (_) {},
                    onSeekRelative: (d) => seekedDelta = d,
                    onPlayOrPause: () {},
                    onToggleMute: () {},
                    onSelectSpeed: (_) {},
                    onOpenAudioTracks: () {},
                    onOpenSubtitleTracks: () {},
                  ),
                ),
                VideoPlayerAuxOverlays(
                  topPad: 0,
                  target: FiraPlaybackTarget.directFile('/opt/anime_ep1.mkv'),
                  bufferingVN: bufferingVN,
                  positionVN: posVN,
                  durationVN: durVN,
                  bufferVN: bufVN,
                  timelineListenable: posVN,
                  telemetryVN: telemetryVN,
                  locked: false,
                  showLockHint: false,
                  showStatsHud: false,
                  speedBoostActive: true,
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
              ],
            ),
          ),
          platform: TargetPlatform.android,
          locale: const Locale('zh'),
        ),
      );

      expect(find.text('2.0× 倍速播放中'), findsOneWidget);
      expect(find.byKey(const Key('osd_quick_skip_op_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('osd_quick_skip_op_btn')));
      await tester.pump();
      expect(seekedDelta, const Duration(seconds: 85));
    });
  });
}
