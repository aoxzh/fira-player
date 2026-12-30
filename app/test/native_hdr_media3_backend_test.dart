import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/pc_native_hdr_surface.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/player_settings_sheet.dart';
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
  group('FiraPlaybackBackendMode & FiraPlaybackBackendResolver', () {
    test('PlayerEngineSettings persists playbackBackendMode and defaults to auto', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.playbackBackendMode, FiraPlaybackBackendMode.auto);
      expect(PlayerEngineSettings.fromJson(const {}).playbackBackendMode, FiraPlaybackBackendMode.auto);

      final nativeHdr = defaults.copyWith(playbackBackendMode: FiraPlaybackBackendMode.nativeHdr);
      expect(PlayerEngineSettings.fromJson(nativeHdr.toJson()).playbackBackendMode, FiraPlaybackBackendMode.nativeHdr);

      final mpvOnly = defaults.copyWith(playbackBackendMode: FiraPlaybackBackendMode.libmpv);
      expect(PlayerEngineSettings.fromJson(mpvOnly.toJson()).playbackBackendMode, FiraPlaybackBackendMode.libmpv);
    });

    test('Android Auto routes verified HDR to Media3, keeps unverified DV on libmpv, and preserves ASS/Blu-ray', () {
      // Tagged HDR requires a real Android capability probe before the
      // automatic Media3 SurfaceView is selected.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Dune.Part.Two.2024.2160p.HDR10.mkv',
          uri: 'http://127.0.0.1:9999/stream/1',
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // External ASS subtitle keeps anime on libmpv for native libass styling
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Anime.2160p.HDR.mkv',
          uri: 'http://127.0.0.1:9999/stream/2',
          externalSubtitles: const [
            FiraExternalSubtitle(uri: '/subs/ep01.ass', title: 'Fansub ASS', format: 'ass'),
          ],
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // Optical discs always stay on libmpv on Android
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.nativeHdr,
          isAndroid: true,
          isDesktop: false,
          title: 'Movie Blu-ray',
          uri: 'bd://menu',
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // Untagged filename like "Pachinko - S02E07.mp4" starts in libmpv.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Pachinko - S02E07',
          uri: '/movie/Pachinko - S02E07.mp4',
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020',
          activeSubtitleIsAss: false,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'hlg',
          colorMatrix: 'bt.2020',
          activeSubtitleIsAss: false,
        ),
        isFalse,
      );
      // Do NOT ping-pong back to Media3 after a prior fallback
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: true,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
        ),
        isFalse,
      );
      // Keep libmpv when active subtitle is ASS/SSA
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: true,
        ),
        isFalse,
      );
    });

    test('PC routing: Windows Auto uses libmpvTexture, NativeHDR opts in, macOS/Linux Auto requires active HDR display + HDR/DV signal', () {
      // Windows Auto safely defaults to libmpvTexture so Flutter OSD/drawers stay visible.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Pachinko - S02E07',
          uri: 'Z:/movie/Pachinko - S02E07.mp4',
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      // Explicit NativeHDR opt-in still selects pcNativeHdrMpv on Windows.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.nativeHdr,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Pachinko - S02E07',
          uri: 'Z:/movie/Pachinko - S02E07.mp4',
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      // macOS / Linux Auto keeps SDR / untagged content on libmpvTexture until HDR is active.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Pachinko - S02E07',
          uri: '/Movies/Pachinko - S02E07.mp4',
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      // macOS / Linux Auto selects pcNativeHdrMpv when display HDR/EDR is active + HDR/DV target.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Dune.2160p.HDR10.mkv',
          uri: '/Movies/Dune.HDR10.mkv',
          desktopCapabilities: const DesktopHdrCapability(
            supported: true,
            active: true,
            backend: 'macos_edr_gl',
            renderMode: 'render_api',
          ),
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.libmpv,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Pachinko - S02E07',
          uri: '/Movies/Pachinko - S02E07.mp4',
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
    });
  });

  group('PcNativeHdrSurfaceController & AndroidMedia3Engine Protocol', () {
    test('buildNativeHdrMpvProperties configures Windows D3D11 PQ HDR, Adreno guard & macOS Metal', () {
      const winAtt = PcNativeHdrSurfaceAttachment(
        wid: 0x12345678,
        backend: 'd3d11',
        hdrDisplayActive: true,
        maxLuminanceNits: 1000,
      );
      final winProps = PcNativeHdrSurfaceController.buildNativeHdrMpvProperties(
        attachment: winAtt,
        settings: const PlayerEngineSettings(customMpvConf: 'wid=999\ndeband=no'),
      );
      expect(winProps['wid'], '${0x12345678}', reason: 'custom mpv.conf must never override wid');
      expect(winProps['vo'], 'gpu-next');
      expect(winProps['gpu-api'], 'd3d11');
      expect(winProps['d3d11-output-csp'], 'auto');
      expect(winProps['target-colorspace-hint'], 'yes');
      expect(winProps['target-contrast'], 'inf');
      expect(winProps['input-vo-keyboard'], 'no');
      expect(winProps['deband'], 'no');

      const adrenoAtt = PcNativeHdrSurfaceAttachment(
        wid: 42,
        backend: 'd3d11',
        isQualcommAdreno: true,
      );
      final adrenoProps = PcNativeHdrSurfaceController.buildNativeHdrMpvProperties(
        attachment: adrenoAtt,
        settings: const PlayerEngineSettings(),
      );
      expect(adrenoProps['hdr-compute-peak'], 'no');

      const macAtt = PcNativeHdrSurfaceAttachment(
        wid: 987654,
        backend: 'metal',
        hdrDisplayActive: true,
      );
      final macProps = PcNativeHdrSurfaceController.buildNativeHdrMpvProperties(
        attachment: macAtt,
        settings: const PlayerEngineSettings(),
      );
      expect(macProps['vo'], 'gpu-next');
      expect(macProps['gpu-api'], 'vulkan,opengl');
      expect(macProps['target-colorspace-hint'], 'yes');
    });

    test('AndroidMedia3Engine decodes native DV Profile 5 telemetry, tracks, position & error streams', () async {
      final engine = AndroidMedia3Engine();
      final teleFuture = engine.telemetryStream.first;
      final tracksFuture = engine.tracksStream.first;
      final posFuture = engine.positionStream.first;
      final errFuture = engine.errorStream.first;

      engine.handleEventForTest({
        'type': 'position',
        'positionMs': 42000,
        'bufferedMs': 90000,
        'durationMs': 3420000,
      });
      engine.handleEventForTest({
        'type': 'tracks',
        'video': [
          {'id': 'v1', 'codec': 'dvh1.05.06', 'width': 3840, 'height': 1920, 'fps': 23.976, 'selected': true},
        ],
        'audio': [
          {'id': 'a_1', 'title': 'Korean', 'language': 'kor', 'codec': 'ec-3', 'channels': 6, 'selected': true},
        ],
        'subtitle': [
          {'id': 's_1', 'title': '简体中文', 'language': 'zh', 'codec': 'tx3g', 'selected': true},
        ],
      });
      engine.handleEventForTest({
        'type': 'telemetry',
        'decoderName': 'c2.qti.dv.decoder',
        'videoCodec': 'dvh1.05.06',
        'width': 3840,
        'height': 1920,
        'fps': 23.976,
        'isDolbyVision': true,
        'dolbyVisionProfile': 5,
        'isHdr': true,
        'transfer': 'pq',
        'primaries': 'bt.2020',
      });
      engine.handleEventForTest({
        'type': 'error',
        'message': 'ERROR_CODE_DECODING_FAILED: test',
      });

      final pos = await posFuture;
      final tracks = await tracksFuture;
      final tele = await teleFuture;
      final err = await errFuture;

      expect(pos, const Duration(seconds: 42));
      expect(engine.duration, const Duration(milliseconds: 3420000));
      expect(tracks.audio.length, greaterThanOrEqualTo(3));
      expect(tracks.subtitle.length, greaterThanOrEqualTo(3));
      expect(tele.hwdecCurrent, 'c2.qti.dv.decoder');
      expect(tele.dolbyVisionProfile, 5);
      expect(tele.playbackKernel, 'Media3');
      // Media3 can identify a DV MIME/profile, but this telemetry path has no
      // proof that Profile 5 RPU reshaping completed correctly.
      expect(tele.isNativeHdrOutput, isFalse);
      expect(err, contains('ERROR_CODE_DECODING_FAILED'));

      final badges = detectPlayerMediaFormatBadges(
        telemetry: tele,
        videoParams: const VideoParams(),
        activeTrack: engine.activeTrack,
        videoWidth: 3840,
        videoHeight: 1920,
      );
      expect(badges.any((b) => b.label == 'Dolby Vision'), isTrue);
      final unverifiedDvBadge = badges.firstWhere(
        (b) => b.label == 'Unverified DV (Media3)',
      );
      expect(unverifiedDvBadge.tone, FiraFormatBadgeTone.neutral);
      expect(badges.any((b) => b.label == 'Tone-Mapped SDR'), isFalse);
      expect(badges.any((b) => b.label == '4K UHD'), isTrue);

      await engine.dispose();
    });
  });

  group('Native Runner Contracts & Settings UI', () {
    test('Android, Windows, macOS & Linux native runner files wire Media3 & Native HDR surfaces', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('androidx.media3:media3-exoplayer:'));
      expect(gradle, contains('androidx.media3:media3-ui:'));

      final mainAct = File('android/app/src/main/kotlin/dev/fira/fira_player/MainActivity.kt').readAsStringSync();
      final channelsKt = File('android/app/src/main/kotlin/dev/fira/fira_player/FiraMainActivityChannels.kt').readAsStringSync();
      final surfaceCoordKt = File('android/app/src/main/kotlin/dev/fira/fira_player/FiraVideoSurfaceCoordinator.kt').readAsStringSync();
      expect(mainAct, contains('BackgroundMode.transparent'));
      expect(mainAct, contains('FiraMainActivityChannels'));
      expect(channelsKt, contains('FiraMedia3Controller'));

      final media3Kt = File('android/app/src/main/kotlin/dev/fira/fira_player/FiraMedia3Controller.kt').readAsStringSync();
      expect(surfaceCoordKt, contains('COLOR_MODE_HDR'));
      expect(media3Kt, contains('setVideoSurfaceView'));

      final winHdr = File('windows/runner/hdr_surface_controller.cpp').readAsStringSync();
      expect(winHdr, contains('WS_DISABLED'));
      expect(winHdr, contains('DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020'));

      final macWin = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
      final macHdr = File('macos/Runner/MacosHdrSurfaceController.swift').readAsStringSync();
      expect(macHdr, contains('wantsExtendedDynamicRangeContent = true'));
      expect(macWin, contains('dev.fira.player/native_hdr_surface'));

      final linuxHdr = File('linux/runner/wayland_hdr_surface_controller.cc').readAsStringSync();
      expect(linuxHdr, contains('dev.fira.player/native_hdr_surface'));
    });

    testWidgets('PlaybackEngineSettingsCard & PlayerSettingsSheet expose Playback Kernel selector in zh/en/ja', (tester) async {
      var current = const PlayerEngineSettings();
      await tester.pumpWidget(
        _wrapApp(
          PlayerSettingsSheet(
            settings: current,
            videoFit: FiraVideoFit.contain,
            audioDelaySec: 0,
            subDelaySec: 0,
            onSettingsChanged: (next) => current = next,
            onVideoFitChanged: (_) {},
            onAudioDelayChanged: (_) {},
            onSubDelayChanged: (_) {},
          ),
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('播放内核与真 HDR 硬件直出'), findsOneWidget);
      await tester.tap(find.text('libmpv (ASS 特效字幕 / 着色器)'));
      await tester.pump();
      expect(current.playbackBackendMode, FiraPlaybackBackendMode.libmpv);

      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(child: PlaybackEngineSettingsCard()),
          locale: const Locale('ja'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('playback_engine_advanced_tile')),
      );
      await tester.tap(find.byKey(const Key('playback_engine_advanced_tile')));
      await tester.pumpAndSettle();
      expect(find.text('再生エンジンとネイティブ HDR 出力'), findsOneWidget);
    });
  });
}
