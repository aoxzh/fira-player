// SPDX-License-Identifier: MPL-2.0
// Stage 3: Standalone playback recovery & resilience controller replacing
// scattered recovery timers and guards across `video_player_page_*.dart`.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'mpv_error_resilience.dart';
import 'playback_session_controller.dart';
import 'stream_resilience_guard.dart';

/// Result of a generation-guarded direct-link expiry refresh attempt.
@immutable
class GuardedDirectLinkRefreshResult {
  const GuardedDirectLinkRefreshResult({
    required this.stale,
    this.result,
  });

  final bool stale;
  final DirectLinkRefreshResult? result;

  bool get didRefresh => !stale && (result?.didRefresh ?? false);
  bool get inFlight =>
      !stale && result?.status == DirectLinkRefreshStatus.inFlight;
}

/// Owns stream error self-healing, direct-link expiry refresh coordination, and
/// sliding-window stall detection, strictly guarded by [PlaybackSessionController]
/// generation tokens.
class PlaybackRecoveryController {
  PlaybackRecoveryController({
    required this.sessionController,
    MpvStreamErrorSelfHealState? errorSelfHeal,
    DirectLinkExpiryRefreshGuard? directLinkRefreshGuard,
    StreamStallDowngradeGuard? stallDowngradeGuard,
  }) : errorSelfHeal = errorSelfHeal ?? MpvStreamErrorSelfHealState(),
       directLinkRefreshGuard =
           directLinkRefreshGuard ?? DirectLinkExpiryRefreshGuard(),
       stallDowngradeGuard =
           stallDowngradeGuard ?? StreamStallDowngradeGuard();

  final PlaybackSessionController sessionController;
  final MpvStreamErrorSelfHealState errorSelfHeal;
  final DirectLinkExpiryRefreshGuard directLinkRefreshGuard;
  final StreamStallDowngradeGuard stallDowngradeGuard;

  Timer? _stallCheckTimer;
  bool _disposed = false;

  void reset({
    String? mediaKey,
    bool resetDirectLinkBudget = false,
  }) {
    errorSelfHeal.reset();
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
    stallDowngradeGuard.notifySeek();
    if (resetDirectLinkBudget && mediaKey != null && mediaKey.isNotEmpty) {
      directLinkRefreshGuard.reset(mediaKey);
    }
  }

  void notifySeekStarted() {
    errorSelfHeal.notifySeekStarted();
    stallDowngradeGuard.notifySeek();
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
  }

  void clearError() {
    errorSelfHeal.clearError();
  }

  bool onPositionTick({
    required Duration position,
    required bool isPlaying,
    required bool isBuffering,
    required bool hasVideoFrame,
    required double playbackSpeed,
  }) => errorSelfHeal.onPositionTick(
    position: position,
    isPlaying: isPlaying,
    isBuffering: isBuffering,
    hasVideoFrame: hasVideoFrame,
    playbackSpeed: playbackSpeed,
  );

  String? evaluateMpvError(
    String message, {
    required bool activelyRendering,
  }) => errorSelfHeal.onError(message, activelyRendering: activelyRendering);

  bool canAttemptDirectLinkRefresh({
    required String mediaKey,
    required String errorMessage,
  }) =>
      DirectLinkExpiryRefreshGuard.isExpiryError(errorMessage: errorMessage) &&
      !directLinkRefreshGuard.isExhausted(mediaKey);

  /// Runs a 1-shot direct-link expiry refresh guarded by [sessionGeneration].
  /// Returns `stale: true` if the session advanced or disposed during `await`.
  Future<GuardedDirectLinkRefreshResult> tryRefreshDirectLink({
    required int sessionGeneration,
    required String mediaKey,
    required String errorMessage,
    required Future<String?> Function() refreshLink,
  }) async {
    if (_disposed || !sessionController.isCurrentGeneration(sessionGeneration)) {
      return const GuardedDirectLinkRefreshResult(stale: true);
    }
    final res = await directLinkRefreshGuard.tryRefresh(
      mediaKey: mediaKey,
      errorMessage: errorMessage,
      refreshLink: refreshLink,
    );
    if (_disposed || !sessionController.isCurrentGeneration(sessionGeneration)) {
      return const GuardedDirectLinkRefreshResult(stale: true);
    }
    return GuardedDirectLinkRefreshResult(stale: false, result: res);
  }

  StallDowngradeDecision onBufferingChanged({
    required int sessionGeneration,
    required bool buffering,
    required bool isMedia3,
    required bool isPlayingOrDesired,
    required int? Function() estimateBitrateKbps,
    required bool Function() isStillBuffering,
    required void Function(StallDowngradeDecision decision) onDelayedDowngrade,
  }) {
    if (!isMedia3) {
      errorSelfHeal.notifyBufferingChanged(buffering);
    }
    final decision = stallDowngradeGuard.onBufferingChanged(
      buffering: buffering,
      isPlaying: isPlayingOrDesired,
      currentBitrateKbps: estimateBitrateKbps(),
    );
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
    if (!_disposed && buffering && isPlayingOrDesired) {
      _stallCheckTimer = Timer(
        stallDowngradeGuard.minStallDuration +
            const Duration(milliseconds: 150),
        () {
          if (_disposed ||
              !sessionController.isCurrentGeneration(sessionGeneration) ||
              !isStillBuffering()) {
            return;
          }
          final active = stallDowngradeGuard.checkActiveStall(
            currentBitrateKbps: estimateBitrateKbps(),
          );
          if (active.shouldDowngrade) {
            onDelayedDowngrade(active);
          }
        },
      );
    }
    return decision;
  }

  void markDowngradeHandled() {
    stallDowngradeGuard.markDowngradeHandled();
  }

  void cancelTimers() {
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancelTimers();
  }
}
