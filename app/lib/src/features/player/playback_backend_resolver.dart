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
import 'pc_native_hdr_surface.dart';
import 'playback_backend_types.dart';
import 'player_engine_types.dart';

export 'playback_backend_types.dart';

/// Pure routing helper deciding initial kernel, auto-escalation to Android Media3,
/// Android Tier 2 HDR10, and macOS/Linux native HDR, plus safe fallback to `libmpv`.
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
  /// Routing tiers on Android `auto` (precedence: container-probed
  /// [dolbyVisionProfile] / [dolbyVisionCompatId] > URI/title token hints):
  /// - Tier 3 (`androidMedia3`): non-optical, no styled ASS, probed display +
  ///   decoder supports DV profile `P` (`supportsNativeDolbyVisionProfile(P)`),
  ///   or non-DV HDR10/HLG (`supportsNativeHdr10OrHlg`).
  /// - Tier 2 (`androidMpvHdr10`): known DV profile (including P5, optical, or
  ///   styled ASS) when Media3 lacks native DV profile `P` AND the probed
  ///   display supports HDR10 / HDR10+.
  /// - Tier 1 (`libmpvTexture`): SDR displays, unknown DV profile pre-open, or
  ///   fallback when Vulkan/`gpu-next` fails to initialize.
  ///
  /// On Windows `auto`: defaults to [FiraActivePlaybackKernel.libmpvTexture]
  /// unless [windowsNativeHdrAvailable] is `true` for Dolby Vision Profile 5.
  ///
  /// On macOS / Linux `auto`: probes display HDR/EDR capability and selects
  /// [FiraActivePlaybackKernel.pcNativeHdrMpv] (`render_api`) ONLY when the
  /// active display has HDR/EDR enabled (`cap.active`) AND the target has an
  /// HDR/Dolby Vision signal (keeping SDR displays & X11 safely on Tier 1).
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
      switch (mode) {
        case FiraPlaybackBackendMode.libmpv:
          return FiraActivePlaybackKernel.libmpvTexture;
        case FiraPlaybackBackendMode.nativeHdr:
          if (optical) return FiraActivePlaybackKernel.libmpvTexture;
          return FiraActivePlaybackKernel.androidMedia3;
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
              return FiraActivePlaybackKernel.androidMedia3;
            }
            if (hdr10Display) {
              return FiraActivePlaybackKernel.androidMpvHdr10;
            }
            return FiraActivePlaybackKernel.libmpvTexture;
          }

          if (optical || styledAss) {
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
          // Unknown DV profile from filename/container hint only: start on libmpv
          // so post-open probing chooses a verified path instead of guessing.
          if (looksDv) {
            return FiraActivePlaybackKernel.libmpvTexture;
          }
          if (probed) {
            return caps.supportsNativeHdr10OrHlg
                ? FiraActivePlaybackKernel.androidMedia3
                : FiraActivePlaybackKernel.libmpvTexture;
          }
          return FiraActivePlaybackKernel.libmpvTexture;
      }
    }

    if (isDesktop) {
      final effectiveIsWindows = isWindows ?? (!kIsWeb && Platform.isWindows);
      if (effectiveIsWindows) {
        return switch (mode) {
          FiraPlaybackBackendMode.libmpv =>
            FiraActivePlaybackKernel.libmpvTexture,
          FiraPlaybackBackendMode.nativeHdr =>
            FiraActivePlaybackKernel.pcNativeHdrMpv,
          FiraPlaybackBackendMode.auto =>
            (windowsNativeHdrAvailable && knownDvProfile == 5)
                ? FiraActivePlaybackKernel.pcNativeHdrMpv
                : FiraActivePlaybackKernel.libmpvTexture,
        };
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
      return switch (mode) {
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
    }

    return FiraActivePlaybackKernel.libmpvTexture;
  }

  /// Async wrapper that probes Android display/codec capabilities, Windows HDR
  /// availability (for DV P5), or macOS/Linux EDR/Wayland HDR capability before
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
    int? dolbyVisionProfile,
    int? dolbyVisionCompatId,
    bool? windowsNativeHdrAvailable,
    bool autoWindowsHdr = false,
    bool? isWindows,
    MethodChannel? capabilitiesChannel,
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
      dolbyVisionProfile: dolbyVisionProfile,
      dolbyVisionCompatId: dolbyVisionCompatId,
      windowsNativeHdrAvailable: winHdrAvailable,
      desktopCapabilities: desktopCap,
      androidCapabilities: caps,
      isWindows: isWindows,
    );
  }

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

  /// Resolves whether a live Android `libmpvTexture` session in `auto` mode
  /// should escalate to Tier 2 `androidMpvHdr10` when Media3 lacks native DV
  /// support (or is ineligible due to optical disc / ASS subtitles) and the
  /// probed display supports HDR10 / HDR10+.
  static bool shouldAutoEscalateAndroidToMpvHdr10({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    bool media3BlockedByOpticalOrAss = false,
    FiraAndroidDisplayCapabilities? androidCapabilities,
  }) {
    if (!isAndroid || alreadyHandedOff || mode != FiraPlaybackBackendMode.auto) {
      return false;
    }
    final effectiveDvProfile =
        (dolbyVisionProfile != null && dolbyVisionProfile > 0)
        ? dolbyVisionProfile
        : ((targetDolbyVisionProfile != null && targetDolbyVisionProfile > 0)
              ? targetDolbyVisionProfile
              : null);
    if (effectiveDvProfile == null) return false;
    final caps = androidCapabilities ?? _cachedAndroidCapabilities;
    if (caps == null || !caps.probed) return false;
    if (!media3BlockedByOpticalOrAss &&
        caps.supportsNativeDolbyVisionProfile(effectiveDvProfile)) {
      return false;
    }
    return caps.displaySupportsHdr10 || caps.displaySupportsHdr10Plus;
  }

  /// Async wrapper that probes Android display capabilities before deciding
  /// whether to auto-escalate playback to Tier 2 `androidMpvHdr10`.
  static Future<bool> shouldAutoEscalateAndroidToMpvHdr10Async({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    int? targetDolbyVisionProfile,
    bool media3BlockedByOpticalOrAss = false,
    MethodChannel? capabilitiesChannel,
  }) async {
    final caps = isAndroid
        ? await probeAndroidCapabilities(
            channel: capabilitiesChannel,
            isAndroidOverride: true,
          )
        : null;
    return shouldAutoEscalateAndroidToMpvHdr10(
      mode: mode,
      isAndroid: isAndroid,
      alreadyHandedOff: alreadyHandedOff,
      dolbyVisionProfile: dolbyVisionProfile,
      targetDolbyVisionProfile: targetDolbyVisionProfile,
      media3BlockedByOpticalOrAss: media3BlockedByOpticalOrAss,
      androidCapabilities: caps,
    );
  }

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
