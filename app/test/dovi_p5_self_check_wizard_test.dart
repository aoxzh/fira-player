import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/dovi_p5_fallback_shader.dart';
import 'package:fira_player/src/features/player/dovi_p5_self_check_model.dart';
import 'package:fira_player/src/features/player/dovi_p5_self_check_runner.dart';
import 'package:fira_player/src/features/player/mpv_dovi_build_capability.dart';
import 'package:fira_player/src/features/player/pc_native_hdr_surface.dart';
import 'package:fira_player/src/features/player/playback_backend_types.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/settings/dovi_p5_self_check_steps.dart';
import 'package:fira_player/src/features/settings/dovi_p5_self_check_wizard_page.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/features/settings/settings_search_index.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _TestEngineSettingsNotifier extends PlayerEngineSettingsNotifier {
  _TestEngineSettingsNotifier(this._initial);

  final PlayerEngineSettings _initial;
  final List<PlayerEngineSettings> updates = <PlayerEngineSettings>[];

  @override
  PlayerEngineSettings build() => _initial;

  @override
  Future<void> update(PlayerEngineSettings next) async {
    state = next;
    updates.add(next);
  }
}

MpvDoviBuildCapability _verifiedManifestCap() => const MpvDoviBuildCapability(
  schema: 'fira.dovi-capability.v2',
  verificationScope: 'build_time_only',
  manifestPresent: true,
  libplaceboDoviEnabled: true,
  libplaceboLibdoviEnabled: true,
  libdoviVersion: '3.5.0',
  buildSupportsDovi: true,
  buildHasLibdoviSymbols: true,
  rpuParserAvailable: true,
  libdoviRpuSymbols: <String, bool>{
    'dovi_parse_unspec62_nalu': true,
    'dovi_rpu_get_header': true,
    'dovi_rpu_get_vdr_dm_data': true,
    'pl_hdr_metadata_from_dovi_rpu': true,
  },
);

DoviP5EnvironmentSnapshot _makeEnv({
  String platform = 'android',
  bool isAndroid = true,
  bool isDesktop = false,
  bool isWindows = false,
  MpvDoviBuildCapability? mpvCap,
  FiraAndroidDisplayCapabilities? androidCap,
  DesktopHdrCapability? desktopCap,
  FiraActivePlaybackKernel resolvedKernel =
      FiraActivePlaybackKernel.androidMpvHdr10,
  PlayerEngineSettings settings = const PlayerEngineSettings(),
}) => DoviP5EnvironmentSnapshot(
  platform: platform,
  isAndroid: isAndroid,
  isDesktop: isDesktop,
  isWindows: isWindows,
  mpvBuildCapability: mpvCap ?? _verifiedManifestCap(),
  androidCapabilities:
      androidCap ??
      const FiraAndroidDisplayCapabilities(
        probed: true,
        sdkInt: 34,
        displaySupportsHdr10: true,
        displaySupportsHdr10Plus: true,
        maxLuminanceNits: 1000,
        hasHevc10BitDecoder: true,
      ),
  desktopHdrCapability: desktopCap ?? const DesktopHdrCapability(),
  resolvedKernel: resolvedKernel,
  engineSettings: settings,
);

Widget _wrapWizard({
  required Widget child,
  Locale locale = const Locale('en'),
  _TestEngineSettingsNotifier? settingsNotifier,
}) {
  final notifier =
      settingsNotifier ??
      _TestEngineSettingsNotifier(const PlayerEngineSettings());
  return ProviderScope(
    overrides: [
      playerEngineSettingsProvider.overrideWith(() => notifier),
    ],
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

void main() {
  group('Synthetic DoVi P5 color card asset, swatches & mpv properties', () {
    test('bundled color card asset exists, <= 50 KiB, and registered in pubspec', () {
      final asset = File(kDoviP5ColorCardAssetPath);
      expect(asset.existsSync(), isTrue);
      expect(asset.lengthSync(), 15833);
      expect(asset.lengthSync(), lessThanOrEqualTo(50 * 1024));

      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains(kDoviP5ColorCardAssetPath));
    });

    test('reference swatches match verified hexes and unreshaped cast cues', () {
      expect(kDoviP5ReferenceSwatches.length, 6);
      expect(
        kDoviP5ReferenceSwatches.map((s) => s.targetHex).toList(),
        const <String>[
          '#EBEBEB',
          '#767676',
          '#E53935',
          '#2E9E5B',
          '#1E88E5',
          '#E09A6C',
        ],
      );
      final byId = {for (final s in kDoviP5ReferenceSwatches) s.id: s};
      expect(byId[DoviP5SwatchId.diffuseWhite]!.unreshapedHex, isNull);
      expect(byId[DoviP5SwatchId.neutralGray18]!.unreshapedHex, isNull);
      expect(byId[DoviP5SwatchId.cinemaRed]!.unreshapedHex, '#A04CC0');
      expect(byId[DoviP5SwatchId.emeraldGreen]!.unreshapedHex, isNull);
      expect(byId[DoviP5SwatchId.cobaltBlue]!.unreshapedHex, '#418758');
      expect(byId[DoviP5SwatchId.warmSkin]!.unreshapedHex, '#9D6C91');
    });

    test('polled mpv property list uses verified properties and never dovi-present', () {
      expect(kDoviP5TelemetryMpvProperties, isNot(contains('dovi-present')));
      expect(
        kDoviP5TelemetryMpvProperties,
        containsAll(<String>[
          'current-tracks/video/dolby-vision-profile',
          'current-tracks/video/dolby-vision-level',
          'video-params/colormatrix',
          'video-params/primaries',
          'video-params/gamma',
          'video-params/sig-peak',
          'video-params/pixelformat',
          'video-out-params/primaries',
          'video-out-params/gamma',
          'current-vo',
          'hwdec-current',
          'estimated-frame-number',
          'frame-drop-count',
          'glsl-shaders',
        ]),
      );
    });
  });

  group('Telemetry derivation', () {
    test('derives active RPU reshaping from real libmpv properties', () {
      final snap = deriveMpvDoviTelemetry(
        rawProps: const <String, String?>{
          'current-tracks/video/dolby-vision-profile': '5',
          'current-tracks/video/dolby-vision-level': '1',
          'video-params/colormatrix': 'dolbyvision',
          'video-params/primaries': 'bt.2020',
          'video-params/gamma': 'pq',
          'video-params/sig-peak': '1.000202',
          'video-params/pixelformat': 'yuv420p10',
          'video-out-params/primaries': 'bt.2020',
          'video-out-params/gamma': 'pq',
          'current-vo': 'gpu-next',
          'hwdec-current': 'no',
          'estimated-frame-number': '42',
          'frame-drop-count': '0',
          'decoder-frame-drop-count': '1',
          'glsl-shaders': '',
        },
        activeKernel: FiraActivePlaybackKernel.androidMpvHdr10,
        requestedKernel: FiraActivePlaybackKernel.androidMpvHdr10,
        androidHdrColorModeActive: true,
      );

      expect(snap.doviContainerDetected, isTrue);
      expect(snap.doviRpuActive, isTrue);
      expect(snap.fallbackShaderActive, isFalse);
      expect(snap.isHdr10OutputActive, isTrue);
      expect(snap.dolbyVisionLevel, 1);
      expect(snap.estimatedFrameNumber, 42);
      expect(snap.totalDroppedFrames, 1);
    });

    test('derives fallbackShaderActive and strips directory paths from glsl-shaders', () {
      final snap = deriveMpvDoviTelemetry(
        rawProps: const <String, String?>{
          'current-tracks/video/dolby-vision-profile': '5',
          'video-params/colormatrix': 'bt.2020-ncl',
          'current-vo': 'gpu',
          'hwdec-current': 'no',
          'glsl-shaders':
              r'C:\Sandbox\alice\AppData\Local\Temp\fira_dovi_shaders\fira_dovi_p5_bt2020_203nits.glsl',
        },
        activeKernel: FiraActivePlaybackKernel.libmpvTexture,
        requestedKernel: FiraActivePlaybackKernel.libmpvTexture,
        fixResult: DoviP5FixResult.portableGlslShader,
      );

      expect(snap.doviContainerDetected, isTrue);
      expect(snap.doviRpuActive, isFalse);
      expect(snap.fallbackShaderActive, isTrue);
      expect(snap.glslShaderBasenames, <String>[
        'fira_dovi_p5_bt2020_203nits.glsl',
      ]);
    });

    test('derives Media3 hardware DV verification cleanly', () {
      const caps = FiraAndroidDisplayCapabilities(
        probed: true,
        sdkInt: 34,
        displaySupportsDolbyVision: true,
        hasDolbyVisionDecoder: true,
        hasHardwareDolbyVisionDecoder: true,
        hardwareDolbyVisionProfiles: <int>{5, 8},
      );
      final verified = deriveMedia3DoviTelemetry(
        media3Telemetry: const FiraLivePlaybackTelemetry(
          hwdecCurrent: 'c2.qti.dv.decoder',
          voCurrent: 'SurfaceView (Media3)',
          colorMatrix: 'dolbyvision',
          dolbyVisionProfile: 5,
          playbackKernel: 'Media3',
          isNativeHdrOutput: true,
        ),
        androidCapabilities: caps,
        requestedKernel: FiraActivePlaybackKernel.androidMedia3,
      );
      expect(verified.doviContainerDetected, isTrue);
      expect(verified.doviRpuActive, isTrue);

      final swOnly = deriveMedia3DoviTelemetry(
        media3Telemetry: const FiraLivePlaybackTelemetry(
          hwdecCurrent: 'c2.android.hevc.decoder',
          voCurrent: 'SurfaceView (Media3)',
          colorMatrix: 'dolbyvision',
          dolbyVisionProfile: 5,
          playbackKernel: 'Media3',
          isNativeHdrOutput: false,
        ),
        androidCapabilities: caps,
        requestedKernel: FiraActivePlaybackKernel.androidMedia3,
      );
      expect(swOnly.doviRpuActive, isFalse);
    });
  });

  group('Complete 7-verdict evaluation matrix', () {
    test('1. tier3NativeDvVerified on Android Media3 HW DV', () {
      final env = _makeEnv(
        resolvedKernel: FiraActivePlaybackKernel.androidMedia3,
        androidCap: const FiraAndroidDisplayCapabilities(
          probed: true,
          sdkInt: 34,
          displaySupportsDolbyVision: true,
          hasDolbyVisionDecoder: true,
          hasHardwareDolbyVisionDecoder: true,
          hardwareDolbyVisionProfiles: <int>{5},
        ),
      );
      const telemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.androidMedia3,
        requestedKernel: FiraActivePlaybackKernel.androidMedia3,
        dolbyVisionProfile: 5,
        colorMatrix: 'dolbyvision',
        currentVo: 'SurfaceView (Media3)',
        hwdecCurrent: 'c2.qti.dv.decoder',
        media3NativeHdrOutput: true,
        media3HardwareDvVerified: true,
        playbackStarted: true,
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );
      expect(eval.verdict, DoviP5SelfCheckVerdict.tier3NativeDvVerified);
      expect(eval.isVerifiedSuccess, isTrue);
    });

    test('2. tier2Hdr10ReshapedVerified on Android Tier 2 and Desktop native HDR', () {
      final androidEnv = _makeEnv(
        resolvedKernel: FiraActivePlaybackKernel.androidMpvHdr10,
      );
      const androidTelemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.androidMpvHdr10,
        requestedKernel: FiraActivePlaybackKernel.androidMpvHdr10,
        androidHdrColorModeActive: true,
        dolbyVisionProfile: 5,
        colorMatrix: 'dolbyvision',
        currentVo: 'gpu-next',
        hwdecCurrent: 'no',
        playbackStarted: true,
      );
      final androidEval = evaluateDoviP5SelfCheckVerdict(
        environment: androidEnv,
        telemetry: androidTelemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );
      expect(
        androidEval.verdict,
        DoviP5SelfCheckVerdict.tier2Hdr10ReshapedVerified,
      );

      final desktopEnv = _makeEnv(
        platform: 'macos',
        isAndroid: false,
        isDesktop: true,
        isWindows: false,
        desktopCap: const DesktopHdrCapability(
          supported: true,
          active: true,
          backend: 'macos_edr_gl',
          renderMode: 'render_api',
          maxLuminanceNits: 1600,
        ),
        resolvedKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      const desktopTelemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
        requestedKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
        desktopBackend: 'macos_edr_gl',
        desktopRenderMode: 'render_api',
        desktopHdrOutputActive: true,
        dolbyVisionProfile: 5,
        colorMatrix: 'dolbyvision',
        currentVo: 'libmpv',
        hwdecCurrent: 'videotoolbox',
        videoOutGamma: 'pq',
        playbackStarted: true,
      );
      final desktopEval = evaluateDoviP5SelfCheckVerdict(
        environment: desktopEnv,
        telemetry: desktopTelemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );
      expect(
        desktopEval.verdict,
        DoviP5SelfCheckVerdict.tier2Hdr10ReshapedVerified,
      );
    });

    test('3. tier1SdrReshapedVerified on libmpvTexture with RPU active', () {
      final env = _makeEnv(
        platform: 'windows',
        isAndroid: false,
        isDesktop: true,
        isWindows: true,
        desktopCap: const DesktopHdrCapability(
          supported: true,
          active: false,
          backend: 'd3d11',
          renderMode: 'wid',
        ),
        resolvedKernel: FiraActivePlaybackKernel.libmpvTexture,
      );
      const telemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.libmpvTexture,
        requestedKernel: FiraActivePlaybackKernel.libmpvTexture,
        dolbyVisionProfile: 5,
        colorMatrix: 'dolbyvision',
        currentVo: 'libmpv',
        hwdecCurrent: 'd3d11va',
        playbackStarted: true,
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );
      expect(eval.verdict, DoviP5SelfCheckVerdict.tier1SdrReshapedVerified);
      expect(
        eval.recommendedActions,
        contains(DoviP5QuickActionKind.enableAutoWindowsHdr),
      );
    });

    test('4. fallbackShaderActive when experimental static GLSL shader is active', () {
      final env = _makeEnv(
        resolvedKernel: FiraActivePlaybackKernel.libmpvTexture,
        settings: const PlayerEngineSettings(
          androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
          enableDoviP5ShaderFallback: true,
        ),
      );
      const telemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.libmpvTexture,
        requestedKernel: FiraActivePlaybackKernel.libmpvTexture,
        dolbyVisionProfile: 5,
        colorMatrix: 'bt.2020-ncl',
        currentVo: 'gpu',
        glslShaderBasenames: <String>['fira_dovi_p5_bt2020_203nits.glsl'],
        fixResult: DoviP5FixResult.portableGlslShader,
        playbackStarted: true,
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );
      expect(eval.verdict, DoviP5SelfCheckVerdict.fallbackShaderActive);
      expect(eval.isVerifiedSuccess, isFalse);
      expect(
        eval.recommendedActions,
        containsAll(<DoviP5QuickActionKind>[
          DoviP5QuickActionKind.switchAndroidRendererGpuNext,
          DoviP5QuickActionKind.disableFallbackShader,
        ]),
      );
    });

    test('5. colorCastDetected recommends gpu-next, SW decode, or static shader', () {
      final env = _makeEnv(
        resolvedKernel: FiraActivePlaybackKernel.libmpvTexture,
        settings: const PlayerEngineSettings(
          androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
          hwdecMode: FiraHwdecMode.auto,
        ),
      );
      const telemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.libmpvTexture,
        requestedKernel: FiraActivePlaybackKernel.libmpvTexture,
        dolbyVisionProfile: 5,
        colorMatrix: 'bt.2020-ncl',
        currentVo: 'gpu',
        hwdecCurrent: 'mediacodec',
        playbackStarted: true,
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.colorCast,
      );
      expect(eval.verdict, DoviP5SelfCheckVerdict.colorCastDetected);
      expect(
        eval.recommendedActions,
        containsAll(<DoviP5QuickActionKind>[
          DoviP5QuickActionKind.switchAndroidRendererGpuNext,
          DoviP5QuickActionKind.switchHwdecSoftware,
          DoviP5QuickActionKind.enableFallbackShader,
        ]),
      );
    });

    test('6. blackScreenDetected recommends switching back to libmpv', () {
      final env = _makeEnv(
        resolvedKernel: FiraActivePlaybackKernel.androidMpvHdr10,
      );
      const telemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.androidMpvHdr10,
        requestedKernel: FiraActivePlaybackKernel.androidMpvHdr10,
        playbackStarted: false,
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.blackScreen,
      );
      expect(eval.verdict, DoviP5SelfCheckVerdict.blackScreenDetected);
      expect(
        eval.recommendedActions,
        contains(DoviP5QuickActionKind.switchBackendLibmpv),
      );
    });

    test('7. misconfiguredOrUnverified when Accurate tapped without confirmed RPU', () {
      final env = _makeEnv(
        resolvedKernel: FiraActivePlaybackKernel.libmpvTexture,
      );
      const telemetry = DoviP5LiveTelemetrySnapshot(
        activeKernel: FiraActivePlaybackKernel.libmpvTexture,
        requestedKernel: FiraActivePlaybackKernel.libmpvTexture,
        dolbyVisionProfile: 5,
        colorMatrix: 'bt.2020-ncl',
        currentVo: 'gpu',
        hwdecCurrent: 'mediacodec',
        playbackStarted: true,
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );
      expect(eval.verdict, DoviP5SelfCheckVerdict.misconfiguredOrUnverified);
      expect(eval.isVerifiedSuccess, isFalse);
    });
  });

  group('Quick action reducer & privacy-clean JSON schema', () {
    test('applyDoviP5QuickAction mutates only the target setting field', () {
      const base = PlayerEngineSettings(
        playbackBackendMode: FiraPlaybackBackendMode.nativeHdr,
        androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
        hwdecMode: FiraHwdecMode.gpuDirect,
        enableDoviP5ShaderFallback: false,
        autoWindowsHdr: false,
        bufferSizeMb: 512,
      );

      expect(
        applyDoviP5QuickAction(base, DoviP5QuickActionKind.switchBackendAuto)
            .playbackBackendMode,
        FiraPlaybackBackendMode.auto,
      );
      expect(
        applyDoviP5QuickAction(base, DoviP5QuickActionKind.switchBackendLibmpv)
            .playbackBackendMode,
        FiraPlaybackBackendMode.libmpv,
      );
      expect(
        applyDoviP5QuickAction(
          base,
          DoviP5QuickActionKind.switchAndroidRendererGpuNext,
        ).androidVideoRenderer,
        FiraAndroidVideoRenderer.gpuNext,
      );
      expect(
        applyDoviP5QuickAction(base, DoviP5QuickActionKind.switchHwdecSoftware)
            .hwdecMode,
        FiraHwdecMode.software,
      );
      expect(
        applyDoviP5QuickAction(base, DoviP5QuickActionKind.enableFallbackShader)
            .enableDoviP5ShaderFallback,
        isTrue,
      );
      expect(
        applyDoviP5QuickAction(
          base.copyWith(enableDoviP5ShaderFallback: true),
          DoviP5QuickActionKind.disableFallbackShader,
        ).enableDoviP5ShaderFallback,
        isFalse,
      );
      final winUpdated = applyDoviP5QuickAction(
        base,
        DoviP5QuickActionKind.enableAutoWindowsHdr,
      );
      expect(winUpdated.autoWindowsHdr, isTrue);
      expect(winUpdated.bufferSizeMb, 512);
    });

    test('diagnostic JSON matches schema and leaks zero paths, hostnames, or secrets', () {
      final env = _makeEnv(
        platform: 'windows',
        isAndroid: false,
        isDesktop: true,
        isWindows: true,
        desktopCap: const DesktopHdrCapability(
          supported: true,
          active: true,
          acmActive: false,
          backend: 'd3d11',
          renderMode: 'wid',
          maxLuminanceNits: 1000,
          sdrWhiteNits: 240,
        ),
        resolvedKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
        settings: const PlayerEngineSettings(
          customMpvConf:
              'http-header-fields="Authorization: Bearer SUPER_SECRET_TOKEN"\n'
              r'log-file=C:\Sandbox\alice\Desktop\secret.log',
        ),
      );
      final telemetry = deriveMpvDoviTelemetry(
        rawProps: const <String, String?>{
          'current-tracks/video/dolby-vision-profile': '5',
          'current-tracks/video/dolby-vision-level': '1',
          'video-params/colormatrix': 'dolbyvision',
          'current-vo': 'gpu-next',
          'hwdec-current': 'd3d11va',
          'glsl-shaders':
              r'C:\Sandbox\alice\AppData\Temp\fira_dovi_p5_bt2020_203nits.glsl',
        },
        activeKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
        requestedKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
        desktopBackend: 'd3d11',
        desktopRenderMode: 'wid',
        desktopHdrOutputActive: true,
        playbackError:
            r'Failed opening https://nas.internal:8096/token=SECRET_KEY at C:\Sandbox\alice\temp.mp4',
      );
      final eval = evaluateDoviP5SelfCheckVerdict(
        environment: env,
        telemetry: telemetry,
        visualResponse: DoviP5VisualCheckResponse.accurate,
      );

      final formatted = formatDoviP5SelfCheckReportJson(
        environment: env,
        telemetry: telemetry,
        evaluation: eval,
        timestampUtc: DateTime.utc(2026, 12, 30, 12, 0, 0),
      );
      final decoded = jsonDecode(formatted) as Map<String, dynamic>;

      expect(decoded['schema'], kDoviP5SelfCheckReportSchema);
      expect(decoded['timestampUtc'], '2026-12-30T12:00:00.000Z');
      expect(
        (decoded['environment'] as Map)['settings']['hasCustomMpvConf'],
        isTrue,
      );
      expect(
        (decoded['telemetry'] as Map)['glslShaderBasenames'],
        <String>['fira_dovi_p5_bt2020_203nits.glsl'],
      );
      expect((decoded['telemetry'] as Map)['hasPlaybackError'], isTrue);

      // Strict privacy cleanliness assertions
      expect(formatted, isNot(contains('alice')));
      expect(formatted, isNot(contains('AppData')));
      expect(formatted, isNot(contains('SUPER_SECRET_TOKEN')));
      expect(formatted, isNot(contains('SECRET_KEY')));
      expect(formatted, isNot(contains('nas.internal')));
      expect(formatted, isNot(contains(r'C:\')));
      expect(formatted, isNot(contains('http://')));
      expect(formatted, isNot(contains('https://')));
    });
  });

  group('DoviP5SelfCheckRunner probing & asset materialization', () {
    test('probes Android 3-tier and Desktop HDR routes accurately', () async {
      final androidTier3Runner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'android',
          isAndroid: true,
          isDesktop: false,
          isWindows: false,
        ),
        probeMpvCapabilityOverride: () async => _verifiedManifestCap(),
        probeAndroidCapabilitiesOverride: () async =>
            const FiraAndroidDisplayCapabilities(
              probed: true,
              sdkInt: 34,
              displaySupportsDolbyVision: true,
              displaySupportsHdr10: true,
              hasDolbyVisionDecoder: true,
              hasHardwareDolbyVisionDecoder: true,
              hardwareDolbyVisionProfiles: <int>{5, 8},
            ),
      );
      final env3 = await androidTier3Runner.probeEnvironment(
        const PlayerEngineSettings(),
      );
      expect(env3.resolvedKernel, FiraActivePlaybackKernel.androidMedia3);
      expect(env3.presentRpuSymbolCount, 4);
      androidTier3Runner.dispose();

      final waylandRunner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'linux',
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
        ),
        probeDesktopHdrCapabilityOverride: () async =>
            const DesktopHdrCapability(
              supported: true,
              active: true,
              backend: 'wayland_cm_egl',
              renderMode: 'render_api',
              protocol: 'wp_color_management_v1',
              maxLuminanceNits: 1000,
            ),
      );
      final waylandEnv = await waylandRunner.probeEnvironment(
        const PlayerEngineSettings(),
      );
      expect(waylandEnv.resolvedKernel, FiraActivePlaybackKernel.pcNativeHdrMpv);
      expect(waylandEnv.desktopHdrCapability.backend, 'wayland_cm_egl');
      waylandRunner.dispose();
    });

    test('probeEnvironment passes doviBuildCapability and gates Android P5 -> androidMpvHdr10', () async {
      const hdr10NoDvCaps = FiraAndroidDisplayCapabilities(
        probed: true,
        sdkInt: 34,
        displaySupportsHdr10: true,
        displaySupportsHdr10Plus: true,
        hasHevc10BitDecoder: true,
      );

      // 1. Missing manifest -> gated off androidMpvHdr10 to libmpvTexture (experimental)
      final missingManifestRunner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'android',
          isAndroid: true,
          isDesktop: false,
          isWindows: false,
        ),
        probeMpvCapabilityOverride: () async =>
            const MpvDoviBuildCapability.unknown(),
        probeAndroidCapabilitiesOverride: () async => hdr10NoDvCaps,
      );
      final missingEnv = await missingManifestRunner.probeEnvironment(
        const PlayerEngineSettings(),
      );
      expect(missingEnv.resolvedKernel, FiraActivePlaybackKernel.libmpvTexture);
      expect(
        missingEnv.routingDecision?.blockedByMissingLibdoviCapability,
        isTrue,
      );
      expect(
        missingEnv.routingDecision?.isExperimentalCompatibilityAttempt,
        isTrue,
      );
      expect(missingEnv.mpvBuildCapability.hasBuildTimeLibdoviPath, isFalse);
      missingManifestRunner.dispose();

      // 2. Build-time libdovi present (runtime/pixel unverified) -> allows androidMpvHdr10, never claims verified output
      final buildOnlyRunner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'android',
          isAndroid: true,
          isDesktop: false,
          isWindows: false,
        ),
        probeMpvCapabilityOverride: () async => _verifiedManifestCap(),
        probeAndroidCapabilitiesOverride: () async => hdr10NoDvCaps,
      );
      final buildOnlyEnv = await buildOnlyRunner.probeEnvironment(
        const PlayerEngineSettings(),
      );
      expect(
        buildOnlyEnv.resolvedKernel,
        FiraActivePlaybackKernel.androidMpvHdr10,
      );
      expect(
        buildOnlyEnv.routingDecision?.blockedByMissingLibdoviCapability,
        isFalse,
      );
      expect(
        buildOnlyEnv.routingDecision?.isExperimentalCompatibilityAttempt,
        isFalse,
      );
      expect(buildOnlyEnv.routingDecision?.isVerifiedDoviP5Output, isFalse);
      expect(buildOnlyEnv.mpvBuildCapability.hasBuildTimeLibdoviPath, isTrue);
      expect(buildOnlyEnv.mpvBuildCapability.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(buildOnlyEnv.mpvBuildCapability.hasVerifiedDoviP5Output, isFalse);

      final report = buildDoviP5SelfCheckReportJson(
        environment: buildOnlyEnv,
        telemetry: const DoviP5LiveTelemetrySnapshot(
          activeKernel: FiraActivePlaybackKernel.androidMpvHdr10,
          requestedKernel: FiraActivePlaybackKernel.androidMpvHdr10,
          playbackStarted: true,
        ),
        evaluation: const DoviP5VerdictEvaluation(
          verdict: DoviP5SelfCheckVerdict.misconfiguredOrUnverified,
          visualResponse: DoviP5VisualCheckResponse.accurate,
          recommendedActions: <DoviP5QuickActionKind>[],
        ),
      );
      final capReport =
          (report['environment'] as Map)['mpvBuildCapability'] as Map;
      expect(capReport['hasBuildTimeLibdoviPath'], isTrue);
      expect(capReport['hasRuntimeVerifiedDoviRpu'], isFalse);
      expect(capReport['hasVerifiedDoviP5Output'], isFalse);
      expect(
        capReport['verificationLevel'],
        MpvDoviVerificationLevel.buildTimeLibdoviAvailable.name,
      );
      buildOnlyRunner.dispose();
    });

    test('materializeColorCardAsset writes bytes to temp cache and reuses file', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_test_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      final payload = Uint8List.fromList(List<int>.generate(64, (i) => i));
      final runner = DoviP5SelfCheckRunner(
        loadAssetBytesOverride: (_) async => payload,
        tempDirectoryOverride: () async => tmp,
      );
      addTearDown(runner.dispose);

      final path1 = await runner.materializeColorCardAsset();
      final path2 = await runner.materializeColorCardAsset();
      expect(path1, path2);
      expect(File(path1).readAsBytesSync(), payload);
    });

    test('Media3 open failure falls back cleanly to Tier 1 libmpvTexture without aborting generation (#42-2)', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final tmp = await Directory.systemTemp.createTemp('fira_media3_fb_');
      addTearDown(() async {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      });

      const methodChannel = MethodChannel('test.fira.media3.open_fail');
      const eventChannel = EventChannel('test.fira.media3.open_fail_events');
      var media3DisposeCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            if (call.method == 'initialize') return true;
            if (call.method == 'open') return false;
            if (call.method == 'dispose') {
              media3DisposeCalls++;
              return null;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
      });

      var fallbackInvoked = false;
      FiraActivePlaybackKernel? fallbackRequestedKernel;
      final runner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'android',
          isAndroid: true,
          isDesktop: false,
          isWindows: false,
        ),
        probeMpvCapabilityOverride: () async => _verifiedManifestCap(),
        probeAndroidCapabilitiesOverride: () async =>
            const FiraAndroidDisplayCapabilities.sdrOnly(),
        loadAssetBytesOverride: (_) async => Uint8List.fromList(<int>[1, 2, 3]),
        tempDirectoryOverride: () async => tmp,
        androidMedia3FactoryOverride: () => AndroidMedia3Engine(
          methodChannel: methodChannel,
          eventChannel: eventChannel,
        ),
        libmpvFallbackOverride: ({
          required settings,
          required requestedKernel,
          required environment,
        }) async {
          fallbackInvoked = true;
          fallbackRequestedKernel = requestedKernel;
          return DoviP5LiveTelemetrySnapshot(
            activeKernel: FiraActivePlaybackKernel.libmpvTexture,
            requestedKernel: requestedKernel,
            dolbyVisionProfile: 5,
            colorMatrix: 'dolbyvision',
            playbackStarted: true,
          );
        },
      );
      addTearDown(runner.dispose);

      await runner.startPlayback(
        settings: const PlayerEngineSettings(),
        kernelOverride: FiraActivePlaybackKernel.androidMedia3,
      );

      expect(media3DisposeCalls, 1);
      expect(fallbackInvoked, isTrue);
      expect(fallbackRequestedKernel, FiraActivePlaybackKernel.androidMedia3);
      expect(
        runner.telemetry?.activeKernel,
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(runner.telemetry?.playbackStarted, isTrue);
    });

    test('Desktop setRect runs on macOS/Linux render_api and hides when viewport collapses (#42-1)', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const hdrChannel = MethodChannel('test.fira.hdr.render_api_rect');
      final recordedCalls = <({String method, Map<dynamic, dynamic>? args})>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(hdrChannel, (call) async {
            recordedCalls.add((
              method: call.method,
              args: call.arguments as Map<dynamic, dynamic>?,
            ));
            if (call.method == 'attach') {
              return <String, dynamic>{
                'supported': true,
                'wid': 0,
                'backend': 'macos_edr_gl',
                'renderMode': 'render_api',
                'bitDepth': 16,
                'hdrDisplayActive': true,
                'hdrSupported': true,
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(hdrChannel, null);
      });

      final ctrl = PcNativeHdrSurfaceController(
        channel: hdrChannel,
        isWindowsOverride: false,
        isDesktopOverride: true,
      );
      final att = await ctrl.attach(
        hdrEnabled: true,
        mpvHandle: 42,
        libmpvPath: '/usr/lib/libmpv.dylib',
      );
      expect(att, isNotNull);
      expect(att!.isRenderApi, isTrue);
      expect(att.requiresOpaqueChromeSync, isFalse);

      // Exercise DoviP5SelfCheckRunner.usesDesktopNativeViewportRect & updateNativeViewportRect
      final runner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'macos',
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
        ),
      );
      addTearDown(runner.dispose);
      runner.attachDesktopControllerForTest(
        ctrl,
        const DoviP5LiveTelemetrySnapshot(
          activeKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
          requestedKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
          desktopBackend: 'macos_edr_gl',
          desktopRenderMode: 'render_api',
          desktopHdrOutputActive: true,
          playbackStarted: true,
        ),
      );
      expect(runner.usesDesktopNativeViewportRect, isTrue);

      await runner.updateNativeViewportRect(
        left: 100,
        top: 120,
        width: 640,
        height: 360,
      );
      await runner.updateNativeViewportRect(
        left: 0,
        top: 0,
        width: 0,
        height: 0,
      );
      await runner.updateNativeViewportRect(
        left: 100,
        top: 120,
        width: 640,
        height: 360,
      );
      final rectCalls = recordedCalls
          .where((c) => c.method == 'setRect')
          .toList();
      expect(rectCalls.length, 2);
      expect(
        rectCalls.first.args,
        <String, int>{'left': 100, 'top': 120, 'width': 640, 'height': 360},
      );
      expect(
        recordedCalls
            .where((c) => c.method == 'setVisible')
            .map((c) => c.args?['visible'])
            .toList(),
        <bool>[false, true],
      );
      await runner.stopPlayback();
    });
  });

  group('Wizard widget navigation, visual confirmation & Settings integration', () {
    testWidgets('Settings search index & PlaybackEngineSettingsCard expose self-check wizard', (
      tester,
    ) async {
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.playbackEngine,
          query: 'self-check',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.playbackEngine,
          query: 'color card',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.playbackEngine,
          query: '杜比视界自检',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.playbackEngine,
          query: 'カラーカード',
        ),
        isTrue,
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapWizard(
          child: const Scaffold(
            body: SingleChildScrollView(child: PlaybackEngineSettingsCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final row = find.byKey(const Key('settings_dovi_p5_self_check_row'));
      expect(row, findsOneWidget);
      expect(find.text('Dolby Vision P5 + RPU Self-Check'), findsOneWidget);
    });

    testWidgets('Full 3-step flow: Probe -> Live Card (Accurate) -> Verified Verdict & Copy JSON', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var stopCalls = 0;
      final startedKernels = <FiraActivePlaybackKernel>[];
      final runner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'windows',
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
        ),
        probeMpvCapabilityOverride: () async => _verifiedManifestCap(),
        probeDesktopHdrCapabilityOverride: () async =>
            const DesktopHdrCapability(
              supported: true,
              active: true,
              acmActive: false,
              backend: 'd3d11',
              renderMode: 'wid',
              maxLuminanceNits: 1000,
              sdrWhiteNits: 240,
            ),
        startPlaybackOverride: ({
          required settings,
          required targetKernel,
          required environment,
        }) async {
          startedKernels.add(targetKernel);
          return DoviP5LiveTelemetrySnapshot(
            activeKernel: targetKernel,
            requestedKernel: targetKernel,
            desktopBackend: 'd3d11',
            desktopRenderMode: 'wid',
            desktopHdrOutputActive:
                targetKernel == FiraActivePlaybackKernel.pcNativeHdrMpv,
            dolbyVisionProfile: 5,
            dolbyVisionLevel: 1,
            colorMatrix: 'dolbyvision',
            videoPrimaries: 'bt.2020',
            videoGamma: 'pq',
            videoOutGamma:
                targetKernel == FiraActivePlaybackKernel.pcNativeHdrMpv
                ? 'pq'
                : 'bt.1886',
            sigPeak: 1.00,
            pixelFormat: 'yuv420p10',
            currentVo: 'gpu-next',
            hwdecCurrent: 'd3d11va',
            estimatedFrameNumber: 24,
            playbackStarted: true,
          );
        },
        stopPlaybackOverride: () async {
          stopCalls++;
        },
      );
      addTearDown(runner.dispose);

      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        _wrapWizard(child: DoviP5SelfCheckWizardPage(runnerOverride: runner)),
      );
      await tester.pumpAndSettle();

      // Step 1 assertions
      expect(find.byKey(const Key('dovi_wizard_resolved_route_text')), findsOneWidget);
      expect(find.text('d3d11'), findsOneWidget);
      expect(find.text('1000 nits'), findsOneWidget);
      expect(find.text('3.5.0'), findsOneWidget);

      // Advance to Step 2
      await tester.tap(find.byKey(const Key('dovi_wizard_start_playback_btn')));
      await tester.pumpAndSettle();

      expect(startedKernels, <FiraActivePlaybackKernel>[
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      ]);
      for (final swatch in kDoviP5ReferenceSwatches) {
        expect(find.byKey(Key('dovi_wizard_swatch_${swatch.id.name}')), findsOneWidget);
      }
      expect(find.byKey(const Key('dovi_wizard_badge_container')), findsOneWidget);
      expect(find.byKey(const Key('dovi_wizard_badge_rpu')), findsOneWidget);

      // Exercise tier-override pill to compare Tier 1 libmpv, then switch back to Auto
      await tester.tap(find.byKey(const Key('dovi_wizard_tier_libmpvTexture')));
      await tester.pumpAndSettle();
      expect(startedKernels.last, FiraActivePlaybackKernel.libmpvTexture);

      await tester.tap(find.byKey(const Key('dovi_wizard_tier_auto')));
      await tester.pumpAndSettle();
      expect(startedKernels.last, FiraActivePlaybackKernel.pcNativeHdrMpv);

      // Confirm Accurate -> Step 3
      final accurateBtn = find.byKey(
        const Key('dovi_wizard_confirm_accurate_btn'),
      );
      await tester.ensureVisible(accurateBtn);
      await tester.tap(accurateBtn);
      await tester.pumpAndSettle();

      expect(stopCalls, greaterThanOrEqualTo(1));
      expect(
        find.text('Tier 2 HDR10 RPU Reshaping Verified'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('dovi_wizard_report_json_text')), findsOneWidget);

      // Copy JSON Report
      final copyBtn = find.byKey(const Key('dovi_wizard_copy_json_btn'));
      await tester.ensureVisible(copyBtn);
      await tester.tap(copyBtn);
      await tester.pumpAndSettle();

      expect(copiedText, isNotNull);
      final parsedCopied = jsonDecode(copiedText!) as Map<String, dynamic>;
      expect(parsedCopied['schema'], kDoviP5SelfCheckReportSchema);
      expect(
        (parsedCopied['verdict'] as Map)['code'],
        DoviP5SelfCheckVerdict.tier2Hdr10ReshapedVerified.name,
      );
    });

    testWidgets('Color cast confirmation offers 1-tap quick actions that mutate provider & re-test', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settingsNotifier = _TestEngineSettingsNotifier(
        const PlayerEngineSettings(
          androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
          hwdecMode: FiraHwdecMode.auto,
          enableDoviP5ShaderFallback: false,
        ),
      );
      final runner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'android',
          isAndroid: true,
          isDesktop: false,
          isWindows: false,
        ),
        probeMpvCapabilityOverride: () async => _verifiedManifestCap(),
        probeAndroidCapabilitiesOverride: () async =>
            const FiraAndroidDisplayCapabilities.sdrOnly(),
        startPlaybackOverride: ({
          required settings,
          required targetKernel,
          required environment,
        }) async => DoviP5LiveTelemetrySnapshot(
          activeKernel: targetKernel,
          requestedKernel: targetKernel,
          dolbyVisionProfile: 5,
          colorMatrix: 'bt.2020-ncl',
          currentVo: 'gpu',
          hwdecCurrent: 'mediacodec',
          playbackStarted: true,
        ),
      );
      addTearDown(runner.dispose);

      await tester.pumpWidget(
        _wrapWizard(
          settingsNotifier: settingsNotifier,
          child: DoviP5SelfCheckWizardPage(runnerOverride: runner),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('dovi_wizard_start_playback_btn')));
      await tester.pumpAndSettle();

      final castBtn = find.byKey(const Key('dovi_wizard_confirm_cast_btn'));
      await tester.ensureVisible(castBtn);
      await tester.tap(castBtn);
      await tester.pumpAndSettle();

      expect(
        find.text('Color Cast Detected (Unreshaped IPTPQc2)'),
        findsOneWidget,
      );

      final gpuNextAction = find.byKey(
        const Key('dovi_wizard_action_switchAndroidRendererGpuNext'),
      );
      await tester.ensureVisible(gpuNextAction);
      await tester.tap(gpuNextAction);
      await tester.pumpAndSettle();

      expect(settingsNotifier.updates, isNotEmpty);
      expect(
        settingsNotifier.updates.last.androidVideoRenderer,
        FiraAndroidVideoRenderer.gpuNext,
      );

      // Re-test returns to Step 2
      final retestBtn = find.byKey(const Key('dovi_wizard_retest_btn'));
      await tester.ensureVisible(retestBtn);
      await tester.tap(retestBtn);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('dovi_wizard_confirm_accurate_btn')),
        findsOneWidget,
      );
    });

    testWidgets('Step 1 Probe view distinguishes build-only libdovi vs runtime RPU vs verified DoVi P5', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Build-time libdovi only -> must say "libdovi (build only)", never Verified
      await tester.pumpWidget(
        _wrapWizard(
          child: Scaffold(
            body: SingleChildScrollView(
              child: DoviP5ProbeStepView(
                environment: _makeEnv(mpvCap: _verifiedManifestCap()),
                isProbing: false,
                onReprobe: () {},
                onStartPlayback: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('libdovi (build only)'), findsOneWidget);
      expect(find.text('Verified DoVi P5'), findsNothing);
      expect(find.text('Runtime RPU'), findsNothing);

      // 2. Runtime RPU verified (HDR output still unverified) -> "Runtime RPU"
      await tester.pumpWidget(
        _wrapWizard(
          child: Scaffold(
            body: SingleChildScrollView(
              child: DoviP5ProbeStepView(
                environment: _makeEnv(
                  mpvCap: _verifiedManifestCap().copyWith(
                    rpuRuntimeParsed: true,
                    rpuApplied: true,
                    reshapingVerified: true,
                    pixelOutputVerified: true,
                    hdrOutputVerified: false,
                  ),
                ),
                isProbing: false,
                onReprobe: () {},
                onStartPlayback: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Runtime RPU'), findsOneWidget);
      expect(find.text('Verified DoVi P5'), findsNothing);

      // 3. Fully verified DoVi P5 HDR output -> "Verified DoVi P5"
      await tester.pumpWidget(
        _wrapWizard(
          child: Scaffold(
            body: SingleChildScrollView(
              child: DoviP5ProbeStepView(
                environment: _makeEnv(
                  mpvCap: _verifiedManifestCap().copyWith(
                    rpuRuntimeParsed: true,
                    rpuApplied: true,
                    reshapingVerified: true,
                    pixelOutputVerified: true,
                    hdrOutputVerified: true,
                  ),
                ),
                isProbing: false,
                onReprobe: () {},
                onStartPlayback: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Verified DoVi P5'), findsOneWidget);
    });

    testWidgets('Wizard renders cleanly in Japanese (ja) and Traditional Chinese (zh-Hant)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final jaRunner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'macos',
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
        ),
        probeDesktopHdrCapabilityOverride: () async =>
            const DesktopHdrCapability(
              supported: true,
              active: true,
              backend: 'macos_edr_gl',
              renderMode: 'render_api',
              maxLuminanceNits: 1600,
            ),
      );
      addTearDown(jaRunner.dispose);

      await tester.pumpWidget(
        _wrapWizard(
          locale: const Locale('ja'),
          child: DoviP5SelfCheckWizardPage(runnerOverride: jaRunner),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dolby Vision P5 セルフチェック'), findsOneWidget);
      expect(find.text('カラーカードを再生'), findsOneWidget);

      final zhHantRunner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'windows',
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
        ),
        probeDesktopHdrCapabilityOverride: () async =>
            const DesktopHdrCapability(
              supported: true,
              active: false,
              backend: 'd3d11',
              renderMode: 'wid',
            ),
      );
      addTearDown(zhHantRunner.dispose);

      await tester.pumpWidget(
        _wrapWizard(
          locale: const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hant',
          ),
          child: DoviP5SelfCheckWizardPage(runnerOverride: zhHantRunner),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('杜比視界 P5 自檢精靈'), findsOneWidget);
      expect(find.text('開始色卡實測'), findsOneWidget);
    });

    testWidgets('Step 2 viewport stays pinned on scroll and Android portrait offers fullscreen transparent preview (#42-1, #42-3)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final runner = DoviP5SelfCheckRunner(
        platformInfo: const DoviP5PlatformInfo(
          name: 'android',
          isAndroid: true,
          isDesktop: false,
          isWindows: false,
        ),
        probeMpvCapabilityOverride: () async => _verifiedManifestCap(),
        probeAndroidCapabilitiesOverride: () async =>
            const FiraAndroidDisplayCapabilities(
              probed: true,
              sdkInt: 34,
              displaySupportsHdr10: true,
              maxLuminanceNits: 1000,
              hasHevc10BitDecoder: true,
            ),
        startPlaybackOverride: ({
          required settings,
          required targetKernel,
          required environment,
        }) async => DoviP5LiveTelemetrySnapshot(
          activeKernel: FiraActivePlaybackKernel.androidMpvHdr10,
          requestedKernel: targetKernel,
          androidHdrColorModeActive: true,
          dolbyVisionProfile: 5,
          colorMatrix: 'dolbyvision',
          currentVo: 'gpu-next',
          hwdecCurrent: 'no',
          playbackStarted: true,
        ),
      );
      addTearDown(runner.dispose);

      await tester.pumpWidget(
        _wrapWizard(child: DoviP5SelfCheckWizardPage(runnerOverride: runner)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('dovi_wizard_start_playback_btn')));
      await tester.pumpAndSettle();

      // Viewport is pinned above SingleChildScrollView: scrolling controls must
      // NOT move the viewport upward over the AppBar/Stepper Header.
      final bannerFinder = find.byType(DoviP5LiveViewportBanner);
      expect(bannerFinder, findsOneWidget);
      final initialTop = tester.getTopLeft(bannerFinder).dy;
      expect(initialTop, greaterThanOrEqualTo(kToolbarHeight));

      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(bannerFinder).dy, equals(initialTop));

      // Portrait Android underlay offers 1-tap fullscreen transparent preview
      final fullscreenBtn = find.byKey(
        const Key('dovi_wizard_android_fullscreen_btn'),
      );
      expect(fullscreenBtn, findsOneWidget);
      await tester.tap(fullscreenBtn);
      await tester.pumpAndSettle();

      final overlayFinder = find.byKey(
        const Key('dovi_wizard_android_fullscreen_overlay'),
      );
      expect(overlayFinder, findsOneWidget);
      final overlayScaffold = tester.widget<Scaffold>(overlayFinder);
      expect(overlayScaffold.backgroundColor, Colors.transparent);

      // Exit fullscreen preview returns cleanly to Step 2
      await tester.tap(
        find.byKey(const Key('dovi_wizard_android_exit_fullscreen_btn')),
      );
      await tester.pumpAndSettle();
      expect(overlayFinder, findsNothing);
      expect(bannerFinder, findsOneWidget);
    });

    test('enginePlaybackBackendHint updated across all 5 locales (#9-12)', () {
      const files = <String>[
        'lib/l10n/app_en.arb',
        'lib/l10n/app_zh.arb',
        'lib/l10n/app_zh_TW.arb',
        'lib/l10n/app_zh_Hant.arb',
        'lib/l10n/app_ja.arb',
      ];
      for (final path in files) {
        final raw =
            jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
        final hint = raw['enginePlaybackBackendHint'] as String;
        expect(hint, contains('Tier 3'));
        expect(hint, contains('Tier 2'));
        expect(hint, contains('Tier 1'));
        expect(hint, contains('wp_color_management'));
        expect(hint, contains('D3D11'));
        expect(hint, isNot(contains('keeping Dolby Vision on libmpv conservatively')));
      }
    });
  });
}
