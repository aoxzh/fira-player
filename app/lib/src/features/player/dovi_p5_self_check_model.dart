// SPDX-License-Identifier: MPL-2.0
// Pure data models, calibrated reference swatches, telemetry derivation,
// 7-verdict evaluation engine, 1-tap quick action mutations, and privacy-clean
// JSON report builder (`fira.dovi-p5-self-check.v1`) for the built-in
// Synthetic Dolby Vision Profile 5 + RPU On-Device Self-Check Color Card Wizard.

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'dovi_p5_fallback_shader.dart';
import 'mpv_dovi_build_capability.dart';
import 'pc_native_hdr_types.dart';
import 'playback_backend_types.dart';
import 'player_engine.dart';

/// Bundled synthetic Dolby Vision Profile 5 + per-AU UNSPEC62 RPU color card
/// asset path (`1280x720 @ 24fps`, 48 frames / 2.0 s loop, 15,833 bytes).
const String kDoviP5ColorCardAssetPath =
    'assets/diagnostics/dovi_p5_color_card.mp4';

/// Privacy-clean diagnostic report JSON schema identifier.
const String kDoviP5SelfCheckReportSchema = 'fira.dovi-p5-self-check.v1';

const int kDoviP5ColorCardWidth = 1280;
const int kDoviP5ColorCardHeight = 720;
const int kDoviP5ColorCardFps = 24;
const int kDoviP5ColorCardFrames = 48;

/// Verified real mpv properties polled during live color card playback.
///
/// NOTE: `dovi-present` does NOT exist in bundled mpv 0.41/0.42 and MUST NOT
/// be queried. Active RPU reshaping on libmpv is derived from
/// `video-params/colormatrix == 'dolbyvision'`.
const List<String> kDoviP5TelemetryMpvProperties = <String>[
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
  'decoder-frame-drop-count',
  'glsl-shaders',
];

/// Identifiers for the 6 calibrated swatches in the 3x2 color card grid.
enum DoviP5SwatchId {
  diffuseWhite,
  neutralGray18,
  cinemaRed,
  emeraldGreen,
  cobaltBlue,
  warmSkin,
}

/// Calibrated reference swatch specification matching `dovi_p5_color_card.mp4`.
@immutable
class DoviP5ReferenceSwatch {
  const DoviP5ReferenceSwatch({
    required this.id,
    required this.targetHex,
    required this.targetArgb,
    required this.iptTriplet,
    this.unreshapedHex,
    this.unreshapedArgb,
  });

  final DoviP5SwatchId id;
  final String targetHex;
  final int targetArgb;
  final List<int> iptTriplet;
  final String? unreshapedHex;
  final int? unreshapedArgb;

  bool get hasDistinctUnreshapedCast =>
      unreshapedHex != null && unreshapedArgb != null;
}

/// Exact 6 reference target swatches verified against `libmpv` + `libplacebo`
/// (worst error 1/255 reshaped; worst error 141/255 unreshaped raw IPTPQc2).
const List<DoviP5ReferenceSwatch> kDoviP5ReferenceSwatches =
    <DoviP5ReferenceSwatch>[
      DoviP5ReferenceSwatch(
        id: DoviP5SwatchId.diffuseWhite,
        targetHex: '#EBEBEB',
        targetArgb: 0xFFEBEBEB,
        iptTriplet: <int>[575, 512, 512],
      ),
      DoviP5ReferenceSwatch(
        id: DoviP5SwatchId.neutralGray18,
        targetHex: '#767676',
        targetArgb: 0xFF767676,
        iptTriplet: <int>[421, 512, 512],
      ),
      DoviP5ReferenceSwatch(
        id: DoviP5SwatchId.cinemaRed,
        targetHex: '#E53935',
        targetArgb: 0xFFE53935,
        iptTriplet: <int>[410, 705, 658],
        unreshapedHex: '#A04CC0',
        unreshapedArgb: 0xFFA04CC0,
      ),
      DoviP5ReferenceSwatch(
        id: DoviP5SwatchId.emeraldGreen,
        targetHex: '#2E9E5B',
        targetArgb: 0xFF2E9E5B,
        iptTriplet: <int>[440, 420, 577],
      ),
      DoviP5ReferenceSwatch(
        id: DoviP5SwatchId.cobaltBlue,
        targetHex: '#1E88E5',
        targetArgb: 0xFF1E88E5,
        iptTriplet: <int>[468, 450, 380],
        unreshapedHex: '#418758',
        unreshapedArgb: 0xFF418758,
      ),
      DoviP5ReferenceSwatch(
        id: DoviP5SwatchId.warmSkin,
        targetHex: '#E09A6C',
        targetArgb: 0xFFE09A6C,
        iptTriplet: <int>[485, 563, 603],
        unreshapedHex: '#9D6C91',
        unreshapedArgb: 0xFF9D6C91,
      ),
    ];

/// User's visual observation of the live Profile 5 color card in Step 2.
enum DoviP5VisualCheckResponse {
  accurate,
  colorCast,
  blackScreen,
}

/// Complete 7-verdict classification for Dolby Vision Profile 5 + RPU self-check.
enum DoviP5SelfCheckVerdict {
  tier3NativeDvVerified,
  tier2Hdr10ReshapedVerified,
  tier1SdrReshapedVerified,
  fallbackShaderActive,
  colorCastDetected,
  blackScreenDetected,
  misconfiguredOrUnverified,
}

/// Actionable 1-tap remediation actions offered on Step 3.
enum DoviP5QuickActionKind {
  switchBackendAuto,
  switchBackendLibmpv,
  switchAndroidRendererGpuNext,
  switchHwdecSoftware,
  enableFallbackShader,
  disableFallbackShader,
  enableAutoWindowsHdr,
  retestCurrentRoute,
}

/// Step 1 probed environment, capability manifest, display/decoder support, and
/// expected Dolby Vision Profile 5 playback route.
@immutable
class DoviP5EnvironmentSnapshot {
  const DoviP5EnvironmentSnapshot({
    required this.platform,
    required this.isAndroid,
    required this.isDesktop,
    required this.isWindows,
    required this.mpvBuildCapability,
    required this.androidCapabilities,
    required this.desktopHdrCapability,
    required this.resolvedKernel,
    required this.engineSettings,
    this.routingDecision,
  });

  final String platform;
  final bool isAndroid;
  final bool isDesktop;
  final bool isWindows;
  final MpvDoviBuildCapability mpvBuildCapability;
  final FiraAndroidDisplayCapabilities androidCapabilities;
  final DesktopHdrCapability desktopHdrCapability;
  final FiraActivePlaybackKernel resolvedKernel;
  final PlayerEngineSettings engineSettings;
  final FiraPlaybackRoutingDecision? routingDecision;

  /// Number of required `libdovi` RPU symbols recorded present in the manifest.
  int get presentRpuSymbolCount => kRequiredLibdoviRpuSymbols
      .where((sym) => mpvBuildCapability.libdoviRpuSymbols[sym] == true)
      .length;

  /// Kernels available in Step 2's route-override pill for live side-by-side testing.
  List<FiraActivePlaybackKernel> get availableTestKernels {
    if (isAndroid) {
      return const <FiraActivePlaybackKernel>[
        FiraActivePlaybackKernel.androidMedia3,
        FiraActivePlaybackKernel.androidMpvHdr10,
        FiraActivePlaybackKernel.libmpvTexture,
      ];
    }
    if (isDesktop) {
      return const <FiraActivePlaybackKernel>[
        FiraActivePlaybackKernel.pcNativeHdrMpv,
        FiraActivePlaybackKernel.libmpvTexture,
      ];
    }
    return const <FiraActivePlaybackKernel>[
      FiraActivePlaybackKernel.libmpvTexture,
    ];
  }
}

/// Live pipeline telemetry captured during Step 2 playback.
@immutable
class DoviP5LiveTelemetrySnapshot {
  const DoviP5LiveTelemetrySnapshot({
    required this.activeKernel,
    required this.requestedKernel,
    this.desktopBackend,
    this.desktopRenderMode,
    this.desktopHdrOutputActive = false,
    this.androidHdrColorModeActive = false,
    this.dolbyVisionProfile,
    this.dolbyVisionLevel,
    this.colorMatrix,
    this.videoPrimaries,
    this.videoGamma,
    this.sigPeak,
    this.pixelFormat,
    this.videoOutPrimaries,
    this.videoOutGamma,
    this.currentVo,
    this.hwdecCurrent,
    this.estimatedFrameNumber,
    this.frameDropCount = 0,
    this.decoderFrameDropCount = 0,
    this.glslShaderBasenames = const <String>[],
    this.fixResult = DoviP5FixResult.none,
    this.media3NativeHdrOutput = false,
    this.media3HardwareDvVerified = false,
    this.playbackStarted = false,
    this.playbackError,
  });

  final FiraActivePlaybackKernel activeKernel;
  final FiraActivePlaybackKernel requestedKernel;
  final String? desktopBackend;
  final String? desktopRenderMode;
  final bool desktopHdrOutputActive;
  final bool androidHdrColorModeActive;
  final int? dolbyVisionProfile;
  final int? dolbyVisionLevel;
  final String? colorMatrix;
  final String? videoPrimaries;
  final String? videoGamma;
  final double? sigPeak;
  final String? pixelFormat;
  final String? videoOutPrimaries;
  final String? videoOutGamma;
  final String? currentVo;
  final String? hwdecCurrent;
  final int? estimatedFrameNumber;
  final int frameDropCount;
  final int decoderFrameDropCount;
  final List<String> glslShaderBasenames;
  final DoviP5FixResult fixResult;
  final bool media3NativeHdrOutput;
  final bool media3HardwareDvVerified;
  final bool playbackStarted;
  final String? playbackError;

  /// True when live video track metadata reports Dolby Vision Profile 5.
  bool get doviContainerDetected => dolbyVisionProfile == 5;

  /// True when Fira's experimental static IPT-PQ-c2 GLSL shader is active.
  bool get fallbackShaderActive =>
      glslShaderBasenames.any(DoviP5FallbackShader.isDoviP5ShaderPath) ||
      fixResult == DoviP5FixResult.portableGlslShader;

  /// True when per-frame Dolby Vision RPU reshaping is confirmed active:
  /// - On `libmpv` kernels: `video-params/colormatrix == 'dolbyvision'`
  ///   (set only when FFmpeg parsed UNSPEC62 and attached `AV_FRAME_DATA_DOVI_METADATA`).
  /// - On Android Media3: verified hardware DV decoder + P5 container + no error.
  bool get doviRpuActive {
    if (playbackError != null) return false;
    if (activeKernel == FiraActivePlaybackKernel.androidMedia3) {
      return doviContainerDetected && media3HardwareDvVerified;
    }
    return (colorMatrix ?? '').trim().toLowerCase() == 'dolbyvision';
  }

  /// True when a native 10-bit PQ HDR10 / EDR surface is actively outputting HDR.
  bool get isHdr10OutputActive {
    if (activeKernel == FiraActivePlaybackKernel.androidMpvHdr10) {
      return androidHdrColorModeActive &&
          (currentVo ?? '').trim().toLowerCase() == 'gpu-next';
    }
    if (activeKernel == FiraActivePlaybackKernel.pcNativeHdrMpv) {
      final outGamma = (videoOutGamma ?? '').trim().toLowerCase();
      return desktopHdrOutputActive ||
          outGamma == 'pq' ||
          outGamma == 'smpte2084';
    }
    return false;
  }

  int get totalDroppedFrames => frameDropCount + decoderFrameDropCount;

  DoviP5LiveTelemetrySnapshot copyWith({
    FiraActivePlaybackKernel? activeKernel,
    FiraActivePlaybackKernel? requestedKernel,
    String? desktopBackend,
    String? desktopRenderMode,
    bool? desktopHdrOutputActive,
    bool? androidHdrColorModeActive,
    int? dolbyVisionProfile,
    int? dolbyVisionLevel,
    String? colorMatrix,
    String? videoPrimaries,
    String? videoGamma,
    double? sigPeak,
    String? pixelFormat,
    String? videoOutPrimaries,
    String? videoOutGamma,
    String? currentVo,
    String? hwdecCurrent,
    int? estimatedFrameNumber,
    int? frameDropCount,
    int? decoderFrameDropCount,
    List<String>? glslShaderBasenames,
    DoviP5FixResult? fixResult,
    bool? media3NativeHdrOutput,
    bool? media3HardwareDvVerified,
    bool? playbackStarted,
    String? playbackError,
    bool clearPlaybackError = false,
  }) => DoviP5LiveTelemetrySnapshot(
    activeKernel: activeKernel ?? this.activeKernel,
    requestedKernel: requestedKernel ?? this.requestedKernel,
    desktopBackend: desktopBackend ?? this.desktopBackend,
    desktopRenderMode: desktopRenderMode ?? this.desktopRenderMode,
    desktopHdrOutputActive:
        desktopHdrOutputActive ?? this.desktopHdrOutputActive,
    androidHdrColorModeActive:
        androidHdrColorModeActive ?? this.androidHdrColorModeActive,
    dolbyVisionProfile: dolbyVisionProfile ?? this.dolbyVisionProfile,
    dolbyVisionLevel: dolbyVisionLevel ?? this.dolbyVisionLevel,
    colorMatrix: colorMatrix ?? this.colorMatrix,
    videoPrimaries: videoPrimaries ?? this.videoPrimaries,
    videoGamma: videoGamma ?? this.videoGamma,
    sigPeak: sigPeak ?? this.sigPeak,
    pixelFormat: pixelFormat ?? this.pixelFormat,
    videoOutPrimaries: videoOutPrimaries ?? this.videoOutPrimaries,
    videoOutGamma: videoOutGamma ?? this.videoOutGamma,
    currentVo: currentVo ?? this.currentVo,
    hwdecCurrent: hwdecCurrent ?? this.hwdecCurrent,
    estimatedFrameNumber: estimatedFrameNumber ?? this.estimatedFrameNumber,
    frameDropCount: frameDropCount ?? this.frameDropCount,
    decoderFrameDropCount: decoderFrameDropCount ?? this.decoderFrameDropCount,
    glslShaderBasenames: glslShaderBasenames ?? this.glslShaderBasenames,
    fixResult: fixResult ?? this.fixResult,
    media3NativeHdrOutput: media3NativeHdrOutput ?? this.media3NativeHdrOutput,
    media3HardwareDvVerified:
        media3HardwareDvVerified ?? this.media3HardwareDvVerified,
    playbackStarted: playbackStarted ?? this.playbackStarted,
    playbackError: clearPlaybackError
        ? null
        : (playbackError ?? this.playbackError),
  );
}

/// Strips directory segments from a shader path so telemetry and exported JSON
/// never expose local filesystem paths or usernames.
String? sanitizeShaderBasename(String rawPath) {
  final normalized = rawPath.trim().replaceAll('\\', '/');
  if (normalized.isEmpty) return null;
  final slash = normalized.lastIndexOf('/');
  final basename = slash >= 0 ? normalized.substring(slash + 1) : normalized;
  if (basename.isEmpty ||
      basename == '.' ||
      basename == '..' ||
      basename.contains(':')) {
    return null;
  }
  return basename;
}

/// Pure derivation of [DoviP5LiveTelemetrySnapshot] from raw polled mpv properties.
DoviP5LiveTelemetrySnapshot deriveMpvDoviTelemetry({
  required Map<String, String?> rawProps,
  required FiraActivePlaybackKernel activeKernel,
  required FiraActivePlaybackKernel requestedKernel,
  String? desktopBackend,
  String? desktopRenderMode,
  bool desktopHdrOutputActive = false,
  bool androidHdrColorModeActive = false,
  DoviP5FixResult fixResult = DoviP5FixResult.none,
  bool playbackStarted = true,
  String? playbackError,
}) {
  String? clean(String key) {
    final v = rawProps[key]?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  final rawShaders = DoviP5FallbackShader.parseMpvShaderList(
    rawProps['glsl-shaders'],
  );
  final shaderBasenames = <String>[
    for (final s in rawShaders) ?sanitizeShaderBasename(s),
  ];
  final rawPeak = double.tryParse(clean('video-params/sig-peak') ?? '');
  final cleanPeak = (rawPeak != null && rawPeak.isFinite && rawPeak > 0)
      ? rawPeak
      : null;

  return DoviP5LiveTelemetrySnapshot(
    activeKernel: activeKernel,
    requestedKernel: requestedKernel,
    desktopBackend: desktopBackend,
    desktopRenderMode: desktopRenderMode,
    desktopHdrOutputActive: desktopHdrOutputActive,
    androidHdrColorModeActive: androidHdrColorModeActive,
    dolbyVisionProfile: int.tryParse(
      clean('current-tracks/video/dolby-vision-profile') ?? '',
    ),
    dolbyVisionLevel: int.tryParse(
      clean('current-tracks/video/dolby-vision-level') ?? '',
    ),
    colorMatrix: clean('video-params/colormatrix'),
    videoPrimaries: clean('video-params/primaries'),
    videoGamma: clean('video-params/gamma'),
    sigPeak: cleanPeak,
    pixelFormat: clean('video-params/pixelformat'),
    videoOutPrimaries: clean('video-out-params/primaries'),
    videoOutGamma: clean('video-out-params/gamma'),
    currentVo: clean('current-vo'),
    hwdecCurrent: clean('hwdec-current'),
    estimatedFrameNumber: int.tryParse(clean('estimated-frame-number') ?? ''),
    frameDropCount: int.tryParse(clean('frame-drop-count') ?? '') ?? 0,
    decoderFrameDropCount:
        int.tryParse(clean('decoder-frame-drop-count') ?? '') ?? 0,
    glslShaderBasenames: List<String>.unmodifiable(shaderBasenames),
    fixResult: fixResult,
    playbackStarted: playbackStarted,
    playbackError: playbackError,
  );
}

/// Pure derivation of [DoviP5LiveTelemetrySnapshot] from an Android Media3
/// [FiraLivePlaybackTelemetry] event and probed Android display/decoder support.
DoviP5LiveTelemetrySnapshot deriveMedia3DoviTelemetry({
  required FiraLivePlaybackTelemetry media3Telemetry,
  required FiraAndroidDisplayCapabilities androidCapabilities,
  required FiraActivePlaybackKernel requestedKernel,
  bool playbackStarted = true,
  String? playbackError,
}) {
  final decoder = media3Telemetry.hwdecCurrent?.trim();
  final decLower = (decoder ?? '').toLowerCase();
  final looksSoftware =
      decLower.isEmpty ||
      decLower == 'no' ||
      decLower.contains('c2.android') ||
      decLower.contains('omx.google');
  final colorMatrix = media3Telemetry.colorMatrix?.trim();
  final dvProfile =
      media3Telemetry.dolbyVisionProfile ??
      ((colorMatrix?.toLowerCase() == 'dolbyvision') ? 5 : null);
  final hardwareDvVerified =
      playbackError == null &&
      dvProfile == 5 &&
      !looksSoftware &&
      (androidCapabilities.supportsNativeDolbyVisionProfile(5) ||
          media3Telemetry.isNativeHdrOutput ||
          decLower.contains('dv') ||
          decLower.contains('dolby'));

  return DoviP5LiveTelemetrySnapshot(
    activeKernel: FiraActivePlaybackKernel.androidMedia3,
    requestedKernel: requestedKernel,
    dolbyVisionProfile: dvProfile,
    colorMatrix: colorMatrix,
    videoPrimaries: media3Telemetry.videoPrimaries,
    videoGamma: media3Telemetry.videoGamma,
    videoOutGamma: media3Telemetry.videoOutGamma ??
        (hardwareDvVerified ? 'dolbyvision' : null),
    currentVo: media3Telemetry.voCurrent ?? 'SurfaceView (Media3)',
    hwdecCurrent: decoder,
    frameDropCount: media3Telemetry.droppedFrames,
    media3NativeHdrOutput: media3Telemetry.isNativeHdrOutput,
    media3HardwareDvVerified: hardwareDvVerified,
    playbackStarted: playbackStarted,
    playbackError: playbackError,
  );
}

/// Result of evaluating Step 2 telemetry + user visual confirmation.
@immutable
class DoviP5VerdictEvaluation {
  const DoviP5VerdictEvaluation({
    required this.verdict,
    required this.visualResponse,
    required this.recommendedActions,
  });

  final DoviP5SelfCheckVerdict verdict;
  final DoviP5VisualCheckResponse visualResponse;
  final List<DoviP5QuickActionKind> recommendedActions;

  bool get isVerifiedSuccess =>
      verdict == DoviP5SelfCheckVerdict.tier3NativeDvVerified ||
      verdict == DoviP5SelfCheckVerdict.tier2Hdr10ReshapedVerified ||
      verdict == DoviP5SelfCheckVerdict.tier1SdrReshapedVerified;
}

/// Pure testable verdict evaluator covering all 7 self-check verdicts and
/// contextual 1-tap remediation recommendations.
DoviP5VerdictEvaluation evaluateDoviP5SelfCheckVerdict({
  required DoviP5EnvironmentSnapshot environment,
  required DoviP5LiveTelemetrySnapshot telemetry,
  required DoviP5VisualCheckResponse visualResponse,
}) {
  final settings = environment.engineSettings;
  final voLower = (telemetry.currentVo ?? '').trim().toLowerCase();
  final hwLower = (telemetry.hwdecCurrent ?? '').trim().toLowerCase();

  if (visualResponse == DoviP5VisualCheckResponse.blackScreen) {
    final actions = <DoviP5QuickActionKind>[
      if (telemetry.activeKernel != FiraActivePlaybackKernel.libmpvTexture)
        DoviP5QuickActionKind.switchBackendLibmpv,
      if (environment.isAndroid && settings.hwdecMode != FiraHwdecMode.software)
        DoviP5QuickActionKind.switchHwdecSoftware,
      if (environment.isAndroid &&
          settings.androidVideoRenderer == FiraAndroidVideoRenderer.gpu &&
          !settings.enableDoviP5ShaderFallback)
        DoviP5QuickActionKind.enableFallbackShader,
      if (telemetry.activeKernel == FiraActivePlaybackKernel.libmpvTexture &&
          settings.playbackBackendMode != FiraPlaybackBackendMode.auto)
        DoviP5QuickActionKind.switchBackendAuto,
      DoviP5QuickActionKind.retestCurrentRoute,
    ];
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.blackScreenDetected,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(actions),
    );
  }

  if (visualResponse == DoviP5VisualCheckResponse.colorCast) {
    final actions = <DoviP5QuickActionKind>[
      if (environment.isAndroid &&
          settings.androidVideoRenderer != FiraAndroidVideoRenderer.gpuNext)
        DoviP5QuickActionKind.switchAndroidRendererGpuNext,
      if (environment.isAndroid &&
          hwLower.isNotEmpty &&
          hwLower != 'no' &&
          settings.hwdecMode != FiraHwdecMode.software)
        DoviP5QuickActionKind.switchHwdecSoftware,
      if (!settings.enableDoviP5ShaderFallback &&
          (voLower == 'gpu' || !telemetry.doviRpuActive))
        DoviP5QuickActionKind.enableFallbackShader,
      if (settings.playbackBackendMode != FiraPlaybackBackendMode.auto)
        DoviP5QuickActionKind.switchBackendAuto,
      DoviP5QuickActionKind.retestCurrentRoute,
    ];
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.colorCastDetected,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(actions),
    );
  }

  // visualResponse == DoviP5VisualCheckResponse.accurate
  if (telemetry.playbackError != null) {
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.misconfiguredOrUnverified,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(<
        DoviP5QuickActionKind
      >[
        if (settings.playbackBackendMode != FiraPlaybackBackendMode.auto)
          DoviP5QuickActionKind.switchBackendAuto,
        DoviP5QuickActionKind.retestCurrentRoute,
      ]),
    );
  }

  if (telemetry.fallbackShaderActive) {
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.fallbackShaderActive,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(<
        DoviP5QuickActionKind
      >[
        if (environment.isAndroid &&
            settings.androidVideoRenderer != FiraAndroidVideoRenderer.gpuNext)
          DoviP5QuickActionKind.switchAndroidRendererGpuNext,
        DoviP5QuickActionKind.disableFallbackShader,
        DoviP5QuickActionKind.retestCurrentRoute,
      ]),
    );
  }

  if (telemetry.activeKernel == FiraActivePlaybackKernel.androidMedia3 &&
      telemetry.doviContainerDetected &&
      telemetry.doviRpuActive) {
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.tier3NativeDvVerified,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(<
        DoviP5QuickActionKind
      >[
        if (settings.playbackBackendMode != FiraPlaybackBackendMode.auto)
          DoviP5QuickActionKind.switchBackendAuto,
        DoviP5QuickActionKind.retestCurrentRoute,
      ]),
    );
  }

  if ((telemetry.activeKernel == FiraActivePlaybackKernel.androidMpvHdr10 ||
          telemetry.activeKernel == FiraActivePlaybackKernel.pcNativeHdrMpv) &&
      telemetry.doviContainerDetected &&
      telemetry.doviRpuActive &&
      telemetry.isHdr10OutputActive) {
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.tier2Hdr10ReshapedVerified,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(<
        DoviP5QuickActionKind
      >[
        if (environment.isWindows &&
            environment.desktopHdrCapability.supported &&
            !settings.autoWindowsHdr)
          DoviP5QuickActionKind.enableAutoWindowsHdr,
        DoviP5QuickActionKind.retestCurrentRoute,
      ]),
    );
  }

  if (telemetry.doviContainerDetected && telemetry.doviRpuActive) {
    return DoviP5VerdictEvaluation(
      verdict: DoviP5SelfCheckVerdict.tier1SdrReshapedVerified,
      visualResponse: visualResponse,
      recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(<
        DoviP5QuickActionKind
      >[
        if (environment.isWindows &&
            environment.desktopHdrCapability.supported &&
            !environment.desktopHdrCapability.active &&
            !settings.autoWindowsHdr)
          DoviP5QuickActionKind.enableAutoWindowsHdr,
        if (environment.isAndroid &&
            environment.androidCapabilities.supportsNativeDolbyVisionProfile(
              5,
            ) &&
            settings.playbackBackendMode != FiraPlaybackBackendMode.auto)
          DoviP5QuickActionKind.switchBackendAuto,
        DoviP5QuickActionKind.retestCurrentRoute,
      ]),
    );
  }

  return DoviP5VerdictEvaluation(
    verdict: DoviP5SelfCheckVerdict.misconfiguredOrUnverified,
    visualResponse: visualResponse,
    recommendedActions: List<DoviP5QuickActionKind>.unmodifiable(<
      DoviP5QuickActionKind
    >[
      if (settings.playbackBackendMode != FiraPlaybackBackendMode.auto)
        DoviP5QuickActionKind.switchBackendAuto,
      if (environment.isAndroid &&
          settings.androidVideoRenderer != FiraAndroidVideoRenderer.gpuNext)
        DoviP5QuickActionKind.switchAndroidRendererGpuNext,
      if (!settings.enableDoviP5ShaderFallback && voLower == 'gpu')
        DoviP5QuickActionKind.enableFallbackShader,
      DoviP5QuickActionKind.retestCurrentRoute,
    ]),
  );
}

/// Pure reducer applying a Step 3 quick action to [PlayerEngineSettings].
PlayerEngineSettings applyDoviP5QuickAction(
  PlayerEngineSettings current,
  DoviP5QuickActionKind action,
) => switch (action) {
  DoviP5QuickActionKind.switchBackendAuto => current.copyWith(
    playbackBackendMode: FiraPlaybackBackendMode.auto,
  ),
  DoviP5QuickActionKind.switchBackendLibmpv => current.copyWith(
    playbackBackendMode: FiraPlaybackBackendMode.libmpv,
  ),
  DoviP5QuickActionKind.switchAndroidRendererGpuNext => current.copyWith(
    androidVideoRenderer: FiraAndroidVideoRenderer.gpuNext,
  ),
  DoviP5QuickActionKind.switchHwdecSoftware => current.copyWith(
    hwdecMode: FiraHwdecMode.software,
  ),
  DoviP5QuickActionKind.enableFallbackShader => current.copyWith(
    enableDoviP5ShaderFallback: true,
  ),
  DoviP5QuickActionKind.disableFallbackShader => current.copyWith(
    enableDoviP5ShaderFallback: false,
  ),
  DoviP5QuickActionKind.enableAutoWindowsHdr => current.copyWith(
    autoWindowsHdr: true,
  ),
  DoviP5QuickActionKind.retestCurrentRoute => current,
};

/// Builds a privacy-clean diagnostic report map (`fira.dovi-p5-self-check.v1`).
///
/// Contains ZERO hostnames, local file paths, usernames, raw `mpv.conf` text,
/// or credentials.
Map<String, dynamic> buildDoviP5SelfCheckReportJson({
  required DoviP5EnvironmentSnapshot environment,
  required DoviP5LiveTelemetrySnapshot telemetry,
  required DoviP5VerdictEvaluation evaluation,
  DateTime? timestampUtc,
}) {
  final cap = environment.mpvBuildCapability;
  final android = environment.androidCapabilities;
  final desktop = environment.desktopHdrCapability;
  final settings = environment.engineSettings;

  final safeShaders = <String>[
    for (final s in telemetry.glslShaderBasenames) ?sanitizeShaderBasename(s),
  ];
  final sortedDvProfiles = android.hardwareDolbyVisionProfiles.toList()..sort();

  return <String, dynamic>{
    'schema': kDoviP5SelfCheckReportSchema,
    if (timestampUtc != null)
      'timestampUtc': timestampUtc.toUtc().toIso8601String(),
    'asset': const <String, dynamic>{
      'name': 'dovi_p5_color_card.mp4',
      'width': kDoviP5ColorCardWidth,
      'height': kDoviP5ColorCardHeight,
      'fps': kDoviP5ColorCardFps,
      'frames': kDoviP5ColorCardFrames,
      'profile': 5,
      'compatId': 0,
    },
    'environment': <String, dynamic>{
      'platform': environment.platform,
      'resolvedKernel': environment.resolvedKernel.name,
      if (environment.routingDecision != null)
        'routingDecision': <String, dynamic>{
          'doviP5Confidence':
              environment.routingDecision!.doviP5Confidence.name,
          'mitigationTier':
              environment.routingDecision!.mitigationTier.diagnosticTag,
          'isExperimentalCompatibilityAttempt':
              environment.routingDecision!.isExperimentalCompatibilityAttempt,
          'blockedByMissingLibdoviCapability':
              environment.routingDecision!.blockedByMissingLibdoviCapability,
          'isVerifiedDoviP5Output':
              environment.routingDecision!.isVerifiedDoviP5Output,
        },
      'mpvBuildCapability': <String, dynamic>{
        'schema': cap.schema,
        'manifestPresent': cap.manifestPresent,
        'plHaveDovi': cap.libplaceboDoviEnabled,
        'plHaveLibdovi': cap.libplaceboLibdoviEnabled,
        'libdoviVersion': cap.libdoviVersion,
        'hasAllRequiredRpuSymbols': cap.hasAllRequiredRpuSymbols,
        'hasBuildTimeLibdoviPath': cap.hasBuildTimeLibdoviPath,
        'hasRuntimeVerifiedDoviRpu': cap.hasRuntimeVerifiedDoviRpu,
        'hasVerifiedDoviP5Output': cap.hasVerifiedDoviP5Output,
        'verificationLevel': cap.verificationLevel.name,
        'statusSummary': cap.statusSummary,
        'rpuSymbols': <String, bool>{
          for (final sym in kRequiredLibdoviRpuSymbols)
            sym: cap.libdoviRpuSymbols[sym] == true,
        },
      },
      if (environment.isAndroid)
        'androidCapabilities': <String, dynamic>{
          'probed': android.probed,
          'sdkInt': android.sdkInt,
          'displaySupportsDolbyVision': android.displaySupportsDolbyVision,
          'displaySupportsHdr10': android.displaySupportsHdr10,
          'displaySupportsHdr10Plus': android.displaySupportsHdr10Plus,
          'displaySupportsHlg': android.displaySupportsHlg,
          'maxLuminanceNits': android.maxLuminanceNits.round(),
          'hasHardwareDolbyVisionDecoder':
              android.hasHardwareDolbyVisionDecoder,
          'supportsNativeDvProfile5':
              android.supportsNativeDolbyVisionProfile(5),
          'hardwareDolbyVisionProfiles': sortedDvProfiles,
        },
      if (environment.isDesktop)
        'desktopHdrCapability': <String, dynamic>{
          'backend': desktop.backend,
          'renderMode': desktop.renderMode,
          'protocol': desktop.protocol,
          'supported': desktop.supported,
          'active': desktop.active,
          'acmActive': desktop.acmActive,
          'maxLuminanceNits': desktop.maxLuminanceNits.round(),
          'sdrWhiteNits': desktop.sdrWhiteNits.round(),
        },
      'settings': <String, dynamic>{
        'playbackBackendMode': settings.playbackBackendMode.name,
        'androidVideoRenderer': settings.androidVideoRenderer.name,
        'hwdecMode': settings.hwdecMode.name,
        'hdrToneMapping': settings.hdrToneMapping.name,
        'enableDoviP5ShaderFallback': settings.enableDoviP5ShaderFallback,
        'autoWindowsHdr': settings.autoWindowsHdr,
        'hasCustomMpvConf': settings.customMpvConf.trim().isNotEmpty,
      },
    },
    'telemetry': <String, dynamic>{
      'activeKernel': telemetry.activeKernel.name,
      'requestedKernel': telemetry.requestedKernel.name,
      'desktopBackend': telemetry.desktopBackend,
      'desktopRenderMode': telemetry.desktopRenderMode,
      'doviContainerDetected': telemetry.doviContainerDetected,
      'doviRpuActive': telemetry.doviRpuActive,
      'fallbackShaderActive': telemetry.fallbackShaderActive,
      'isHdr10OutputActive': telemetry.isHdr10OutputActive,
      'dolbyVisionProfile': telemetry.dolbyVisionProfile,
      'dolbyVisionLevel': telemetry.dolbyVisionLevel,
      'colorMatrix': telemetry.colorMatrix,
      'videoPrimaries': telemetry.videoPrimaries,
      'videoGamma': telemetry.videoGamma,
      'sigPeak': telemetry.sigPeak,
      'pixelFormat': telemetry.pixelFormat,
      'videoOutPrimaries': telemetry.videoOutPrimaries,
      'videoOutGamma': telemetry.videoOutGamma,
      'currentVo': telemetry.currentVo,
      'hwdecCurrent': telemetry.hwdecCurrent,
      'estimatedFrameNumber': telemetry.estimatedFrameNumber,
      'frameDropCount': telemetry.frameDropCount,
      'decoderFrameDropCount': telemetry.decoderFrameDropCount,
      'glslShaderBasenames': safeShaders,
      'fixResult': telemetry.fixResult.name,
      'playbackStarted': telemetry.playbackStarted,
      'hasPlaybackError': telemetry.playbackError != null,
    },
    'verdict': <String, dynamic>{
      'code': evaluation.verdict.name,
      'visualResponse': evaluation.visualResponse.name,
      'verified': evaluation.isVerifiedSuccess,
      'recommendedActions': <String>[
        for (final a in evaluation.recommendedActions) a.name,
      ],
    },
  };
}

/// Formats [buildDoviP5SelfCheckReportJson] as indented JSON for clipboard copy.
String formatDoviP5SelfCheckReportJson({
  required DoviP5EnvironmentSnapshot environment,
  required DoviP5LiveTelemetrySnapshot telemetry,
  required DoviP5VerdictEvaluation evaluation,
  DateTime? timestampUtc,
}) => const JsonEncoder.withIndent('  ').convert(
  buildDoviP5SelfCheckReportJson(
    environment: environment,
    telemetry: telemetry,
    evaluation: evaluation,
    timestampUtc: timestampUtc,
  ),
);
