// SPDX-License-Identifier: MPL-2.0
// Concrete [PlaybackBackend] adapters (`LibmpvPlaybackBackend` +
// `Media3PlaybackBackend`) and the testable [LibmpvBackendDriver] seam.

import 'dart:async';

import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import 'android_media3_engine.dart';
import 'external_subtitle_registry.dart';
import 'playback_backend.dart';
import 'playback_backend_types.dart';
import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'player_session_helpers.dart';
import 'player_subtitle_lifecycle.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';
import 'track_identity.dart';

/// Driver seam allowing [LibmpvPlaybackBackend] to operate on either a real
/// `media_kit` [Player] or a pure-Dart fake driver in unit tests.
abstract class LibmpvBackendDriver {
  Object get playerToken;
  int get playerId;
  Tracks get currentTracks;
  Track get currentActiveTrack;

  Future<bool> openTarget(PlaybackOpenRequest request);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);
  Future<void> setAudioTrack(AudioTrack track);
  Future<SubtitleTrack> mountSubtitleTrack(
    SubtitleTrack track, {
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  });
  Future<void> applyVideoTransform(PlaybackVideoTransformPolicy policy);
  Future<void> applyAudioPolicy(PlaybackAudioPolicy policy);
  Future<void> setSubtitleDelay(double delaySec);
  Future<void> applySubtitleStyle(SubtitleStyleConfig style);
  Future<void> stepFrame({bool forward = true});
  Future<FiraLivePlaybackTelemetry> queryTelemetry();
  Future<void> dispose();
}

/// Production [LibmpvBackendDriver] backed by a live `media_kit` [Player].
class MediaKitLibmpvDriver implements LibmpvBackendDriver {
  MediaKitLibmpvDriver({
    required this.playerGetter,
    required this.isMounted,
    required this.isDisposed,
    this.teardown,
    this.core,
  });

  final Player Function() playerGetter;
  final bool Function() isMounted;
  final bool Function() isDisposed;
  final PlayerTeardownCoordinator? teardown;
  final FiraCoreService? core;

  Player get _player => playerGetter();

  @override
  Object get playerToken => _player;

  @override
  int get playerId => ExternalSubtitleRegistry.playerIdFor(_player);

  @override
  Tracks get currentTracks => _player.state.tracks;

  @override
  Track get currentActiveTrack => _player.state.track;

  @override
  Future<bool> openTarget(PlaybackOpenRequest request) {
    final target =
        request.target ??
        FiraPlaybackTarget(
          itemId: 0,
          itemUid: request.uri,
          title: request.uri,
          uri: request.uri,
          viaProxy: request.uri.startsWith('http://127.0.0.1:'),
          container: '',
          sizeBytes: 0,
          resumePositionMs: request.startPosition.inMilliseconds,
          durationMs: 0,
          externalSubtitles: request.externalSubtitles,
        );
    return openPlayerMediaTarget(
      player: _player,
      target: target,
      engineSettings: request.engineSettings,
      autoPlay: request.autoPlay,
      isMounted: isMounted,
      isDisposed: isDisposed,
      teardown: teardown,
      httpHeaders: request.httpHeaders,
      opticalDisc: request.opticalDisc,
      bluraySettings: request.bluraySettings,
      subtitleStyle: request.subtitleStyle,
      startFromBeginning: request.startFromBeginning,
      appLocale: request.appLocale,
      deferExternalSubtitleMount: request.deferExternalSubtitleMount,
      preserveNativeHdrSurfaceProps: request.preserveNativeHdrSurfaceProps,
      preservePcNativeHdrSurfaceProps: request.preservePcNativeHdrSurfaceProps,
      preserveAdrenoHdrComputePeak: request.preserveAdrenoHdrComputePeak,
    );
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setAudioTrack(AudioTrack track) => _player.setAudioTrack(track);

  @override
  Future<SubtitleTrack> mountSubtitleTrack(
    SubtitleTrack track, {
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  }) => mountSubtitleTrackOnPlayer(
    player: _player,
    track: track,
    subtitleStyle: subtitleStyle,
    core: core,
    existingTracks: _player.state.tracks.subtitle,
    renderDecision: renderDecision,
  );

  @override
  Future<void> applyVideoTransform(PlaybackVideoTransformPolicy policy) =>
      MpvEngineConfigurator.applyVideoDspSnapshot(
        _player,
        transform: policy.transform,
        zoom: policy.zoom,
        pan: policy.pan,
        cropPreset: policy.cropPreset,
        videoEq: policy.videoEq,
        sharpen: policy.sharpen,
        deinterlaceMode: policy.deinterlaceMode,
        videoWidth: policy.videoWidth,
        videoHeight: policy.videoHeight,
      );

  @override
  Future<void> applyAudioPolicy(PlaybackAudioPolicy policy) async {
    if (policy.enhance != null ||
        policy.passthroughMode != null ||
        policy.channelMode != null) {
      await MpvEngineConfigurator.applyAudioOutput(
        _player,
        passthroughMode: policy.passthroughMode ?? FiraAudioPassthroughMode.off,
        channelMode: policy.channelMode ?? FiraAudioChannelMode.auto,
        enhance: policy.enhance ?? const PlayerAudioEnhanceState(),
        loudnorm: policy.loudnorm,
        audioPitchCorrection: policy.pitchCorrection,
        audioEq: policy.audioEq,
      );
    }
    if (policy.audioDelaySec != null || policy.subDelaySec != null) {
      await MpvEngineConfigurator.setDelays(
        _player,
        audioDelaySec: policy.audioDelaySec,
        subDelaySec: policy.subDelaySec,
      );
    }
  }

  @override
  Future<void> setSubtitleDelay(double delaySec) =>
      MpvEngineConfigurator.setDelays(_player, subDelaySec: delaySec);

  @override
  Future<void> applySubtitleStyle(SubtitleStyleConfig style) =>
      style.applyToPlayer(_player);

  @override
  Future<void> stepFrame({bool forward = true}) =>
      MpvEngineConfigurator.stepFrame(_player, forward: forward);

  @override
  Future<FiraLivePlaybackTelemetry> queryTelemetry() =>
      MpvEngineConfigurator.queryTelemetry(_player);

  @override
  Future<void> dispose() async {}
}

/// [PlaybackBackend] adapter for `libmpv` (`libmpvTexture`, `androidMpvHdr10`,
/// and `pcNativeHdrMpv`).
class LibmpvPlaybackBackend extends PlaybackBackend {
  LibmpvPlaybackBackend({
    required LibmpvBackendDriver driver,
    required this.subtitleRegistry,
    this.kernel = FiraActivePlaybackKernel.libmpvTexture,
  }) : _driver = driver {
    subtitleRegistry.bindPlayer(
      driver.playerToken,
      playerId: driver.playerId,
    );
  }

  final LibmpvBackendDriver _driver;
  final ExternalSubtitleRegistry subtitleRegistry;

  @override
  FiraActivePlaybackKernel kernel;

  PlaybackBackendLifecycleState _lifecycleState =
      PlaybackBackendLifecycleState.created;
  int _generation = 0;
  bool _firstFrameRendered = false;
  bool _disposed = false;

  final _lifecycleCtrl = StreamController<PlaybackLifecycleEvent>.broadcast();
  final _trackConfirmCtrl = StreamController<TrackSelectionResult>.broadcast();

  @override
  PlaybackBackendLifecycleState get lifecycleState => _lifecycleState;

  @override
  int get backendGeneration => _generation;

  @override
  bool get isFirstFrameRendered => _firstFrameRendered;

  @override
  Stream<PlaybackLifecycleEvent> get lifecycleStates => _lifecycleCtrl.stream;

  @override
  Stream<TrackSelectionResult> get trackSelectionConfirmations =>
      _trackConfirmCtrl.stream;

  void _transition(
    PlaybackBackendLifecycleState next, {
    int? videoWidth,
    int? videoHeight,
    String? errorCode,
    String? errorMessage,
  }) {
    if (_disposed) return;
    final prev = _lifecycleState;
    _lifecycleState = next;
    if (next == PlaybackBackendLifecycleState.opening ||
        next == PlaybackBackendLifecycleState.created) {
      _firstFrameRendered = false;
    } else if (next == PlaybackBackendLifecycleState.firstFrame ||
        next == PlaybackBackendLifecycleState.playing) {
      _firstFrameRendered = true;
    }
    if (!_lifecycleCtrl.isClosed) {
      _lifecycleCtrl.add(
        PlaybackLifecycleEvent(
          kernel: kernel,
          state: next,
          previousState: prev,
          generation: _generation,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
          errorCode: errorCode,
          errorMessage: errorMessage,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  void notifyPrepared() {
    if (_lifecycleState == PlaybackBackendLifecycleState.opening) {
      _transition(PlaybackBackendLifecycleState.prepared);
    }
  }

  void notifyFirstFrame({required int width, required int height}) {
    if (width > 0 && height > 0 && !_firstFrameRendered) {
      _transition(
        PlaybackBackendLifecycleState.firstFrame,
        videoWidth: width,
        videoHeight: height,
      );
    }
  }

  void notifyPlaying(bool isPlaying) {
    if (isPlaying &&
        _lifecycleState != PlaybackBackendLifecycleState.playing &&
        (_firstFrameRendered ||
            _lifecycleState == PlaybackBackendLifecycleState.prepared)) {
      _transition(PlaybackBackendLifecycleState.playing);
    }
  }

  void notifyFailed(String message, {String? errorCode}) {
    _transition(
      PlaybackBackendLifecycleState.failed,
      errorCode: errorCode ?? 'LIBMPV_ERROR',
      errorMessage: message,
    );
  }

  @override
  Future<PlaybackOpenResult> open(PlaybackOpenRequest request) async {
    if (_disposed) {
      return PlaybackOpenResult(
        accepted: false,
        lifecycleState: PlaybackBackendLifecycleState.disposing,
        generation: _generation,
        errorCode: 'DISPOSED',
      );
    }
    _generation = request.generation > _generation
        ? request.generation
        : (_generation + 1);
    subtitleRegistry.bindPlayer(
      _driver.playerToken,
      playerId: _driver.playerId,
    );
    subtitleRegistry.clearForMediaReopen();
    _transition(PlaybackBackendLifecycleState.opening);
    try {
      final ok = await _driver.openTarget(request);
      if (!ok) {
        _transition(
          PlaybackBackendLifecycleState.failed,
          errorCode: 'LIBMPV_OPEN_FAILED',
          errorMessage: 'libmpv failed to open target',
        );
        return PlaybackOpenResult(
          accepted: false,
          lifecycleState: PlaybackBackendLifecycleState.failed,
          generation: _generation,
          errorCode: 'LIBMPV_OPEN_FAILED',
          errorMessage: 'libmpv failed to open target',
        );
      }
      return PlaybackOpenResult(
        accepted: true,
        lifecycleState: _lifecycleState,
        generation: _generation,
      );
    } catch (e) {
      _transition(
        PlaybackBackendLifecycleState.failed,
        errorCode: 'LIBMPV_OPEN_EXCEPTION',
        errorMessage: e.toString(),
      );
      return PlaybackOpenResult(
        accepted: false,
        lifecycleState: PlaybackBackendLifecycleState.failed,
        generation: _generation,
        errorCode: 'LIBMPV_OPEN_EXCEPTION',
        errorMessage: e.toString(),
      );
    }
  }

  @override
  Future<void> play() => _driver.play();

  @override
  Future<void> pause() => _driver.pause();

  @override
  Future<void> seek(Duration position) => _driver.seek(position);

  @override
  Future<void> setRate(double rate) => _driver.setRate(rate);

  @override
  Future<void> setVolume(double volume) => _driver.setVolume(volume);

  @override
  Future<TrackSelectionResult> selectAudio(
    AudioTrack track, {
    StableTrackIdentity? identity,
  }) async {
    if (_disposed) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Backend disposed',
        generation: _generation,
      );
    }
    var effectiveTrack = track;
    final currentTracks = _driver.currentTracks.audio;
    final isSentinel = track.id == 'auto' || track.id == 'no';
    if (!isSentinel && currentTracks.isNotEmpty) {
      final hasExact = currentTracks.any((t) => t.id == track.id);
      if (!hasExact) {
        final matched = identity != null
            ? matchStableAudioTrack(currentTracks, identity)
            : null;
        if (matched != null) {
          effectiveTrack = matched;
        } else {
          final res = TrackSelectionResult.trackNotFound(
            trackId: track.id,
            requestedTrackId: track.id,
            reason: 'Audio track "${track.id}" not present in libmpv track list',
            generation: _generation,
          );
          if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
          return res;
        }
      }
    }
    try {
      await _driver.setAudioTrack(effectiveTrack);
      final res = TrackSelectionResult.selected(
        trackId: effectiveTrack.id,
        requestedTrackId: track.id,
        generation: _generation,
      );
      if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
      return res;
    } catch (e) {
      final res = TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.toString(),
        generation: _generation,
      );
      if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
      return res;
    }
  }

  @override
  Future<TrackSelectionResult> selectSubtitle(
    SubtitleTrack track, {
    StableTrackIdentity? identity,
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  }) async {
    if (_disposed) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Backend disposed',
        generation: _generation,
      );
    }
    if (renderDecision?.pgsUnsupportedWarning == true) {
      final res = TrackSelectionResult.unsupported(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'PGS bitmap subtitle decoder unavailable in libmpv',
        generation: _generation,
      );
      if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
      return res;
    }
    var effectiveTrack = track;
    final isSentinel = track.id == 'auto' || track.id == 'no';
    final currentSubs = _driver.currentTracks.subtitle;
    if (!isSentinel && !track.uri && !track.data && currentSubs.isNotEmpty) {
      final hasExact = currentSubs.any((t) => t.id == track.id);
      if (!hasExact) {
        final matched = identity != null
            ? matchStableSubtitleTrack(currentSubs, identity)
            : null;
        if (matched != null) {
          effectiveTrack = matched;
        } else {
          final res = TrackSelectionResult.trackNotFound(
            trackId: track.id,
            requestedTrackId: track.id,
            reason:
                'Subtitle track "${track.id}" not present in libmpv track list',
            generation: _generation,
          );
          if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
          return res;
        }
      }
    }
    try {
      final mounted = await _driver.mountSubtitleTrack(
        effectiveTrack,
        subtitleStyle: subtitleStyle,
        renderDecision: renderDecision,
      );
      if (effectiveTrack.uri) {
        subtitleRegistry.markRegistered(
          effectiveTrack.id,
          player: _driver.playerToken,
          playerId: _driver.playerId,
        );
      }
      if (mounted.uri) {
        subtitleRegistry.markRegistered(
          mounted.id,
          player: _driver.playerToken,
          playerId: _driver.playerId,
        );
      }
      final res = TrackSelectionResult.selected(
        trackId: mounted.id,
        requestedTrackId: track.id,
        generation: _generation,
      );
      if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
      return res;
    } catch (e) {
      final res = TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.toString(),
        generation: _generation,
      );
      if (!_trackConfirmCtrl.isClosed) _trackConfirmCtrl.add(res);
      return res;
    }
  }

  @override
  Future<TrackSelectionResult> mountExternalSubtitle({
    required String uri,
    String? title,
    String? language,
    String? format,
    SubtitleStyleConfig? subtitleStyle,
  }) => selectSubtitle(
    SubtitleTrack.uri(uri, title: title, language: language),
    subtitleStyle: subtitleStyle,
  );

  @override
  Future<void> setVideoTransform(PlaybackVideoTransformPolicy policy) =>
      _driver.applyVideoTransform(policy);

  @override
  Future<void> setAudioPolicy(PlaybackAudioPolicy policy) =>
      _driver.applyAudioPolicy(policy);

  @override
  Future<void> setSubtitleDelay(double delaySec) =>
      _driver.setSubtitleDelay(delaySec);

  @override
  Future<void> applySubtitleStyle(SubtitleStyleConfig style) =>
      _driver.applySubtitleStyle(style);

  @override
  Future<void> stepFrame({bool forward = true}) =>
      _driver.stepFrame(forward: forward);

  @override
  Future<PlaybackTrackSnapshot> readTracks() async {
    final tracks = _driver.currentTracks;
    final active = _driver.currentActiveTrack;
    final identities = <String, StableTrackIdentity>{};
    var audioIdx = 0;
    for (final a in tracks.audio) {
      if (a.id.isEmpty || a.id == 'auto' || a.id == 'no') continue;
      identities[a.id] = StableTrackIdentity.fromAudioTrack(
        a,
        fallbackIndex: audioIdx++,
      );
    }
    var subIdx = 0;
    for (final s in tracks.subtitle) {
      if (s.id.isEmpty || s.id == 'auto' || s.id == 'no') continue;
      identities[s.id] = StableTrackIdentity.fromSubtitleTrack(
        s,
        fallbackIndex: subIdx++,
      );
    }
    return PlaybackTrackSnapshot(
      tracks: tracks,
      activeTrack: active,
      identitiesById: Map<String, StableTrackIdentity>.unmodifiable(identities),
    );
  }

  @override
  Future<FiraLivePlaybackTelemetry> readTelemetry() => _driver.queryTelemetry();

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _transition(PlaybackBackendLifecycleState.disposing);
    _disposed = true;
    await _driver.dispose();
    await Future.wait([_lifecycleCtrl.close(), _trackConfirmCtrl.close()]);
  }
}

/// [PlaybackBackend] adapter wrapping Android's native [AndroidMedia3Engine].
class Media3PlaybackBackend extends PlaybackBackend {
  Media3PlaybackBackend({
    required this.engine,
    this.ownsEngineLifecycle = false,
  }) {
    _lifecycleSub = engine.lifecycleStateStream.listen((e) {
      if (!_disposed && !_lifecycleCtrl.isClosed) {
        _lifecycleCtrl.add(
          PlaybackLifecycleEvent(
            kernel: FiraActivePlaybackKernel.androidMedia3,
            state: e.state,
            previousState: e.previousState,
            generation: e.generation,
            videoWidth: e.videoWidth,
            videoHeight: e.videoHeight,
            errorCode: e.errorCode,
            errorMessage: e.errorMessage,
            timestampMs: e.timestampMs,
          ),
        );
      }
    });
    _confirmSub = engine.trackSelectionConfirmationStream.listen((c) {
      if (!_disposed && !_trackConfirmCtrl.isClosed) {
        _trackConfirmCtrl.add(c.result);
      }
    });
  }

  final AndroidMedia3Engine engine;
  final bool ownsEngineLifecycle;

  StreamSubscription<Media3LifecycleEvent>? _lifecycleSub;
  StreamSubscription<Media3TrackSelectionConfirmation>? _confirmSub;
  bool _disposed = false;

  final _lifecycleCtrl = StreamController<PlaybackLifecycleEvent>.broadcast();
  final _trackConfirmCtrl = StreamController<TrackSelectionResult>.broadcast();

  @override
  FiraActivePlaybackKernel get kernel => FiraActivePlaybackKernel.androidMedia3;

  @override
  PlaybackBackendLifecycleState get lifecycleState => engine.lifecycleState;

  @override
  int get backendGeneration => engine.nativeGeneration;

  @override
  bool get isFirstFrameRendered => engine.isFirstFrameRendered;

  @override
  Stream<PlaybackLifecycleEvent> get lifecycleStates => _lifecycleCtrl.stream;

  @override
  Stream<TrackSelectionResult> get trackSelectionConfirmations =>
      _trackConfirmCtrl.stream;

  @override
  Future<PlaybackOpenResult> open(PlaybackOpenRequest request) async {
    final res = await engine.openWithResult(
      uri: request.uri,
      httpHeaders: request.httpHeaders,
      start: request.startPosition,
      autoPlay: request.autoPlay,
      externalSubtitles: request.externalSubtitles,
      cacheEnabled: request.engineSettings.diskCacheEnabled,
      cacheMaxBytes:
          request.engineSettings.diskCacheMaxGb * 1024 * 1024 * 1024,
      allowInsecureTls: request.allowInsecureTls,
      audioPassthroughMode:
          request.engineSettings.effectiveAudioPassthroughMode,
      selectedExternalSubUri: request.selectedExternalSubUri,
      initialAudioIndex: request.initialAudioIndex,
      initialSubtitleIndex: request.initialSubtitleIndex,
      initialAudioIdentity: request.initialAudioIdentity,
      initialSubtitleIdentity: request.initialSubtitleIdentity,
    );
    return PlaybackOpenResult(
      accepted: res.accepted,
      lifecycleState: res.state,
      generation: res.generation,
      errorCode: res.errorCode,
      errorMessage: res.errorMessage,
    );
  }

  @override
  Future<void> play() => engine.play();

  @override
  Future<void> pause() => engine.pause();

  @override
  Future<void> seek(Duration position) => engine.seek(position);

  @override
  Future<void> setRate(double rate) => engine.setRate(rate);

  @override
  Future<void> setVolume(double volume) => engine.setVolume(volume);

  @override
  Future<TrackSelectionResult> selectAudio(
    AudioTrack track, {
    StableTrackIdentity? identity,
  }) => engine.selectAudioTrack(track, identity: identity);

  @override
  Future<TrackSelectionResult> selectSubtitle(
    SubtitleTrack track, {
    StableTrackIdentity? identity,
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  }) => engine.selectSubtitleTrack(track, identity: identity);

  @override
  Future<TrackSelectionResult> mountExternalSubtitle({
    required String uri,
    String? title,
    String? language,
    String? format,
    SubtitleStyleConfig? subtitleStyle,
  }) => engine.setExternalSubtitleWithResult(
    uri: uri,
    title: title,
    language: language,
    format: format,
  );

  @override
  Future<void> setVideoTransform(PlaybackVideoTransformPolicy policy) async {
    if (policy.aspectRatio != null) {
      await engine.setAspectRatio(policy.aspectRatio!);
    }
    if (policy.boxFit != null) {
      await engine.setBoxFit(policy.boxFit!);
    }
    if (policy.zoom != null) {
      await engine.setVideoZoom(policy.zoom!);
    }
    if (policy.transform != null) {
      final mirror = resolveMedia3EffectiveMirror(policy.transform!);
      await engine.setVideoMirror(
        horizontal: mirror.horizontal,
        vertical: mirror.vertical,
      );
    }
    if (policy.pan != null) {
      await engine.setVideoPan(
        panX: policy.pan!.panX,
        panY: policy.pan!.panY,
      );
    }
  }

  @override
  Future<void> setAudioPolicy(PlaybackAudioPolicy policy) async {
    if (policy.passthroughMode != null) {
      await engine.setAudioPassthroughMode(policy.passthroughMode!);
    }
    if (policy.channelMode != null) {
      await engine.setAudioChannelMode(policy.channelMode!);
    }
    await engine.setAudioPitchCorrection(policy.pitchCorrection);
    if (policy.enhance != null) {
      await engine.setAudioEnhance(
        policy.enhance!,
        applyGain: policy.applyGain,
      );
    }
    if (policy.audioDelaySec != null) {
      await engine.setAudioDelayMs((policy.audioDelaySec! * 1000).round());
    }
    if (policy.subDelaySec != null) {
      await engine.setSubtitleDelayMs((policy.subDelaySec! * 1000).round());
    }
  }

  @override
  Future<void> setSubtitleDelay(double delaySec) =>
      engine.setSubtitleDelayMs((delaySec * 1000).round());

  @override
  Future<void> applySubtitleStyle(SubtitleStyleConfig style) =>
      engine.applySubtitleStyle(style, hdrBrightness: style.luminance);

  @override
  Future<void> stepFrame({bool forward = true}) =>
      engine.stepFrame(forward: forward);

  @override
  Future<PlaybackTrackSnapshot> readTracks() async => PlaybackTrackSnapshot(
    tracks: engine.tracks,
    activeTrack: engine.activeTrack,
    identitiesById: engine.trackIdentitiesById,
  );

  @override
  Future<FiraLivePlaybackTelemetry> readTelemetry() async => engine.telemetry;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _lifecycleSub?.cancel();
    await _confirmSub?.cancel();
    _lifecycleSub = null;
    _confirmSub = null;
    if (ownsEngineLifecycle) {
      await engine.dispose();
    }
    await Future.wait([_lifecycleCtrl.close(), _trackConfirmCtrl.close()]);
  }
}
