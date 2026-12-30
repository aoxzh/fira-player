// Dart bridge for Android native Media3 / ExoPlayer (`SurfaceView` hardware
// `video/dolby-vision` + 10-bit HDR10/HLG passthrough composited beneath Flutter UI).

import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../rust/api.dart' as rust_api;
import 'playback_session.dart' show PlaybackBackendLifecycleState;
import 'player_engine_types.dart';
import 'player_pro_controls.dart';
import 'player_subtitle_lifecycle.dart';
import 'player_video_dsp.dart';
import 'subtitle_style_sheet.dart';
import 'track_identity.dart';

export 'playback_session.dart' show PlaybackBackendLifecycleState;
export 'player_video_dsp.dart'
    show FiraMedia3DspAction, FiraMedia3DspCapabilities, FiraMedia3DspPolicyResult,
        FiraMedia3ScreenshotResult, evaluateMedia3VideoDspPolicy,
        resolveMedia3EffectiveMirror;
export 'track_identity.dart'
    show StableTrackIdentity, TrackMediaKind, TrackSelectionResult,
        TrackSelectionStatus;

part 'android_media3_engine_events.dart';

/// Persisted setting keys shared with StorageCacheSettingsCard.
const String _kMedia3PlaybackCacheEnabledKey = 'playback.cache_enabled';
const String _kMedia3PlaybackCacheMaxGbKey = 'playback.cache_max_gb';
const int _kBytesPerGiB = 1024 * 1024 * 1024;
const int _kDefaultCacheQuotaGb = 2;

/// Dart controller wrapping Android's native `FiraMedia3Controller` via
/// `MethodChannel('dev.fira.player/media3')` + `EventChannel('dev.fira.player/media3_events')`.
class AndroidMedia3Engine {
  AndroidMedia3Engine({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    this.settingReader,
  }) : _method = methodChannel ?? _defaultMethodChannel,
       _events = eventChannel ?? _defaultEventChannel;

  static const MethodChannel _defaultMethodChannel = MethodChannel(
    'dev.fira.player/media3',
  );
  static const EventChannel _defaultEventChannel = EventChannel(
    'dev.fira.player/media3_events',
  );

  final MethodChannel _method;
  final EventChannel _events;
  final Future<String?> Function(String key)? settingReader;

  StreamSubscription<dynamic>? _eventSub;
  bool _initialized = false;
  bool _disposed = false;

  final _positionCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration>.broadcast();
  final _bufferCtrl = StreamController<Duration>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _playWhenReadyCtrl = StreamController<bool>.broadcast();
  final _bufferingCtrl = StreamController<bool>.broadcast();
  final _completedCtrl = StreamController<bool>.broadcast();
  final _widthCtrl = StreamController<int?>.broadcast();
  final _heightCtrl = StreamController<int?>.broadcast();
  final _tracksCtrl = StreamController<Tracks>.broadcast();
  final _activeTrackCtrl = StreamController<Track>.broadcast();
  final _telemetryCtrl = StreamController<FiraLivePlaybackTelemetry>.broadcast();
  final _chaptersCtrl = StreamController<List<FiraPlayerChapter>>.broadcast();
  final _errorCtrl = StreamController<String>.broadcast();
  final _lifecycleCtrl = StreamController<Media3LifecycleEvent>.broadcast();
  final _trackConfirmCtrl =
      StreamController<Media3TrackSelectionConfirmation>.broadcast();

  Stream<Duration> get positionStream => _positionCtrl.stream;
  Stream<Duration> get durationStream => _durationCtrl.stream;
  Stream<Duration> get bufferStream => _bufferCtrl.stream;
  Stream<bool> get playingStream => _playingCtrl.stream;
  Stream<bool> get playWhenReadyStream => _playWhenReadyCtrl.stream;
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;
  Stream<bool> get completedStream => _completedCtrl.stream;
  Stream<int?> get widthStream => _widthCtrl.stream;
  Stream<int?> get heightStream => _heightCtrl.stream;
  Stream<Tracks> get tracksStream => _tracksCtrl.stream;
  Stream<Track> get activeTrackStream => _activeTrackCtrl.stream;
  Stream<FiraLivePlaybackTelemetry> get telemetryStream => _telemetryCtrl.stream;
  Stream<List<FiraPlayerChapter>> get chaptersStream => _chaptersCtrl.stream;
  Stream<String> get errorStream => _errorCtrl.stream;
  Stream<Media3LifecycleEvent> get lifecycleStateStream => _lifecycleCtrl.stream;
  Stream<Media3TrackSelectionConfirmation> get trackSelectionConfirmationStream =>
      _trackConfirmCtrl.stream;

  int _openGeneration = 0;
  int _nativeGeneration = 0;
  PlaybackBackendLifecycleState _lifecycleState =
      PlaybackBackendLifecycleState.created;
  bool _firstFrameRendered = false;
  final Map<String, String> _externalSubtitleUrisById = <String, String>{};
  final Map<String, StableTrackIdentity> _trackIdentitiesById =
      <String, StableTrackIdentity>{};
  Duration _lastPosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  bool _lastPlaying = false;
  bool _lastPlayWhenReady = false;
  Tracks _lastTracks = const Tracks();
  Track _lastActiveTrack = const Track();
  List<FiraPlayerChapter> _lastChapters = const [];
  PlayerAudioEnhanceState _lastAudioEnhance = const PlayerAudioEnhanceState();
  FiraMedia3DspCapabilities _dspCapabilities =
      const FiraMedia3DspCapabilities();
  FiraLivePlaybackTelemetry _lastTelemetry = const FiraLivePlaybackTelemetry(
    playbackKernel: 'Media3',
    isNativeHdrOutput: false,
  );

  PlaybackBackendLifecycleState get lifecycleState => _lifecycleState;
  int get nativeGeneration => _nativeGeneration;
  bool get isFirstFrameRendered => _firstFrameRendered;
  bool get isReadyForPlayback =>
      _lifecycleState.isUsable || _firstFrameRendered;
  Map<String, StableTrackIdentity> get trackIdentitiesById =>
      Map<String, StableTrackIdentity>.unmodifiable(_trackIdentitiesById);
  StableTrackIdentity? identityForTrackId(String id) =>
      _trackIdentitiesById[id];

  /// Resolves the external subtitle URI for [track] when it represents either a
  /// URI-backed `SubtitleTrack` or a Media3 track ID mapped from native tracks.
  String? externalSubtitleUriForTrack(SubtitleTrack track) {
    if (track.uri) {
      final raw = track.id.trim();
      return raw.isNotEmpty ? raw : null;
    }
    final mapped = _externalSubtitleUrisById[track.id]?.trim();
    return (mapped != null && mapped.isNotEmpty) ? mapped : null;
  }

  Duration get position => _lastPosition;
  Duration get duration => _lastDuration;
  bool get playing => _lastPlaying;
  bool get playWhenReady => _lastPlayWhenReady;
  Tracks get tracks => _lastTracks;
  Track get activeTrack => _lastActiveTrack;
  List<FiraPlayerChapter> get chapters => _lastChapters;
  PlayerAudioEnhanceState get lastAudioEnhance => _lastAudioEnhance;
  FiraMedia3DspCapabilities get dspCapabilities => _dspCapabilities;
  FiraLivePlaybackTelemetry get telemetry => _lastTelemetry;
  bool get isInitialized => _initialized && !_disposed;

  /// Initializes the native Android `SurfaceView` + Media3 `ExoPlayer` beneath Flutter.
  Future<bool> initialize({
    FiraAudioPassthroughMode audioPassthroughMode = FiraAudioPassthroughMode.off,
  }) async {
    if (_disposed) return false;
    if (_initialized) return true;
    try {
      _eventSub ??= _events.receiveBroadcastStream().listen(
        _handleNativeEvent,
        onError: (_) {},
      );
      final ok = await _method.invokeMethod<bool>('initialize', {
        'audioPassthroughMode': passthroughModeWireValue(audioPassthroughMode),
      });
      _initialized = ok == true;
      return _initialized;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static String passthroughModeWireValue(FiraAudioPassthroughMode mode) =>
      switch (mode) {
        FiraAudioPassthroughMode.off => 'off',
        FiraAudioPassthroughMode.all => 'all',
        FiraAudioPassthroughMode.dolbyOnly => 'dolbyOnly',
        FiraAudioPassthroughMode.dtsOnly => 'dtsOnly',
      };

  /// Returns a non-null kernel-switch reason if selecting [track] on Android Media3
  /// should live-switch to `libmpv` (ASS/SSA styled subtitles or Blu-ray/DVD bitmap
  /// PGS/VobSub tracks that Media3 cannot render natively).
  static String? libmpvFallbackReasonForSubtitle(SubtitleTrack track) {
    final uriPart = track.uri
        ? track.id.split('?').first.split('#').first
        : '';
    final probe =
        '${track.codec ?? ''} ${track.title ?? ''} $uriPart'.toLowerCase();
    final isAss =
        probe.contains('ass') ||
        probe.contains('ssa') ||
        uriPart.toLowerCase().endsWith('.ass') ||
        uriPart.toLowerCase().endsWith('.ssa');
    if (isAss) return 'ASS/SSA → libmpv';
    final isBitmap =
        probe.contains('pgs') ||
        probe.contains('hdmv_pgs') ||
        probe.contains('dvd_subtitle') ||
        probe.contains('vobsub') ||
        probe.contains('dvdsub') ||
        uriPart.toLowerCase().endsWith('.sup') ||
        uriPart.toLowerCase().endsWith('.idx');
    if (isBitmap) return 'PGS/VobSub → libmpv';
    return null;
  }

  static Future<bool> resolveAllowInsecureTls({
    required FiraCoreService core,
    required String uri,
    int? directSourceId,
  }) => _resolveAllowInsecureTlsImpl(
    core: core,
    uri: uri,
    directSourceId: directSourceId,
  );

  static Future<
    ({List<FiraPlayerChapter> chapters, List<FiraIntroSegment> segments})
  >
  loadDirectChaptersAndSegments({
    required FiraCoreService core,
    required int sourceId,
    required String remoteId,
  }) => _loadDirectChaptersAndSegmentsImpl(
    core: core,
    sourceId: sourceId,
    remoteId: remoteId,
  );

  /// Resolves disk-cache settings from persisted app preferences when the caller
  /// does not explicitly pass [cacheEnabled] / [cacheMaxBytes].
  Future<({bool enabled, int maxBytes})> _resolveDiskCacheConfig({
    bool? cacheEnabled,
    int? cacheMaxBytes,
  }) async {
    if (cacheEnabled != null && (cacheMaxBytes != null || !cacheEnabled)) {
      return (
        enabled: cacheEnabled,
        maxBytes: cacheEnabled
            ? (cacheMaxBytes != null && cacheMaxBytes > 0
                  ? cacheMaxBytes
                  : _kDefaultCacheQuotaGb * _kBytesPerGiB)
            : 0,
      );
    }

    bool resolvedEnabled = cacheEnabled ?? false;
    int resolvedMaxBytes =
        (cacheMaxBytes != null && cacheMaxBytes > 0) ? cacheMaxBytes : 0;

    try {
      final reader = settingReader ?? _defaultReadSetting;
      if (cacheEnabled == null) {
        final enabledRaw = await reader(_kMedia3PlaybackCacheEnabledKey);
        if (enabledRaw != null) {
          final normalized = enabledRaw.trim().toLowerCase();
          resolvedEnabled =
              normalized != 'false' &&
              normalized != '0' &&
              normalized != 'no' &&
              normalized != 'off';
        } else {
          // Matches StorageCacheSettingsCard default (enabled = true) once settings store is readable.
          resolvedEnabled = true;
        }
      }
      if (resolvedEnabled && resolvedMaxBytes <= 0) {
        final maxGbRaw = await reader(_kMedia3PlaybackCacheMaxGbKey);
        final parsedGb = int.tryParse(maxGbRaw?.trim() ?? '');
        final safeGb = (parsedGb != null && parsedGb >= 1 && parsedGb <= 16)
            ? parsedGb
            : _kDefaultCacheQuotaGb;
        resolvedMaxBytes = safeGb * _kBytesPerGiB;
      }
    } catch (_) {
      // Headless tests / uninitialized Rust bridge fall back cleanly to cache disabled
      // unless explicitly enabled by caller.
      if (cacheEnabled == null) {
        resolvedEnabled = false;
        resolvedMaxBytes = 0;
      } else if (resolvedEnabled && resolvedMaxBytes <= 0) {
        resolvedMaxBytes = _kDefaultCacheQuotaGb * _kBytesPerGiB;
      }
    }

    return (
      enabled: resolvedEnabled,
      maxBytes: resolvedEnabled ? resolvedMaxBytes : 0,
    );
  }

  static Future<String?> _defaultReadSetting(String key) =>
      rust_api.getSetting(key: key);

  /// Opens a media URI (local file or HTTP/HTTPS proxy stream) in Media3 ExoPlayer.
  ///
  /// Returning `accepted == true` ONLY indicates ExoPlayer entered `opening`
  /// (`prepare()` scheduled) — NOT that a video frame has rendered! Callers
  /// must observe [lifecycleStateStream] for `firstFrame` / `playing` / `failed`.
  Future<Media3OpenResult> openWithResult({
    required String uri,
    Map<String, String>? httpHeaders,
    Duration? start,
    bool autoPlay = true,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool? cacheEnabled,
    int? cacheMaxBytes,
    bool allowInsecureTls = false,
    FiraAudioPassthroughMode? audioPassthroughMode,
    String? selectedExternalSubUri,
    int? initialAudioIndex,
    int? initialSubtitleIndex,
    StableTrackIdentity? initialAudioIdentity,
    StableTrackIdentity? initialSubtitleIdentity,
  }) async {
    if (!isInitialized) {
      return Media3OpenResult(
        accepted: false,
        state: PlaybackBackendLifecycleState.failed,
        generation: _nativeGeneration,
        errorCode: 'NOT_INITIALIZED',
        errorMessage: 'Media3 engine is not initialized',
      );
    }
    final openGen = ++_openGeneration;
    final cacheCfg = await _resolveDiskCacheConfig(
      cacheEnabled: cacheEnabled,
      cacheMaxBytes: cacheMaxBytes,
    );
    if (!isInitialized || openGen != _openGeneration) {
      return Media3OpenResult(
        accepted: false,
        state: PlaybackBackendLifecycleState.failed,
        generation: _nativeGeneration,
        errorCode: 'SUPERSEDED',
        errorMessage: 'Media3 open superseded before invoke',
      );
    }

    final prevPosition = _lastPosition;
    final prevDuration = _lastDuration;
    final prevPlaying = _lastPlaying;
    final prevPlayWhenReady = _lastPlayWhenReady;
    final prevTracks = _lastTracks;
    final prevActiveTrack = _lastActiveTrack;
    final prevChapters = _lastChapters;
    final prevTelemetry = _lastTelemetry;
    final prevLifecycle = _lifecycleState;
    final prevFirstFrame = _firstFrameRendered;
    final prevNativeGen = _nativeGeneration;
    final prevExternalSubUris = Map<String, String>.from(
      _externalSubtitleUrisById,
    );
    final prevTrackIdentities = Map<String, StableTrackIdentity>.from(
      _trackIdentitiesById,
    );

    void restorePreviousState() {
      _lastPosition = prevPosition;
      _lastDuration = prevDuration;
      _lastPlaying = prevPlaying;
      _lastPlayWhenReady = prevPlayWhenReady;
      _lastTracks = prevTracks;
      _lastActiveTrack = prevActiveTrack;
      _lastChapters = prevChapters;
      _lastTelemetry = prevTelemetry;
      _lifecycleState = prevLifecycle;
      _firstFrameRendered = prevFirstFrame;
      _nativeGeneration = prevNativeGen;
      _externalSubtitleUrisById
        ..clear()
        ..addAll(prevExternalSubUris);
      _trackIdentitiesById
        ..clear()
        ..addAll(prevTrackIdentities);
    }

    try {
      // Clear media-scoped state immediately before invoking native open so
      // stale events received during the async cache-config lookup are wiped
      // while preserving prior state if open() fails or is superseded.
      _lastPosition = Duration.zero;
      _lastDuration = Duration.zero;
      _lastPlaying = false;
      _lastPlayWhenReady = autoPlay;
      _lastTracks = const Tracks();
      _lastActiveTrack = const Track();
      _lastChapters = const [];
      _firstFrameRendered = false;
      _lifecycleState = PlaybackBackendLifecycleState.opening;
      _externalSubtitleUrisById.clear();
      _trackIdentitiesById.clear();
      _lastTelemetry = const FiraLivePlaybackTelemetry(
        playbackKernel: 'Media3',
        isNativeHdrOutput: false,
      );
      final cleanSelectedSubUri = selectedExternalSubUri?.trim();
      final raw = await _method.invokeMethod<dynamic>('open', {
        'uri': uri,
        'headers': httpHeaders ?? const <String, String>{},
        'startPositionMs': start?.inMilliseconds ?? 0,
        'autoPlay': autoPlay,
        'cacheEnabled': cacheCfg.enabled,
        'cacheMaxBytes': cacheCfg.maxBytes,
        'allowInsecureTls': allowInsecureTls,
        if (audioPassthroughMode != null)
          'audioPassthroughMode': passthroughModeWireValue(
            audioPassthroughMode,
          ),
        if (cleanSelectedSubUri != null && cleanSelectedSubUri.isNotEmpty)
          'selectedExternalSubUri': cleanSelectedSubUri,
        'initialAudioIndex': ?initialAudioIndex,
        'initialSubtitleIndex': ?initialSubtitleIndex,
        if (initialAudioIdentity != null)
          'initialAudioIdentity': initialAudioIdentity.toMethodChannelHintMap(),
        if (initialSubtitleIdentity != null)
          'initialSubtitleIdentity':
              initialSubtitleIdentity.toMethodChannelHintMap(),
        'externalSubtitles': [
          for (final s in externalSubtitles)
            {
              'uri': s.uri,
              'title': s.title,
              'language': s.language ?? '',
              'format': s.format,
            },
        ],
      });
      if (openGen != _openGeneration) {
        return Media3OpenResult(
          accepted: false,
          state: PlaybackBackendLifecycleState.failed,
          generation: _nativeGeneration,
          errorCode: 'SUPERSEDED',
          errorMessage: 'Media3 open superseded while in flight',
        );
      }
      final result = Media3OpenResult.fromChannelResponse(
        raw,
        fallbackGeneration: openGen,
      );
      if (result.accepted) {
        _lastPlayWhenReady = autoPlay;
        if (result.generation > _nativeGeneration) {
          _nativeGeneration = result.generation;
        }
        // Only transition to `opening` here unless native already reported a
        // later lifecycle event while `open` was awaiting.
        if (_lifecycleState == PlaybackBackendLifecycleState.created) {
          _transitionLifecycle(
            result.state,
            generation: _nativeGeneration,
          );
        } else if (!_firstFrameRendered &&
            _lifecycleState == PlaybackBackendLifecycleState.opening) {
          _emitLifecycleEvent(
            Media3LifecycleEvent(
              state: PlaybackBackendLifecycleState.opening,
              previousState: prevLifecycle,
              generation: _nativeGeneration,
              timestampMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
        return result;
      }
      restorePreviousState();
      _transitionLifecycle(
        PlaybackBackendLifecycleState.failed,
        generation: result.generation,
        errorCode: result.errorCode,
        errorMessage: result.errorMessage,
      );
      return result;
    } catch (e) {
      if (openGen == _openGeneration) {
        restorePreviousState();
        _transitionLifecycle(
          PlaybackBackendLifecycleState.failed,
          generation: openGen,
          errorCode: 'OPEN_EXCEPTION',
          errorMessage: e.toString(),
        );
      }
      return Media3OpenResult(
        accepted: false,
        state: PlaybackBackendLifecycleState.failed,
        generation: openGen,
        errorCode: 'OPEN_EXCEPTION',
        errorMessage: e.toString(),
      );
    }
  }

  /// Backward-compatible wrapper around [openWithResult] returning `accepted`.
  Future<bool> open({
    required String uri,
    Map<String, String>? httpHeaders,
    Duration? start,
    bool autoPlay = true,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool? cacheEnabled,
    int? cacheMaxBytes,
    bool allowInsecureTls = false,
    FiraAudioPassthroughMode? audioPassthroughMode,
    String? selectedExternalSubUri,
    int? initialAudioIndex,
    int? initialSubtitleIndex,
    StableTrackIdentity? initialAudioIdentity,
    StableTrackIdentity? initialSubtitleIdentity,
  }) async => (await openWithResult(
    uri: uri,
    httpHeaders: httpHeaders,
    start: start,
    autoPlay: autoPlay,
    externalSubtitles: externalSubtitles,
    cacheEnabled: cacheEnabled,
    cacheMaxBytes: cacheMaxBytes,
    allowInsecureTls: allowInsecureTls,
    audioPassthroughMode: audioPassthroughMode,
    selectedExternalSubUri: selectedExternalSubUri,
    initialAudioIndex: initialAudioIndex,
    initialSubtitleIndex: initialSubtitleIndex,
    initialAudioIdentity: initialAudioIdentity,
    initialSubtitleIdentity: initialSubtitleIdentity,
  )).accepted;

  Future<void> play() async {
    if (!isInitialized) return;
    _lastPlayWhenReady = true;
    try { await _method.invokeMethod<void>('play'); } catch (_) {}
  }

  Future<void> pause() async {
    if (!isInitialized) return;
    _lastPlayWhenReady = false;
    try { await _method.invokeMethod<void>('pause'); } catch (_) {}
  }

  Future<void> playOrPause() => (_lastPlaying || _lastPlayWhenReady) ? pause() : play();

  Future<void> seek(Duration position) async {
    if (!isInitialized) return;
    try {
      final ms = position.inMilliseconds.clamp(0, 1 << 40);
      _lastPosition = Duration(milliseconds: ms);
      await _method.invokeMethod<void>('seek', {'positionMs': ms});
    } catch (_) {}
  }

  Future<void> setRate(double speed) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setRate', {'speed': speed.clamp(0.25, 4.0)}); } catch (_) {}
  }

  /// Sets output volume (`0`–`200`, where `> 100` engages Android `LoudnessEnhancer`).
  Future<void> setVolume(double volume0to200) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setVolume', {'volume': (volume0to200 / 100.0).clamp(0.0, 2.0)}); } catch (_) {}
  }

  /// Applies Night Mode multiband DRC and 2.5 kHz Dialogue Boost (`DynamicsProcessing`
  /// on API 28+) on Media3.
  ///
  /// By default [applyGain] is `false` so volume/mute (`0%..200%`) set via [setVolume]
  /// is never clobbered by `enhance.clampedGain` (`100%..200%`). Pass `applyGain: true`
  /// only when explicitly applying the software boost slider alongside DRC/Voice Boost.
  Future<void> setAudioEnhance(
    PlayerAudioEnhanceState enhance, {
    bool applyGain = false,
  }) async {
    if (!isInitialized) return;
    _lastAudioEnhance = enhance;
    try {
      await _method.invokeMethod<void>('setAudioEnhance', {
        'nightModeDrc': enhance.nightModeDrc,
        'voiceBoost': enhance.voiceBoost,
        if (applyGain) 'gainPercent': enhance.clampedGain,
      });
    } catch (_) {}
  }

  /// Updates HDMI/eARC bitstream passthrough policy (`off`, `all`, `dolbyOnly`, `dtsOnly`).
  Future<void> setAudioPassthroughMode(FiraAudioPassthroughMode mode) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setAudioPassthroughMode', {'mode': passthroughModeWireValue(mode)}); } catch (_) {}
  }

  /// Updates Media3 PCM channel-mixing mode (`auto`, `stereoDownmix`, `surround51`, `mono`, `leftOnly`, `rightOnly`, `reverseStereo`).
  Future<void> setAudioChannelMode(FiraAudioChannelMode mode) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setAudioChannelMode', {'mode': mode.name}); } catch (_) {}
  }

  /// Toggles speed-change pitch preservation on Media3 (`pitch = 1.0` vs `pitch = speed`).
  Future<void> setAudioPitchCorrection(bool enabled) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setAudioPitchCorrection', {'enabled': enabled}); } catch (_) {}
  }

  /// Sets real-time audio sync delay in milliseconds (`-5000` to `+5000` ms).
  Future<void> setAudioDelayMs(int delayMs) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setAudioDelayMs', {'delayMs': delayMs.clamp(-5000, 5000)}); } catch (_) {}
  }

  /// Sets subtitle sync delay in milliseconds (`-10000` to `+10000` ms).
  Future<void> setSubtitleDelayMs(int delayMs) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('setSubtitleDelayMs', {'delayMs': delayMs.clamp(-10000, 10000)}); } catch (_) {}
  }

  /// Pauses and steps playback by one exact video frame (`forward` or backward).
  Future<void> stepFrame({bool forward = true}) async {
    if (!isInitialized) return;
    try { await _method.invokeMethod<void>('stepFrame', {'forward': forward}); } catch (_) {}
  }

  Future<void> setBoxFit(FiraVideoFit fit) async {
    if (!isInitialized) return;
    try {
      final mode = switch (fit) {
        FiraVideoFit.contain => 0,
        FiraVideoFit.cover => 1,
        FiraVideoFit.fill => 2,
      };
      await _method.invokeMethod<void>('setBoxFit', {'mode': mode});
    } catch (_) {}
  }

  /// Applies an aspect ratio / resize preset (`auto`/`16:9`/`4:3`/`2.35:1`/`fill`)
  /// onto Media3's `AspectRatioFrameLayout`.
  Future<void> setAspectRatio(FiraAspectRatioPreset preset) async {
    if (!isInitialized) return;
    final (String name, double? ratio) = switch (preset) {
      FiraAspectRatioPreset.auto => ('auto', null),
      FiraAspectRatioPreset.r16x9 => ('16:9', 16.0 / 9.0),
      FiraAspectRatioPreset.r4x3 => ('4:3', 4.0 / 3.0),
      FiraAspectRatioPreset.r235x1 => ('2.35:1', 2.35),
      FiraAspectRatioPreset.fill => ('fill', null),
    };
    try {
      await _method.invokeMethod<void>('setAspectRatio', {
        'preset': name,
        'ratio': ?ratio,
      });
    } catch (_) {}
  }

  /// Applies a named aspect ratio or resize override (`fit`, `fill`, `zoom`,
  /// `16:9`, `4:3`, `21:9`, `2.35:1`, or a numeric [ratio]).
  Future<void> setAspectRatioOverride({
    String preset = 'auto',
    double? ratio,
  }) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('setAspectRatio', {
        'preset': preset.trim().toLowerCase(),
        if (ratio != null && ratio.isFinite && ratio > 0) 'ratio': ratio,
      });
    } catch (_) {}
  }

  Future<void> setVideoZoom(double scale) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('setVideoZoom', {'scale': scale.clamp(0.5, 3.0)});
    } catch (_) {}
  }

  /// Applies horizontal/vertical mirror flip via `scaleX`/`scaleY` on `aspectContainer`.
  Future<void> setVideoMirror({required bool horizontal, required bool vertical}) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('setVideoMirror', {
        'horizontal': horizontal,
        'vertical': vertical,
      });
    } catch (_) {}
  }

  /// Applies normalized 2D video pan (`-1.0..1.0`), clamped natively to `(scale - 1) / 2`.
  Future<void> setVideoPan({required double panX, required double panY}) async {
    if (!isInitialized) return;
    final sx = panX.isFinite ? panX.clamp(-1.0, 1.0).toDouble() : 0.0;
    final sy = panY.isFinite ? panY.clamp(-1.0, 1.0).toDouble() : 0.0;
    try {
      await _method.invokeMethod<void>('setVideoPan', {'panX': sx, 'panY': sy});
    } catch (_) {}
  }

  /// Queries native Media3 Video DSP & screenshot capability metadata.
  Future<FiraMedia3DspCapabilities> queryCapabilities() async {
    if (!isInitialized) return _dspCapabilities;
    try {
      final raw = await _method.invokeMethod<dynamic>('getCapabilities');
      if (raw is Map) {
        _dspCapabilities = FiraMedia3DspCapabilities.fromMap(raw);
      }
    } catch (_) {}
    return _dspCapabilities;
  }

  /// Evaluates whether [transform]/[videoEq]/[sharpen]/[cropPreset] can run natively
  /// on Media3, should fall back to `libmpvTexture` (`auto`), or show an HDR notice (`nativeHdr`).
  FiraMedia3DspPolicyResult evaluateDspPolicy({
    required FiraPlaybackBackendMode backendMode,
    PlayerVideoTransform transform = const PlayerVideoTransform(),
    FiraVideoEqState videoEq = const FiraVideoEqState(),
    double sharpen = 0.0,
    FiraVideoCropPreset cropPreset = FiraVideoCropPreset.none,
  }) => evaluateMedia3VideoDspPolicy(
    backendMode: backendMode,
    transform: transform,
    videoEq: videoEq,
    sharpen: sharpen,
    cropPreset: cropPreset,
    capabilities: _dspCapabilities,
  );

  /// Captures the active Media3 `SurfaceView` via Android `PixelCopy` (API 24+).
  Future<FiraMedia3ScreenshotResult> captureScreenshotResult() async {
    if (!isInitialized) {
      return const FiraMedia3ScreenshotResult(
        errorCode: 'NOT_INITIALIZED',
        errorMessage: 'Media3 engine is not initialized',
      );
    }
    try {
      final raw = await _method.invokeMethod<dynamic>('captureScreenshot');
      if (raw is Uint8List && raw.isNotEmpty) {
        return FiraMedia3ScreenshotResult(bytes: raw);
      }
      if (raw is List<int> && raw.isNotEmpty) {
        return FiraMedia3ScreenshotResult(bytes: Uint8List.fromList(raw));
      }
      return const FiraMedia3ScreenshotResult(
        errorCode: 'EMPTY_FRAME',
        errorMessage: 'Media3 returned empty screenshot data',
      );
    } on PlatformException catch (e) {
      return FiraMedia3ScreenshotResult(
        errorCode: e.code,
        errorMessage: e.message ?? 'Screenshot capture failed',
      );
    } catch (e) {
      return FiraMedia3ScreenshotResult(
        errorCode: 'CAPTURE_ERROR',
        errorMessage: e.toString(),
      );
    }
  }

  /// Captures PNG screenshot bytes from Media3 `SurfaceView` (`null` on error/DRM).
  Future<Uint8List?> captureScreenshot() async => (await captureScreenshotResult()).bytes;

  Future<TrackSelectionResult> selectAudioTrack(
    AudioTrack track, {
    StableTrackIdentity? identity,
  }) async {
    if (!isInitialized) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Media3 engine is not initialized',
        generation: _nativeGeneration,
      );
    }
    try {
      final hints =
          (identity ?? _trackIdentitiesById[track.id])?.toMethodChannelHintMap();
      final raw = await _method.invokeMethod<dynamic>('selectAudioTrack', {
        'id': track.id,
        if (track.language != null) 'language': track.language,
        if (track.title != null) 'title': track.title,
        if (track.codec != null) 'codec': track.codec,
        if (track.channelscount != null) 'channelCount': track.channelscount,
        ...?hints,
      });
      return TrackSelectionResult.fromChannelResponse(
        raw,
        requestedTrackId: track.id,
        fallbackGeneration: _nativeGeneration,
      );
    } on MissingPluginException catch (e) {
      return TrackSelectionResult.unsupported(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.message ?? 'MissingPluginException',
        generation: _nativeGeneration,
      );
    } on PlatformException catch (e) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.message ?? e.code,
        generation: _nativeGeneration,
      );
    } catch (e) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.toString(),
        generation: _nativeGeneration,
      );
    }
  }

  Future<TrackSelectionResult> selectSubtitleTrack(
    SubtitleTrack track, {
    StableTrackIdentity? identity,
  }) async {
    if (!isInitialized) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: 'Media3 engine is not initialized',
        generation: _nativeGeneration,
      );
    }
    try {
      final hints =
          (identity ?? _trackIdentitiesById[track.id])?.toMethodChannelHintMap();
      final raw = await _method.invokeMethod<dynamic>('selectSubtitleTrack', {
        'id': track.id,
        if (track.uri) 'uri': track.id,
        if (track.title != null) 'title': track.title,
        if (track.language != null) 'language': track.language,
        if (track.codec != null) 'codec': track.codec,
        ...?hints,
      });
      return TrackSelectionResult.fromChannelResponse(
        raw,
        requestedTrackId: track.id,
        fallbackGeneration: _nativeGeneration,
      );
    } on MissingPluginException catch (e) {
      return TrackSelectionResult.unsupported(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.message ?? 'MissingPluginException',
        generation: _nativeGeneration,
      );
    } on PlatformException catch (e) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.message ?? e.code,
        generation: _nativeGeneration,
      );
    } catch (e) {
      return TrackSelectionResult.backendRejected(
        trackId: track.id,
        requestedTrackId: track.id,
        reason: e.toString(),
        generation: _nativeGeneration,
      );
    }
  }

  /// Mounts an external subtitle URI at runtime via Media3 `MergingMediaSource`
  /// and returns a structured [TrackSelectionResult].
  Future<TrackSelectionResult> setExternalSubtitleWithResult({
    required String uri,
    String? title,
    String? language,
    String? format,
  }) async {
    final trimmed = uri.trim();
    if (!isInitialized || trimmed.isEmpty) {
      return TrackSelectionResult.backendRejected(
        trackId: trimmed.isEmpty ? null : trimmed,
        requestedTrackId: trimmed.isEmpty ? null : trimmed,
        reason: !isInitialized
            ? 'Media3 engine is not initialized'
            : 'External subtitle URI is empty',
        generation: _nativeGeneration,
      );
    }
    try {
      final raw = await _method.invokeMethod<dynamic>('setExternalSubtitle', {
        'uri': trimmed,
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim(),
        if (format != null && format.trim().isNotEmpty) 'format': format.trim(),
      });
      return TrackSelectionResult.fromChannelResponse(
        raw,
        requestedTrackId: trimmed,
        fallbackGeneration: _nativeGeneration,
      );
    } on MissingPluginException catch (e) {
      return TrackSelectionResult.unsupported(
        trackId: trimmed,
        requestedTrackId: trimmed,
        reason: e.message ?? 'MissingPluginException',
        generation: _nativeGeneration,
      );
    } on PlatformException catch (e) {
      return TrackSelectionResult.backendRejected(
        trackId: trimmed,
        requestedTrackId: trimmed,
        reason: e.message ?? e.code,
        generation: _nativeGeneration,
      );
    } catch (e) {
      return TrackSelectionResult.backendRejected(
        trackId: trimmed,
        requestedTrackId: trimmed,
        reason: e.toString(),
        generation: _nativeGeneration,
      );
    }
  }

  /// Backward-compatible wrapper around [setExternalSubtitleWithResult].
  Future<bool> setExternalSubtitle({
    required String uri,
    String? title,
    String? language,
    String? format,
  }) async => (await setExternalSubtitleWithResult(
    uri: uri,
    title: title,
    language: language,
    format: format,
  )).isSelected;

  /// Builds the native `setSubtitleStyle` payload mapping all [SubtitleStyleConfig]
  /// properties plus optional [hdrBrightness] dimming (`0.25`–`1.0`) for OLED HDR/DV.
  static Map<String, Object?> buildSubtitleStylePayload(
    SubtitleStyleConfig style, {
    double hdrBrightness = 1.0,
  }) => _buildSubtitleStylePayloadImpl(style, hdrBrightness: hdrBrightness);

  Future<void> applySubtitleStyle(
    SubtitleStyleConfig style, {
    double hdrBrightness = 1.0,
  }) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>(
        'setSubtitleStyle',
        buildSubtitleStylePayload(style, hdrBrightness: hdrBrightness),
      );
    } catch (_) {}
  }

  Future<void> setVisible(bool visible) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('setVisible', {'visible': visible});
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _transitionLifecycle(
      PlaybackBackendLifecycleState.disposing,
      generation: _nativeGeneration,
    );
    _disposed = true;
    _initialized = false;
    await _eventSub?.cancel();
    _eventSub = null;
    try { await _method.invokeMethod<void>('dispose'); } catch (_) {}
    await Future.wait([
      _positionCtrl.close(), _durationCtrl.close(), _bufferCtrl.close(),
      _playingCtrl.close(), _playWhenReadyCtrl.close(), _bufferingCtrl.close(),
      _completedCtrl.close(), _widthCtrl.close(), _heightCtrl.close(),
      _tracksCtrl.close(), _activeTrackCtrl.close(), _telemetryCtrl.close(),
      _chaptersCtrl.close(), _errorCtrl.close(),
      _lifecycleCtrl.close(), _trackConfirmCtrl.close(),
    ]);
  }

  /// Parses an incoming native event map from `EventChannel('dev.fira.player/media3_events')`.
  void handleEventForTest(Map<dynamic, dynamic> raw) => _handleNativeEvent(raw);

  void _handleNativeEvent(dynamic raw) => _parseNativeEvent(raw);
}
