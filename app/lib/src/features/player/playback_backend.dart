// SPDX-License-Identifier: MPL-2.0
// Stage 2: Unified `PlaybackBackend` contract and request/policy/event DTOs.
// Re-exports `LibmpvPlaybackBackend`, `Media3PlaybackBackend`, and
// `PlaybackBackendCoordinator` for single-import ergonomics.

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import 'bluray_runtime.dart';
import 'disc_menu_interactive_layer.dart';
import 'playback_backend_types.dart';
import 'playback_session.dart';
import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'player_video_dsp.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';
import 'track_identity.dart';

export 'playback_backend_adapters.dart';
export 'playback_backend_coordinator.dart';
export 'playback_session.dart' show PlaybackBackendLifecycleState;
export 'track_identity.dart'
    show StableTrackIdentity, TrackSelectionResult, TrackSelectionStatus;

/// Parameters for opening or reopening a media target on any [PlaybackBackend].
@immutable
class PlaybackOpenRequest {
  const PlaybackOpenRequest({
    required this.uri,
    this.target,
    this.httpHeaders,
    this.startPosition = Duration.zero,
    this.autoPlay = true,
    this.externalSubtitles = const [],
    this.engineSettings = const PlayerEngineSettings(),
    this.subtitleStyle,
    this.opticalDisc,
    this.bluraySettings,
    this.appLocale,
    this.allowInsecureTls = false,
    this.startFromBeginning = false,
    this.deferExternalSubtitleMount = true,
    this.preserveNativeHdrSurfaceProps = false,
    this.preservePcNativeHdrSurfaceProps = false,
    this.preserveAdrenoHdrComputePeak = false,
    this.initialAudioIndex,
    this.initialSubtitleIndex,
    this.initialAudioIdentity,
    this.initialSubtitleIdentity,
    this.selectedExternalSubUri,
    this.generation = 1,
  });

  final String uri;
  final FiraPlaybackTarget? target;
  final Map<String, String>? httpHeaders;
  final Duration startPosition;
  final bool autoPlay;
  final List<FiraExternalSubtitle> externalSubtitles;
  final PlayerEngineSettings engineSettings;
  final SubtitleStyleConfig? subtitleStyle;
  final OpticalDiscLaunchConfig? opticalDisc;
  final BlurayMenuSettings? bluraySettings;
  final String? appLocale;
  final bool allowInsecureTls;
  final bool startFromBeginning;
  final bool deferExternalSubtitleMount;
  final bool preserveNativeHdrSurfaceProps;
  final bool preservePcNativeHdrSurfaceProps;
  final bool preserveAdrenoHdrComputePeak;
  final int? initialAudioIndex;
  final int? initialSubtitleIndex;
  final StableTrackIdentity? initialAudioIdentity;
  final StableTrackIdentity? initialSubtitleIdentity;
  final String? selectedExternalSubUri;
  final int generation;
}

/// Result of `PlaybackBackend.open`.
@immutable
class PlaybackOpenResult {
  const PlaybackOpenResult({
    required this.accepted,
    required this.lifecycleState,
    required this.generation,
    this.errorCode,
    this.errorMessage,
  });

  final bool accepted;
  final PlaybackBackendLifecycleState lifecycleState;
  final int generation;
  final String? errorCode;
  final String? errorMessage;
}

/// Normalized lifecycle event emitted by any [PlaybackBackend].
@immutable
class PlaybackLifecycleEvent {
  const PlaybackLifecycleEvent({
    required this.kernel,
    required this.state,
    this.previousState,
    required this.generation,
    this.videoWidth,
    this.videoHeight,
    this.errorCode,
    this.errorMessage,
    this.timestampMs = 0,
  });

  final FiraActivePlaybackKernel kernel;
  final PlaybackBackendLifecycleState state;
  final PlaybackBackendLifecycleState? previousState;
  final int generation;
  final int? videoWidth;
  final int? videoHeight;
  final String? errorCode;
  final String? errorMessage;
  final int timestampMs;

  bool get isUsable => state.isUsable;
}

/// Unified video transform/DSP policy applied across backends.
@immutable
class PlaybackVideoTransformPolicy {
  const PlaybackVideoTransformPolicy({
    this.boxFit,
    this.aspectRatio,
    this.zoom,
    this.pan,
    this.transform,
    this.cropPreset,
    this.videoEq,
    this.sharpen,
    this.deinterlaceMode,
    this.videoWidth,
    this.videoHeight,
  });

  final FiraVideoFit? boxFit;
  final FiraAspectRatioPreset? aspectRatio;
  final double? zoom;
  final FiraVideoPanState? pan;
  final PlayerVideoTransform? transform;
  final FiraVideoCropPreset? cropPreset;
  final FiraVideoEqState? videoEq;
  final double? sharpen;
  final FiraDeinterlaceMode? deinterlaceMode;
  final int? videoWidth;
  final int? videoHeight;
}

/// Unified audio output / enhancement / delay policy applied across backends.
@immutable
class PlaybackAudioPolicy {
  const PlaybackAudioPolicy({
    this.passthroughMode,
    this.channelMode,
    this.enhance,
    this.loudnorm = false,
    this.pitchCorrection = true,
    this.audioEq = const FiraAudioEqState(),
    this.audioDelaySec,
    this.subDelaySec,
    this.applyGain = false,
  });

  final FiraAudioPassthroughMode? passthroughMode;
  final FiraAudioChannelMode? channelMode;
  final PlayerAudioEnhanceState? enhance;
  final bool loudnorm;
  final bool pitchCorrection;
  final FiraAudioEqState audioEq;
  final double? audioDelaySec;
  final double? subDelaySec;
  final bool applyGain;
}

/// Unified track snapshot including per-track [StableTrackIdentity] metadata.
@immutable
class PlaybackTrackSnapshot {
  const PlaybackTrackSnapshot({
    required this.tracks,
    required this.activeTrack,
    this.identitiesById = const <String, StableTrackIdentity>{},
  });

  final Tracks tracks;
  final Track activeTrack;
  final Map<String, StableTrackIdentity> identitiesById;
}

/// Unified contract implemented by `LibmpvPlaybackBackend` and
/// `Media3PlaybackBackend`.
abstract class PlaybackBackend {
  FiraActivePlaybackKernel get kernel;
  PlaybackBackendLifecycleState get lifecycleState;
  int get backendGeneration;
  bool get isFirstFrameRendered;
  bool get isUsable => lifecycleState.isUsable || isFirstFrameRendered;

  Stream<PlaybackLifecycleEvent> get lifecycleStates;
  Stream<TrackSelectionResult> get trackSelectionConfirmations;

  Future<PlaybackOpenResult> open(PlaybackOpenRequest request);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);

  Future<TrackSelectionResult> selectAudio(
    AudioTrack track, {
    StableTrackIdentity? identity,
  });

  Future<TrackSelectionResult> selectSubtitle(
    SubtitleTrack track, {
    StableTrackIdentity? identity,
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  });

  Future<TrackSelectionResult> mountExternalSubtitle({
    required String uri,
    String? title,
    String? language,
    String? format,
    SubtitleStyleConfig? subtitleStyle,
  });

  Future<void> setVideoTransform(PlaybackVideoTransformPolicy policy);
  Future<void> setAudioPolicy(PlaybackAudioPolicy policy);
  Future<void> setSubtitleDelay(double delaySec);
  Future<void> applySubtitleStyle(SubtitleStyleConfig style);
  Future<void> stepFrame({bool forward = true});
  Future<PlaybackTrackSnapshot> readTracks();
  Future<FiraLivePlaybackTelemetry> readTelemetry();
  Future<void> dispose();
}
