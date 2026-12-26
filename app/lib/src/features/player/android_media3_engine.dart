// Dart bridge for Android native Media3 / ExoPlayer (`SurfaceView` hardware
// `video/dolby-vision` + 10-bit HDR10/HLG passthrough composited beneath Flutter UI).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../rust/api.dart' as rust_api;
import 'player_engine_types.dart';
import 'subtitle_style_sheet.dart';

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
  final _bufferingCtrl = StreamController<bool>.broadcast();
  final _completedCtrl = StreamController<bool>.broadcast();
  final _widthCtrl = StreamController<int?>.broadcast();
  final _heightCtrl = StreamController<int?>.broadcast();
  final _tracksCtrl = StreamController<Tracks>.broadcast();
  final _activeTrackCtrl = StreamController<Track>.broadcast();
  final _telemetryCtrl = StreamController<FiraLivePlaybackTelemetry>.broadcast();
  final _errorCtrl = StreamController<String>.broadcast();

  Stream<Duration> get positionStream => _positionCtrl.stream;
  Stream<Duration> get durationStream => _durationCtrl.stream;
  Stream<Duration> get bufferStream => _bufferCtrl.stream;
  Stream<bool> get playingStream => _playingCtrl.stream;
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;
  Stream<bool> get completedStream => _completedCtrl.stream;
  Stream<int?> get widthStream => _widthCtrl.stream;
  Stream<int?> get heightStream => _heightCtrl.stream;
  Stream<Tracks> get tracksStream => _tracksCtrl.stream;
  Stream<Track> get activeTrackStream => _activeTrackCtrl.stream;
  Stream<FiraLivePlaybackTelemetry> get telemetryStream => _telemetryCtrl.stream;
  Stream<String> get errorStream => _errorCtrl.stream;

  Duration _lastPosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  bool _lastPlaying = false;
  Tracks _lastTracks = const Tracks();
  Track _lastActiveTrack = const Track();
  FiraLivePlaybackTelemetry _lastTelemetry = const FiraLivePlaybackTelemetry(
    playbackKernel: 'Media3',
    isNativeHdrOutput: true,
  );

  Duration get position => _lastPosition;
  Duration get duration => _lastDuration;
  bool get playing => _lastPlaying;
  Tracks get tracks => _lastTracks;
  Track get activeTrack => _lastActiveTrack;
  FiraLivePlaybackTelemetry get telemetry => _lastTelemetry;
  bool get isInitialized => _initialized && !_disposed;

  /// Initializes the native Android `SurfaceView` + Media3 `ExoPlayer` beneath Flutter.
  Future<bool> initialize() async {
    if (_disposed) return false;
    if (_initialized) return true;
    try {
      _eventSub ??= _events.receiveBroadcastStream().listen(
        _handleNativeEvent,
        onError: (_) {},
      );
      final ok = await _method.invokeMethod<bool>('initialize');
      _initialized = ok == true;
      return _initialized;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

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
  /// When [cacheEnabled] or [cacheMaxBytes] are omitted, falls back to persisted
  /// `playback.cache_enabled` and `playback.cache_max_gb` settings (safe no-op
  /// fallback when preferences are unavailable in tests).
  Future<bool> open({
    required String uri,
    Map<String, String>? httpHeaders,
    Duration? start,
    bool autoPlay = true,
    List<FiraExternalSubtitle> externalSubtitles = const [],
    bool? cacheEnabled,
    int? cacheMaxBytes,
  }) async {
    if (!isInitialized) return false;
    try {
      final cacheCfg = await _resolveDiskCacheConfig(
        cacheEnabled: cacheEnabled,
        cacheMaxBytes: cacheMaxBytes,
      );
      final ok = await _method.invokeMethod<bool>('open', {
        'uri': uri,
        'headers': httpHeaders ?? const <String, String>{},
        'startPositionMs': start?.inMilliseconds ?? 0,
        'autoPlay': autoPlay,
        'cacheEnabled': cacheCfg.enabled,
        'cacheMaxBytes': cacheCfg.maxBytes,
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
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> play() async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('play');
    } catch (_) {}
  }

  Future<void> pause() async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('pause');
    } catch (_) {}
  }

  Future<void> playOrPause() => _lastPlaying ? pause() : play();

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
    try {
      await _method.invokeMethod<void>('setRate', {
        'speed': speed.clamp(0.25, 4.0),
      });
    } catch (_) {}
  }

  /// Sets output volume (`0`–`200`, where `> 100` engages Android `LoudnessEnhancer`).
  Future<void> setVolume(double volume0to200) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('setVolume', {
        'volume': (volume0to200 / 100.0).clamp(0.0, 2.0),
      });
    } catch (_) {}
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
      await _method.invokeMethod<void>('setVideoZoom', {
        'scale': scale.clamp(0.5, 3.0),
      });
    } catch (_) {}
  }

  Future<void> selectAudioTrack(AudioTrack track) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('selectAudioTrack', {'id': track.id});
    } catch (_) {}
  }

  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    if (!isInitialized) return;
    try {
      await _method.invokeMethod<void>('selectSubtitleTrack', {
        'id': track.id,
        if (track.uri) 'uri': track.id,
        if (track.title != null) 'title': track.title,
        if (track.language != null) 'language': track.language,
      });
    } catch (_) {}
  }

  /// Mounts an external subtitle URI at runtime via Media3 `MergingMediaSource`
  /// while preserving playback position and play/pause state.
  Future<bool> setExternalSubtitle({
    required String uri,
    String? title,
    String? language,
    String? format,
  }) async {
    if (!isInitialized || uri.trim().isEmpty) return false;
    try {
      final ok = await _method.invokeMethod<bool>('setExternalSubtitle', {
        'uri': uri.trim(),
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (language != null && language.trim().isNotEmpty)
          'language': language.trim(),
        if (format != null && format.trim().isNotEmpty) 'format': format.trim(),
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Builds the native `setSubtitleStyle` payload mapping all [SubtitleStyleConfig]
  /// properties plus optional [hdrBrightness] dimming (`0.25`–`1.0`) for OLED HDR/DV.
  static Map<String, Object?> buildSubtitleStylePayload(
    SubtitleStyleConfig style, {
    double hdrBrightness = 1.0,
  }) {
    final safe = style.sanitized();
    final dim = hdrBrightness.isFinite ? hdrBrightness.clamp(0.25, 1.0) : 1.0;

    final effectiveSize = (safe.fontSize * safe.subScale).clamp(
      16.0,
      SubtitleStyleConfig.maxEffectiveFontSize,
    );
    final fontSizeSp = (effectiveSize * 0.55).clamp(12.0, 44.0);

    final baseColor = safe.colorPreset.color;
    final r = (baseColor.r * 255.0 * dim).round().clamp(0, 255);
    final g = (baseColor.g * 255.0 * dim).round().clamp(0, 255);
    final b = (baseColor.b * 255.0 * dim).round().clamp(0, 255);
    final foregroundColor = (0xFF << 24) | (r << 16) | (g << 8) | b;

    final bgAlpha = (safe.bgOpacity.clamp(0.0, 0.8) * 255.0).round().clamp(
      0,
      255,
    );
    final backgroundColor = bgAlpha == 0 ? 0x00000000 : (bgAlpha << 24);

    final String edgeType;
    if (safe.outlineWidth > 0.1) {
      edgeType = 'outline';
    } else if (safe.shadowOffset > 0.1) {
      edgeType = 'dropShadow';
    } else {
      edgeType = 'none';
    }

    final bottomPaddingFraction = ((100 - safe.verticalPos) / 100.0).clamp(
      0.02,
      0.25,
    );

    return <String, Object?>{
      'fontSizeSp': fontSizeSp,
      'fontScale': safe.subScale,
      'bold': safe.bold,
      'fontFamily': safe.fontFamily,
      'foregroundColor': foregroundColor,
      'backgroundColor': backgroundColor,
      'bgOpacity': safe.bgOpacity,
      'windowColor': 0x00000000,
      'edgeType': edgeType,
      'edgeColor': 0xFF000000,
      'outlineWidth': safe.outlineWidth,
      'shadowOffset': safe.shadowOffset,
      'bottomPaddingFraction': bottomPaddingFraction,
      'hdrBrightness': dim,
      'applyEmbeddedStyles': safe.assOverride == SubtitleAssOverrideMode.no,
    };
  }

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
    _disposed = true;
    _initialized = false;
    await _eventSub?.cancel();
    _eventSub = null;
    try {
      await _method.invokeMethod<void>('dispose');
    } catch (_) {}
    await Future.wait([
      _positionCtrl.close(),
      _durationCtrl.close(),
      _bufferCtrl.close(),
      _playingCtrl.close(),
      _bufferingCtrl.close(),
      _completedCtrl.close(),
      _widthCtrl.close(),
      _heightCtrl.close(),
      _tracksCtrl.close(),
      _activeTrackCtrl.close(),
      _telemetryCtrl.close(),
      _errorCtrl.close(),
    ]);
  }

  /// Parses an incoming native event map from `EventChannel('dev.fira.player/media3_events')`.
  void handleEventForTest(Map<dynamic, dynamic> raw) => _handleNativeEvent(raw);

  void _handleNativeEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    final type = raw['type']?.toString() ?? '';
    switch (type) {
      case 'position':
        final posMs = (raw['positionMs'] as num?)?.toInt() ?? 0;
        final bufMs = (raw['bufferedMs'] as num?)?.toInt() ?? posMs;
        final durMs = (raw['durationMs'] as num?)?.toInt() ?? 0;
        _lastPosition = Duration(milliseconds: posMs.clamp(0, 1 << 40));
        _positionCtrl.add(_lastPosition);
        _bufferCtrl.add(Duration(milliseconds: bufMs.clamp(0, 1 << 40)));
        if (durMs > 0) {
          _lastDuration = Duration(milliseconds: durMs);
          _durationCtrl.add(_lastDuration);
        }
      case 'state':
        final playing = raw['playing'] == true;
        final buffering = raw['buffering'] == true;
        final completed = raw['completed'] == true;
        _lastPlaying = playing;
        _playingCtrl.add(playing);
        _bufferingCtrl.add(buffering);
        if (completed) _completedCtrl.add(true);
      case 'videoSize':
        final w = (raw['width'] as num?)?.toInt();
        final h = (raw['height'] as num?)?.toInt();
        final fps = (raw['fps'] as num?)?.toDouble();
        if (w != null && w > 0) _widthCtrl.add(w);
        if (h != null && h > 0) _heightCtrl.add(h);
        if (w != null && h != null) {
          _lastTelemetry = FiraLivePlaybackTelemetry(
            hwdecCurrent: _lastTelemetry.hwdecCurrent ?? 'mediacodec-dv',
            voCurrent: 'SurfaceView (Media3)',
            videoCodec: _lastTelemetry.videoCodec,
            audioCodec: _lastTelemetry.audioCodec,
            audioCodecDesc: _lastTelemetry.audioCodecDesc,
            audioChannels: _lastTelemetry.audioChannels,
            videoWidth: w,
            videoHeight: h,
            actualFps: fps ?? _lastTelemetry.actualFps,
            colorMatrix: _lastTelemetry.colorMatrix,
            videoPrimaries: _lastTelemetry.videoPrimaries,
            videoGamma: _lastTelemetry.videoGamma,
            dolbyVisionProfile: _lastTelemetry.dolbyVisionProfile,
            playbackKernel: 'Media3',
            isNativeHdrOutput: _lastTelemetry.isNativeHdrOutput,
          );
          _telemetryCtrl.add(_lastTelemetry);
        }
      case 'tracks':
        _parseTracksEvent(raw);
      case 'telemetry':
        _parseTelemetryEvent(raw);
      case 'error':
        final msg = raw['message']?.toString().trim() ?? 'Media3 playback error';
        if (msg.isNotEmpty) _errorCtrl.add(msg);
    }
  }

  void _parseTracksEvent(Map<dynamic, dynamic> raw) {
    final videos = <VideoTrack>[VideoTrack.auto(), VideoTrack.no()];
    final audios = <AudioTrack>[AudioTrack.auto(), AudioTrack.no()];
    final subs = <SubtitleTrack>[SubtitleTrack.auto(), SubtitleTrack.no()];

    VideoTrack selectedVideo = VideoTrack.auto();
    AudioTrack selectedAudio = AudioTrack.auto();
    SubtitleTrack selectedSub = SubtitleTrack.no();

    final rawVideos = raw['video'];
    if (rawVideos is List) {
      for (final item in rawVideos) {
        if (item is! Map) continue;
        final vt = VideoTrack(
          item['id']?.toString() ?? '0',
          item['title']?.toString(),
          item['language']?.toString(),
          codec: item['codec']?.toString(),
          w: (item['width'] as num?)?.toInt(),
          h: (item['height'] as num?)?.toInt(),
          fps: (item['fps'] as num?)?.toDouble(),
        );
        videos.add(vt);
        if (item['selected'] == true) selectedVideo = vt;
      }
    }

    final rawAudios = raw['audio'];
    if (rawAudios is List) {
      for (final item in rawAudios) {
        if (item is! Map) continue;
        final at = AudioTrack(
          item['id']?.toString() ?? '0',
          item['title']?.toString(),
          item['language']?.toString(),
          codec: item['codec']?.toString(),
          channelscount: (item['channels'] as num?)?.toInt(),
        );
        audios.add(at);
        if (item['selected'] == true) selectedAudio = at;
      }
    }

    final rawSubs = raw['subtitle'];
    if (rawSubs is List) {
      for (final item in rawSubs) {
        if (item is! Map) continue;
        final st = SubtitleTrack(
          item['id']?.toString() ?? '0',
          item['title']?.toString(),
          item['language']?.toString(),
          codec: item['codec']?.toString(),
        );
        subs.add(st);
        if (item['selected'] == true) selectedSub = st;
      }
    }

    _lastTracks = Tracks(video: videos, audio: audios, subtitle: subs);
    _lastActiveTrack = Track(
      video: selectedVideo,
      audio: selectedAudio,
      subtitle: selectedSub,
    );
    _tracksCtrl.add(_lastTracks);
    _activeTrackCtrl.add(_lastActiveTrack);
  }

  void _parseTelemetryEvent(Map<dynamic, dynamic> raw) {
    final dvProfile = (raw['dolbyVisionProfile'] as num?)?.toInt();
    final isDv = raw['isDolbyVision'] == true || dvProfile != null;
    final isHdr = raw['isHdr'] == true || isDv;
    _lastTelemetry = FiraLivePlaybackTelemetry(
      hwdecCurrent: raw['decoderName']?.toString() ?? 'MediaCodec HW',
      voCurrent: 'SurfaceView (Media3)',
      videoCodec: raw['videoCodec']?.toString() ?? _lastTelemetry.videoCodec,
      audioCodec: raw['audioCodec']?.toString() ?? _lastTelemetry.audioCodec,
      audioCodecDesc: raw['audioCodecDesc']?.toString() ?? _lastTelemetry.audioCodecDesc,
      audioChannels: (raw['audioChannels'] as num?)?.toInt() ?? _lastTelemetry.audioChannels,
      videoWidth: (raw['width'] as num?)?.toInt() ?? _lastTelemetry.videoWidth,
      videoHeight: (raw['height'] as num?)?.toInt() ?? _lastTelemetry.videoHeight,
      actualFps: (raw['fps'] as num?)?.toDouble() ?? _lastTelemetry.actualFps,
      droppedFrames: (raw['droppedFrames'] as num?)?.toInt() ?? 0,
      videoBitrateBps: (raw['videoBitrateBps'] as num?)?.toDouble(),
      colorMatrix: isDv
          ? 'dolbyvision'
          : (raw['colorMatrix']?.toString() ?? _lastTelemetry.colorMatrix),
      videoPrimaries: raw['primaries']?.toString() ?? _lastTelemetry.videoPrimaries,
      videoGamma: raw['transfer']?.toString() ?? _lastTelemetry.videoGamma,
      dolbyVisionProfile: dvProfile ?? _lastTelemetry.dolbyVisionProfile,
      playbackKernel: 'Media3',
      isNativeHdrOutput: isHdr,
    );
    _telemetryCtrl.add(_lastTelemetry);
  }
}
