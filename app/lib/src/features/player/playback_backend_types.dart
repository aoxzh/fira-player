// SPDX-License-Identifier: MPL-2.0
// Playback kernel enums and Android display/decoder capability types extracted
// from `playback_backend_resolver.dart` (re-exported there for 100% API parity).

import 'package:flutter/foundation.dart' show immutable;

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
