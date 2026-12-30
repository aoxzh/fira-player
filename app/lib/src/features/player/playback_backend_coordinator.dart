// SPDX-License-Identifier: MPL-2.0
// Stage 2: Coordinates the active [PlaybackBackend] (`libmpv` or `Media3`),
// synchronizes backend lifecycle transitions into [PlaybackSessionController]
// with strict generation guards, and provides a single dispatch surface so
// `VideoPlayerPage` stops duplicating `_isMedia3Active` branches.

import 'dart:async';

import 'package:media_kit/media_kit.dart';

import 'playback_backend.dart';
import 'playback_backend_types.dart';
import 'playback_session_controller.dart';
import 'player_engine_types.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';

/// Owns the active [PlaybackBackend] reference and routes transport, track,
/// DSP, audio policy, and lifecycle events through a unified contract.
class PlaybackBackendCoordinator {
  PlaybackBackendCoordinator({
    required this.sessionController,
    PlaybackBackend? initialBackend,
    this.onBackendFirstFrame,
    this.onBackendFailed,
  }) {
    if (initialBackend != null) {
      attachBackend(
        initialBackend,
        sessionGeneration: sessionController.generation,
      );
    }
  }

  final PlaybackSessionController sessionController;
  final void Function(PlaybackLifecycleEvent event)? onBackendFirstFrame;
  final void Function(PlaybackLifecycleEvent event)? onBackendFailed;

  PlaybackBackend? _activeBackend;
  StreamSubscription<PlaybackLifecycleEvent>? _lifecycleSub;
  int _boundSessionGeneration = 0;
  bool _disposed = false;

  PlaybackBackend? get activeBackend => _activeBackend;
  FiraActivePlaybackKernel get activeKernel =>
      _activeBackend?.kernel ?? sessionController.session.backend.activeKernel;
  PlaybackBackendLifecycleState get lifecycleState =>
      _activeBackend?.lifecycleState ??
      sessionController.session.backend.lifecycleState;
  bool get isMedia3Active =>
      activeKernel == FiraActivePlaybackKernel.androidMedia3 &&
      _activeBackend is Media3PlaybackBackend;
  bool get isBackendUsable =>
      (_activeBackend?.isUsable ?? false) ||
      sessionController.session.isBackendUsable;

  /// Binds [backend] as the active playback backend for [sessionGeneration],
  /// cancelling any stale lifecycle subscription from the previous backend.
  void attachBackend(
    PlaybackBackend backend, {
    required int sessionGeneration,
  }) {
    if (_disposed) return;
    final prevSub = _lifecycleSub;
    _lifecycleSub = null;
    if (prevSub != null) unawaited(prevSub.cancel());

    _activeBackend = backend;
    _boundSessionGeneration = sessionGeneration;
    sessionController.updateBackendState(
      sessionGeneration,
      (s) => s.copyWith(
        activeKernel: backend.kernel,
        lifecycleState: backend.lifecycleState,
        backendGeneration: backend.backendGeneration,
        firstFrameRendered: backend.isFirstFrameRendered,
      ),
    );

    _lifecycleSub = backend.lifecycleStates.listen((event) {
      if (_disposed ||
          !identical(_activeBackend, backend) ||
          !sessionController.isCurrentGeneration(_boundSessionGeneration)) {
        return;
      }
      final updated = sessionController.updateLifecycle(
        _boundSessionGeneration,
        event.state,
        backendGeneration: event.generation,
        videoWidth: event.videoWidth,
        videoHeight: event.videoHeight,
        errorCode: event.errorCode,
        errorMessage: event.errorMessage,
      );
      if (!updated) return;
      if (event.state == PlaybackBackendLifecycleState.firstFrame) {
        onBackendFirstFrame?.call(event);
      } else if (event.state == PlaybackBackendLifecycleState.failed) {
        onBackendFailed?.call(event);
      }
    });
  }

  /// Updates the generation token tied to the currently attached backend
  /// (e.g. after a same-backend reopen / quality switch).
  void rebindGeneration(int sessionGeneration) {
    if (_disposed) return;
    _boundSessionGeneration = sessionGeneration;
  }

  Future<PlaybackOpenResult> open(PlaybackOpenRequest request) async {
    final backend = _activeBackend;
    if (_disposed || backend == null) {
      return PlaybackOpenResult(
        accepted: false,
        lifecycleState: PlaybackBackendLifecycleState.failed,
        generation: request.generation,
        errorCode: 'NO_ACTIVE_BACKEND',
        errorMessage: 'No playback backend attached',
      );
    }
    _boundSessionGeneration = sessionController.generation;
    return backend.open(request);
  }

  Future<void> play() async {
    if (_disposed) return;
    sessionController.updateIntent(
      sessionController.generation,
      (i) => i.copyWith(desiredPlaying: true),
    );
    await _activeBackend?.play();
  }

  Future<void> pause() async {
    if (_disposed) return;
    sessionController.updateIntent(
      sessionController.generation,
      (i) => i.copyWith(desiredPlaying: false),
    );
    await _activeBackend?.pause();
  }

  Future<void> seek(Duration position) async {
    if (_disposed) return;
    await _activeBackend?.seek(position);
  }

  Future<void> setRate(double rate) async {
    if (_disposed) return;
    await _activeBackend?.setRate(rate);
  }

  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    await _activeBackend?.setVolume(volume);
  }

  Future<TrackSelectionResult> selectAudio(
    AudioTrack track, {
    StableTrackIdentity? identity,
  }) async {
    final backend = _activeBackend;
    if (_disposed || backend == null) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'No active backend',
        generation: sessionController.generation,
      );
    }
    return backend.selectAudio(track, identity: identity);
  }

  Future<TrackSelectionResult> selectSubtitle(
    SubtitleTrack track, {
    StableTrackIdentity? identity,
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  }) async {
    final backend = _activeBackend;
    if (_disposed || backend == null) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'No active backend',
        generation: sessionController.generation,
      );
    }
    return backend.selectSubtitle(
      track,
      identity: identity,
      subtitleStyle: subtitleStyle,
      renderDecision: renderDecision,
    );
  }

  Future<TrackSelectionResult> mountExternalSubtitle({
    required String uri,
    String? title,
    String? language,
    String? format,
    SubtitleStyleConfig? subtitleStyle,
  }) async {
    final backend = _activeBackend;
    if (_disposed || backend == null) {
      return TrackSelectionResult.backendRejected(
        trackId: uri,
        requestedTrackId: uri,
        reason: 'No active backend',
        generation: sessionController.generation,
      );
    }
    return backend.mountExternalSubtitle(
      uri: uri,
      title: title,
      language: language,
      format: format,
      subtitleStyle: subtitleStyle,
    );
  }

  Future<void> setVideoTransform(PlaybackVideoTransformPolicy policy) async {
    if (_disposed) return;
    await _activeBackend?.setVideoTransform(policy);
  }

  Future<void> setAudioPolicy(PlaybackAudioPolicy policy) async {
    if (_disposed) return;
    await _activeBackend?.setAudioPolicy(policy);
  }

  Future<void> setSubtitleDelay(double delaySec) async {
    if (_disposed) return;
    await _activeBackend?.setSubtitleDelay(delaySec);
  }

  Future<void> applySubtitleStyle(SubtitleStyleConfig style) async {
    if (_disposed) return;
    await _activeBackend?.applySubtitleStyle(style);
  }

  Future<void> stepFrame({bool forward = true}) async {
    if (_disposed) return;
    await _activeBackend?.stepFrame(forward: forward);
  }

  Future<PlaybackTrackSnapshot?> readTracks() async {
    if (_disposed) return null;
    return _activeBackend?.readTracks();
  }

  Future<FiraLivePlaybackTelemetry> readTelemetry() async {
    if (_disposed || _activeBackend == null) {
      return const FiraLivePlaybackTelemetry();
    }
    return _activeBackend!.readTelemetry();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final sub = _lifecycleSub;
    _lifecycleSub = null;
    if (sub != null) {
      await sub.cancel();
    }
    final backend = _activeBackend;
    _activeBackend = null;
    if (backend != null) {
      await backend.dispose();
    }
  }
}
