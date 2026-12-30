// SPDX-License-Identifier: MPL-2.0
// Immutable playback session domain models (Stage 1):
// `PlaybackSessionId`, `PlaybackBackendLifecycleState`, `PlaybackIntent`,
// `PlaybackState`, `PlaybackBackendState`, `PlaybackRecoveryState`,
// `PlaybackSession`, and re-exported `PlaybackDeliveryContext`.

import 'package:flutter/foundation.dart';

import '../../bridge/fira_core_service.dart';
import 'dovi_p5_fallback_shader.dart';
import 'dovi_p5_mpv_applier.dart';
import 'mpv_dovi_build_capability.dart';
import 'playback_backend_types.dart';
import 'player_cinema_drawers.dart';

export '../../bridge/fira_library_bridge_ext.dart'
    show PlaybackDeliveryContext, extractLoopbackProxyCredentialToken;

/// Monotonic session identity token used to drop stale async callbacks after
/// any open, reopen, kernel handoff, quality switch, episode switch,
/// direct-link refresh, or error recovery transition.
@immutable
class PlaybackSessionId {
  const PlaybackSessionId({
    required this.generation,
    this.tag = 'initial',
  });

  final int generation;
  final String tag;

  PlaybackSessionId next({String tag = 'transition'}) =>
      PlaybackSessionId(generation: generation + 1, tag: tag);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlaybackSessionId &&
          other.generation == generation &&
          other.tag == tag;

  @override
  int get hashCode => Object.hash(generation, tag);

  @override
  String toString() => 'PlaybackSessionId(gen=$generation, tag=$tag)';
}

/// Explicit lifecycle state machine for playback backends (`Media3` & `libmpv`).
///
/// `open()` returning only transitions to [opening]; a backend is NOT ready /
/// usable until [firstFrame] (or [playing]) is confirmed.
enum PlaybackBackendLifecycleState {
  created('created'),
  opening('opening'),
  prepared('prepared'),
  firstFrame('first_frame'),
  playing('playing'),
  failed('failed'),
  disposing('disposing');

  const PlaybackBackendLifecycleState(this.wireValue);

  final String wireValue;

  bool get isUsable =>
      this == PlaybackBackendLifecycleState.firstFrame ||
      this == PlaybackBackendLifecycleState.playing;

  bool get isTerminal =>
      this == PlaybackBackendLifecycleState.failed ||
      this == PlaybackBackendLifecycleState.disposing;

  static PlaybackBackendLifecycleState? tryParse(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase().replaceAll('-', '_');
    return switch (norm) {
      'created' => PlaybackBackendLifecycleState.created,
      'opening' => PlaybackBackendLifecycleState.opening,
      'prepared' || 'ready' => PlaybackBackendLifecycleState.prepared,
      'first_frame' || 'firstframe' => PlaybackBackendLifecycleState.firstFrame,
      'playing' => PlaybackBackendLifecycleState.playing,
      'failed' || 'error' => PlaybackBackendLifecycleState.failed,
      'disposing' || 'disposed' || 'released' =>
        PlaybackBackendLifecycleState.disposing,
      _ => null,
    };
  }
}

/// Caller's desired playback intent for the active session.
@immutable
class PlaybackIntent {
  const PlaybackIntent({
    required this.target,
    required this.activeUri,
    this.httpHeaders,
    this.autoPlay = true,
    this.desiredPlaying = true,
    this.startPosition = Duration.zero,
    this.startFromBeginning = false,
    this.qualityPreset = PlayerQualityPreset.original,
    this.initialAudioIndex,
    this.initialSubtitleIndex,
  });

  final FiraPlaybackTarget target;
  final String activeUri;
  final Map<String, String>? httpHeaders;
  final bool autoPlay;
  final bool desiredPlaying;
  final Duration startPosition;
  final bool startFromBeginning;
  final PlayerQualityPreset qualityPreset;
  final int? initialAudioIndex;
  final int? initialSubtitleIndex;

  PlaybackIntent copyWith({
    FiraPlaybackTarget? target,
    String? activeUri,
    Map<String, String>? httpHeaders,
    bool clearHttpHeaders = false,
    bool? autoPlay,
    bool? desiredPlaying,
    Duration? startPosition,
    bool? startFromBeginning,
    PlayerQualityPreset? qualityPreset,
    int? initialAudioIndex,
    int? initialSubtitleIndex,
  }) => PlaybackIntent(
    target: target ?? this.target,
    activeUri: activeUri ?? this.activeUri,
    httpHeaders: clearHttpHeaders ? null : (httpHeaders ?? this.httpHeaders),
    autoPlay: autoPlay ?? this.autoPlay,
    desiredPlaying: desiredPlaying ?? this.desiredPlaying,
    startPosition: startPosition ?? this.startPosition,
    startFromBeginning: startFromBeginning ?? this.startFromBeginning,
    qualityPreset: qualityPreset ?? this.qualityPreset,
    initialAudioIndex: initialAudioIndex ?? this.initialAudioIndex,
    initialSubtitleIndex: initialSubtitleIndex ?? this.initialSubtitleIndex,
  );
}

/// Core runtime transport state for the active playback session.
@immutable
class PlaybackState {
  const PlaybackState({
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffer = Duration.zero,
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.speed = 1.0,
    this.volume = 100.0,
    this.videoWidth,
    this.videoHeight,
    this.errorMessage,
  });

  final Duration position;
  final Duration duration;
  final Duration buffer;
  final bool playing;
  final bool buffering;
  final bool completed;
  final double speed;
  final double volume;
  final int? videoWidth;
  final int? videoHeight;
  final String? errorMessage;

  bool get hasVideoDimensions =>
      (videoWidth ?? 0) > 0 && (videoHeight ?? 0) > 0;

  PlaybackState copyWith({
    Duration? position,
    Duration? duration,
    Duration? buffer,
    bool? playing,
    bool? buffering,
    bool? completed,
    double? speed,
    double? volume,
    int? videoWidth,
    int? videoHeight,
    String? errorMessage,
    bool clearError = false,
  }) => PlaybackState(
    position: position ?? this.position,
    duration: duration ?? this.duration,
    buffer: buffer ?? this.buffer,
    playing: playing ?? this.playing,
    buffering: buffering ?? this.buffering,
    completed: completed ?? this.completed,
    speed: speed ?? this.speed,
    volume: volume ?? this.volume,
    videoWidth: videoWidth ?? this.videoWidth,
    videoHeight: videoHeight ?? this.videoHeight,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

/// Active backend kernel & lifecycle state consolidated out of `_VideoPlayerPageState`.
@immutable
class PlaybackBackendState {
  const PlaybackBackendState({
    this.activeKernel = FiraActivePlaybackKernel.libmpvTexture,
    this.lifecycleState = PlaybackBackendLifecycleState.created,
    this.backendGeneration = 0,
    this.firstFrameRendered = false,
    this.kernelHandedOff = false,
    this.switchingKernel = false,
    this.checkingDv5Fix = false,
    this.androidMpvHdrFallbackAttempted = false,
    this.pcNativeHdrFallbackAttempted = false,
    this.lastErrorCode,
    this.lastErrorMessage,
    this.routingDecision,
    this.doviP5FixOutcome,
  });

  final FiraActivePlaybackKernel activeKernel;
  final PlaybackBackendLifecycleState lifecycleState;
  final int backendGeneration;
  final bool firstFrameRendered;
  final bool kernelHandedOff;
  final bool switchingKernel;
  final bool checkingDv5Fix;
  final bool androidMpvHdrFallbackAttempted;
  final bool pcNativeHdrFallbackAttempted;
  final String? lastErrorCode;
  final String? lastErrorMessage;
  final FiraPlaybackRoutingDecision? routingDecision;
  final DoviP5FixOutcome? doviP5FixOutcome;

  bool get isUsable => lifecycleState.isUsable || firstFrameRendered;

  bool get isExperimentalCompatibilityAttempt =>
      routingDecision?.isExperimentalCompatibilityAttempt ?? false;

  bool get blockedByMissingLibdoviCapability =>
      routingDecision?.blockedByMissingLibdoviCapability ?? false;

  MpvDoviBuildCapability? get doviBuildCapability =>
      doviP5FixOutcome?.buildCapability ?? routingDecision?.doviBuildCapability;

  DoviP5MitigationTier? get activeDoviP5MitigationTier {
    final outcome = doviP5FixOutcome;
    if (outcome != null &&
        (outcome.resolvedProfile == 5 ||
            outcome.result == DoviP5FixResult.libplaceboGpuNext ||
            outcome.result == DoviP5FixResult.portableGlslShader)) {
      return outcome.mitigationTier;
    }
    final decision = routingDecision;
    if (decision != null &&
        decision.doviP5Confidence != DoviP5OutputConfidence.notApplicable) {
      return decision.mitigationTier;
    }
    return null;
  }

  PlaybackBackendState copyWith({
    FiraActivePlaybackKernel? activeKernel,
    PlaybackBackendLifecycleState? lifecycleState,
    int? backendGeneration,
    bool? firstFrameRendered,
    bool? kernelHandedOff,
    bool? switchingKernel,
    bool? checkingDv5Fix,
    bool? androidMpvHdrFallbackAttempted,
    bool? pcNativeHdrFallbackAttempted,
    String? lastErrorCode,
    String? lastErrorMessage,
    bool clearError = false,
    FiraPlaybackRoutingDecision? routingDecision,
    bool clearRoutingDecision = false,
    DoviP5FixOutcome? doviP5FixOutcome,
    bool clearDoviP5FixOutcome = false,
  }) => PlaybackBackendState(
    activeKernel: activeKernel ?? this.activeKernel,
    lifecycleState: lifecycleState ?? this.lifecycleState,
    backendGeneration: backendGeneration ?? this.backendGeneration,
    firstFrameRendered: firstFrameRendered ?? this.firstFrameRendered,
    kernelHandedOff: kernelHandedOff ?? this.kernelHandedOff,
    switchingKernel: switchingKernel ?? this.switchingKernel,
    checkingDv5Fix: checkingDv5Fix ?? this.checkingDv5Fix,
    androidMpvHdrFallbackAttempted:
        androidMpvHdrFallbackAttempted ?? this.androidMpvHdrFallbackAttempted,
    pcNativeHdrFallbackAttempted:
        pcNativeHdrFallbackAttempted ?? this.pcNativeHdrFallbackAttempted,
    lastErrorCode: clearError ? null : (lastErrorCode ?? this.lastErrorCode),
    lastErrorMessage: clearError
        ? null
        : (lastErrorMessage ?? this.lastErrorMessage),
    routingDecision: clearRoutingDecision
        ? null
        : (routingDecision ?? this.routingDecision),
    doviP5FixOutcome: clearDoviP5FixOutcome
        ? null
        : (doviP5FixOutcome ?? this.doviP5FixOutcome),
  );
}

/// Consolidated transition & error-recovery flags (eliminating boolean lock
/// sprawl on `_VideoPlayerPageState`).
@immutable
class PlaybackRecoveryState {
  const PlaybackRecoveryState({
    this.switchingEpisode = false,
    this.switchingQuality = false,
    this.handingOffToReplacement = false,
    this.refreshingDirectLink = false,
    this.recoveringFromError = false,
    this.retryCount = 0,
    this.lastRecoveryReason,
  });

  final bool switchingEpisode;
  final bool switchingQuality;
  final bool handingOffToReplacement;
  final bool refreshingDirectLink;
  final bool recoveringFromError;
  final int retryCount;
  final String? lastRecoveryReason;

  bool get hasActiveTransition =>
      switchingEpisode ||
      switchingQuality ||
      handingOffToReplacement ||
      refreshingDirectLink ||
      recoveringFromError;

  PlaybackRecoveryState copyWith({
    bool? switchingEpisode,
    bool? switchingQuality,
    bool? handingOffToReplacement,
    bool? refreshingDirectLink,
    bool? recoveringFromError,
    int? retryCount,
    String? lastRecoveryReason,
  }) => PlaybackRecoveryState(
    switchingEpisode: switchingEpisode ?? this.switchingEpisode,
    switchingQuality: switchingQuality ?? this.switchingQuality,
    handingOffToReplacement:
        handingOffToReplacement ?? this.handingOffToReplacement,
    refreshingDirectLink: refreshingDirectLink ?? this.refreshingDirectLink,
    recoveringFromError: recoveringFromError ?? this.recoveringFromError,
    retryCount: retryCount ?? this.retryCount,
    lastRecoveryReason: lastRecoveryReason ?? this.lastRecoveryReason,
  );
}

/// Unified root snapshot of an active playback session.
@immutable
class PlaybackSession {
  const PlaybackSession({
    required this.id,
    required this.intent,
    required this.deliveryContext,
    this.playback = const PlaybackState(),
    this.backend = const PlaybackBackendState(),
    this.recovery = const PlaybackRecoveryState(),
    this.streamInfo,
    required this.createdAt,
  });

  factory PlaybackSession.initial({
    required FiraPlaybackTarget target,
    Map<String, String>? httpHeaders,
    bool autoPlay = true,
    bool startFromBeginning = false,
    int? initialAudioIndex,
    int? initialSubtitleIndex,
    DateTime? createdAt,
  }) {
    final delivery =
        target.deliveryContext ??
        PlaybackDeliveryContext.fromLegacyTarget(target);
    final resumePos = startFromBeginning
        ? Duration.zero
        : Duration(milliseconds: target.resumePositionMs.clamp(0, 1 << 40));
    return PlaybackSession(
      id: const PlaybackSessionId(generation: 1, tag: 'initial'),
      intent: PlaybackIntent(
        target: target,
        activeUri: target.uri,
        httpHeaders: httpHeaders,
        autoPlay: autoPlay,
        desiredPlaying: autoPlay,
        startPosition: resumePos,
        startFromBeginning: startFromBeginning,
        initialAudioIndex: initialAudioIndex,
        initialSubtitleIndex: initialSubtitleIndex,
      ),
      deliveryContext: delivery,
      streamInfo: delivery.isExplicit
          ? FiraPlaybackStreamInfo.fromDeliveryContext(
              delivery,
              uri: target.uri,
              container: target.container,
              versionLabel: target.title,
            )
          : null,
      createdAt: createdAt ?? DateTime.now(),
    );
  }

  final PlaybackSessionId id;
  final PlaybackIntent intent;
  final PlaybackDeliveryContext deliveryContext;
  final PlaybackState playback;
  final PlaybackBackendState backend;
  final PlaybackRecoveryState recovery;
  final FiraPlaybackStreamInfo? streamInfo;
  final DateTime createdAt;

  int get generation => id.generation;
  bool get isTransitioning =>
      backend.switchingKernel || recovery.hasActiveTransition;
  bool get isBackendUsable => backend.isUsable;

  PlaybackSession copyWith({
    PlaybackSessionId? id,
    PlaybackIntent? intent,
    PlaybackDeliveryContext? deliveryContext,
    PlaybackState? playback,
    PlaybackBackendState? backend,
    PlaybackRecoveryState? recovery,
    FiraPlaybackStreamInfo? streamInfo,
    bool clearStreamInfo = false,
  }) => PlaybackSession(
    id: id ?? this.id,
    intent: intent ?? this.intent,
    deliveryContext: deliveryContext ?? this.deliveryContext,
    playback: playback ?? this.playback,
    backend: backend ?? this.backend,
    recovery: recovery ?? this.recovery,
    streamInfo: clearStreamInfo ? null : (streamInfo ?? this.streamInfo),
    createdAt: createdAt,
  );
}
