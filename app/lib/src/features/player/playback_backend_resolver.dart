// Smart cross-platform playback kernel routing between:
// - Android native Media3 / ExoPlayer (SurfaceView hardware `video/dolby-vision` & 10-bit HDR)
// - Android Tier 2 `libmpv` HDR10 (`vo=gpu-next` Vulkan SurfaceView, gated for DoVi P5 on
//   verified build-time `MpvDoviBuildCapability.hasBuildTimeLibdoviPath`)
// - PC native `vo=gpu-next` HDR surface (Windows D3D11 child HWND / macOS Metal EDR / Linux Wayland)
// - Standard `libmpv` Flutter texture (`media_kit`, full ASS / shaders / optical disc menus).

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;
import 'package:media_kit/media_kit.dart' show AudioTrack, SubtitleTrack, Track, Tracks;

import '../../bridge/fira_core_service.dart';
import 'android_media3_engine.dart' show resolveBackendSwitchAutoPlay;
import 'disc_menu_interactive_layer.dart';
import 'mpv_dovi_build_capability.dart';
import 'pc_native_hdr_surface.dart';
import 'playback_backend_types.dart';
import 'player_engine_types.dart';

export 'playback_backend_types.dart';

/// Pure routing helper deciding initial kernel, auto-escalation to Android Media3,
/// Android Tier 2 HDR10 (with `MpvDoviBuildCapability` gating for DoVi P5), and
/// macOS/Linux native HDR, plus safe fallback to `libmpv`.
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

  static DoviP5OutputConfidence _confidenceFromMpvBuildCap(
    MpvDoviBuildCapability? cap,
  ) {
    if (cap == null || !cap.hasBuildTimeLibdoviPath) {
      return DoviP5OutputConfidence.experimentalCompatibilityAttempt;
    }
    if (cap.hasVerifiedDoviP5Output) {
      return DoviP5OutputConfidence.verifiedHdrOutput;
    }
    if (cap.hasRuntimeVerifiedDoviRpu) {
      return DoviP5OutputConfidence.runtimeVerifiedRpu;
    }
    return DoviP5OutputConfidence.buildTimeLibdoviUnverified;
  }

  static FiraPlaybackRoutingDecision _resolveAndroidDoviP5MpvHdr10Gate({
    required MpvDoviBuildCapability? doviBuildCapability,
    required bool hdr10Display,
  }) {
    final effectiveCap = doviBuildCapability ?? MpvDoviCapabilityProbe.cached;
    final hasLibdoviBuild = effectiveCap?.hasBuildTimeLibdoviPath ?? false;
    final capSummary =
        effectiveCap?.statusSummary ??
        'unverified build (no capability manifest)';

    if (hdr10Display) {
      if (hasLibdoviBuild) {
        final confidence = _confidenceFromMpvBuildCap(effectiveCap);
        return FiraPlaybackRoutingDecision(
          kernel: FiraActivePlaybackKernel.androidMpvHdr10,
          reason:
              'Android Tier 2 libmpv HDR10 selected for DoVi P5 ($capSummary)',
          doviP5Confidence: confidence,
          mitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
          isExperimentalCompatibilityAttempt: false,
          doviBuildCapability: effectiveCap,
          blockedByMissingLibdoviCapability: false,
        );
      }
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.libmpvTexture,
        reason:
            'Android DoVi P5 -> androidMpvHdr10 blocked: missing build-time libdovi RPU capability ($capSummary); falling back to experimental compatibility attempt on libmpvTexture',
        doviP5Confidence:
            DoviP5OutputConfidence.experimentalCompatibilityAttempt,
        mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
        isExperimentalCompatibilityAttempt: true,
        doviBuildCapability: effectiveCap,
        blockedByMissingLibdoviCapability: true,
      );
    }

    if (hasLibdoviBuild) {
      final confidence = _confidenceFromMpvBuildCap(effectiveCap);
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.libmpvTexture,
        reason:
            'Android SDR/unprobed display: libmpvTexture tone-mapping for DoVi P5 ($capSummary)',
        doviP5Confidence: confidence,
        mitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
        isExperimentalCompatibilityAttempt: false,
        doviBuildCapability: effectiveCap,
        blockedByMissingLibdoviCapability: false,
      );
    }

    return FiraPlaybackRoutingDecision(
      kernel: FiraActivePlaybackKernel.libmpvTexture,
      reason:
          'Android DoVi P5 on libmpvTexture without build-time libdovi capability ($capSummary): experimental compatibility attempt',
      doviP5Confidence: DoviP5OutputConfidence.experimentalCompatibilityAttempt,
      mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
      isExperimentalCompatibilityAttempt: true,
      doviBuildCapability: effectiveCap,
      blockedByMissingLibdoviCapability: false,
    );
  }

  /// Resolves the initial playback kernel AND structured routing metadata
  /// (confidence, mitigation tier, experimental flag, and reason) before
  /// opening a media item.
  ///
  /// Routing tiers on Android `auto` (precedence: container-probed
  /// [dolbyVisionProfile] / [dolbyVisionCompatId] > URI/title token hints):
  /// - Tier 3 (`androidMedia3`): non-optical, no styled ASS, probed display +
  ///   decoder supports DV profile `P` (`supportsNativeDolbyVisionProfile(P)`),
  ///   or non-DV HDR10/HLG (`supportsNativeHdr10OrHlg`).
  /// - Tier 2 (`androidMpvHdr10`):
  ///   - For DoVi Profile 5: requires HDR10/HDR10+ display AND usable build-time
  ///     `libdovi` capability ([MpvDoviBuildCapability.hasBuildTimeLibdoviPath]
  ///     from [doviBuildCapability] or [MpvDoviCapabilityProbe.cached]). When
  ///     missing or unverified, falls back to `libmpvTexture` marked with
  ///     `isExperimentalCompatibilityAttempt: true`.
  ///   - For base-layer DV profiles (P7 / P8.1 / P8.4): allowed when Media3
  ///     lacks native DV profile `P` (or is blocked by optical/ASS) and the
  ///     probed display supports HDR10 / HDR10+.
  /// - Tier 1 (`libmpvTexture`): SDR displays, unknown DV profile pre-open,
  ///   capability-gated DoVi P5 experimental fallback, or Vulkan/`gpu-next` fallback.
  static FiraPlaybackRoutingDecision resolveInitialKernelDecision({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isDesktop,
    required String title,
    required String uri,
    String? container,
    OpticalDiscLaunchConfig? opticalDisc,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool hasHdrOrDvHint = false,
    int? dolbyVisionProfile,
    int? dolbyVisionCompatId,
    bool windowsNativeHdrAvailable = false,
    bool desktopNativeHdrAvailable = false,
    DesktopHdrCapability? desktopCapabilities,
    FiraAndroidDisplayCapabilities? androidCapabilities,
    MpvDoviBuildCapability? doviBuildCapability,
    bool? isWindows,
  }) {
    final optical = isOpticalDiscTarget(
      uri: uri,
      container: container,
      opticalDisc: opticalDisc,
    );
    final knownDvProfile =
        (dolbyVisionProfile != null && dolbyVisionProfile > 0)
        ? dolbyVisionProfile
        : null;

    if (isAndroid) {
      final effectiveDoviCap =
          doviBuildCapability ?? MpvDoviCapabilityProbe.cached;
      switch (mode) {
        case FiraPlaybackBackendMode.libmpv:
          if (knownDvProfile == 5) {
            final hasLibdovi = effectiveDoviCap?.hasBuildTimeLibdoviPath ?? false;
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.libmpvTexture,
              reason: hasLibdovi
                  ? 'User selected libmpv mode for DoVi P5 (${effectiveDoviCap!.statusSummary})'
                  : 'User selected libmpv mode for DoVi P5 without build-time libdovi capability: experimental compatibility attempt',
              doviP5Confidence: _confidenceFromMpvBuildCap(effectiveDoviCap),
              mitigationTier: hasLibdovi
                  ? DoviP5MitigationTier.libplaceboLibdoviReshaping
                  : DoviP5MitigationTier.unmitigatedFallback,
              isExperimentalCompatibilityAttempt: !hasLibdovi,
              doviBuildCapability: effectiveDoviCap,
            );
          }
          return FiraPlaybackRoutingDecision(
            kernel: FiraActivePlaybackKernel.libmpvTexture,
            reason: 'User selected libmpv backend mode',
            doviBuildCapability: effectiveDoviCap,
          );
        case FiraPlaybackBackendMode.nativeHdr:
          if (optical) {
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.libmpvTexture,
              reason: 'Optical disc target requires libmpv backend',
              doviBuildCapability: effectiveDoviCap,
            );
          }
          return FiraPlaybackRoutingDecision(
            kernel: FiraActivePlaybackKernel.androidMedia3,
            reason: 'User selected nativeHdr backend mode (Android Media3)',
            doviP5Confidence: knownDvProfile == 5
                ? DoviP5OutputConfidence.platformNativeDovi
                : DoviP5OutputConfidence.notApplicable,
            mitigationTier: knownDvProfile == 5
                ? DoviP5MitigationTier.platformNativeDovi
                : DoviP5MitigationTier.unmitigatedFallback,
            doviBuildCapability: effectiveDoviCap,
          );
        case FiraPlaybackBackendMode.auto:
          final styledAss = hasStyledAssSubtitle(externalSubtitles);
          final caps = androidCapabilities ?? _cachedAndroidCapabilities;
          final probed = caps != null && caps.probed;
          final hdr10Display =
              probed &&
              (caps.displaySupportsHdr10 || caps.displaySupportsHdr10Plus);

          // Container-probed Dolby Vision profile takes precedence over token heuristics.
          if (knownDvProfile != null) {
            if (!optical &&
                !styledAss &&
                probed &&
                caps.supportsNativeDolbyVisionProfile(knownDvProfile)) {
              return FiraPlaybackRoutingDecision(
                kernel: FiraActivePlaybackKernel.androidMedia3,
                reason:
                    'Android Media3 hardware Dolby Vision P$knownDvProfile verified',
                doviP5Confidence: knownDvProfile == 5
                    ? DoviP5OutputConfidence.platformNativeDovi
                    : DoviP5OutputConfidence.notApplicable,
                mitigationTier: DoviP5MitigationTier.platformNativeDovi,
                isExperimentalCompatibilityAttempt: false,
                doviBuildCapability: effectiveDoviCap,
              );
            }
            if (knownDvProfile == 5) {
              return _resolveAndroidDoviP5MpvHdr10Gate(
                doviBuildCapability: effectiveDoviCap,
                hdr10Display: hdr10Display,
              );
            }
            if (hdr10Display) {
              return FiraPlaybackRoutingDecision(
                kernel: FiraActivePlaybackKernel.androidMpvHdr10,
                reason:
                    'Android Tier 2 libmpv HDR10 selected for DV P$knownDvProfile base-layer HDR10 output',
                doviBuildCapability: effectiveDoviCap,
              );
            }
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.libmpvTexture,
              reason:
                  'Android SDR/unprobed display: libmpvTexture for DV P$knownDvProfile',
              doviBuildCapability: effectiveDoviCap,
            );
          }

          if (optical || styledAss) {
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.libmpvTexture,
              reason: optical
                  ? 'Optical disc target requires libmpv'
                  : 'Styled ASS subtitle requires libmpv',
              doviBuildCapability: effectiveDoviCap,
            );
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
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.libmpvTexture,
              reason: 'Standard SDR target on libmpvTexture',
              doviBuildCapability: effectiveDoviCap,
            );
          }
          // Unknown DV profile from filename/container hint only: start on libmpv
          // so post-open probing chooses a verified path instead of guessing.
          if (looksDv) {
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.libmpvTexture,
              reason:
                  'Unprobed Dolby Vision token hint: start on libmpvTexture until container profile is confirmed',
              doviBuildCapability: effectiveDoviCap,
            );
          }
          if (probed && caps.supportsNativeHdr10OrHlg) {
            return FiraPlaybackRoutingDecision(
              kernel: FiraActivePlaybackKernel.androidMedia3,
              reason: 'Android Media3 native HDR10/HLG verified',
              doviBuildCapability: effectiveDoviCap,
            );
          }
          return FiraPlaybackRoutingDecision(
            kernel: FiraActivePlaybackKernel.libmpvTexture,
            reason: probed
                ? 'Android display/decoder lacks native HDR10/HLG support'
                : 'Android display capabilities not yet probed',
            doviBuildCapability: effectiveDoviCap,
          );
      }
    }

    if (isDesktop) {
      final hasDesktopBuildLibdovi =
          doviBuildCapability?.hasBuildTimeLibdoviPath ?? false;
      final effectiveIsWindows = isWindows ?? (!kIsWeb && Platform.isWindows);
      if (effectiveIsWindows) {
        final kernel = switch (mode) {
          FiraPlaybackBackendMode.libmpv =>
            FiraActivePlaybackKernel.libmpvTexture,
          FiraPlaybackBackendMode.nativeHdr =>
            FiraActivePlaybackKernel.pcNativeHdrMpv,
          FiraPlaybackBackendMode.auto =>
            (windowsNativeHdrAvailable && knownDvProfile == 5)
                ? FiraActivePlaybackKernel.pcNativeHdrMpv
                : FiraActivePlaybackKernel.libmpvTexture,
        };
        final isExperimentalP5 =
            knownDvProfile == 5 &&
            (kernel != FiraActivePlaybackKernel.pcNativeHdrMpv ||
                !hasDesktopBuildLibdovi);
        return FiraPlaybackRoutingDecision(
          kernel: kernel,
          reason: kernel == FiraActivePlaybackKernel.pcNativeHdrMpv
              ? 'Windows native HDR D3D11 gpu-next surface selected'
              : 'Windows libmpvTexture selected',
          doviP5Confidence: knownDvProfile == 5
              ? (isExperimentalP5
                    ? DoviP5OutputConfidence.experimentalCompatibilityAttempt
                    : _confidenceFromMpvBuildCap(doviBuildCapability))
              : DoviP5OutputConfidence.notApplicable,
          mitigationTier:
              knownDvProfile == 5 &&
                  kernel == FiraActivePlaybackKernel.pcNativeHdrMpv &&
                  hasDesktopBuildLibdovi
              ? DoviP5MitigationTier.libplaceboLibdoviReshaping
              : DoviP5MitigationTier.unmitigatedFallback,
          isExperimentalCompatibilityAttempt: isExperimentalP5,
          doviBuildCapability: doviBuildCapability,
        );
      }
      // macOS EDR (`macos_edr_gl`) / Linux Wayland (`wayland_cm_egl`)
      final desktopCap = desktopCapabilities;
      final desktopHdrActive = desktopCap != null
          ? (desktopCap.supported && desktopCap.active)
          : desktopNativeHdrAvailable;
      final desktopHdrSupported = desktopCap != null
          ? desktopCap.supported
          : true;
      final looksHdrOrDv = targetLooksHdrOrDolbyVision(
        title: title,
        uri: uri,
        container: container,
      );
      final kernel = switch (mode) {
        FiraPlaybackBackendMode.libmpv => FiraActivePlaybackKernel.libmpvTexture,
        FiraPlaybackBackendMode.nativeHdr => desktopHdrSupported
            ? FiraActivePlaybackKernel.pcNativeHdrMpv
            : FiraActivePlaybackKernel.libmpvTexture,
        FiraPlaybackBackendMode.auto =>
          (desktopHdrActive &&
                  (hasHdrOrDvHint || knownDvProfile != null || looksHdrOrDv))
              ? FiraActivePlaybackKernel.pcNativeHdrMpv
              : FiraActivePlaybackKernel.libmpvTexture,
      };
      final isExperimentalP5 =
          knownDvProfile == 5 &&
          (kernel != FiraActivePlaybackKernel.pcNativeHdrMpv ||
              !hasDesktopBuildLibdovi);
      return FiraPlaybackRoutingDecision(
        kernel: kernel,
        reason: kernel == FiraActivePlaybackKernel.pcNativeHdrMpv
            ? 'Desktop native HDR/EDR surface selected'
            : 'Desktop libmpvTexture selected',
        doviP5Confidence: knownDvProfile == 5
            ? (isExperimentalP5
                  ? DoviP5OutputConfidence.experimentalCompatibilityAttempt
                  : _confidenceFromMpvBuildCap(doviBuildCapability))
            : DoviP5OutputConfidence.notApplicable,
        mitigationTier:
            knownDvProfile == 5 &&
                kernel == FiraActivePlaybackKernel.pcNativeHdrMpv &&
                hasDesktopBuildLibdovi
            ? DoviP5MitigationTier.libplaceboLibdoviReshaping
            : DoviP5MitigationTier.unmitigatedFallback,
        isExperimentalCompatibilityAttempt: isExperimentalP5,
        doviBuildCapability: doviBuildCapability,
      );
    }

    return FiraPlaybackRoutingDecision(
      kernel: FiraActivePlaybackKernel.libmpvTexture,
      reason: 'Default libmpvTexture backend',
      doviP5Confidence: knownDvProfile == 5
          ? DoviP5OutputConfidence.experimentalCompatibilityAttempt
          : DoviP5OutputConfidence.notApplicable,
      isExperimentalCompatibilityAttempt: knownDvProfile == 5,
      doviBuildCapability: doviBuildCapability,
    );
  }

  /// Resolves the initial playback kernel before opening a media item.
  ///
  /// Delegates to [resolveInitialKernelDecision] and returns the selected
  /// [FiraActivePlaybackKernel] for backward compatibility with existing callers.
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
    int? dolbyVisionProfile,
    int? dolbyVisionCompatId,
    bool windowsNativeHdrAvailable = false,
    bool desktopNativeHdrAvailable = false,
    DesktopHdrCapability? desktopCapabilities,
    FiraAndroidDisplayCapabilities? androidCapabilities,
    MpvDoviBuildCapability? doviBuildCapability,
    bool? isWindows,
  }) => resolveInitialKernelDecision(
    mode: mode,
    isAndroid: isAndroid,
    isDesktop: isDesktop,
    title: title,
    uri: uri,
    container: container,
    opticalDisc: opticalDisc,
    externalSubtitles: externalSubtitles,
    hasHdrOrDvHint: hasHdrOrDvHint,
    dolbyVisionProfile: dolbyVisionProfile,
    dolbyVisionCompatId: dolbyVisionCompatId,
    windowsNativeHdrAvailable: windowsNativeHdrAvailable,
    desktopNativeHdrAvailable: desktopNativeHdrAvailable,
    desktopCapabilities: desktopCapabilities,
    androidCapabilities: androidCapabilities,
    doviBuildCapability: doviBuildCapability,
    isWindows: isWindows,
  ).kernel;

  /// Async wrapper that probes Android display/codec capabilities, bundled
  /// `libmpv` DoVi capability manifest, Windows HDR availability (for DV P5),
  /// or macOS/Linux EDR/Wayland HDR capability before calling
  /// [resolveInitialKernelDecision].
  static Future<FiraPlaybackRoutingDecision> resolveInitialKernelDecisionAsync({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isDesktop,
    required String title,
    required String uri,
    String? container,
    OpticalDiscLaunchConfig? opticalDisc,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool hasHdrOrDvHint = false,
    int? dolbyVisionProfile,
    int? dolbyVisionCompatId,
    bool? windowsNativeHdrAvailable,
    bool autoWindowsHdr = false,
    bool? isWindows,
    MpvDoviBuildCapability? doviBuildCapability,
    MethodChannel? capabilitiesChannel,
    Future<MpvDoviBuildCapability> Function()? doviCapabilityProbe,
    Future<bool> Function()? windowsNativeHdrProbe,
    Future<DesktopHdrCapability> Function()? desktopHdrProbe,
    MethodChannel? desktopHdrChannel,
  }) async {
    final caps = isAndroid
        ? await probeAndroidCapabilities(
            channel: capabilitiesChannel,
            isAndroidOverride: true,
          )
        : null;
    MpvDoviBuildCapability? effectiveDoviCap = doviBuildCapability;
    if (isAndroid && effectiveDoviCap == null) {
      if (doviCapabilityProbe != null) {
        try {
          effectiveDoviCap = await doviCapabilityProbe();
        } catch (_) {
          effectiveDoviCap = const MpvDoviBuildCapability.unknown();
        }
      } else {
        effectiveDoviCap = await MpvDoviCapabilityProbe.query(
          channel: capabilitiesChannel,
          isAndroidOverride: true,
        );
      }
    }
    final effectiveIsWindows =
        !isAndroid && isDesktop && (isWindows ?? (!kIsWeb && Platform.isWindows));
    var winHdrAvailable = windowsNativeHdrAvailable ?? false;
    if (windowsNativeHdrAvailable == null &&
        effectiveIsWindows &&
        mode == FiraPlaybackBackendMode.auto &&
        dolbyVisionProfile == 5) {
      if (windowsNativeHdrProbe != null) {
        try {
          winHdrAvailable = await windowsNativeHdrProbe();
        } catch (_) {
          winHdrAvailable = false;
        }
      } else {
        try {
          final cap = await PcNativeHdrSurfaceController(
            channel: desktopHdrChannel,
            isWindowsOverride: effectiveIsWindows,
          ).queryHdrCapability();
          winHdrAvailable = cap.active || (autoWindowsHdr && cap.supported);
        } catch (_) {
          winHdrAvailable = false;
        }
      }
    }
    DesktopHdrCapability? desktopCap;
    if (!isAndroid &&
        isDesktop &&
        !effectiveIsWindows &&
        mode != FiraPlaybackBackendMode.libmpv) {
      if (desktopHdrProbe != null) {
        try {
          desktopCap = await desktopHdrProbe();
        } catch (_) {
          desktopCap = const DesktopHdrCapability();
        }
      } else {
        try {
          desktopCap = await PcNativeHdrSurfaceController(
            channel: desktopHdrChannel,
            isWindowsOverride: false,
            isDesktopOverride: true,
          ).queryHdrCapability();
        } catch (_) {
          desktopCap = const DesktopHdrCapability();
        }
      }
    }
    return resolveInitialKernelDecision(
      mode: mode,
      isAndroid: isAndroid,
      isDesktop: isDesktop,
      title: title,
      uri: uri,
      container: container,
      opticalDisc: opticalDisc,
      externalSubtitles: externalSubtitles,
      hasHdrOrDvHint: hasHdrOrDvHint,
      dolbyVisionProfile: dolbyVisionProfile,
      dolbyVisionCompatId: dolbyVisionCompatId,
      windowsNativeHdrAvailable: winHdrAvailable,
      desktopCapabilities: desktopCap,
      androidCapabilities: caps,
      doviBuildCapability: effectiveDoviCap,
      isWindows: isWindows,
    );
  }

  /// Async wrapper returning only the resolved [FiraActivePlaybackKernel].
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
    int? dolbyVisionProfile,
    int? dolbyVisionCompatId,
    bool? windowsNativeHdrAvailable,
    bool autoWindowsHdr = false,
    bool? isWindows,
    MpvDoviBuildCapability? doviBuildCapability,
    MethodChannel? capabilitiesChannel,
    Future<MpvDoviBuildCapability> Function()? doviCapabilityProbe,
    Future<bool> Function()? windowsNativeHdrProbe,
    Future<DesktopHdrCapability> Function()? desktopHdrProbe,
    MethodChannel? desktopHdrChannel,
  }) async => (await resolveInitialKernelDecisionAsync(
    mode: mode,
    isAndroid: isAndroid,
    isDesktop: isDesktop,
    title: title,
    uri: uri,
    container: container,
    opticalDisc: opticalDisc,
    externalSubtitles: externalSubtitles,
    hasHdrOrDvHint: hasHdrOrDvHint,
    dolbyVisionProfile: dolbyVisionProfile,
    dolbyVisionCompatId: dolbyVisionCompatId,
    windowsNativeHdrAvailable: windowsNativeHdrAvailable,
    autoWindowsHdr: autoWindowsHdr,
    isWindows: isWindows,
    doviBuildCapability: doviBuildCapability,
    capabilitiesChannel: capabilitiesChannel,
    doviCapabilityProbe: doviCapabilityProbe,
    windowsNativeHdrProbe: windowsNativeHdrProbe,
    desktopHdrProbe: desktopHdrProbe,
    desktopHdrChannel: desktopHdrChannel,
  )).kernel;

  /// On Android in [FiraPlaybackBackendMode.auto], files without `DV`/`HDR` in their
  /// filename initially open in `libmpv`; once `libmpv` probes Dolby Vision or
  /// HDR10/HLG metadata from the container, this determines whether to escalate
  /// to native Media3 hardware DV/HDR SurfaceView.
  ///
  /// Live [dolbyVisionProfile] takes precedence over container-probed
  /// [targetDolbyVisionProfile].
  static bool shouldAutoEscalateAndroidToMedia3({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isOpticalDisc,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    int? dolbyVisionCompatId,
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

    final effectiveDvProfile =
        (dolbyVisionProfile != null && dolbyVisionProfile > 0)
        ? dolbyVisionProfile
        : ((targetDolbyVisionProfile != null && targetDolbyVisionProfile > 0)
              ? targetDolbyVisionProfile
              : null);
    final gamma = (videoGamma ?? '').trim().toLowerCase();
    final matrix = (colorMatrix ?? '').trim().toLowerCase();
    final isDv = effectiveDvProfile != null || matrix.contains('dolbyvision');
    final isPq = gamma == 'pq' || gamma == 'smpte2084';
    final isHlg = gamma == 'hlg' || gamma == 'arib-std-b67';

    if (!isDv && !isPq && !isHlg) {
      return false;
    }

    final caps = androidCapabilities ?? _cachedAndroidCapabilities;
    if (caps == null || !caps.probed) {
      return false;
    }

    if (isDv) {
      return effectiveDvProfile != null &&
          caps.supportsNativeDolbyVisionProfile(effectiveDvProfile);
    }

    if (isHlg) {
      return caps.supportsNativeHlg || caps.supportsNativeHdr10;
    }

    // PQ / HDR10 / HDR10+
    return caps.supportsNativeHdr10;
  }

  /// Evaluates whether a live Android `libmpvTexture` session in `auto` mode
  /// should escalate to Tier 2 `androidMpvHdr10`, returning a structured
  /// [FiraPlaybackRoutingDecision].
  ///
  /// For Dolby Vision Profile 5, escalation to `androidMpvHdr10` is strictly
  /// gated on [MpvDoviBuildCapability.hasBuildTimeLibdoviPath] (from
  /// [doviBuildCapability] or [MpvDoviCapabilityProbe.cached]). When missing or
  /// unverified, returns `libmpvTexture` with
  /// `isExperimentalCompatibilityAttempt: true` and
  /// `blockedByMissingLibdoviCapability: true`.
  static FiraPlaybackRoutingDecision evaluateAndroidMpvHdr10Escalation({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    bool media3BlockedByOpticalOrAss = false,
    FiraAndroidDisplayCapabilities? androidCapabilities,
    MpvDoviBuildCapability? doviBuildCapability,
  }) {
    final effectiveCap = doviBuildCapability ?? MpvDoviCapabilityProbe.cached;
    if (!isAndroid || alreadyHandedOff || mode != FiraPlaybackBackendMode.auto) {
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.libmpvTexture,
        reason: 'Android Tier 2 escalation ineligible for current mode/platform',
        doviBuildCapability: effectiveCap,
      );
    }
    final effectiveDvProfile =
        (dolbyVisionProfile != null && dolbyVisionProfile > 0)
        ? dolbyVisionProfile
        : ((targetDolbyVisionProfile != null && targetDolbyVisionProfile > 0)
              ? targetDolbyVisionProfile
              : null);
    if (effectiveDvProfile == null) {
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.libmpvTexture,
        reason: 'No Dolby Vision profile detected for Tier 2 escalation',
        doviBuildCapability: effectiveCap,
      );
    }
    final caps = androidCapabilities ?? _cachedAndroidCapabilities;
    if (caps == null || !caps.probed) {
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.libmpvTexture,
        reason: 'Android display capabilities not yet probed',
        doviBuildCapability: effectiveCap,
      );
    }
    if (!media3BlockedByOpticalOrAss &&
        caps.supportsNativeDolbyVisionProfile(effectiveDvProfile)) {
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.libmpvTexture,
        reason:
            'Media3 supports native Dolby Vision P$effectiveDvProfile; skip Tier 2 HDR10 escalation',
        doviBuildCapability: effectiveCap,
      );
    }
    final hdr10Display =
        caps.displaySupportsHdr10 || caps.displaySupportsHdr10Plus;
    if (effectiveDvProfile == 5) {
      return _resolveAndroidDoviP5MpvHdr10Gate(
        doviBuildCapability: effectiveCap,
        hdr10Display: hdr10Display,
      );
    }
    if (hdr10Display) {
      return FiraPlaybackRoutingDecision(
        kernel: FiraActivePlaybackKernel.androidMpvHdr10,
        reason:
            'Android Tier 2 libmpv HDR10 escalation approved for DV P$effectiveDvProfile base-layer HDR10 output',
        doviBuildCapability: effectiveCap,
      );
    }
    return FiraPlaybackRoutingDecision(
      kernel: FiraActivePlaybackKernel.libmpvTexture,
      reason: 'Android display does not report HDR10/HDR10+ support',
      doviBuildCapability: effectiveCap,
    );
  }

  /// Resolves whether a live Android `libmpvTexture` session in `auto` mode
  /// should escalate to Tier 2 `androidMpvHdr10` when Media3 lacks native DV
  /// support (or is ineligible due to optical disc / ASS subtitles), the probed
  /// display supports HDR10 / HDR10+, and (for DoVi P5) bundled `libmpv` has
  /// verified build-time `libdovi` capability (`hasBuildTimeLibdoviPath`).
  static bool shouldAutoEscalateAndroidToMpvHdr10({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    bool media3BlockedByOpticalOrAss = false,
    FiraAndroidDisplayCapabilities? androidCapabilities,
    MpvDoviBuildCapability? doviBuildCapability,
  }) => evaluateAndroidMpvHdr10Escalation(
    mode: mode,
    isAndroid: isAndroid,
    alreadyHandedOff: alreadyHandedOff,
    dolbyVisionProfile: dolbyVisionProfile,
    targetDolbyVisionProfile: targetDolbyVisionProfile,
    media3BlockedByOpticalOrAss: media3BlockedByOpticalOrAss,
    androidCapabilities: androidCapabilities,
    doviBuildCapability: doviBuildCapability,
  ).shouldEscalateToMpvHdr10;

  /// Async wrapper returning the structured [FiraPlaybackRoutingDecision] after
  /// probing Android display capabilities and `libmpv` DoVi capability manifest.
  static Future<FiraPlaybackRoutingDecision>
  evaluateAndroidMpvHdr10EscalationAsync({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    bool media3BlockedByOpticalOrAss = false,
    MpvDoviBuildCapability? doviBuildCapability,
    MethodChannel? capabilitiesChannel,
    Future<MpvDoviBuildCapability> Function()? doviCapabilityProbe,
  }) async {
    final caps = isAndroid
        ? await probeAndroidCapabilities(
            channel: capabilitiesChannel,
            isAndroidOverride: true,
          )
        : null;
    MpvDoviBuildCapability? effectiveDoviCap = doviBuildCapability;
    if (isAndroid && effectiveDoviCap == null) {
      if (doviCapabilityProbe != null) {
        try {
          effectiveDoviCap = await doviCapabilityProbe();
        } catch (_) {
          effectiveDoviCap = const MpvDoviBuildCapability.unknown();
        }
      } else {
        effectiveDoviCap = await MpvDoviCapabilityProbe.query(
          channel: capabilitiesChannel,
          isAndroidOverride: true,
        );
      }
    }
    return evaluateAndroidMpvHdr10Escalation(
      mode: mode,
      isAndroid: isAndroid,
      alreadyHandedOff: alreadyHandedOff,
      dolbyVisionProfile: dolbyVisionProfile,
      targetDolbyVisionProfile: targetDolbyVisionProfile,
      media3BlockedByOpticalOrAss: media3BlockedByOpticalOrAss,
      androidCapabilities: caps,
      doviBuildCapability: effectiveDoviCap,
    );
  }

  /// Async wrapper that probes Android display capabilities and `libmpv` DoVi
  /// capability manifest before deciding whether to auto-escalate playback to
  /// Tier 2 `androidMpvHdr10`.
  static Future<bool> shouldAutoEscalateAndroidToMpvHdr10Async({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    bool media3BlockedByOpticalOrAss = false,
    MpvDoviBuildCapability? doviBuildCapability,
    MethodChannel? capabilitiesChannel,
    Future<MpvDoviBuildCapability> Function()? doviCapabilityProbe,
  }) async => (await evaluateAndroidMpvHdr10EscalationAsync(
    mode: mode,
    isAndroid: isAndroid,
    alreadyHandedOff: alreadyHandedOff,
    dolbyVisionProfile: dolbyVisionProfile,
    targetDolbyVisionProfile: targetDolbyVisionProfile,
    media3BlockedByOpticalOrAss: media3BlockedByOpticalOrAss,
    doviBuildCapability: doviBuildCapability,
    capabilitiesChannel: capabilitiesChannel,
    doviCapabilityProbe: doviCapabilityProbe,
  )).shouldEscalateToMpvHdr10;

  /// Resolves whether a live macOS/Linux `libmpvTexture` session in `auto` mode
  /// should escalate to `pcNativeHdrMpv` (`render_api` EDR / Wayland HDR10)
  /// once post-open video params reveal HDR10, HLG, or Dolby Vision on an
  /// active HDR/EDR display.
  static bool shouldAutoEscalateDesktopToNativeHdr({
    required FiraPlaybackBackendMode mode,
    required bool isDesktop,
    required bool isWindows,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    required String? videoGamma,
    required String? colorMatrix,
    required DesktopHdrCapability? desktopCapabilities,
  }) {
    if (!isDesktop ||
        isWindows ||
        alreadyHandedOff ||
        mode != FiraPlaybackBackendMode.auto) {
      return false;
    }
    if (desktopCapabilities == null ||
        !desktopCapabilities.supported ||
        !desktopCapabilities.active) {
      return false;
    }
    final effectiveDv = (dolbyVisionProfile != null && dolbyVisionProfile > 0)
        ? dolbyVisionProfile
        : ((targetDolbyVisionProfile != null && targetDolbyVisionProfile > 0)
              ? targetDolbyVisionProfile
              : null);
    final gamma = (videoGamma ?? '').trim().toLowerCase();
    final matrix = (colorMatrix ?? '').trim().toLowerCase();
    final isHdrOrDv =
        effectiveDv != null ||
        matrix.contains('dolbyvision') ||
        gamma == 'pq' ||
        gamma == 'smpte2084' ||
        gamma == 'hlg' ||
        gamma == 'arib-std-b67';
    return isHdrOrDv;
  }

  /// Async wrapper that queries macOS EDR / Linux Wayland HDR capability before
  /// deciding whether to auto-escalate a post-open HDR/DV stream to `pcNativeHdrMpv`.
  static Future<bool> shouldAutoEscalateDesktopToNativeHdrAsync({
    required FiraPlaybackBackendMode mode,
    required bool isDesktop,
    required bool isWindows,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    required String? videoGamma,
    required String? colorMatrix,
    Future<DesktopHdrCapability> Function()? desktopHdrProbe,
    MethodChannel? desktopHdrChannel,
  }) async {
    if (!isDesktop ||
        isWindows ||
        alreadyHandedOff ||
        mode != FiraPlaybackBackendMode.auto) {
      return false;
    }
    DesktopHdrCapability cap;
    if (desktopHdrProbe != null) {
      try {
        cap = await desktopHdrProbe();
      } catch (_) {
        cap = const DesktopHdrCapability();
      }
    } else {
      cap = await PcNativeHdrSurfaceController(
        channel: desktopHdrChannel,
        isWindowsOverride: false,
        isDesktopOverride: true,
      ).queryHdrCapability();
    }
    return shouldAutoEscalateDesktopToNativeHdr(
      mode: mode,
      isDesktop: isDesktop,
      isWindows: isWindows,
      alreadyHandedOff: alreadyHandedOff,
      dolbyVisionProfile: dolbyVisionProfile,
      targetDolbyVisionProfile: targetDolbyVisionProfile,
      videoGamma: videoGamma,
      colorMatrix: colorMatrix,
      desktopCapabilities: cap,
    );
  }

  /// Async wrapper that probes Android hardware capabilities before deciding
  /// whether to auto-escalate playback to Media3.
  static Future<bool> shouldAutoEscalateAndroidToMedia3Async({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isOpticalDisc,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    int? dolbyVisionCompatId,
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
      targetDolbyVisionProfile: targetDolbyVisionProfile,
      dolbyVisionCompatId: dolbyVisionCompatId,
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
