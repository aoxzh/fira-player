// Smart cross-platform playback kernel routing between:
// - Android native Media3 / ExoPlayer (SurfaceView hardware `video/dolby-vision` & 10-bit HDR)
// - PC native `vo=gpu-next` HDR surface (Windows D3D11 child HWND / macOS Metal EDR / Linux X11)
// - Standard `libmpv` Flutter texture (`media_kit`, full ASS / shaders / optical disc menus).

import '../../bridge/fira_core_service.dart';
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

/// Pure routing helper deciding initial kernel, auto-escalation to Android Media3,
/// and safe fallback to `libmpv`.
class FiraPlaybackBackendResolver {
  const FiraPlaybackBackendResolver._();

  static final RegExp _hdrOrDvTokenRe = RegExp(
    r'(?:^|[\s._\-\[\(\/])(dolby[\s._-]*vision|dovi|dv|dvh1|dvhe|hdr10\+?|hdr|hlg|pq10)(?:$|[\s._\-\]\)\/])',
    caseSensitive: false,
  );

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

  /// Returns `true` when the target is an optical disc stream (`bd://` / `dvd://`)
  /// that requires `libmpv` + `libbluray` / `libdvdnav`.
  static bool isOpticalDiscTarget({
    required String uri,
    OpticalDiscLaunchConfig? opticalDisc,
  }) {
    if (opticalDisc != null) return true;
    final lower = uri.trim().toLowerCase();
    return lower.startsWith('bd://') || lower.startsWith('dvd://');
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
  }) {
    final optical = isOpticalDiscTarget(uri: uri, opticalDisc: opticalDisc);
    if (isAndroid) {
      if (optical) return FiraActivePlaybackKernel.libmpvTexture;
      return switch (mode) {
        FiraPlaybackBackendMode.libmpv => FiraActivePlaybackKernel.libmpvTexture,
        FiraPlaybackBackendMode.nativeHdr =>
          FiraActivePlaybackKernel.androidMedia3,
        FiraPlaybackBackendMode.auto =>
          (!hasStyledAssSubtitle(externalSubtitles) &&
                  (hasHdrOrDvHint ||
                      targetLooksHdrOrDolbyVision(
                        title: title,
                        uri: uri,
                        container: container,
                      )))
              ? FiraActivePlaybackKernel.androidMedia3
              : FiraActivePlaybackKernel.libmpvTexture,
      };
    }

    if (isDesktop) {
      return switch (mode) {
        FiraPlaybackBackendMode.libmpv => FiraActivePlaybackKernel.libmpvTexture,
        FiraPlaybackBackendMode.auto || FiraPlaybackBackendMode.nativeHdr =>
          FiraActivePlaybackKernel.pcNativeHdrMpv,
      };
    }

    return FiraActivePlaybackKernel.libmpvTexture;
  }

  /// On Android in [FiraPlaybackBackendMode.auto], files without `DV`/`HDR` in their
  /// filename (e.g. `Pachinko - S02E07.mp4`) initially open in `libmpv`; once `libmpv`
  /// probes Dolby Vision or HDR10/HLG metadata from the container, this determines
  /// whether to seamlessly escalate to native Media3 hardware DV/HDR SurfaceView.
  static bool shouldAutoEscalateAndroidToMedia3({
    required FiraPlaybackBackendMode mode,
    required bool isAndroid,
    required bool isOpticalDisc,
    required bool alreadyHandedOff,
    required int? dolbyVisionProfile,
    required String? videoGamma,
    required String? colorMatrix,
    required bool activeSubtitleIsAss,
  }) {
    if (!isAndroid ||
        isOpticalDisc ||
        alreadyHandedOff ||
        activeSubtitleIsAss ||
        mode != FiraPlaybackBackendMode.auto) {
      return false;
    }
    if (dolbyVisionProfile != null && dolbyVisionProfile > 0) {
      return true;
    }
    final gamma = (videoGamma ?? '').trim().toLowerCase();
    final matrix = (colorMatrix ?? '').trim().toLowerCase();
    if (matrix.contains('dolbyvision')) return true;
    if (gamma == 'pq' ||
        gamma == 'smpte2084' ||
        gamma == 'hlg' ||
        gamma == 'arib-std-b67') {
      return true;
    }
    return false;
  }
}
