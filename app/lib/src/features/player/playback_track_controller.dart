// SPDX-License-Identifier: MPL-2.0
// Stage 3 & Reviews #2/#6: Standalone track & subtitle controller consolidating:
// - Confirmed backend track selection (never updating UI/prefs on failure)
// - StableTrackIdentity capture & cross-backend kernel-switch matching
// - Generation-guarded debounced preference restoration
// - External subtitle registration via ExternalSubtitleRegistry

import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:media_kit/media_kit.dart';

import '../../bridge/app_diagnostic_log.dart';
import 'android_media3_engine.dart';
import 'external_subtitle_registry.dart';
import 'playback_backend.dart';
import 'playback_session_controller.dart';
import 'player_subtitle_lifecycle.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';
import 'track_identity.dart';

/// Captures cross-backend track handoff state using [StableTrackIdentity]
/// rather than fragile raw track indices.
class TrackHandoffSnapshot {
  const TrackHandoffSnapshot({
    this.audioIdentity,
    this.subtitleIdentity,
    this.subtitleExplicitlyOff = false,
  });

  final StableTrackIdentity? audioIdentity;
  final StableTrackIdentity? subtitleIdentity;
  final bool subtitleExplicitlyOff;

  bool get hasPendingTracks =>
      audioIdentity != null ||
      subtitleIdentity != null ||
      subtitleExplicitlyOff;
}

/// Consolidates track selection confirmation, initial track restoration,
/// kernel-switch handoff matching, and external subtitle registry coordination.
class PlaybackTrackController {
  PlaybackTrackController({
    required this.sessionController,
    required this.subtitleRegistry,
  });

  final PlaybackSessionController sessionController;
  final ExternalSubtitleRegistry subtitleRegistry;

  bool trackPrefApplied = false;
  bool _userChangedAudioTrack = false;
  bool _userChangedSubtitleTrack = false;
  Timer? _trackRestoreDebounce;
  int _trackRestoreEpoch = 0;
  String? _lastTrackRestoreSignature;
  int _sameTrackRestoreSignatureCount = 0;

  StableTrackIdentity? _pendingPostSwitchAudioIdentity;
  StableTrackIdentity? _pendingPostSwitchSubtitleIdentity;
  Media3InitialTrackApplier? _media3InitialTrackApplier;

  bool get userChangedAudioTrack => _userChangedAudioTrack;
  bool get userChangedSubtitleTrack => _userChangedSubtitleTrack;

  StableTrackIdentity? get pendingPostSwitchAudioIdentity =>
      _pendingPostSwitchAudioIdentity;
  StableTrackIdentity? get pendingPostSwitchSubtitleIdentity =>
      _pendingPostSwitchSubtitleIdentity;
  Media3InitialTrackApplier? get media3InitialTrackApplier =>
      _media3InitialTrackApplier;

  void configureMedia3InitialApplier({
    int? initialAudioIndex,
    int? initialSubtitleIndex,
  }) {
    _media3InitialTrackApplier = Media3InitialTrackApplier(
      initialAudioIndex: initialAudioIndex,
      initialSubtitleIndex: initialSubtitleIndex,
    );
  }

  void markUserAudioChanged() {
    _userChangedAudioTrack = true;
    _media3InitialTrackApplier?.markUserAudioChanged();
  }

  void markUserSubtitleChanged() {
    _userChangedSubtitleTrack = true;
    _media3InitialTrackApplier?.markUserSubtitleChanged();
  }

  /// Captures [StableTrackIdentity] descriptors for the active audio and
  /// subtitle tracks right before a live backend switch (`Media3` <-> `libmpv`).
  TrackHandoffSnapshot captureHandoffIdentities({
    required Track activeTrack,
    required Tracks availableTracks,
    Map<String, StableTrackIdentity>? knownIdentities,
    SubtitleTrack? explicitPendingSubtitle,
    String? activeExternalSubUri,
    bool subtitleExplicitlyOff = false,
  }) {
    final selectableAudio = availableTracks.audio
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
    final selectableSubs = availableTracks.subtitle
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);

    StableTrackIdentity? audioId;
    final activeAudio = activeTrack.audio;
    if (activeAudio.id.isNotEmpty &&
        activeAudio.id != 'auto' &&
        activeAudio.id != 'no') {
      final idx = selectableAudio.indexWhere((t) => t.id == activeAudio.id);
      audioId = StableTrackIdentity.fromAudioTrack(
        activeAudio,
        fallbackIndex: idx >= 0 ? idx : null,
        metadata: knownIdentities?[activeAudio.id],
      );
    }

    StableTrackIdentity? subId;
    final targetSub = explicitPendingSubtitle ?? activeTrack.subtitle;
    if (subtitleExplicitlyOff || targetSub.id == 'no') {
      subId = StableTrackIdentity.fromSubtitleTrack(SubtitleTrack.no());
    } else if (targetSub.id.isNotEmpty && targetSub.id != 'auto') {
      final idx = selectableSubs.indexWhere((t) => t.id == targetSub.id);
      subId = StableTrackIdentity.fromSubtitleTrack(
        targetSub,
        fallbackIndex: idx >= 0 ? idx : null,
        externalUriOverride:
            explicitPendingSubtitle == null ? activeExternalSubUri : null,
        metadata: knownIdentities?[targetSub.id],
      );
    }

    return TrackHandoffSnapshot(
      audioIdentity: audioId,
      subtitleIdentity: subId,
      subtitleExplicitlyOff: subtitleExplicitlyOff || targetSub.id == 'no',
    );
  }

  /// Stores post-switch [StableTrackIdentity] targets so the next backend's
  /// first valid `tracks` snapshot restores them deterministically.
  void setPendingPostSwitchIdentities({
    StableTrackIdentity? audio,
    StableTrackIdentity? subtitle,
    bool suppressAutoPreferenceRestore = false,
  }) {
    _pendingPostSwitchAudioIdentity = audio;
    _pendingPostSwitchSubtitleIdentity = subtitle;
    if (suppressAutoPreferenceRestore) {
      trackPrefApplied = true;
    }
  }

  /// Resolves pending post-switch audio/subtitle tracks against [nextTracks]
  /// using weighted [StableTrackIdentity] matching (index strictly last resort).
  ({AudioTrack? audio, SubtitleTrack? subtitle}) consumePostSwitchMatches(
    Tracks nextTracks, {
    Map<String, StableTrackIdentity>? candidateIdentities,
  }) {
    if (!hasRealMediaTracks(nextTracks)) {
      return (audio: null, subtitle: null);
    }
    AudioTrack? matchedAudio;
    final pendingAudio = _pendingPostSwitchAudioIdentity;
    if (pendingAudio != null) {
      matchedAudio = matchStableAudioTrack(
        nextTracks.audio,
        pendingAudio,
        candidateIdentities: candidateIdentities,
      );
      if (matchedAudio != null) {
        _pendingPostSwitchAudioIdentity = null;
      }
    }

    SubtitleTrack? matchedSub;
    final pendingSub = _pendingPostSwitchSubtitleIdentity;
    if (pendingSub != null) {
      matchedSub = matchStableSubtitleTrack(
        nextTracks.subtitle,
        pendingSub,
        candidateIdentities: candidateIdentities,
      );
      if (matchedSub != null) {
        _pendingPostSwitchSubtitleIdentity = null;
      }
    }
    return (audio: matchedAudio, subtitle: matchedSub);
  }

  /// Evaluates track snapshot stability and schedules a generation-guarded
  /// preference restore callback.
  void scheduleRestoreIfNeeded({
    required Tracks tracks,
    required int sessionGeneration,
    required bool Function() canRestore,
    required Future<bool> Function(Tracks tracks) onRestore,
  }) {
    if (trackPrefApplied || !hasRealMediaTracks(tracks)) return;
    final selectableAudio =
        tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').length;
    final selectableSubtitle =
        tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').length;
    if (selectableAudio == 0 && selectableSubtitle == 0) return;

    final signature = [
      ...tracks.video.map((t) => '${t.id}:${t.codec}'),
      ...tracks.audio.map((t) => '${t.id}:${t.language}:${t.codec}'),
      ...tracks.subtitle.map((t) => '${t.id}:${t.language}:${t.codec}'),
    ].join('|');
    if (signature == _lastTrackRestoreSignature) {
      _sameTrackRestoreSignatureCount++;
    } else {
      _lastTrackRestoreSignature = signature;
      _sameTrackRestoreSignatureCount = 1;
    }

    final delay = _sameTrackRestoreSignatureCount >= 2
        ? const Duration(milliseconds: 180)
        : const Duration(milliseconds: 650);
    _trackRestoreDebounce?.cancel();
    final restoreEpoch = _trackRestoreEpoch;
    _trackRestoreDebounce = Timer(delay, () {
      if (!sessionController.isCurrentGeneration(sessionGeneration) ||
          restoreEpoch != _trackRestoreEpoch ||
          trackPrefApplied ||
          !canRestore()) {
        return;
      }
      trackPrefApplied = true;
      unawaited(
        onRestore(tracks).then((ok) {
          if (!ok &&
              sessionController.isCurrentGeneration(sessionGeneration) &&
              restoreEpoch == _trackRestoreEpoch &&
              canRestore()) {
            trackPrefApplied = false;
          }
        }),
      );
    });
  }

  /// Selects an audio track through [backend] and ONLY updates active UI state
  /// and persists user preference when [TrackSelectionResult.isSelected] is
  /// explicitly confirmed by the backend (Review #2).
  Future<TrackSelectionResult> selectAudioTrack({
    required AudioTrack track,
    required PlaybackBackend backend,
    required int sessionGeneration,
    required Track Function() readActiveTrack,
    required void Function(Track next) commitActiveTrack,
    VoidCallback? onPersistPreference,
    void Function(TrackSelectionResult failure)? onSelectionFailed,
    bool userInitiated = true,
    StableTrackIdentity? identity,
  }) async {
    if (!sessionController.isCurrentGeneration(sessionGeneration)) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Stale playback session generation',
        generation: sessionGeneration,
      );
    }
    final result = await backend.selectAudio(track, identity: identity);
    if (!sessionController.isCurrentGeneration(sessionGeneration)) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Session superseded while selecting audio track',
        generation: sessionGeneration,
      );
    }
    if (result.isSelected) {
      if (userInitiated) markUserAudioChanged();
      commitActiveTrack(readActiveTrack().copyWith(audio: track));
      if (userInitiated) onPersistPreference?.call();
      return result;
    }
    unawaited(
      AppDiagnosticLog.instance.warn(
        'Track',
        'Audio track selection rejected (${result.status.wireValue}, id=${track.id}): ${result.reason ?? 'unknown'}',
      ),
    );
    onSelectionFailed?.call(result);
    return result;
  }

  /// Selects a subtitle track through [backend] and ONLY updates active UI
  /// state and persists user preference when [TrackSelectionResult.isSelected]
  /// is explicitly confirmed by the backend (Review #2).
  Future<TrackSelectionResult> selectSubtitleTrack({
    required SubtitleTrack track,
    required PlaybackBackend backend,
    required int sessionGeneration,
    required Track Function() readActiveTrack,
    required void Function(Track next) commitActiveTrack,
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
    VoidCallback? onPersistPreference,
    void Function(TrackSelectionResult failure)? onSelectionFailed,
    bool persistPref = true,
    StableTrackIdentity? identity,
  }) async {
    if (!sessionController.isCurrentGeneration(sessionGeneration)) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Stale playback session generation',
        generation: sessionGeneration,
      );
    }
    final result = await backend.selectSubtitle(
      track,
      identity: identity,
      subtitleStyle: subtitleStyle,
      renderDecision: renderDecision,
    );
    if (!sessionController.isCurrentGeneration(sessionGeneration)) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Session superseded while selecting subtitle track',
        generation: sessionGeneration,
      );
    }
    if (result.isSelected) {
      if (persistPref) markUserSubtitleChanged();
      final effectiveTrack =
          (result.trackId != null &&
                  result.trackId!.isNotEmpty &&
                  result.trackId != track.id &&
                  !track.uri)
              ? SubtitleTrack(
                  result.trackId!,
                  track.title,
                  track.language,
                  codec: track.codec,
                )
              : track;
      commitActiveTrack(readActiveTrack().copyWith(subtitle: effectiveTrack));
      if (persistPref) onPersistPreference?.call();
      return result;
    }
    unawaited(
      AppDiagnosticLog.instance.warn(
        'Track',
        'Subtitle track selection rejected (${result.status.wireValue}, id=${track.id}): ${result.reason ?? 'unknown'}',
      ),
    );
    onSelectionFailed?.call(result);
    return result;
  }

  /// Resets restore debounce and optional post-switch pending identities.
  void reset({bool clearPostSwitchTracks = false}) {
    _trackRestoreEpoch++;
    _trackRestoreDebounce?.cancel();
    _trackRestoreDebounce = null;
    trackPrefApplied = false;
    _lastTrackRestoreSignature = null;
    _sameTrackRestoreSignatureCount = 0;
    if (clearPostSwitchTracks) {
      _pendingPostSwitchAudioIdentity = null;
      _pendingPostSwitchSubtitleIdentity = null;
    }
  }

  void dispose() {
    _trackRestoreDebounce?.cancel();
    _trackRestoreDebounce = null;
  }
}
