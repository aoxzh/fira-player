import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_settings_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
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
  test('PlayerEngineSettings serializes and builds platform-tuned libmpv properties', () {
    const base = PlayerEngineSettings(
      hwdecMode: FiraHwdecMode.gpuDirect,
      renderProfile: FiraRenderProfile.cinema,
      hdrToneMapping: FiraHdrToneMapping.spline,
      bufferSizeMb: 300,
      enableLibass: true,
      audioPassthrough: true,
      defaultVideoFit: FiraVideoFit.cover,
    );

    final roundTrip = PlayerEngineSettings.fromJson(base.toJson());
    expect(roundTrip, equals(base));

    final winProps = base.buildMpvProperties(
      isWindows: true,
      isAndroid: false,
      isMacOS: false,
      isIOS: false,
      isLinux: false,
    );
    expect(winProps['hwdec'], 'd3d11va');
    expect(winProps['hwdec-codecs'], 'all');
    expect(winProps['tone-mapping'], 'spline');
    expect(winProps['hdr-compute-peak'], 'yes');
    expect(winProps['scale'], 'ewa_lanczossharp');
    expect(winProps['deband'], 'yes');
    expect(winProps['demuxer-max-bytes'], '300MiB');
    expect(winProps['audio-spdif'], contains('truehd'));
    expect(winProps['embeddedfonts'], 'yes');

    final androidAuto = const PlayerEngineSettings(
      hwdecMode: FiraHwdecMode.auto,
      renderProfile: FiraRenderProfile.smooth,
      hdrToneMapping: FiraHdrToneMapping.passthrough,
    ).buildMpvProperties(
      isWindows: false,
      isAndroid: true,
      isMacOS: false,
      isIOS: false,
      isLinux: false,
    );
    expect(androidAuto['hwdec'], 'mediacodec,mediacodec-copy,auto-safe');
    expect(androidAuto['scale'], 'bilinear');
    expect(androidAuto['vd-lavc-fast'], 'yes');
    expect(androidAuto['hdr-compute-peak'], 'no');
    expect(androidAuto['tone-mapping'], 'clip');
    expect(androidAuto['target-colorspace-hint'], 'yes');
  });

  testWidgets('VideoPlayerStatsHud renders live HW decode, drop count, bitrate and cache speed', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapApp(
        const Center(
          child: VideoPlayerStatsHud(
            viaProxy: true,
            container: 'mkv',
            fileSizeBytes: 25769803776, // 24.0 GB 4K HDR Remux
            videoWidth: 3840,
            videoHeight: 2160,
            videoParams: VideoParams(
              pixelformat: 'p010',
              primaries: 'bt.2020',
              gamma: 'pq',
            ),
            activeTrack: Track(
              video: VideoTrack('1', 'Main', 'eng', codec: 'hevc', fps: 23.976),
            ),
            telemetry: FiraLivePlaybackTelemetry(
              hwdecCurrent: 'd3d11va',
              voCurrent: 'libmpv',
              actualFps: 23.98,
              droppedFrames: 0,
              videoBitrateBps: 52400000,
              cacheSpeedBps: 14680064,
              colorMatrix: 'bt.2020-ncl',
              hdrPeak: 4.9,
            ),
            speed: 1.0,
            volume: 100,
            position: Duration(minutes: 5),
            duration: Duration(hours: 2),
            buffer: Duration(minutes: 5, seconds: 32),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('HW D3D11VA'), findsOneWidget);
    expect(find.textContaining('52.4 Mbps'), findsOneWidget);
    expect(find.textContaining('14.0 MB/s'), findsOneWidget);
    expect(find.textContaining('Drop 0'), findsOneWidget);
    expect(find.textContaining('peak 4.9×'), findsOneWidget);
  });

  testWidgets('PlayerSettingsSheet and PlaybackEngineSettingsCard update engine options cleanly', (
    tester,
  ) async {
    var current = const PlayerEngineSettings();
    var fit = FiraVideoFit.contain;
    var audioDelay = 0.0;

    await tester.pumpWidget(
      _wrapApp(
        PlayerSettingsSheet(
          settings: current,
          videoFit: fit,
          audioDelaySec: audioDelay,
          subDelaySec: 0,
          onSettingsChanged: (next) => current = next,
          onVideoFitChanged: (next) => fit = next,
          onAudioDelayChanged: (next) => audioDelay = next,
          onSubDelayChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Smooth (4K60)'));
    await tester.pump();
    expect(current.renderProfile, FiraRenderProfile.smooth);

    final spline = find.text('Spline');
    await tester.ensureVisible(spline);
    await tester.tap(spline);
    await tester.pump();
    expect(current.hdrToneMapping, FiraHdrToneMapping.spline);

    final fillCrop = find.text('Fill Crop');
    await tester.ensureVisible(fillCrop);
    await tester.tap(fillCrop);
    await tester.pump();
    expect(fit, FiraVideoFit.cover);

    await tester.pumpWidget(
      _wrapApp(
        const SingleChildScrollView(child: PlaybackEngineSettingsCard()),
        locale: const Locale('zh'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('视频引擎 · 4K HDR 与硬解调优'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('playback_engine_advanced_tile')),
    );
    await tester.tap(find.byKey(const Key('playback_engine_advanced_tile')));
    await tester.pumpAndSettle();
    expect(find.text('150 MB'), findsOneWidget);
    expect(find.text('256 MB'), findsOneWidget);
    expect(find.text('512 MB'), findsOneWidget);
    expect(find.text('原生 libass 特效字幕与内嵌字体渲染'), findsOneWidget);
  });

  group('Issue #6 — Smart Balanced Defaults, Auto Deinterlace & Opt-in Cinema Quality', () {
    test('fresh install defaults use balanced 4K60 profile, auto deinterlace, HW decode, HDR, 4K cache & AFR', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.renderProfile, FiraRenderProfile.balanced);
      expect(defaults.deinterlaceMode, FiraDeinterlaceMode.auto);
      expect(defaults.hwdecMode, FiraHwdecMode.auto);
      expect(defaults.androidVideoRenderer, FiraAndroidVideoRenderer.auto);
      expect(defaults.hdrToneMapping, FiraHdrToneMapping.bt2446a);
      expect(defaults.bufferSizeMb, 256);
      expect(defaults.deband, isTrue);
      expect(defaults.enableLibass, isTrue);
      expect(defaults.autoFrameRateMatching, isTrue);
      expect(defaults.afrAllowNonSeamless, isFalse);

      // Empty persisted JSON also hydrates to balanced + auto-deinterlace defaults.
      expect(PlayerEngineSettings.fromJson(const {}), equals(defaults));

      final winProps = defaults.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(winProps['hwdec'], 'd3d11va,d3d11va-copy,auto-safe');
      expect(winProps['scale'], 'spline36');
      expect(winProps['dscale'], 'mitchell');
      expect(winProps['cscale'], 'spline36');
      expect(winProps['correct-downscaling'], 'yes');
      expect(winProps['fbo-format'], 'auto');
      expect(winProps['dither'], 'fruit');
      expect(winProps['dither-depth'], 'auto');
      expect(winProps['deinterlace'], 'auto');
      expect(winProps['deband'], 'yes');
      expect(winProps['deband-iterations'], '2');
      expect(winProps['tone-mapping'], 'bt.2446a');
      expect(winProps['gamut-mapping-mode'], 'perceptual');
      expect(winProps['hdr-compute-peak'], 'no');
      expect(winProps['target-colorspace-hint'], 'no');
      expect(winProps['demuxer-max-bytes'], '256MiB');
      expect(winProps['demuxer-readahead-secs'], '60');
      expect(winProps['stream-lavf-o'], contains('reconnect_on_network_error=1'));
      expect(winProps['stream-lavf-o'], contains('reconnect_on_http_error=[4xx,5xx]'));
      expect(winProps['stream-lavf-o'], contains('http_persistent=1'));
      expect(winProps['sub-codepage'], 'auto');
      expect(winProps['audio-pitch-correction'], 'yes');
      expect(winProps['audio-channels'], 'auto-safe');
      expect(winProps['audio-normalize-downmix'], 'no');
      expect(winProps['audio-resample-filter-size'], '32');
      expect(winProps['audio-resample-cutoff'], '0.97');
      expect(winProps['blend-subtitles'], 'no');
      expect(winProps['sub-scale-by-window'], 'yes');

      // Opt-in cinema profile still unlocks full ewa_lanczossharp + rgba16hf + hdr-compute-peak.
      final cinemaProps = defaults
          .copyWith(renderProfile: FiraRenderProfile.cinema)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(cinemaProps['scale'], 'ewa_lanczossharp');
      expect(cinemaProps['cscale'], 'ewa_lanczos');
      expect(cinemaProps['linear-downscaling'], 'yes');
      expect(cinemaProps['sigmoid-upscaling'], 'yes');
      expect(cinemaProps['scale-antiring'], '0.7');
      expect(cinemaProps['cscale-antiring'], '0.7');
      expect(cinemaProps['dscale-antiring'], '0.7');
      expect(cinemaProps['fbo-format'], 'rgba16hf');
      expect(cinemaProps['hdr-compute-peak'], 'yes');
      // 8-bit vo=libmpv Flutter texture must keep target-colorspace-hint='no'
      // unless explicit HDR passthrough is selected (prevents D3D11/libplacebo
      // HDR + PGS black frames).
      expect(cinemaProps['target-colorspace-hint'], 'no');
      final passthroughProps = defaults
          .copyWith(hdrToneMapping: FiraHdrToneMapping.passthrough)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(passthroughProps['target-colorspace-hint'], 'yes');

      // Cross-platform hardware-first auto hwdec chains
      expect(
        defaults.resolveHwdecValue(
          isWindows: false,
          isAndroid: false,
          isMacOS: true,
          isIOS: false,
          isLinux: false,
        ),
        'videotoolbox,videotoolbox-copy,auto-safe',
      );
      expect(
        defaults.resolveHwdecValue(
          isWindows: false,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: true,
        ),
        'vaapi,vaapi-copy,nvdec,nvdec-copy,auto-safe',
      );
    });

    test('explicitly saved user preferences override defaults cleanly on hydration', () {
      final saved = PlayerEngineSettings.fromJson(const {
        'renderProfile': 'balanced',
        'hwdecMode': 'software',
        'bufferSizeMb': 64,
        'deband': false,
        'autoFrameRateMatching': false,
      });
      expect(saved.renderProfile, FiraRenderProfile.balanced);
      expect(saved.hwdecMode, FiraHwdecMode.software);
      expect(saved.bufferSizeMb, 64);
      expect(saved.deband, isFalse);
      expect(saved.autoFrameRateMatching, isFalse);

      final balancedProps = saved.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(balancedProps['hwdec'], 'no');
      expect(balancedProps['scale'], 'spline36');
      expect(balancedProps['cscale'], 'spline36');
      expect(balancedProps['dscale'], 'mitchell');
      expect(balancedProps['deband'], 'no');
      expect(balancedProps['demuxer-max-bytes'], '64MiB');
    });
  });
}
