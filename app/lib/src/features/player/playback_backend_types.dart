// SPDX-License-Identifier: MPL-2.0
// Playback kernel enums, DoVi P5 mitigation/confidence tiers, routing decision
// records, and Android display/decoder capability types extracted from
// `playback_backend_resolver.dart` (re-exported there for 100% API parity).

import 'package:flutter/foundation.dart' show immutable;

import 'mpv_dovi_build_capability.dart';

/// Concrete runtime video backend currently driving `VideoPlayerPage`.
enum FiraActivePlaybackKernel {
  /// Classic `media_kit` `VideoController` (`vo=libmpv` texture on PC, `SurfaceTexture` on Android).
  libmpvTexture,

  /// Android Tier 2 HDR10 `libmpv` (`vo=gpu-next` + `gpu-api=vulkan` +
  /// `target-colorspace-hint=yes`) rendered directly onto a `COLOR_MODE_HDR`
  /// `SurfaceView` underlay without a `media_kit_video` `VideoController`.
  androidMpvHdr10,

  /// PC native HDR surface (`d3d11` child HWND on Windows, `macos_edr_gl` on macOS,
  /// `wayland_cm_egl` on Linux Wayland) driven by `libmpv` for true 10-bit/16-bit HDR.
  pcNativeHdrMpv,

  /// Android native Media3 / ExoPlayer rendered onto a 10-bit HDR / hardware Dolby Vision
  /// `SurfaceView` composited beneath Flutter's transparent UI overlay.
  androidMedia3,
}

extension FiraActivePlaybackKernelX on FiraActivePlaybackKernel {
  bool get isMpvKernel => this != FiraActivePlaybackKernel.androidMedia3;

  bool get usesNativeUnderlaySurface =>
      this == FiraActivePlaybackKernel.androidMedia3 ||
      this == FiraActivePlaybackKernel.androidMpvHdr10 ||
      this == FiraActivePlaybackKernel.pcNativeHdrMpv;

  bool get usesTransparentFlutterSurface => usesNativeUnderlaySurface;

  String get shortTag => switch (this) {
    FiraActivePlaybackKernel.androidMedia3 => 'Media3 HDR/DV',
    FiraActivePlaybackKernel.androidMpvHdr10 => 'libmpv HDR10',
    FiraActivePlaybackKernel.pcNativeHdrMpv => 'gpu-next HDR',
    FiraActivePlaybackKernel.libmpvTexture => 'libmpv',
  };
}

/// Active Dolby Vision Profile 5 color-pipeline mitigation tier.
///
/// Explicitly separates verified platform decoders and `libplacebo` + `libdovi`
/// dynamic RPU reshaping from the experimental static IPT-PQ-C2 GLSL shader
/// (which performs NO per-frame RPU parsing or dynamic reshaping) and
/// unmitigated fallback paths.
enum DoviP5MitigationTier {
  /// Platform-native Dolby Vision hardware decoder + DV display output
  /// (e.g. Android Media3 hardware `video/dolby-vision` SurfaceView).
  platformNativeDovi,

  /// `libmpv` `vo=gpu-next` (`libplacebo`) with `libdovi` dynamic RPU reshaping.
  /// Verification status (build-time vs runtime vs verified HDR output) is
  /// tracked separately via [MpvDoviBuildCapability.verificationLevel].
  libplaceboLibdoviReshaping,

  /// Experimental static IPT-PQ-C2 GLSL user shader on legacy `vo=gpu`.
  /// Performs static color-space conversion ONLY — no per-frame RPU parsing
  /// and no dynamic Dolby Vision reshaping.
  experimentalStaticIptPqShader,

  /// No verified Dolby Vision Profile 5 mitigation is active (unverified build,
  /// capability-gated fallback, or unmitigated legacy renderer).
  unmitigatedFallback,
}

extension DoviP5MitigationTierX on DoviP5MitigationTier {
  /// True when the tier is an experimental approximation or unverified fallback.
  bool get isExperimental =>
      this == DoviP5MitigationTier.experimentalStaticIptPqShader ||
      this == DoviP5MitigationTier.unmitigatedFallback;

  /// True when the tier's pipeline architecture supports per-frame dynamic RPU
  /// reshaping (actual device verification is tracked separately).
  bool get supportsDynamicRpu =>
      this == DoviP5MitigationTier.platformNativeDovi ||
      this == DoviP5MitigationTier.libplaceboLibdoviReshaping;

  /// True when the experimental static IPT-PQ-C2 GLSL shader is active.
  bool get isStaticShaderFallback =>
      this == DoviP5MitigationTier.experimentalStaticIptPqShader;

  /// Machine-readable identifier for structured diagnostic logs and reports.
  String get diagnosticTag => switch (this) {
    DoviP5MitigationTier.platformNativeDovi => 'platform_native_dovi',
    DoviP5MitigationTier.libplaceboLibdoviReshaping =>
      'libplacebo_libdovi_reshaping',
    DoviP5MitigationTier.experimentalStaticIptPqShader =>
      'experimental_static_ipt_pq_shader',
    DoviP5MitigationTier.unmitigatedFallback => 'unmitigated_fallback',
  };

  /// Honest human-readable description for diagnostics and UI badges.
  String get shortLabel => switch (this) {
    DoviP5MitigationTier.platformNativeDovi => 'Platform native Dolby Vision',
    DoviP5MitigationTier.libplaceboLibdoviReshaping =>
      'Build includes libdovi / gpu-next active (unverified output)',
    DoviP5MitigationTier.experimentalStaticIptPqShader =>
      'Experimental static IPT-PQ-C2 shader (no dynamic RPU)',
    DoviP5MitigationTier.unmitigatedFallback =>
      'Experimental compatibility attempt (unverified DoVi P5)',
  };
}

/// Confidence / verification classification for a Dolby Vision Profile 5 route.
enum DoviP5OutputConfidence {
  /// Stream is not Dolby Vision Profile 5 (or P5 confidence does not apply).
  notApplicable,

  /// Platform-native Dolby Vision hardware decoder + DV-capable display.
  platformNativeDovi,

  /// End-to-end verified DoVi P5 HDR output (runtime RPU + pixel + HDR verified).
  verifiedHdrOutput,

  /// Runtime RPU parsing, application, and reshaping verified, while HDR pixel
  /// output is not yet verified.
  runtimeVerifiedRpu,

  /// Bundled `libmpv` build includes `PL_HAVE_DOVI`, `PL_HAVE_LIBDOVI` +
  /// required symbols, and RPU parser (`hasBuildTimeLibdoviPath`), while
  /// runtime RPU/pixel output is unverified.
  buildTimeLibdoviUnverified,

  /// Bundled `libmpv` lacks build-time `libdovi` capability (or capability
  /// manifest is missing/unverified): explicitly marked experimental
  /// compatibility attempt rather than a supported DoVi P5 path.
  experimentalCompatibilityAttempt,
}

/// Structured backend routing decision capturing the chosen playback kernel,
/// Dolby Vision Profile 5 confidence/tier, experimental compatibility status,
/// and a human-readable reason for UI and structured diagnostic logs.
@immutable
class FiraPlaybackRoutingDecision {
  const FiraPlaybackRoutingDecision({
    required this.kernel,
    required this.reason,
    this.doviP5Confidence = DoviP5OutputConfidence.notApplicable,
    this.mitigationTier = DoviP5MitigationTier.unmitigatedFallback,
    this.isExperimentalCompatibilityAttempt = false,
    this.doviBuildCapability,
    this.blockedByMissingLibdoviCapability = false,
  });

  final FiraActivePlaybackKernel kernel;
  final String reason;
  final DoviP5OutputConfidence doviP5Confidence;
  final DoviP5MitigationTier mitigationTier;

  /// True when DoVi P5 fell back to an unverified experimental compatibility
  /// path (e.g. missing/unverified `MpvDoviBuildCapability` blocking
  /// `androidMpvHdr10`).
  final bool isExperimentalCompatibilityAttempt;

  /// Capability manifest consulted during routing (if available).
  final MpvDoviBuildCapability? doviBuildCapability;

  /// True when Android DoVi P5 -> `androidMpvHdr10` was gated off because
  /// `MpvDoviBuildCapability.hasBuildTimeLibdoviPath` was false/unavailable.
  final bool blockedByMissingLibdoviCapability;

  /// True when an escalation decision authorizes switching to `androidMpvHdr10`.
  bool get shouldEscalateToMpvHdr10 =>
      kernel == FiraActivePlaybackKernel.androidMpvHdr10;

  /// True ONLY for platform-native DV or end-to-end verified HDR output.
  bool get isVerifiedDoviP5Output =>
      doviP5Confidence == DoviP5OutputConfidence.platformNativeDovi ||
      doviP5Confidence == DoviP5OutputConfidence.verifiedHdrOutput;
}

/// Hardware display HDR/Dolby Vision, MediaCodec 10-bit decoder, and digital audio
/// passthrough capabilities probed from Android (`FiraDisplayCapabilityProbe.kt`).
@immutable
class FiraAndroidDisplayCapabilities {
  const FiraAndroidDisplayCapabilities({
    this.probed = false,
    this.sdkInt = 0,
    this.displaySupportsDolbyVision = false,
    this.displaySupportsHdr10 = false,
    this.displaySupportsHlg = false,
    this.displaySupportsHdr10Plus = false,
    this.maxLuminanceNits = 0.0,
    this.hasDolbyVisionDecoder = false,
    this.hasHardwareDolbyVisionDecoder = false,
    this.dolbyVisionProfiles = const <int>{},
    this.hardwareDolbyVisionProfiles = const <int>{},
    this.hasHevc10BitDecoder = false,
    this.hasAv110BitDecoder = false,
    this.hasVp910BitDecoder = false,
    this.dolbyVisionDecoders = const <String>[],
    this.passthroughEncodings = const <String>{},
    this.hasHdmiOrDigitalOutput = false,
    this.maxPassthroughChannels = 0,
  });

  /// Safe fallback when running on non-Android platforms or when the native probe
  /// channel is unavailable (e.g. headless unit tests / `MissingPluginException`).
  const FiraAndroidDisplayCapabilities.unknown() : this(probed: false);

  /// Convenience constructor representing a probed SDR-only Android display.
  const FiraAndroidDisplayCapabilities.sdrOnly({
    int sdkInt = 34,
    bool hasHevc10BitDecoder = true,
    bool hasAv110BitDecoder = false,
    bool hasVp910BitDecoder = false,
  }) : this(
         probed: true,
         sdkInt: sdkInt,
         hasHevc10BitDecoder: hasHevc10BitDecoder,
         hasAv110BitDecoder: hasAv110BitDecoder,
         hasVp910BitDecoder: hasVp910BitDecoder,
       );

  factory FiraAndroidDisplayCapabilities.fromMap(Map<dynamic, dynamic> raw) {
    final rawDecoders = raw['dolbyVisionDecoders'];
    final decoders = <String>[
      if (rawDecoders is List)
        for (final item in rawDecoders)
          if (item != null && item.toString().trim().isNotEmpty)
            item.toString().trim(),
    ];
    final rawEncodings = raw['passthroughEncodings'];
    final encodings = <String>{
      if (rawEncodings is Iterable)
        for (final item in rawEncodings)
          if (item != null && item.toString().trim().isNotEmpty)
            item.toString().trim().toLowerCase(),
    };
    Set<int> parseProfiles(dynamic value) {
      final profiles = <int>{};
      if (value is Iterable) {
        for (final item in value) {
          if (item is num) {
            profiles.add(item.toInt());
          } else if (item != null) {
            final parsed = int.tryParse(item.toString().trim());
            if (parsed != null) profiles.add(parsed);
          }
        }
      }
      return profiles;
    }

    return FiraAndroidDisplayCapabilities(
      // Treat an omitted probe marker as unknown. A partially decoded method
      // channel map must not be allowed to trigger a hardware HDR handoff.
      probed: raw['probed'] == true,
      sdkInt: (raw['sdkInt'] as num?)?.toInt() ?? 0,
      displaySupportsDolbyVision: raw['displaySupportsDolbyVision'] == true,
      displaySupportsHdr10: raw['displaySupportsHdr10'] == true,
      displaySupportsHlg: raw['displaySupportsHlg'] == true,
      displaySupportsHdr10Plus: raw['displaySupportsHdr10Plus'] == true,
      maxLuminanceNits: (raw['maxLuminanceNits'] as num?)?.toDouble() ?? 0.0,
      hasDolbyVisionDecoder: raw['hasDolbyVisionDecoder'] == true,
      hasHardwareDolbyVisionDecoder:
          raw['hasHardwareDolbyVisionDecoder'] == true,
      dolbyVisionProfiles: Set<int>.unmodifiable(
        parseProfiles(raw['dolbyVisionProfiles']),
      ),
      hardwareDolbyVisionProfiles: Set<int>.unmodifiable(
        parseProfiles(raw['hardwareDolbyVisionProfiles']),
      ),
      hasHevc10BitDecoder: raw['hasHevc10BitDecoder'] == true,
      hasAv110BitDecoder: raw['hasAv110BitDecoder'] == true,
      hasVp910BitDecoder: raw['hasVp910BitDecoder'] == true,
      dolbyVisionDecoders: List<String>.unmodifiable(decoders),
      passthroughEncodings: Set<String>.unmodifiable(encodings),
      hasHdmiOrDigitalOutput: raw['hasHdmiOrDigitalOutput'] == true,
      maxPassthroughChannels:
          (raw['maxPassthroughChannels'] as num?)?.toInt() ?? 0,
    );
  }

  /// Whether capabilities were actively reported by Android hardware APIs.
  final bool probed;
  final int sdkInt;
  final bool displaySupportsDolbyVision;
  final bool displaySupportsHdr10;
  final bool displaySupportsHlg;
  final bool displaySupportsHdr10Plus;
  final double maxLuminanceNits;
  final bool hasDolbyVisionDecoder;
  final bool hasHardwareDolbyVisionDecoder;
  final Set<int> dolbyVisionProfiles;
  final Set<int> hardwareDolbyVisionProfiles;
  final bool hasHevc10BitDecoder;
  final bool hasAv110BitDecoder;
  final bool hasVp910BitDecoder;
  final List<String> dolbyVisionDecoders;
  final Set<String> passthroughEncodings;
  final bool hasHdmiOrDigitalOutput;
  final int maxPassthroughChannels;

  bool get displaySupportsHdr =>
      displaySupportsDolbyVision ||
      displaySupportsHdr10 ||
      displaySupportsHlg ||
      displaySupportsHdr10Plus;

  bool get has10BitHdrDecoder =>
      hasHevc10BitDecoder || hasAv110BitDecoder || hasVp910BitDecoder;

  bool get supportsNativeDolbyVision =>
      displaySupportsDolbyVision && hasDolbyVisionDecoder;

  bool supportsNativeDolbyVisionProfile(int profile) =>
      displaySupportsDolbyVision &&
      hasHardwareDolbyVisionDecoder &&
      hardwareDolbyVisionProfiles.contains(profile);

  bool get supportsNativeHdr10 =>
      (displaySupportsHdr10 || displaySupportsHdr10Plus) && has10BitHdrDecoder;

  bool get supportsNativeHlg => displaySupportsHlg && has10BitHdrDecoder;

  bool get supportsNativeHdr10OrHlg => supportsNativeHdr10 || supportsNativeHlg;

  bool get supportsAnyNativeHdr =>
      supportsNativeHdr10OrHlg ||
      (displaySupportsDolbyVision &&
          hasHardwareDolbyVisionDecoder &&
          hardwareDolbyVisionProfiles.isNotEmpty);

  bool get supportsAc3 => passthroughEncodings.contains('ac3');
  bool get supportsEac3 =>
      passthroughEncodings.contains('eac3') ||
      passthroughEncodings.contains('eac3_joc');
  bool get supportsDts => passthroughEncodings.contains('dts');
  bool get supportsDtsHd => passthroughEncodings.contains('dts_hd');
  bool get supportsTrueHd => passthroughEncodings.contains('truehd');
  bool get supportsAc4 => passthroughEncodings.contains('ac4');
  bool get supportsDtsX => passthroughEncodings.contains('dts_x');
  bool get supportsAnyPassthrough => passthroughEncodings.isNotEmpty;
}
