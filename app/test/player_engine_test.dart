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

    await tester.tap(find.text('Spline'));
    await tester.pump();
    expect(current.hdrToneMapping, FiraHdrToneMapping.spline);

    await tester.tap(find.text('Fill Crop'));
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
    expect(find.text('150 MB'), findsOneWidget);
    expect(find.text('原生 libass 特效字幕与内嵌字体渲染'), findsOneWidget);
  });
}
