// Explicit Dolby Vision profile (P5 / P7 / P8.1 / P8.4 / P10), active DoVi P5
// mitigation tier, granular verification level, and output-path badge resolution
// (`Platform native Dolby Vision`, `Verified DoVi P5 HDR output`,
// `Build includes libdovi / gpu-next active (unverified output)`,
// `Experimental static IPT-PQ-C2 shader (no dynamic RPU)`, `Native DV`, `HDR10`,
// `HLG`, `Tone-Mapped SDR`) for startup format badges, bottom live spec strip,
// and Media Stats HUD.

import 'package:flutter/foundation.dart' show immutable;
import 'package:media_kit/media_kit.dart';

import 'dovi_p5_fallback_shader.dart';
import 'dovi_p5_mpv_applier.dart';
import 'mpv_dovi_build_capability.dart';
import 'playback_backend_types.dart';
import 'player_engine.dart';

export 'mpv_dovi_build_capability.dart' show MpvDoviVerificationLevel;
export 'playback_backend_types.dart'
    show DoviP5MitigationTier, DoviP5MitigationTierX, DoviP5OutputConfidence;

/// Honest UI badge labels for Dolby Vision Profile 5 paths.
const String kDoviP5BadgePlatformNative = 'Platform native Dolby Vision';
const String kDoviP5BadgeVerifiedHdrOutput = 'Verified DoVi P5 HDR output';
const String kDoviP5BadgeRuntimeRpuUnverifiedHdr =
    'Runtime-verified libdovi RPU (HDR pixel output unverified)';
const String kDoviP5BadgeBuildLibdoviUnverified =
    'Build includes libdovi / gpu-next active (unverified output)';
const String kDoviP5BadgeExperimentalStaticShader =
    'Experimental static IPT-PQ-C2 shader (no dynamic RPU)';
const String kDoviP5BadgeExperimentalCompatibility =
    'Experimental compatibility attempt (unverified DoVi P5)';

/// Structured Dolby Vision profile, active mitigation tier, verification level,
/// and honest UI status badge descriptor for startup badges, HUD, and toasts.
@immutable
class FiraDolbyVisionBadgeInfo {
  const FiraDolbyVisionBadgeInfo({
    required this.isDolbyVision,
    this.profileLabel,
    this.outputPathBadge,
    required this.detailedStatusLabel,
    required this.mitigationTier,
    required this.verificationLevel,
    this.isExperimental = false,
    this.isVerifiedOutput = false,
  });

  final bool isDolbyVision;
  final String? profileLabel;
  final String? outputPathBadge;
  final String detailedStatusLabel;
  final DoviP5MitigationTier mitigationTier;
  final MpvDoviVerificationLevel verificationLevel;

  /// True when playback relies on the experimental static IPT-PQ-C2 shader or
  /// an unverified compatibility attempt (no dynamic RPU verification).
  final bool isExperimental;

  /// True ONLY for verified platform-native Dolby Vision or end-to-end verified
  /// DoVi P5 HDR pixel output (`hasVerifiedDoviP5Output == true`).
  final bool isVerifiedOutput;
}

/// Parses an explicit Dolby Vision profile label (`P5`, `P7`, `P8.1`, `P8.4`,
/// `P10`, or `P<N>`) from live libmpv / Media3 telemetry, codec strings
/// (`dvhe.08.01`, `dvh1.05.06`, `dvhe.07.06`, `dvh1.08.04`, `dav1.10.01`),
/// track metadata, or media title.
String? parseDolbyVisionProfileLabel({
  int? dolbyVisionProfile,
  int? dolbyVisionCompatId,
  String? videoCodec,
  String? videoCodecDesc,
  String? videoTitle,
  String? colorMatrix,
  String? videoGamma,
  String? mediaTitle,
}) {
  final combined = [
    videoCodec ?? '',
    videoCodecDesc ?? '',
    videoTitle ?? '',
    mediaTitle ?? '',
  ].join(' ');
  final lower = combined.toLowerCase();
  final gamma = (videoGamma ?? '').trim().toLowerCase();
  final isHlg = gamma.contains('hlg') || gamma.contains('arib-std-b67');

  final dottedP8 = RegExp(
    r'(?:dolby[\s._-]*vision|dovi|dv|profile)[\s._-]*p?(8\.(?:1|4))\b|\bp(8\.(?:1|4))\b',
    caseSensitive: false,
  ).firstMatch(lower);

  String resolveProfile8() {
    if (dolbyVisionCompatId == 4) return 'P8.4';
    if (dolbyVisionCompatId == 1) return 'P8.1';
    if (isHlg) return 'P8.4';
    final explicitP8 = dottedP8?.group(1) ?? dottedP8?.group(2);
    if (explicitP8 != null) return 'P$explicitP8';
    return 'P8.1';
  }

  // 1. Authoritative integer profile (+ optional compat ID) from container/live telemetry
  if (dolbyVisionProfile != null && dolbyVisionProfile > 0) {
    if (dolbyVisionProfile == 8) {
      return resolveProfile8();
    }
    return 'P$dolbyVisionProfile';
  }

  // 2. Explicit codec FourCC strings: dvhe.PP.LL / dvh1.PP.LL / dav1.PP.LL / dvav.PP.LL
  // Note: LL is the Dolby Vision Level (e.g. 04 = 1080p30), NOT cross-compatibility ID.
  final fourCc = RegExp(
    r'\b(?:dvhe|dvh1|dav1|dvav|dva1)[\.\-_](\d{2})[\.\-_](\d{2})\b',
    caseSensitive: false,
  ).firstMatch(lower);
  if (fourCc != null) {
    final profile = int.tryParse(fourCc.group(1) ?? '');
    if (profile == 8) {
      return resolveProfile8();
    }
    if (profile != null && profile > 0) {
      return 'P$profile';
    }
  }

  // 3. Explicit textual profile hints: "Profile 8.4", "P8.1", "DV P7", "DoVi.P5", "DV10"
  // Exclude color bit-depth tokens like "DV.10-bit" / "DV 10bit" from matching P10.
  if (dottedP8 != null) {
    final matched = dottedP8.group(1) ?? dottedP8.group(2);
    if (matched != null) return 'P$matched';
  }

  final namedProfile = RegExp(
    r'(?:dolby[\s._-]*vision|dovi|dv)[\s._-]*(?:profile[\s._-]*)?p?(5|7|8|10)(?!\s*[._-]?\s*bit\b)\b|\bprofile[\s._-]*(5|7|8|10)(?!\s*[._-]?\s*bit\b)\b',
    caseSensitive: false,
  ).firstMatch(lower);
  if (namedProfile != null) {
    final matched = namedProfile.group(1) ?? namedProfile.group(2);
    if (matched == '8') {
      return resolveProfile8();
    }
    if (matched != null) return 'P$matched';
  }

  return null;
}

/// Returns `true` when the active video stream is Dolby Vision.
bool isDolbyVisionStream({
  required FiraLivePlaybackTelemetry telemetry,
  required VideoParams videoParams,
  required Track activeTrack,
  String? dvProfileLabel,
}) {
  if (dvProfileLabel != null && dvProfileLabel.isNotEmpty) return true;
  if (telemetry.dolbyVisionProfile != null &&
      telemetry.dolbyVisionProfile! > 0) {
    return true;
  }
  final colormatrix = (telemetry.colorMatrix ?? videoParams.colormatrix ?? '')
      .toLowerCase();
  final vCodec = [
    telemetry.videoCodec ?? '',
    telemetry.videoCodecDesc ?? '',
    activeTrack.video.codec ?? '',
  ].join(' ').toLowerCase();
  return colormatrix.contains('dolbyvision') ||
      vCodec.contains('dvhe') ||
      vCodec.contains('dvh1') ||
      vCodec.contains('dav1.10') ||
      vCodec.contains('dolby');
}

/// Resolves the complete Dolby Vision profile, active P5 mitigation tier,
/// capability verification level, and honest human-readable badge labels.
///
/// Clearly distinguishes:
/// - [kDoviP5BadgePlatformNative]: `"Platform native Dolby Vision"`
/// - [kDoviP5BadgeVerifiedHdrOutput]: `"Verified DoVi P5 HDR output"` (ONLY when
///   runtime RPU + pixel + HDR verification are all `true`)
/// - [kDoviP5BadgeBuildLibdoviUnverified]: `"Build includes libdovi / gpu-next active (unverified output)"`
/// - [kDoviP5BadgeExperimentalStaticShader]: `"Experimental static IPT-PQ-C2 shader (no dynamic RPU)"`
/// - [kDoviP5BadgeExperimentalCompatibility]: `"Experimental compatibility attempt (unverified DoVi P5)"`
FiraDolbyVisionBadgeInfo resolveDolbyVisionBadgeInfo({
  required FiraLivePlaybackTelemetry telemetry,
  required VideoParams videoParams,
  required Track activeTrack,
  String? dvProfileLabel,
  MpvDoviBuildCapability? doviBuildCapability,
  DoviP5MitigationTier? doviP5MitigationTier,
  DoviP5FixOutcome? doviP5FixOutcome,
  FiraPlaybackRoutingDecision? routingDecision,
  bool? isExperimentalCompatibilityAttempt,
}) {
  final resolvedProfileLabel =
      dvProfileLabel ??
      parseDolbyVisionProfileLabel(
        dolbyVisionProfile:
            telemetry.dolbyVisionProfile ?? doviP5FixOutcome?.resolvedProfile,
        videoCodec: telemetry.videoCodec ?? activeTrack.video.codec,
        videoCodecDesc: telemetry.videoCodecDesc,
        videoTitle: activeTrack.video.title,
        colorMatrix: telemetry.colorMatrix ?? videoParams.colormatrix,
        videoGamma: telemetry.videoGamma ?? videoParams.gamma,
      );
  final isDv = isDolbyVisionStream(
    telemetry: telemetry,
    videoParams: videoParams,
    activeTrack: activeTrack,
    dvProfileLabel: resolvedProfileLabel,
  );
  final effectiveCap =
      doviBuildCapability ??
      doviP5FixOutcome?.buildCapability ??
      routingDecision?.doviBuildCapability;
  final verificationLevel =
      effectiveCap?.verificationLevel ??
      doviP5FixOutcome?.verificationLevel ??
      MpvDoviVerificationLevel.unverified;

  if (!isDv) {
    final fallbackPath = resolveVideoOutputPathBadge(
      telemetry: telemetry,
      videoParams: videoParams,
      activeTrack: activeTrack,
      dvProfileLabel: resolvedProfileLabel,
    );
    return FiraDolbyVisionBadgeInfo(
      isDolbyVision: false,
      profileLabel: null,
      outputPathBadge: fallbackPath,
      detailedStatusLabel: fallbackPath ?? 'SDR',
      mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
      verificationLevel: verificationLevel,
      isExperimental: false,
      isVerifiedOutput: false,
    );
  }

  final outGamma = (telemetry.videoOutGamma ?? '').toLowerCase();
  final vo = (telemetry.voCurrent ?? doviP5FixOutcome?.voCurrent ?? '')
      .trim()
      .toLowerCase();
  final kernel = (telemetry.playbackKernel ?? '').trim().toLowerCase();
  final outIsDv = outGamma.contains('dolby') || outGamma.contains('dovi');
  final isMedia3 = kernel.contains('media3');
  final isNativeHdr = telemetry.isNativeHdrOutput;
  final isPlatformNative =
      doviP5MitigationTier == DoviP5MitigationTier.platformNativeDovi ||
      routingDecision?.doviP5Confidence ==
          DoviP5OutputConfidence.platformNativeDovi ||
      outIsDv ||
      (isNativeHdr && (isMedia3 || vo == 'mediacodec_embed'));

  // 1. Experimental static IPT-PQ-C2 GLSL shader (no dynamic RPU).
  final isStaticShader =
      doviP5MitigationTier ==
          DoviP5MitigationTier.experimentalStaticIptPqShader ||
      doviP5FixOutcome?.mitigationTier ==
          DoviP5MitigationTier.experimentalStaticIptPqShader ||
      doviP5FixOutcome?.result == DoviP5FixResult.portableGlslShader;
  if (isStaticShader) {
    return FiraDolbyVisionBadgeInfo(
      isDolbyVision: true,
      profileLabel: resolvedProfileLabel,
      outputPathBadge: kDoviP5BadgeExperimentalStaticShader,
      detailedStatusLabel: kDoviP5BadgeExperimentalStaticShader,
      mitigationTier: DoviP5MitigationTier.experimentalStaticIptPqShader,
      verificationLevel: verificationLevel,
      isExperimental: true,
      isVerifiedOutput: false,
    );
  }

  // 2. Platform native Dolby Vision (e.g. Android Media3 HW DV + DV display).
  if (isPlatformNative) {
    return FiraDolbyVisionBadgeInfo(
      isDolbyVision: true,
      profileLabel: resolvedProfileLabel,
      outputPathBadge: 'Native DV',
      detailedStatusLabel: kDoviP5BadgePlatformNative,
      mitigationTier: DoviP5MitigationTier.platformNativeDovi,
      verificationLevel: verificationLevel,
      isExperimental: false,
      isVerifiedOutput: true,
    );
  }

  // 3. Unverified Media3 DV (Media3 active without confirmed native HDR/DV output).
  if (isMedia3) {
    return FiraDolbyVisionBadgeInfo(
      isDolbyVision: true,
      profileLabel: resolvedProfileLabel,
      outputPathBadge: 'Unverified DV (Media3)',
      detailedStatusLabel: 'Unverified DV (Media3)',
      mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
      verificationLevel: verificationLevel,
      isExperimental: true,
      isVerifiedOutput: false,
    );
  }

  // 4. Explicit experimental compatibility attempt (e.g. capability-gated Android P5).
  final experimentalAttempt =
      isExperimentalCompatibilityAttempt == true ||
      routingDecision?.isExperimentalCompatibilityAttempt == true ||
      routingDecision?.doviP5Confidence ==
          DoviP5OutputConfidence.experimentalCompatibilityAttempt ||
      doviP5MitigationTier == DoviP5MitigationTier.unmitigatedFallback;
  if (experimentalAttempt) {
    return FiraDolbyVisionBadgeInfo(
      isDolbyVision: true,
      profileLabel: resolvedProfileLabel,
      outputPathBadge: kDoviP5BadgeExperimentalCompatibility,
      detailedStatusLabel: kDoviP5BadgeExperimentalCompatibility,
      mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
      verificationLevel: verificationLevel,
      isExperimental: true,
      isVerifiedOutput: false,
    );
  }

  // 5. libplacebo / gpu-next path: strictly distinguish verified output vs
  //    runtime-verified RPU vs build-time-only libdovi vs missing capability.
  final isLibplaceboTier =
      doviP5MitigationTier ==
          DoviP5MitigationTier.libplaceboLibdoviReshaping ||
      doviP5FixOutcome?.mitigationTier ==
          DoviP5MitigationTier.libplaceboLibdoviReshaping ||
      doviP5FixOutcome?.result == DoviP5FixResult.libplaceboGpuNext ||
      routingDecision?.mitigationTier ==
          DoviP5MitigationTier.libplaceboLibdoviReshaping ||
      vo == 'gpu-next' ||
      (effectiveCap != null && vo != 'gpu');

  if (isLibplaceboTier) {
    if (effectiveCap != null && effectiveCap.hasVerifiedDoviP5Output) {
      return FiraDolbyVisionBadgeInfo(
        isDolbyVision: true,
        profileLabel: resolvedProfileLabel,
        outputPathBadge: kDoviP5BadgeVerifiedHdrOutput,
        detailedStatusLabel: kDoviP5BadgeVerifiedHdrOutput,
        mitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
        verificationLevel: MpvDoviVerificationLevel.verifiedDoviP5Output,
        isExperimental: false,
        isVerifiedOutput: true,
      );
    }
    if (effectiveCap != null && effectiveCap.hasRuntimeVerifiedDoviRpu) {
      return FiraDolbyVisionBadgeInfo(
        isDolbyVision: true,
        profileLabel: resolvedProfileLabel,
        outputPathBadge: kDoviP5BadgeRuntimeRpuUnverifiedHdr,
        detailedStatusLabel: kDoviP5BadgeRuntimeRpuUnverifiedHdr,
        mitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
        verificationLevel: MpvDoviVerificationLevel.runtimeRpuVerified,
        isExperimental: false,
        isVerifiedOutput: false,
      );
    }
    if (effectiveCap != null && effectiveCap.hasBuildTimeLibdoviPath) {
      return FiraDolbyVisionBadgeInfo(
        isDolbyVision: true,
        profileLabel: resolvedProfileLabel,
        outputPathBadge: kDoviP5BadgeBuildLibdoviUnverified,
        detailedStatusLabel: kDoviP5BadgeBuildLibdoviUnverified,
        mitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
        verificationLevel: MpvDoviVerificationLevel.buildTimeLibdoviAvailable,
        isExperimental: false,
        isVerifiedOutput: false,
      );
    }
    return FiraDolbyVisionBadgeInfo(
      isDolbyVision: true,
      profileLabel: resolvedProfileLabel,
      outputPathBadge: kDoviP5BadgeExperimentalCompatibility,
      detailedStatusLabel: kDoviP5BadgeExperimentalCompatibility,
      mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
      verificationLevel: verificationLevel,
      isExperimental: true,
      isVerifiedOutput: false,
    );
  }

  final legacyPath = resolveVideoOutputPathBadge(
    telemetry: telemetry,
    videoParams: videoParams,
    activeTrack: activeTrack,
    dvProfileLabel: resolvedProfileLabel,
  );
  return FiraDolbyVisionBadgeInfo(
    isDolbyVision: true,
    profileLabel: resolvedProfileLabel,
    outputPathBadge: legacyPath,
    detailedStatusLabel: legacyPath ?? kDoviP5BadgeExperimentalCompatibility,
    mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
    verificationLevel: verificationLevel,
    isExperimental: resolvedProfileLabel == 'P5',
    isVerifiedOutput: false,
  );
}

/// Resolves the explicit video output-path label (`Native DV` / `HDR10` /
/// `HLG` / `Tone-Mapped SDR`, or granular DoVi P5 tier/verification labels when
/// [doviBuildCapability], [doviP5MitigationTier], [doviP5FixOutcome],
/// [routingDecision], or [isExperimentalCompatibilityAttempt] are provided).
///
/// Returns `null` for plain SDR content so SDR streams keep a clean `SDR` pill.
String? resolveVideoOutputPathBadge({
  required FiraLivePlaybackTelemetry telemetry,
  required VideoParams videoParams,
  required Track activeTrack,
  String? dvProfileLabel,
  MpvDoviBuildCapability? doviBuildCapability,
  DoviP5MitigationTier? doviP5MitigationTier,
  DoviP5FixOutcome? doviP5FixOutcome,
  FiraPlaybackRoutingDecision? routingDecision,
  bool? isExperimentalCompatibilityAttempt,
}) {
  final gamma = (telemetry.videoGamma ?? videoParams.gamma ?? '').toLowerCase();
  final primaries = (telemetry.videoPrimaries ?? videoParams.primaries ?? '')
      .toLowerCase();
  final outGamma = (telemetry.videoOutGamma ?? '').toLowerCase();
  final vo = (telemetry.voCurrent ?? '').toLowerCase();
  final kernel = (telemetry.playbackKernel ?? '').toLowerCase();
  final peak = telemetry.hdrPeak ?? 1.0;

  final isDv = isDolbyVisionStream(
    telemetry: telemetry,
    videoParams: videoParams,
    activeTrack: activeTrack,
    dvProfileLabel: dvProfileLabel,
  );
  final isHlg = gamma.contains('hlg') || gamma.contains('arib-std-b67');
  final isHdr10 =
      !isDv &&
      !isHlg &&
      (gamma.contains('pq') ||
          gamma.contains('smpte2084') ||
          (primaries.contains('bt.2020') && peak > 1.2) ||
          peak > 1.5);

  if (!isDv && !isHlg && !isHdr10) return null;

  final hasExplicitDoviContext =
      doviBuildCapability != null ||
      doviP5MitigationTier != null ||
      doviP5FixOutcome != null ||
      routingDecision != null ||
      isExperimentalCompatibilityAttempt != null;
  final isP5 =
      dvProfileLabel == 'P5' ||
      telemetry.dolbyVisionProfile == 5 ||
      doviP5FixOutcome?.resolvedProfile == 5;

  if (isDv && isP5 && hasExplicitDoviContext) {
    return resolveDolbyVisionBadgeInfo(
      telemetry: telemetry,
      videoParams: videoParams,
      activeTrack: activeTrack,
      dvProfileLabel: dvProfileLabel ?? 'P5',
      doviBuildCapability: doviBuildCapability,
      doviP5MitigationTier: doviP5MitigationTier,
      doviP5FixOutcome: doviP5FixOutcome,
      routingDecision: routingDecision,
      isExperimentalCompatibilityAttempt: isExperimentalCompatibilityAttempt,
    ).detailedStatusLabel;
  }

  final outIsPq = outGamma.contains('pq') || outGamma.contains('smpte2084');
  final outIsHlg = outGamma.contains('hlg') || outGamma.contains('arib-std-b67');
  final outIsDv = outGamma.contains('dolby') || outGamma.contains('dovi');
  final isMedia3 = kernel.contains('media3');
  final isNativeHdr = telemetry.isNativeHdrOutput;

  if (isDv) {
    if (outIsDv || (isNativeHdr && (isMedia3 || vo == 'mediacodec_embed'))) {
      return 'Native DV';
    }
    if (outIsHlg || (isNativeHdr && (isHlg || dvProfileLabel == 'P8.4'))) {
      return 'HLG';
    }
    if (outIsPq || isNativeHdr) {
      return 'HDR10';
    }
    if (isMedia3) {
      return 'Unverified DV (Media3)';
    }
    return 'Tone-Mapped SDR';
  }

  if (isHlg) {
    if (outIsHlg || (isNativeHdr && !outIsPq)) {
      return 'HLG';
    }
    if (outIsPq) {
      return 'HDR10';
    }
    return 'Tone-Mapped SDR';
  }

  // HDR10 / PQ source
  if (outIsPq || isNativeHdr) {
    return 'HDR10';
  }
  if (outIsHlg) {
    return 'HLG';
  }
  return 'Tone-Mapped SDR';
}
