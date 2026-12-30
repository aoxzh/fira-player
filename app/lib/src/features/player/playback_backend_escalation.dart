// SPDX-License-Identifier: MPL-2.0
// Post-open HDR/DoVi escalation helpers and live kernel handoff snapshot
// (`FiraKernelHandoffPlan`) split out of `playback_backend_resolver.dart` to
// stay cleanly within the 1000-line architecture guard.

part of 'playback_backend_resolver.dart';

bool _shouldAutoEscalateAndroidToMedia3Part({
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

  final caps =
      androidCapabilities ??
      FiraPlaybackBackendResolver._cachedAndroidCapabilities;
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

FiraPlaybackRoutingDecision _evaluateAndroidMpvHdr10EscalationPart({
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
  final caps =
      androidCapabilities ??
      FiraPlaybackBackendResolver._cachedAndroidCapabilities;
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
    return FiraPlaybackBackendResolver._resolveAndroidDoviP5MpvHdr10Gate(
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

Future<FiraPlaybackRoutingDecision> _evaluateAndroidMpvHdr10EscalationAsyncPart({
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
      ? await FiraPlaybackBackendResolver.probeAndroidCapabilities(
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
  return _evaluateAndroidMpvHdr10EscalationPart(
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

FiraPlaybackRoutingDecision _resolveDesktopInitialKernelDecisionPart({
  required FiraPlaybackBackendMode mode,
  required String title,
  required String uri,
  required String? container,
  required bool hasHdrOrDvHint,
  required int? knownDvProfile,
  required bool windowsNativeHdrAvailable,
  required bool autoWindowsHdr,
  required bool desktopNativeHdrAvailable,
  required DesktopHdrCapability? desktopCapabilities,
  required MpvDoviBuildCapability? doviBuildCapability,
  required bool? isWindows,
}) {
  final hasDesktopBuildLibdovi =
      doviBuildCapability?.hasBuildTimeLibdoviPath ?? false;
  final effectiveIsWindows = isWindows ?? (!kIsWeb && Platform.isWindows);
  final looksHdrOrDv = FiraPlaybackBackendResolver.targetLooksHdrOrDolbyVision(
    title: title,
    uri: uri,
    container: container,
  );
  final hasHdrSignal =
      knownDvProfile != null || hasHdrOrDvHint || looksHdrOrDv;

  if (effectiveIsWindows) {
    final winCap = desktopCapabilities;
    final winHdrReady =
        windowsNativeHdrAvailable ||
        (winCap != null &&
            !winCap.isRenderApi &&
            (winCap.active || (autoWindowsHdr && winCap.supported)));
    final kernel = switch (mode) {
      FiraPlaybackBackendMode.libmpv => FiraActivePlaybackKernel.libmpvTexture,
      FiraPlaybackBackendMode.nativeHdr =>
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      FiraPlaybackBackendMode.auto =>
        (winHdrReady && hasHdrSignal)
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
                : FiraPlaybackBackendResolver._confidenceFromMpvBuildCap(
                    doviBuildCapability,
                  ))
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
  final desktopHdrSupported = desktopCap != null ? desktopCap.supported : true;
  final kernel = switch (mode) {
    FiraPlaybackBackendMode.libmpv => FiraActivePlaybackKernel.libmpvTexture,
    FiraPlaybackBackendMode.nativeHdr => desktopHdrSupported
        ? FiraActivePlaybackKernel.pcNativeHdrMpv
        : FiraActivePlaybackKernel.libmpvTexture,
    FiraPlaybackBackendMode.auto =>
      (desktopHdrActive && hasHdrSignal)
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
              : FiraPlaybackBackendResolver._confidenceFromMpvBuildCap(
                  doviBuildCapability,
                ))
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

bool _probedDesktopStreamLooksHdr({
  required int? dolbyVisionProfile,
  required int? targetDolbyVisionProfile,
  required String? videoGamma,
  required String? colorMatrix,
}) {
  final effectiveDv = (dolbyVisionProfile != null && dolbyVisionProfile > 0)
      ? dolbyVisionProfile
      : ((targetDolbyVisionProfile != null && targetDolbyVisionProfile > 0)
            ? targetDolbyVisionProfile
            : null);
  final gamma = (videoGamma ?? '').trim().toLowerCase();
  final matrix = (colorMatrix ?? '').trim().toLowerCase();
  return effectiveDv != null ||
      matrix.contains('dolbyvision') ||
      gamma == 'pq' ||
      gamma == 'smpte2084' ||
      gamma == 'hlg' ||
      gamma == 'arib-std-b67';
}

bool _shouldAutoEscalateDesktopToNativeHdrPart({
  required FiraPlaybackBackendMode mode,
  required bool isDesktop,
  required bool isWindows,
  required bool alreadyHandedOff,
  required int? dolbyVisionProfile,
  int? targetDolbyVisionProfile,
  required String? videoGamma,
  required String? colorMatrix,
  required DesktopHdrCapability? desktopCapabilities,
  bool autoWindowsHdr = false,
}) {
  if (!isDesktop || alreadyHandedOff || mode != FiraPlaybackBackendMode.auto) {
    return false;
  }
  if (desktopCapabilities == null) {
    return false;
  }
  if (isWindows) {
    // Windows uses D3D11 child HWND (`wid`), never macOS/Linux `render_api`.
    if (desktopCapabilities.isRenderApi) {
      return false;
    }
    final winHdrReady =
        desktopCapabilities.active ||
        (autoWindowsHdr && desktopCapabilities.supported);
    if (!winHdrReady) {
      return false;
    }
  } else if (!desktopCapabilities.supported || !desktopCapabilities.active) {
    return false;
  }
  return _probedDesktopStreamLooksHdr(
    dolbyVisionProfile: dolbyVisionProfile,
    targetDolbyVisionProfile: targetDolbyVisionProfile,
    videoGamma: videoGamma,
    colorMatrix: colorMatrix,
  );
}

Future<bool> _shouldAutoEscalateDesktopToNativeHdrAsyncPart({
  required FiraPlaybackBackendMode mode,
  required bool isDesktop,
  required bool isWindows,
  required bool alreadyHandedOff,
  required int? dolbyVisionProfile,
  int? targetDolbyVisionProfile,
  required String? videoGamma,
  required String? colorMatrix,
  bool autoWindowsHdr = false,
  Future<DesktopHdrCapability> Function()? desktopHdrProbe,
  MethodChannel? desktopHdrChannel,
}) async {
  if (!isDesktop || alreadyHandedOff || mode != FiraPlaybackBackendMode.auto) {
    return false;
  }
  if (!_probedDesktopStreamLooksHdr(
    dolbyVisionProfile: dolbyVisionProfile,
    targetDolbyVisionProfile: targetDolbyVisionProfile,
    videoGamma: videoGamma,
    colorMatrix: colorMatrix,
  )) {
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
      isWindowsOverride: isWindows,
      isDesktopOverride: true,
    ).queryHdrCapability();
  }
  return _shouldAutoEscalateDesktopToNativeHdrPart(
    mode: mode,
    isDesktop: isDesktop,
    isWindows: isWindows,
    alreadyHandedOff: alreadyHandedOff,
    dolbyVisionProfile: dolbyVisionProfile,
    targetDolbyVisionProfile: targetDolbyVisionProfile,
    videoGamma: videoGamma,
    colorMatrix: colorMatrix,
    desktopCapabilities: cap,
    autoWindowsHdr: autoWindowsHdr,
  );
}

Future<bool> _shouldAutoEscalateAndroidToMedia3AsyncPart({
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
      ? await FiraPlaybackBackendResolver.probeAndroidCapabilities(
          channel: capabilitiesChannel,
          isAndroidOverride: true,
        )
      : null;
  return _shouldAutoEscalateAndroidToMedia3Part(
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
