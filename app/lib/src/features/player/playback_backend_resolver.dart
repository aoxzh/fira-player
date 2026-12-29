// Smart cross-platform playback kernel routing between:
// - Android native Media3 / ExoPlayer (SurfaceView hardware `video/dolby-vision` & 10-bit HDR)
// - PC native `vo=gpu-next` HDR surface (Windows D3D11 child HWND / macOS Metal EDR / Linux X11)
// - Standard `libmpv` Flutter texture (`media_kit`, full ASS / shaders / optical disc menus).

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;
import 'package:media_kit/media_kit.dart' show AudioTrack, SubtitleTrack, Track, Tracks;

import '../../bridge/fira_core_service.dart';
import 'android_media3_engine.dart' show resolveBackendSwitchAutoPlay;
import 'disc_menu_interactive_layer.dart';
import 'player_engine_types.dart';

/// Concrete runtime video backend currently driving `VideoPlayerPage`.
enum FiraActivePlaybackKernel {
  /// Classic `media_kit` `VideoController` (`vo=libmpv` texture on PC, `SurfaceTexture` on Android).
  libmpvTexture,

  /// PC native `vo=gpu-next` HDR surface (`wid` child HWND / Metal EDR layer / X11 surface)
  /// driven by the existing `libmpv` `Player` for true 10-bit PQ/EDR HDR + Dolby Vision + ASS.
  pcNativeHdrMpv,

  /// Android native Media3 / ExoPlayer rendered onto a 10-bit HDR / hardware Dolby Vision
  /// `SurfaceView` composited beneath Flutter's transparent UI overlay.
  androidMedia3,
}

extension FiraActivePlaybackKernelX on FiraActivePlaybackKernel {
  bool get usesTransparentFlutterSurface =>
      this == FiraActivePlaybackKernel.androidMedia3 ||
      this == FiraActivePlaybackKernel.pcNativeHdrMpv;

  String get shortTag => switch (this) {
    FiraActivePlaybackKernel.androidMedia3 => 'Media3 HDR/DV',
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
  /// Profiles explicitly verified by a platform-specific capability probe.
  final Set<int> dolbyVisionProfiles;
  /// Profiles explicitly verified on a hardware decoder.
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

/// Pure routing helper deciding initial kernel, auto-escalation to Android Media3,
/// and safe fallback to `libmpv`.
class FiraPlaybackBackendResolver {
  const FiraPlaybackBackendResolver._();

  static const MethodChannel displayCapabilitiesChannel = MethodChannel(
    'dev.fira.player/display_capabilities',
  );

  static FiraAndroidDisplayCapabilities? _cachedAndroidCapabilities;

  /// Last probed Android display/codec/audio capabilities (null if never probed).
  static FiraAndroidDisplayCapabilities? get cachedAndroidCapabilities =>
      _cachedAndroidCapabilities;

  @visibleForTesting
  static void setCachedAndroidCapabilitiesForTest(
    FiraAndroidDisplayCapabilities? capabilities,
  ) {
    _cachedAndroidCapabilities = capabilities;
  }

  @visibleForTesting
  static void resetCachedAndroidCapabilitiesForTest() {
    _cachedAndroidCapabilities = null;
  }

  /// Queries Android's native `FiraDisplayCapabilityProbe` over MethodChannel.
  ///
  /// Returns [FiraAndroidDisplayCapabilities.unknown] safely on non-Android
  /// platforms or when `MissingPluginException` occurs in headless tests.
  static Future<FiraAndroidDisplayCapabilities> probeAndroidCapabilities({
    MethodChannel? channel,
    bool forceRefresh = false,
    bool? isAndroidOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    if (!isAndroid) {
      return const FiraAndroidDisplayCapabilities.unknown();
    }
    if (!forceRefresh &&
        _cachedAndroidCapabilities != null &&
        _cachedAndroidCapabilities!.probed) {
      return _cachedAndroidCapabilities!;
    }
    final targetChannel = channel ?? displayCapabilitiesChannel;
    try {
      final raw = await targetChannel.invokeMethod<dynamic>(
        'probeCapabilities',
      );
      if (raw is Map) {
        final caps = FiraAndroidDisplayCapabilities.fromMap(raw);
        if (caps.probed) {
          _cachedAndroidCapabilities = caps;
        }
        return caps;
      }
      return const FiraAndroidDisplayCapabilities.unknown();
    } on MissingPluginException {
      return const FiraAndroidDisplayCapabilities.unknown();
    } catch (_) {
      return const FiraAndroidDisplayCapabilities.unknown();
    }
  }

  static final RegExp _dvTokenRe = RegExp(
    r'(?:^|[\s._\-\[\(\/])(dolby[\s._-]*vision|dovi|dv|dvh1|dvhe|dav1)(?:$|[\s._\-\]\)\/])',
    caseSensitive: false,
  );

  static final RegExp _hdr10OrHlgTokenRe = RegExp(
    r'(?:^|[\s._\-\[\(\/])(hdr10\+?|hdr|hlg|pq10)(?:$|[\s._\-\]\)\/])',
    caseSensitive: false,
  );

  static final RegExp _hdrOrDvTokenRe = RegExp(
    r'(?:^|[\s._\-\[\(\/])(dolby[\s._-]*vision|dovi|dv|dvh1|dvhe|hdr10\+?|hdr|hlg|pq10)(?:$|[\s._\-\]\)\/])',
    caseSensitive: false,
  );

  /// Heuristic detection of Dolby Vision signals from media title, URI, or tags.
  static bool targetLooksDolbyVision({
    required String title,
    required String uri,
    String? container,
    List<String> extraHints = const [],
  }) {
    final samples = <String>[title, uri, ?container, ...extraHints];
    for (final raw in samples) {
      if (raw.trim().isEmpty) continue;
      if (_dvTokenRe.hasMatch(raw)) return true;
    }
    return false;
  }

  /// Heuristic detection of HDR10 / HDR10+ / HLG signals from media title, URI, or tags.
  static bool targetLooksHdr10OrHlg({
    required String title,
    required String uri,
    String? container,
    List<String> extraHints = const [],
  }) {
    final samples = <String>[title, uri, ?container, ...extraHints];
    for (final raw in samples) {
      if (raw.trim().isEmpty) continue;
      if (_hdr10OrHlgTokenRe.hasMatch(raw)) return true;
    }
    return false;
  }

  /// Heuristic detection of Dolby Vision / HDR10 / HLG signals from media title, URI, or tags.
  static bool targetLooksHdrOrDolbyVision({
    required String title,
    required String uri,
    String? container,
    List<String> extraHints = const [],
  }) {
    final samples = <String>[title, uri, ?container, ...extraHints];
    for (final raw in samples) {
      if (raw.trim().isEmpty) continue;
      if (_hdrOrDvTokenRe.hasMatch(raw)) return true;
    }
    return false;
  }

  /// Returns `true` when the target is an optical disc stream (`bd://` / `dvd://`,
  /// BDMV/DVD proxy `.m2ts`/`.vob` concat streams, or `.iso` images) that should
  /// stay on `libmpv` + `libbluray` / `libdvdnav` instead of Android Media3.
  static bool isOpticalDiscTarget({
    required String uri,
    String? container,
    OpticalDiscLaunchConfig? opticalDisc,
  }) {
    if (opticalDisc != null) return true;
    final lowerContainer = (container ?? '').trim().toLowerCase();
    if (lowerContainer == 'm2ts' ||
        lowerContainer == 'mts' ||
        lowerContainer == 'bdmv' ||
        lowerContainer == 'iso' ||
        lowerContainer == 'vob' ||
        lowerContainer == 'dvd' ||
        lowerContainer == 'bluray') {
      return true;
    }
    final lower = uri.trim().toLowerCase();
    if (lower.startsWith('bd://') || lower.startsWith('dvd://')) return true;
    final pathOnly = lower.split('?').first.split('#').first;
    return pathOnly.endsWith('.m2ts') ||
        pathOnly.endsWith('.mts') ||
        pathOnly.endsWith('.vob') ||
        pathOnly.endsWith('.iso') ||
        pathOnly.endsWith('.bdmv') ||
        pathOnly.endsWith('.mpls') ||
        pathOnly.contains('/bdmv/') ||
        pathOnly.contains(r'\bdmv\') ||
        pathOnly.contains('/video_ts/') ||
        pathOnly.contains(r'\video_ts\') ||
        lower.contains('/bluray/');
  }

  /// Returns `true` when any external subtitle looks like styled ASS/SSA.
  static bool hasStyledAssSubtitle(List<FiraExternalSubtitle> subs) {
    for (final s in subs) {
      final fmt = s.format.trim().toLowerCase();
      if (fmt == 'ass' || fmt == 'ssa') return true;
      final uri = s.uri.trim().toLowerCase().split('?').first;
      if (uri.endsWith('.ass') || uri.endsWith('.ssa')) return true;
    }
    return false;
  }

  /// Resolves the initial playback kernel before opening a media item.
  ///
  /// - On Android `auto`: when [androidCapabilities] (or [cachedAndroidCapabilities])
  ///   have been probed, only selects Media3 when the display + MediaCodec pipeline
  ///   actually supports the detected HDR/DV format; otherwise falls back to `libmpv`
  ///   tone-mapping so SDR-only displays never output broken DV/HDR.
  /// - On Windows `auto`: defaults to [FiraActivePlaybackKernel.libmpvTexture] because
  ///   Win32 child `HWND` D3D11 swap chains composite above `FlutterView` and occlude
  ///   Flutter OSD/drawers. Explicit [FiraPlaybackBackendMode.nativeHdr] remains
  ///   available as opt-in on Windows; macOS/Linux keep `pcNativeHdrMpv` in `auto`.
  static FiraActivePlaybackKernel resolveInitialKernel({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isDesktop,
    required String title,
    required String uri,
    String? container,
    OpticalDiscLaunchConfig? opticalDisc,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool hasHdrOrDvHint = false,
    FiraAndroidDisplayCapabilities? androidCapabilities,
    bool? isWindows,
  }) {
    final optical = isOpticalDiscTarget(
      uri: uri,
      container: container,
      opticalDisc: opticalDisc,
    );
    if (isAndroid) {
      if (optical) return FiraActivePlaybackKernel.libmpvTexture;
      switch (mode) {
        case FiraPlaybackBackendMode.libmpv:
          return FiraActivePlaybackKernel.libmpvTexture;
        case FiraPlaybackBackendMode.nativeHdr:
          return FiraActivePlaybackKernel.androidMedia3;
        case FiraPlaybackBackendMode.auto:
          if (hasStyledAssSubtitle(externalSubtitles)) {
            return FiraActivePlaybackKernel.libmpvTexture;
          }
          final looksDv = targetLooksDolbyVision(
            title: title,
            uri: uri,
            container: container,
          );
          final looksHdr10OrHlg = targetLooksHdr10OrHlg(
            title: title,
            uri: uri,
            container: container,
          );
          if (!hasHdrOrDvHint && !looksDv && !looksHdr10OrHlg) {
            return FiraActivePlaybackKernel.libmpvTexture;
          }
          final caps = androidCapabilities ?? _cachedAndroidCapabilities;
          // A filename/container hint does not identify the Dolby Vision
          // profile. Start on libmpv so the actual stream probe can choose a
          // verified path instead of sending a Profile 5 stream to a generic
          // MediaCodec DV entry.
          if (looksDv) {
            return FiraActivePlaybackKernel.libmpvTexture;
          }
          if (caps != null && caps.probed) {
            return caps.supportsAnyNativeHdr
                ? FiraActivePlaybackKernel.androidMedia3
                : FiraActivePlaybackKernel.libmpvTexture;
          }
          // Automatic native HDR output requires a real capability probe. If
          // the probe is unavailable, keep the texture/libmpv path so an SDR
          // device or a decoder with a misleading MIME entry does not receive
          // an unverified HDR surface.
          return FiraActivePlaybackKernel.libmpvTexture;
      }
    }

    if (isDesktop) {
      final effectiveIsWindows = isWindows ?? (!kIsWeb && Platform.isWindows);
      return switch (mode) {
        FiraPlaybackBackendMode.libmpv => FiraActivePlaybackKernel.libmpvTexture,
        FiraPlaybackBackendMode.nativeHdr =>
          FiraActivePlaybackKernel.pcNativeHdrMpv,
        FiraPlaybackBackendMode.auto =>
          effectiveIsWindows
              ? FiraActivePlaybackKernel.libmpvTexture
              : FiraActivePlaybackKernel.pcNativeHdrMpv,
      };
    }

    return FiraActivePlaybackKernel.libmpvTexture;
  }

  /// Async wrapper that probes Android display/codec capabilities before
  /// calling [resolveInitialKernel].
  static Future<FiraActivePlaybackKernel> resolveInitialKernelAsync({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isDesktop,
    required String title,
    required String uri,
    String? container,
    OpticalDiscLaunchConfig? opticalDisc,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool hasHdrOrDvHint = false,
    bool? isWindows,
    MethodChannel? capabilitiesChannel,
  }) async {
    final caps = isAndroid
        ? await probeAndroidCapabilities(
            channel: capabilitiesChannel,
            isAndroidOverride: true,
          )
        : null;
    return resolveInitialKernel(
      mode: mode,
      isAndroid: isAndroid,
      isDesktop: isDesktop,
      title: title,
      uri: uri,
      container: container,
      opticalDisc: opticalDisc,
      externalSubtitles: externalSubtitles,
      hasHdrOrDvHint: hasHdrOrDvHint,
      androidCapabilities: caps,
      isWindows: isWindows,
    );
  }

  /// On Android in [FiraPlaybackBackendMode.auto], files without `DV`/`HDR` in their
  /// filename (e.g. `Pachinko - S02E07.mp4`) initially open in `libmpv`; once `libmpv`
  /// probes Dolby Vision or HDR10/HLG metadata from the container, this determines
  /// whether to seamlessly escalate to native Media3 hardware DV/HDR SurfaceView.
  ///
  /// When [androidCapabilities] (or [cachedAndroidCapabilities]) are probed, escalation
  /// requires real display + MediaCodec support for the stream's dynamic range;
  /// unsupported / SDR-only devices stay on `libmpv` tone-mapping.
  static bool shouldAutoEscalateAndroidToMedia3({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isOpticalDisc,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    required String? videoGamma,
    required String? colorMatrix,
    required bool activeSubtitleIsAss,
    FiraAndroidDisplayCapabilities? androidCapabilities,
  }) {
    if (!isAndroid ||
        isOpticalDisc ||
        alreadyHandedOff ||
        activeSubtitleIsAss ||
        mode != FiraPlaybackBackendMode.auto) {
      return false;
    }

    final gamma = (videoGamma ?? '').trim().toLowerCase();
    final matrix = (colorMatrix ?? '').trim().toLowerCase();
    final isDv =
        (dolbyVisionProfile != null && dolbyVisionProfile > 0) ||
        matrix.contains('dolbyvision');
    final isPq = gamma == 'pq' || gamma == 'smpte2084';
    final isHlg = gamma == 'hlg' || gamma == 'arib-std-b67';

    if (!isDv && !isPq && !isHlg) {
      return false;
    }

    final caps = androidCapabilities ?? _cachedAndroidCapabilities;
    if (caps == null || !caps.probed) {
      // Automatic native HDR/DV escalation requires a real Android capability
      // probe, matching resolveInitialKernel so unprobed devices stay on libmpv.
      return false;
    }

    if (isDv) {
      // A generic `video/dolby-vision` decoder entry does not prove support
      // for a particular DV profile or RPU reshaping behavior. Only a future
      // platform probe that explicitly reports the profile may escalate here.
      return dolbyVisionProfile != null &&
          caps.supportsNativeDolbyVisionProfile(dolbyVisionProfile);
    }

    if (isHlg) {
      return (caps.displaySupportsHlg || caps.displaySupportsHdr10) &&
          caps.has10BitHdrDecoder;
    }

    // PQ / HDR10 / HDR10+
    return (caps.displaySupportsHdr10 ||
            caps.displaySupportsHdr10Plus ||
            caps.displaySupportsDolbyVision) &&
        caps.has10BitHdrDecoder;
  }

  /// Async wrapper that probes Android hardware capabilities before deciding
  /// whether to auto-escalate playback to Media3.
  static Future<bool> shouldAutoEscalateAndroidToMedia3Async({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isOpticalDisc,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    required String? videoGamma,
    required String? colorMatrix,
    required bool activeSubtitleIsAss,
    MethodChannel? capabilitiesChannel,
  }) async {
    final caps = isAndroid
        ? await probeAndroidCapabilities(
            channel: capabilitiesChannel,
            isAndroidOverride: true,
          )
        : null;
    return shouldAutoEscalateAndroidToMedia3(
      mode: mode,
      isAndroid: isAndroid,
      isOpticalDisc: isOpticalDisc,
      alreadyHandedOff: alreadyHandedOff,
      dolbyVisionProfile: dolbyVisionProfile,
      videoGamma: videoGamma,
      colorMatrix: colorMatrix,
      activeSubtitleIsAss: activeSubtitleIsAss,
      androidCapabilities: caps,
    );
  }
}

/// Captures play/pause intent, active audio track, and subtitle state (including
/// explicit "Subtitles Off" and external URI tracks) before a live kernel handoff
/// (`libmpv` ↔ `Android Media3`) so track selection never resets on switch or fallback.
@immutable
class FiraKernelHandoffPlan {
  const FiraKernelHandoffPlan({
    required this.shouldAutoPlay,
    this.subtitleExplicitlyOff = false,
    this.preservedSubtitleTrack,
    this.preservedAudioTrack,
    this.media3InitialAudioIndex,
    this.media3InitialSubtitleIndex,
    this.media3ExternalSubUri,
  });

  final bool shouldAutoPlay;
  final bool subtitleExplicitlyOff;
  final SubtitleTrack? preservedSubtitleTrack;
  final AudioTrack? preservedAudioTrack;
  final int? media3InitialAudioIndex;
  final int? media3InitialSubtitleIndex;
  final String? media3ExternalSubUri;

  /// True when post-switch track state should supersede auto track preference restoration.
  bool get overridesAutoTrackPreferences =>
      subtitleExplicitlyOff ||
      preservedSubtitleTrack != null ||
      preservedAudioTrack != null;

  factory FiraKernelHandoffPlan.capture({
    required bool isPlaying,
    required bool isBuffering,
    required bool desiredPlaying,
    required Track activeTrack,
    required Tracks availableTracks,
    required bool userChangedAudio,
    required bool userChangedSubtitle,
    SubtitleTrack? explicitPendingSubtitle,
    int? fallbackInitialAudioIndex,
    int? fallbackInitialSubtitleIndex,
  }) {
    final shouldAutoPlay = resolveBackendSwitchAutoPlay(
      isPlaying: isPlaying,
      isBuffering: isBuffering,
      desiredPlaying: desiredPlaying,
    );

    final activeSub = activeTrack.subtitle;
    final activeAudio = activeTrack.audio;

    final subtitleExplicitlyOff =
        explicitPendingSubtitle?.id == 'no' ||
        (explicitPendingSubtitle == null &&
            activeSub.id == 'no' &&
            (userChangedSubtitle || fallbackInitialSubtitleIndex == -1));

    SubtitleTrack? preservedSubtitle;
    if (explicitPendingSubtitle != null) {
      preservedSubtitle = explicitPendingSubtitle;
    } else if (subtitleExplicitlyOff) {
      preservedSubtitle = SubtitleTrack.no();
    } else if (activeSub.id.isNotEmpty &&
        activeSub.id != 'auto' &&
        activeSub.id != 'no') {
      preservedSubtitle = activeSub;
    }

    final preservedAudio =
        (activeAudio.id.isNotEmpty &&
            activeAudio.id != 'auto' &&
            activeAudio.id != 'no')
        ? activeAudio
        : null;

    final selectableAudio = availableTracks.audio
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
    final selectableEmbeddedSubs = availableTracks.subtitle
        .where(
          (t) =>
              t.id.isNotEmpty &&
              t.id != 'auto' &&
              t.id != 'no' &&
              !t.uri,
        )
        .toList(growable: false);

    int? media3AudioIndex;
    if (preservedAudio != null) {
      final idx = selectableAudio.indexWhere((t) => t.id == preservedAudio.id);
      if (idx >= 0) {
        media3AudioIndex = idx;
      }
    } else if (!userChangedAudio) {
      media3AudioIndex = fallbackInitialAudioIndex;
    }

    int? media3SubIndex;
    String? media3ExtUri;
    if (subtitleExplicitlyOff) {
      media3SubIndex = -1;
    } else if (preservedSubtitle != null) {
      if (preservedSubtitle.uri) {
        media3ExtUri = preservedSubtitle.id;
      } else {
        final idx = selectableEmbeddedSubs.indexWhere(
          (t) => t.id == preservedSubtitle!.id,
        );
        if (idx >= 0) {
          media3SubIndex = idx;
        }
      }
    } else if (!userChangedSubtitle) {
      media3SubIndex = fallbackInitialSubtitleIndex;
    }

    return FiraKernelHandoffPlan(
      shouldAutoPlay: shouldAutoPlay,
      subtitleExplicitlyOff: subtitleExplicitlyOff,
      preservedSubtitleTrack: preservedSubtitle,
      preservedAudioTrack: preservedAudio,
      media3InitialAudioIndex: media3AudioIndex,
      media3InitialSubtitleIndex: media3SubIndex,
      media3ExternalSubUri: media3ExtUri,
    );
  }
}
