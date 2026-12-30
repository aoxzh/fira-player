// SPDX-License-Identifier: MPL-2.0
// Generation-guarded playback session state controller (Stage 1).
//
// Owns the active [PlaybackSession], advances monotonic generation tokens on
// every transition (open, reopen, kernel handoff, quality switch, episode
// switch, direct-link refresh, error recovery), and silently drops any stale
// async callback whose captured generation no longer matches.

import 'package:flutter/foundation.dart';

import '../../bridge/fira_core_service.dart';
import 'dovi_p5_mpv_applier.dart';
import 'playback_backend_types.dart';
import 'playback_session.dart';
import 'player_cinema_drawers.dart';

/// Manages the active [PlaybackSession] and its monotonic generation guard.
class PlaybackSessionController extends ChangeNotifier {
  PlaybackSessionController({required PlaybackSession initialSession})
    : _session = initialSession;

  factory PlaybackSessionController.forTarget({
    required FiraPlaybackTarget target,
    Map<String, String>? httpHeaders,
    bool autoPlay = true,
    bool startFromBeginning = false,
    int? initialAudioIndex,
    int? initialSubtitleIndex,
  }) => PlaybackSessionController(
    initialSession: PlaybackSession.initial(
      target: target,
      httpHeaders: httpHeaders,
      autoPlay: autoPlay,
      startFromBeginning: startFromBeginning,
      initialAudioIndex: initialAudioIndex,
      initialSubtitleIndex: initialSubtitleIndex,
    ),
  );

  PlaybackSession _session;
  bool _disposed = false;

  PlaybackSession get session => _session;
  PlaybackSessionId get sessionId => _session.id;
  int get generation => _session.id.generation;
  bool get isDisposed => _disposed;

  /// Returns `true` ONLY if the controller has not been disposed and [gen]
  /// matches the active session's current generation.
  bool isCurrentGeneration(int gen) => !_disposed && gen == _session.id.generation;

  /// Executes [action] ONLY when [gen] is still the active generation.
  /// Returns `true` if executed, `false` when silently dropped as stale.
  bool runGuarded(int gen, void Function(PlaybackSession current) action) {
    if (!isCurrentGeneration(gen)) return false;
    action(_session);
    return true;
  }

  /// Runs an async [action] guarded by [gen] before AND after `await`.
  /// Returns `null` if [gen] was superseded or disposed while in flight.
  Future<T?> runGuardedAsync<T>(
    int gen,
    Future<T> Function() action, {
    void Function(T value)? onCommit,
  }) async {
    if (!isCurrentGeneration(gen)) return null;
    final value = await action();
    if (!isCurrentGeneration(gen)) return null;
    onCommit?.call(value);
    return value;
  }

  /// Advances the session generation monotonically and marks an open/reopen.
  int beginOpen({
    String reason = 'open',
    String? nextUri,
    Map<String, String>? httpHeaders,
    bool overrideHttpHeaders = false,
    bool? desiredPlaying,
  }) {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: reason);
    _commit(
      _session.copyWith(
        id: nextId,
        intent: _session.intent.copyWith(
          activeUri: nextUri,
          httpHeaders: overrideHttpHeaders ? httpHeaders : null,
          clearHttpHeaders: overrideHttpHeaders && httpHeaders == null,
          desiredPlaying: desiredPlaying,
        ),
        backend: _session.backend.copyWith(
          lifecycleState: PlaybackBackendLifecycleState.opening,
          firstFrameRendered: false,
          clearError: true,
          clearDoviP5FixOutcome: true,
        ),
        playback: _session.playback.copyWith(clearError: true, completed: false),
      ),
    );
    return nextId.generation;
  }

  /// Advances the session generation and enters a live kernel handoff.
  int beginKernelSwitch({
    required FiraActivePlaybackKernel targetKernel,
    String reason = 'kernel_switch',
    bool markHandedOff = true,
    FiraPlaybackRoutingDecision? routingDecision,
  }) {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: reason);
    _commit(
      _session.copyWith(
        id: nextId,
        backend: _session.backend.copyWith(
          lifecycleState: PlaybackBackendLifecycleState.opening,
          firstFrameRendered: false,
          switchingKernel: true,
          kernelHandedOff: markHandedOff ? true : _session.backend.kernelHandedOff,
          clearError: true,
          routingDecision: routingDecision,
          clearDoviP5FixOutcome: true,
        ),
      ),
    );
    return nextId.generation;
  }

  /// Records the latest backend routing decision (including DoVi P5 confidence,
  /// capability gating, and experimental compatibility flag) if [gen] is current.
  bool recordRoutingDecision(int gen, FiraPlaybackRoutingDecision decision) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(
      _session.copyWith(
        backend: _session.backend.copyWith(routingDecision: decision),
      ),
    );
    return true;
  }

  /// Records or clears the active post-open DoVi P5 remediation outcome if [gen]
  /// is still current.
  bool recordDoviP5FixOutcome(int gen, DoviP5FixOutcome? outcome) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(
      _session.copyWith(
        backend: outcome == null
            ? _session.backend.copyWith(clearDoviP5FixOutcome: true)
            : _session.backend.copyWith(doviP5FixOutcome: outcome),
      ),
    );
    return true;
  }

  /// Completes a kernel switch if [gen] is still current.
  bool completeKernelSwitch(
    int gen, {
    required FiraActivePlaybackKernel activeKernel,
    bool? desiredPlaying,
  }) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(
      _session.copyWith(
        intent: desiredPlaying == null
            ? _session.intent
            : _session.intent.copyWith(desiredPlaying: desiredPlaying),
        backend: _session.backend.copyWith(
          activeKernel: activeKernel,
          switchingKernel: false,
        ),
      ),
    );
    return true;
  }

  /// Clears the switching-kernel lock (even if an error occurred) when [gen]
  /// is still current.
  bool finishKernelSwitchLock(int gen) {
    if (!isCurrentGeneration(gen)) return false;
    if (!_session.backend.switchingKernel) return true;
    _commit(
      _session.copyWith(
        backend: _session.backend.copyWith(switchingKernel: false),
      ),
    );
    return true;
  }

  /// Enters a quality re-negotiation & stream reopen transition.
  int beginQualitySwitch({required PlayerQualityPreset requestedPreset}) {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: 'quality_${requestedPreset.name}');
    _commit(
      _session.copyWith(
        id: nextId,
        recovery: _session.recovery.copyWith(
          switchingQuality: true,
          lastRecoveryReason: 'quality:${requestedPreset.name}',
        ),
      ),
    );
    return nextId.generation;
  }

  /// Commits a successful quality switch only if [gen] is still current.
  bool commitQualitySwitch(
    int gen, {
    required PlayerQualityPreset preset,
    required String activeUri,
    FiraPlaybackStreamInfo? streamInfo,
    PlaybackDeliveryContext? deliveryContext,
    bool? desiredPlaying,
  }) {
    if (!isCurrentGeneration(gen)) return false;
    final nextDelivery =
        deliveryContext ??
        (streamInfo != null
            ? streamInfo.toDeliveryContext(
                viaProxy: _session.deliveryContext.viaProxy,
                proxyCredentialToken:
                    _session.deliveryContext.proxyCredentialToken,
                sourceId: _session.deliveryContext.sourceId,
                remoteId: _session.deliveryContext.remoteId,
              )
            : _session.deliveryContext.copyWith(
                proxyStreamUri: _session.deliveryContext.viaProxy
                    ? activeUri
                    : _session.deliveryContext.proxyStreamUri,
              ));
    _commit(
      _session.copyWith(
        intent: _session.intent.copyWith(
          activeUri: activeUri,
          qualityPreset: preset,
          desiredPlaying: desiredPlaying,
        ),
        deliveryContext: nextDelivery,
        streamInfo: streamInfo,
        recovery: _session.recovery.copyWith(switchingQuality: false),
      ),
    );
    return true;
  }

  /// Clears quality switch flag if [gen] is still current.
  bool finishQualitySwitch(int gen) {
    if (!isCurrentGeneration(gen)) return false;
    if (!_session.recovery.switchingQuality) return true;
    _commit(
      _session.copyWith(
        recovery: _session.recovery.copyWith(switchingQuality: false),
      ),
    );
    return true;
  }

  /// Begins an episode / playlist / route switch transition.
  int beginEpisodeSwitch({String reason = 'episode_switch'}) {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: reason);
    _commit(
      _session.copyWith(
        id: nextId,
        backend: _session.backend.copyWith(
          clearRoutingDecision: true,
          clearDoviP5FixOutcome: true,
        ),
        recovery: _session.recovery.copyWith(
          switchingEpisode: true,
          lastRecoveryReason: reason,
        ),
      ),
    );
    return nextId.generation;
  }

  bool finishEpisodeSwitch(int gen) {
    if (!isCurrentGeneration(gen)) return false;
    if (!_session.recovery.switchingEpisode) return true;
    _commit(
      _session.copyWith(
        recovery: _session.recovery.copyWith(switchingEpisode: false),
      ),
    );
    return true;
  }

  /// Begins a direct-link expiry refresh transition.
  int beginDirectLinkRefresh({String reason = 'direct_link_refresh'}) {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: reason);
    _commit(
      _session.copyWith(
        id: nextId,
        recovery: _session.recovery.copyWith(
          refreshingDirectLink: true,
          lastRecoveryReason: reason,
        ),
      ),
    );
    return nextId.generation;
  }

  bool commitDirectLinkRefresh(
    int gen, {
    required String refreshedUri,
    Map<String, String>? httpHeaders,
    bool overrideHttpHeaders = false,
    PlaybackDeliveryContext? deliveryContext,
  }) {
    if (!isCurrentGeneration(gen)) return false;
    final nextDelivery =
        deliveryContext ??
        _session.deliveryContext.copyWith(
          proxyStreamUri: _session.deliveryContext.viaProxy
              ? refreshedUri
              : _session.deliveryContext.proxyStreamUri,
          proxyCredentialToken: _session.deliveryContext.viaProxy
              ? (extractLoopbackProxyCredentialToken(refreshedUri) ??
                    _session.deliveryContext.proxyCredentialToken)
              : _session.deliveryContext.proxyCredentialToken,
        );
    _commit(
      _session.copyWith(
        intent: _session.intent.copyWith(
          activeUri: refreshedUri,
          httpHeaders: overrideHttpHeaders ? httpHeaders : null,
          clearHttpHeaders: overrideHttpHeaders && httpHeaders == null,
        ),
        deliveryContext: nextDelivery,
        recovery: _session.recovery.copyWith(refreshingDirectLink: false),
      ),
    );
    return true;
  }

  bool finishDirectLinkRefresh(int gen) {
    if (!isCurrentGeneration(gen)) return false;
    if (!_session.recovery.refreshingDirectLink) return true;
    _commit(
      _session.copyWith(
        recovery: _session.recovery.copyWith(refreshingDirectLink: false),
      ),
    );
    return true;
  }

  /// Begins an explicit error recovery / software-decode reopen transition.
  int beginErrorRecovery({String reason = 'error_recovery'}) {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: reason);
    _commit(
      _session.copyWith(
        id: nextId,
        backend: _session.backend.copyWith(
          lifecycleState: PlaybackBackendLifecycleState.opening,
          firstFrameRendered: false,
          clearError: true,
          clearDoviP5FixOutcome: true,
        ),
        recovery: _session.recovery.copyWith(
          recoveringFromError: true,
          retryCount: _session.recovery.retryCount + 1,
          lastRecoveryReason: reason,
        ),
      ),
    );
    return nextId.generation;
  }

  bool finishErrorRecovery(int gen) {
    if (!isCurrentGeneration(gen)) return false;
    if (!_session.recovery.recoveringFromError) return true;
    _commit(
      _session.copyWith(
        recovery: _session.recovery.copyWith(recoveringFromError: false),
      ),
    );
    return true;
  }

  /// Marks this page as handing off to a replacement [VideoPlayerPage],
  /// advancing generation so in-flight callbacks drop immediately.
  int markHandingOffToReplacement() {
    if (_disposed) return generation;
    final nextId = _session.id.next(tag: 'handoff_replacement');
    _commit(
      _session.copyWith(
        id: nextId,
        recovery: _session.recovery.copyWith(handingOffToReplacement: true),
      ),
    );
    return nextId.generation;
  }

  /// Updates active backend lifecycle state if [gen] is current and
  /// [backendGeneration] is not older than the latest recorded generation.
  bool updateLifecycle(
    int gen,
    PlaybackBackendLifecycleState nextState, {
    int? backendGeneration,
    int? videoWidth,
    int? videoHeight,
    String? errorCode,
    String? errorMessage,
  }) {
    if (!isCurrentGeneration(gen)) return false;
    if (backendGeneration != null &&
        _session.backend.backendGeneration > 0 &&
        backendGeneration < _session.backend.backendGeneration) {
      return false;
    }
    final nextFirstFrame =
        nextState == PlaybackBackendLifecycleState.opening ||
            nextState == PlaybackBackendLifecycleState.created
        ? false
        : (_session.backend.firstFrameRendered ||
              nextState == PlaybackBackendLifecycleState.firstFrame ||
              nextState == PlaybackBackendLifecycleState.playing);
    _commit(
      _session.copyWith(
        backend: _session.backend.copyWith(
          lifecycleState: nextState,
          backendGeneration:
              backendGeneration ?? _session.backend.backendGeneration,
          firstFrameRendered: nextFirstFrame,
          lastErrorCode: nextState == PlaybackBackendLifecycleState.failed
              ? errorCode
              : null,
          lastErrorMessage: nextState == PlaybackBackendLifecycleState.failed
              ? errorMessage
              : null,
          clearError: nextState != PlaybackBackendLifecycleState.failed,
        ),
        playback: (videoWidth != null || videoHeight != null)
            ? _session.playback.copyWith(
                videoWidth: videoWidth ?? _session.playback.videoWidth,
                videoHeight: videoHeight ?? _session.playback.videoHeight,
              )
            : _session.playback,
      ),
    );
    return true;
  }

  bool updateDeliveryContext(
    int gen,
    PlaybackDeliveryContext deliveryContext, {
    FiraPlaybackStreamInfo? streamInfo,
    String? activeUri,
  }) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(
      _session.copyWith(
        deliveryContext: deliveryContext,
        streamInfo: streamInfo ?? _session.streamInfo,
        intent: activeUri == null
            ? _session.intent
            : _session.intent.copyWith(activeUri: activeUri),
      ),
    );
    return true;
  }

  bool updateStreamInfo(int gen, FiraPlaybackStreamInfo streamInfo) {
    if (!isCurrentGeneration(gen)) return false;
    final nextDelivery = _session.deliveryContext.isExplicit
        ? _session.deliveryContext.copyWith(
            canTranscode:
                _session.deliveryContext.canTranscode || streamInfo.transcodable,
            sourceBitrateBps:
                streamInfo.sourceBitrateBps ??
                _session.deliveryContext.sourceBitrateBps,
            requestedBitrateBps:
                streamInfo.requestedBitrateBps ??
                _session.deliveryContext.requestedBitrateBps,
            actualBitrateBps:
                streamInfo.actualBitrateBps ??
                _session.deliveryContext.actualBitrateBps,
            requestedMaxHeight:
                streamInfo.requestedMaxHeight ??
                _session.deliveryContext.requestedMaxHeight,
          )
        : streamInfo.toDeliveryContext(
            viaProxy: _session.deliveryContext.viaProxy,
            proxyCredentialToken: _session.deliveryContext.proxyCredentialToken,
            sourceId: _session.deliveryContext.sourceId,
            remoteId: _session.deliveryContext.remoteId,
          );
    _commit(
      _session.copyWith(
        streamInfo: streamInfo,
        deliveryContext: nextDelivery,
      ),
    );
    return true;
  }

  bool updateBackendState(
    int gen,
    PlaybackBackendState Function(PlaybackBackendState current) transform,
  ) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(_session.copyWith(backend: transform(_session.backend)));
    return true;
  }

  bool updatePlaybackState(
    int gen,
    PlaybackState Function(PlaybackState current) transform,
  ) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(_session.copyWith(playback: transform(_session.playback)));
    return true;
  }

  bool updateIntent(
    int gen,
    PlaybackIntent Function(PlaybackIntent current) transform,
  ) {
    if (!isCurrentGeneration(gen)) return false;
    _commit(_session.copyWith(intent: transform(_session.intent)));
    return true;
  }

  /// Marks the controller as disposing, advancing generation immediately so
  /// EVERY in-flight async callback fails [isCurrentGeneration] and drops.
  void markDisposing() {
    if (_disposed) return;
    _session = _session.copyWith(
      id: _session.id.next(tag: 'disposing'),
      backend: _session.backend.copyWith(
        lifecycleState: PlaybackBackendLifecycleState.disposing,
        switchingKernel: false,
      ),
      recovery: _session.recovery.copyWith(
        switchingEpisode: false,
        switchingQuality: false,
        refreshingDirectLink: false,
        recoveringFromError: false,
      ),
    );
    _disposed = true;
  }

  void _commit(PlaybackSession next) {
    _session = next;
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    markDisposing();
    super.dispose();
  }
}
