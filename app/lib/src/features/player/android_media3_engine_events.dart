// SPDX-License-Identifier: MPL-2.0
// Native MethodChannel/EventChannel payload models & parsers split out of
// `android_media3_engine.dart` to keep each feature file well under the
// 1000-line architecture guard.

part of 'android_media3_engine.dart';

/// Resolves whether a live backend switch (`libmpv <-> Media3` or fallback)
/// preserves active playback (`true`) or stays paused (`false`).
bool resolveBackendSwitchAutoPlay({
  required bool isPlaying,
  required bool isBuffering,
  bool? desiredPlaying,
}) => isPlaying || (isBuffering && (desiredPlaying ?? true));

/// One-shot coordinator that applies detail-page pre-selected audio/subtitle
/// tracks on Android Media3 when the first valid tracks event arrives.
class Media3InitialTrackApplier {
  Media3InitialTrackApplier({this.initialAudioIndex, this.initialSubtitleIndex})
    : _audioApplied = initialAudioIndex == null,
      _subtitleApplied = initialSubtitleIndex == null;

  final int? initialAudioIndex;
  final int? initialSubtitleIndex;
  bool _audioApplied;
  bool _subtitleApplied;
  String? _lastTrackSignature;
  int _sameTrackSignatureCount = 0;

  bool get isAudioPending => !_audioApplied;
  bool get isSubtitlePending => !_subtitleApplied;
  void markUserAudioChanged() => _audioApplied = true;
  void markUserSubtitleChanged() => _subtitleApplied = true;

  ({AudioTrack? audio, SubtitleTrack? subtitle}) resolvePendingForTracks(
    Tracks tracks,
  ) {
    if ((_audioApplied && _subtitleApplied) || !hasRealMediaTracks(tracks)) {
      return (audio: null, subtitle: null);
    }
    final selectableAudio = tracks.audio
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
    final selectableSubs = tracks.subtitle
        .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
        .toList(growable: false);
    final signature = [
      ...selectableAudio.map((t) => '${t.id}:${t.language}:${t.codec}'),
      ...selectableSubs.map((t) => '${t.id}:${t.language}:${t.codec}'),
    ].join('|');
    if (signature == _lastTrackSignature) {
      _sameTrackSignatureCount++;
    } else {
      _lastTrackSignature = signature;
      _sameTrackSignatureCount = 1;
    }
    final snapshotStable = _sameTrackSignatureCount >= 2;

    AudioTrack? audioToApply;
    if (!_audioApplied && selectableAudio.isNotEmpty) {
      final idx = initialAudioIndex!;
      if (idx >= 0 && idx < selectableAudio.length) {
        _audioApplied = true;
        audioToApply = selectableAudio[idx];
      } else if (snapshotStable && selectableAudio.isNotEmpty) {
        _audioApplied = true;
      }
    }
    SubtitleTrack? subtitleToApply;
    if (!_subtitleApplied) {
      final idx = initialSubtitleIndex!;
      if (idx == -1) {
        _subtitleApplied = true;
        subtitleToApply = SubtitleTrack.no();
      } else if (selectableSubs.isNotEmpty) {
        if (idx >= 0 && idx < selectableSubs.length) {
          _subtitleApplied = true;
          subtitleToApply = selectableSubs[idx];
        } else if (snapshotStable && selectableSubs.isNotEmpty) {
          _subtitleApplied = true;
        }
      }
    }
    return (audio: audioToApply, subtitle: subtitleToApply);
  }
}

Future<bool> _resolveAllowInsecureTlsImpl({
  required FiraCoreService core,
  required String uri,
  int? directSourceId,
}) async {
  final parsed = Uri.tryParse(uri.trim());
  if (parsed == null || parsed.scheme.toLowerCase() != 'https') {
    return false;
  }
  final host = parsed.host.trim().toLowerCase();
  if (host.isEmpty || host == '127.0.0.1' || host == 'localhost') {
    return false;
  }
  try {
    final sources = await core.listSources();
    if (directSourceId != null && directSourceId > 0) {
      for (final s in sources) {
        if (s.id == directSourceId) return s.allowInsecureTls;
      }
    }
    for (final s in sources) {
      if (!s.allowInsecureTls) continue;
      for (final rawAddr in s.addresses) {
        final addr = rawAddr.trim();
        final srcHost = (Uri.tryParse(addr)?.host ?? addr).trim().toLowerCase();
        if (srcHost.isNotEmpty && srcHost == host) {
          return true;
        }
      }
    }
  } catch (_) {}
  return false;
}

Future<({List<FiraPlayerChapter> chapters, List<FiraIntroSegment> segments})>
_loadDirectChaptersAndSegmentsImpl({
  required FiraCoreService core,
  required int sourceId,
  required String remoteId,
}) async {
  try {
    final detail = await core.directGetItemDetail(sourceId, remoteId);
    final chapters = <FiraPlayerChapter>[
      for (var i = 0; i < detail.chapters.length; i++)
        FiraPlayerChapter(
          index: i,
          title: detail.chapters[i].title.trim().isNotEmpty
              ? detail.chapters[i].title.trim()
              : 'Chapter ${i + 1}',
          start: Duration(
            milliseconds: detail.chapters[i].startMs.clamp(0, 1 << 40),
          ),
        ),
    ]..sort((a, b) => a.start.compareTo(b.start));

    final segments = <FiraIntroSegment>[
      for (var i = 0; i < detail.segments.length; i++)
        FiraIntroSegment(
          id: -(i + 1),
          itemStableId: 'direct:$sourceId:$remoteId',
          kind: detail.segments[i].kind,
          startMs: detail.segments[i].startMs,
          endMs: detail.segments[i].endMs,
          source: detail.segments[i].source,
          confidence: 0.95,
          updatedAt: 0,
        ),
    ];
    return (chapters: chapters, segments: segments);
  } catch (_) {
    return (
      chapters: const <FiraPlayerChapter>[],
      segments: const <FiraIntroSegment>[],
    );
  }
}

Map<String, Object?> _buildSubtitleStylePayloadImpl(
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

/// Structured result of calling `MethodChannel('dev.fira.player/media3').open`.
///
/// `accepted == true` means ExoPlayer accepted the source and transitioned to
/// `opening`; readiness is confirmed later via `lifecycleState` (`first_frame`).
@immutable
class Media3OpenResult {
  const Media3OpenResult({
    required this.accepted,
    required this.state,
    required this.generation,
    this.errorCode,
    this.errorMessage,
  });

  final bool accepted;
  final PlaybackBackendLifecycleState state;
  final int generation;
  final String? errorCode;
  final String? errorMessage;

  factory Media3OpenResult.fromChannelResponse(
    dynamic raw, {
    required int fallbackGeneration,
  }) {
    if (raw is Map) {
      final accepted = raw.containsKey('accepted')
          ? raw['accepted'] == true
          : raw['ok'] == true;
      final parsedState = PlaybackBackendLifecycleState.tryParse(
        raw['state']?.toString(),
      );
      final gen = (raw['generation'] as num?)?.toInt() ?? fallbackGeneration;
      final errCode = raw['errorCode']?.toString().trim();
      final errMsg = raw['errorMessage']?.toString().trim();
      return Media3OpenResult(
        accepted: accepted,
        state: parsedState ??
            (accepted
                ? PlaybackBackendLifecycleState.opening
                : PlaybackBackendLifecycleState.failed),
        generation: gen,
        errorCode: (errCode != null && errCode.isNotEmpty) ? errCode : null,
        errorMessage: (errMsg != null && errMsg.isNotEmpty) ? errMsg : null,
      );
    }
    if (raw is bool) {
      return Media3OpenResult(
        accepted: raw,
        state: raw
            ? PlaybackBackendLifecycleState.opening
            : PlaybackBackendLifecycleState.failed,
        generation: fallbackGeneration,
        errorCode: raw ? null : 'OPEN_REJECTED',
        errorMessage: raw ? null : 'Media3 open returned false',
      );
    }
    return Media3OpenResult(
      accepted: false,
      state: PlaybackBackendLifecycleState.failed,
      generation: fallbackGeneration,
      errorCode: 'OPEN_EMPTY_RESPONSE',
      errorMessage: 'Media3 open returned empty response',
    );
  }
}

/// Lifecycle state transition emitted on `EventChannel('dev.fira.player/media3_events')`
/// with `type == "lifecycleState"`.
@immutable
class Media3LifecycleEvent {
  const Media3LifecycleEvent({
    required this.state,
    this.previousState,
    required this.generation,
    this.videoWidth,
    this.videoHeight,
    this.errorCode,
    this.errorMessage,
    this.timestampMs = 0,
  });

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

/// Track selection confirmation event emitted on `EventChannel` with
/// `type == "trackSelectionConfirmed"`.
@immutable
class Media3TrackSelectionConfirmation {
  const Media3TrackSelectionConfirmation({
    required this.trackType,
    required this.result,
  });

  /// `"audio"` | `"subtitle"`.
  final String trackType;
  final TrackSelectionResult result;
}

extension _AndroidMedia3EngineEventParsing on AndroidMedia3Engine {
  bool _isStaleNativeEvent(Map<dynamic, dynamic> raw) {
    final eventGen = (raw['generation'] as num?)?.toInt();
    if (eventGen == null || eventGen <= 0) return false;
    if (_nativeGeneration > 0 && eventGen < _nativeGeneration) {
      return true;
    }
    if (eventGen > _nativeGeneration) {
      _nativeGeneration = eventGen;
    }
    return false;
  }

  void _emitLifecycleEvent(Media3LifecycleEvent event) {
    if (_disposed || _lifecycleCtrl.isClosed) return;
    _lifecycleCtrl.add(event);
  }

  void _transitionLifecycle(
    PlaybackBackendLifecycleState next, {
    required int generation,
    PlaybackBackendLifecycleState? previousOverride,
    int? videoWidth,
    int? videoHeight,
    String? errorCode,
    String? errorMessage,
    int? timestampMs,
  }) {
    if (_disposed) return;
    final prev = previousOverride ?? _lifecycleState;
    _lifecycleState = next;
    if (next == PlaybackBackendLifecycleState.opening ||
        next == PlaybackBackendLifecycleState.created) {
      _firstFrameRendered = false;
    } else if (next == PlaybackBackendLifecycleState.firstFrame ||
        next == PlaybackBackendLifecycleState.playing) {
      _firstFrameRendered = true;
    }
    _emitLifecycleEvent(
      Media3LifecycleEvent(
        state: next,
        previousState: prev,
        generation: generation,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        errorCode: errorCode,
        errorMessage: errorMessage,
        timestampMs: timestampMs ?? DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _parseNativeEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    if (_isStaleNativeEvent(raw)) return;
    final type = raw['type']?.toString() ?? '';
    switch (type) {
      case 'lifecycleState':
        _parseLifecycleStateEvent(raw);
      case 'trackSelectionConfirmed':
        _parseTrackSelectionConfirmedEvent(raw);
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
        final playWhenReady = raw.containsKey('playWhenReady')
            ? raw['playWhenReady'] == true
            : (playing ? true : (buffering ? _lastPlayWhenReady : false));
        _lastPlaying = playing;
        _lastPlayWhenReady = playWhenReady;
        _playingCtrl.add(playing);
        _playWhenReadyCtrl.add(playWhenReady);
        _bufferingCtrl.add(buffering);
        if (completed) _completedCtrl.add(true);
      case 'videoSize':
        final w = (raw['width'] as num?)?.toInt();
        final h = (raw['height'] as num?)?.toInt();
        final fps = (raw['fps'] as num?)?.toDouble();
        if (w != null && w > 0) _widthCtrl.add(w);
        if (h != null && h > 0) _heightCtrl.add(h);
        if (w != null && h != null && w > 0 && h > 0) {
          if (!_firstFrameRendered &&
              (_lifecycleState == PlaybackBackendLifecycleState.opening ||
                  _lifecycleState == PlaybackBackendLifecycleState.prepared)) {
            _transitionLifecycle(
              PlaybackBackendLifecycleState.firstFrame,
              generation:
                  (raw['generation'] as num?)?.toInt() ?? _nativeGeneration,
              videoWidth: w,
              videoHeight: h,
            );
          }
          _lastTelemetry = FiraLivePlaybackTelemetry(
            hwdecCurrent: _lastTelemetry.hwdecCurrent ?? 'mediacodec-dv',
            voCurrent: 'SurfaceView (Media3)',
            videoCodec: _lastTelemetry.videoCodec, videoCodecDesc: _lastTelemetry.videoCodecDesc,
            audioCodec: _lastTelemetry.audioCodec, audioCodecDesc: _lastTelemetry.audioCodecDesc,
            audioChannels: _lastTelemetry.audioChannels, videoWidth: w, videoHeight: h,
            actualFps: fps ?? _lastTelemetry.actualFps, droppedFrames: _lastTelemetry.droppedFrames,
            videoBitrateBps: _lastTelemetry.videoBitrateBps, cacheSpeedBps: _lastTelemetry.cacheSpeedBps,
            cacheDurationSec: _lastTelemetry.cacheDurationSec, colorMatrix: _lastTelemetry.colorMatrix,
            videoPrimaries: _lastTelemetry.videoPrimaries, videoGamma: _lastTelemetry.videoGamma,
            dolbyVisionProfile: _lastTelemetry.dolbyVisionProfile, playbackKernel: 'Media3',
            isNativeHdrOutput: _lastTelemetry.isNativeHdrOutput,
          );
          _telemetryCtrl.add(_lastTelemetry);
        }
      case 'tracks':
        _parseTracksEvent(raw);
      case 'telemetry':
        _parseTelemetryEvent(raw);
      case 'chapters':
        _parseChaptersEvent(raw);
      case 'error':
        final msg = raw['message']?.toString().trim() ?? 'Media3 playback error';
        if (msg.isNotEmpty) {
          if (_lifecycleState != PlaybackBackendLifecycleState.failed) {
            final primaryCode = raw['errorCode']?.toString().trim();
            final fallbackCode = raw['code']?.toString().trim();
            final resolvedCode =
                (primaryCode != null && primaryCode.isNotEmpty)
                ? primaryCode
                : ((fallbackCode != null && fallbackCode.isNotEmpty)
                      ? fallbackCode
                      : null);
            _transitionLifecycle(
              PlaybackBackendLifecycleState.failed,
              generation:
                  (raw['generation'] as num?)?.toInt() ?? _nativeGeneration,
              errorCode: resolvedCode,
              errorMessage: msg,
            );
          }
          _errorCtrl.add(msg);
        }
    }
  }

  void _parseLifecycleStateEvent(Map<dynamic, dynamic> raw) {
    final nextState = PlaybackBackendLifecycleState.tryParse(
      raw['state']?.toString(),
    );
    if (nextState == null) return;
    final prevState = PlaybackBackendLifecycleState.tryParse(
      raw['previousState']?.toString(),
    );
    final gen = (raw['generation'] as num?)?.toInt() ?? _nativeGeneration;
    final w = (raw['videoWidth'] as num?)?.toInt();
    final h = (raw['videoHeight'] as num?)?.toInt();
    final errCode = raw['errorCode']?.toString().trim();
    final errMsg = raw['errorMessage']?.toString().trim();
    final ts = (raw['timestampMs'] as num?)?.toInt();

    if (w != null && w > 0) _widthCtrl.add(w);
    if (h != null && h > 0) _heightCtrl.add(h);
    _transitionLifecycle(
      nextState,
      generation: gen,
      previousOverride: prevState,
      videoWidth: w,
      videoHeight: h,
      errorCode: (errCode != null && errCode.isNotEmpty) ? errCode : null,
      errorMessage: (errMsg != null && errMsg.isNotEmpty) ? errMsg : null,
      timestampMs: ts,
    );
  }

  void _parseTrackSelectionConfirmedEvent(Map<dynamic, dynamic> raw) {
    final trackType = raw['trackType']?.toString().trim().toLowerCase() ?? '';
    final result = TrackSelectionResult.fromChannelResponse(
      raw,
      requestedTrackId: raw['requestedTrackId']?.toString().trim(),
      fallbackGeneration: _nativeGeneration,
    );
    if (!_disposed && !_trackConfirmCtrl.isClosed) {
      _trackConfirmCtrl.add(
        Media3TrackSelectionConfirmation(
          trackType: trackType,
          result: result,
        ),
      );
    }
  }

  void _parseTracksEvent(Map<dynamic, dynamic> raw) {
    final videos = <VideoTrack>[VideoTrack.auto(), VideoTrack.no()];
    final audios = <AudioTrack>[AudioTrack.auto(), AudioTrack.no()];
    final subs = <SubtitleTrack>[SubtitleTrack.auto(), SubtitleTrack.no()];
    VideoTrack selectedVideo = VideoTrack.auto();
    AudioTrack selectedAudio = AudioTrack.auto();
    SubtitleTrack selectedSub = SubtitleTrack.no();

    final nextIdentities = <String, StableTrackIdentity>{};

    if (raw['video'] case final List rawVideos) {
      var idx = 0;
      for (final item in rawVideos.whereType<Map<dynamic, dynamic>>()) {
        final id = item['id']?.toString() ?? '0';
        final vt = VideoTrack(
          id, item['title']?.toString(),
          item['language']?.toString(), codec: item['codec']?.toString(),
          w: (item['width'] as num?)?.toInt(), h: (item['height'] as num?)?.toInt(),
          fps: (item['fps'] as num?)?.toDouble(),
        );
        videos.add(vt);
        nextIdentities[id] = StableTrackIdentity.fromNativeTrackMap(
          item,
          kind: TrackMediaKind.video,
          fallbackIndex: idx++,
        );
        if (item['selected'] == true) selectedVideo = vt;
      }
    }
    if (raw['audio'] case final List rawAudios) {
      var idx = 0;
      for (final item in rawAudios.whereType<Map<dynamic, dynamic>>()) {
        final id = item['id']?.toString() ?? '0';
        final chCount =
            (item['channelCount'] as num?)?.toInt() ??
            (item['channels'] as num?)?.toInt();
        final at = AudioTrack(
          id, item['title']?.toString(),
          item['language']?.toString(), codec: item['codec']?.toString(),
          channelscount: chCount,
          samplerate: (item['sampleRate'] as num?)?.toInt(),
        );
        audios.add(at);
        nextIdentities[id] = StableTrackIdentity.fromNativeTrackMap(
          item,
          kind: TrackMediaKind.audio,
          fallbackIndex: idx++,
        );
        if (item['selected'] == true) selectedAudio = at;
      }
    }
    final nextExternalSubUris = <String, String>{};
    if (raw['subtitle'] case final List rawSubs) {
      var idx = 0;
      for (final item in rawSubs.whereType<Map<dynamic, dynamic>>()) {
        final id = item['id']?.toString() ?? '0';
        final st = SubtitleTrack(
          id, item['title']?.toString(),
          item['language']?.toString(), codec: item['codec']?.toString(),
        );
        final extUri = (item['externalUri'] ?? item['uri'])?.toString().trim();
        if (extUri != null && extUri.isNotEmpty) {
          nextExternalSubUris[id] = extUri;
        }
        subs.add(st);
        nextIdentities[id] = StableTrackIdentity.fromNativeTrackMap(
          item,
          kind: TrackMediaKind.subtitle,
          fallbackIndex: idx++,
        );
        if (item['selected'] == true) selectedSub = st;
      }
    }

    _externalSubtitleUrisById
      ..clear()
      ..addAll(nextExternalSubUris);
    _trackIdentitiesById
      ..clear()
      ..addAll(nextIdentities);
    _lastTracks = Tracks(video: videos, audio: audios, subtitle: subs);
    _lastActiveTrack = Track(video: selectedVideo, audio: selectedAudio, subtitle: selectedSub);
    _tracksCtrl.add(_lastTracks);
    _activeTrackCtrl.add(_lastActiveTrack);
  }

  void _parseChaptersEvent(Map<dynamic, dynamic> raw) {
    final list = raw['chapters'];
    if (list is! List) return;
    final parsed = <FiraPlayerChapter>[];
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! Map) continue;
      final startMs = (item['startMs'] as num?)?.toInt();
      if (startMs == null || startMs < 0) continue;
      final title = item['title']?.toString().trim();
      parsed.add(
        FiraPlayerChapter(
          index: (item['index'] as num?)?.toInt() ?? i,
          title: (title != null && title.isNotEmpty)
              ? title
              : 'Chapter ${parsed.length + 1}',
          start: Duration(milliseconds: startMs),
        ),
      );
    }
    if (parsed.isEmpty) return;
    parsed.sort((a, b) => a.start.compareTo(b.start));
    _lastChapters = List<FiraPlayerChapter>.unmodifiable([
      for (var i = 0; i < parsed.length; i++)
        FiraPlayerChapter(
          index: i,
          title: parsed[i].title,
          start: parsed[i].start,
        ),
    ]);
    _chaptersCtrl.add(_lastChapters);
  }

  void _parseTelemetryEvent(Map<dynamic, dynamic> raw) {
    final dvProfile = (raw['dolbyVisionProfile'] as num?)?.toInt();
    final isDv = raw['isDolbyVision'] == true || dvProfile != null;
    final isHdr = raw['isHdr'] == true || isDv;
    final videoBitrate = (raw['videoBitrateBps'] as num?)?.toDouble();
    final cacheSpeed = (raw['cacheSpeedBps'] as num?)?.toDouble();
    final cacheDur = (raw['cacheDurationSec'] as num?)?.toDouble();
    _lastTelemetry = FiraLivePlaybackTelemetry(
      hwdecCurrent: raw['decoderName']?.toString() ?? _lastTelemetry.hwdecCurrent ?? 'MediaCodec HW',
      voCurrent: 'SurfaceView (Media3)',
      videoCodec: raw['videoCodec']?.toString() ?? _lastTelemetry.videoCodec,
      videoCodecDesc: raw['videoCodecDesc']?.toString() ?? _lastTelemetry.videoCodecDesc,
      audioCodec: raw['audioCodec']?.toString() ?? _lastTelemetry.audioCodec,
      audioCodecDesc: raw['audioCodecDesc']?.toString() ?? _lastTelemetry.audioCodecDesc,
      audioChannels: (raw['audioChannels'] as num?)?.toInt() ?? _lastTelemetry.audioChannels,
      videoWidth: (raw['width'] as num?)?.toInt() ?? _lastTelemetry.videoWidth,
      videoHeight: (raw['height'] as num?)?.toInt() ?? _lastTelemetry.videoHeight,
      actualFps: (raw['fps'] as num?)?.toDouble() ?? _lastTelemetry.actualFps,
      droppedFrames: (raw['droppedFrames'] as num?)?.toInt() ?? _lastTelemetry.droppedFrames,
      videoBitrateBps: (videoBitrate != null && videoBitrate > 0)
          ? videoBitrate
          : _lastTelemetry.videoBitrateBps,
      cacheSpeedBps: (cacheSpeed != null && cacheSpeed > 0)
          ? cacheSpeed
          : _lastTelemetry.cacheSpeedBps,
      cacheDurationSec: (cacheDur != null && cacheDur >= 0)
          ? cacheDur
          : _lastTelemetry.cacheDurationSec,
      colorMatrix: isDv
          ? 'dolbyvision'
          : (raw.containsKey('colorMatrix')
              ? raw['colorMatrix']?.toString()
              : null),
      videoPrimaries: raw.containsKey('primaries')
          ? raw['primaries']?.toString()
          : _lastTelemetry.videoPrimaries,
      videoGamma: raw.containsKey('transfer')
          ? raw['transfer']?.toString()
          : _lastTelemetry.videoGamma,
      dolbyVisionProfile: raw.containsKey('dolbyVisionProfile')
          ? dvProfile
          : _lastTelemetry.dolbyVisionProfile,
      playbackKernel: 'Media3',
      isNativeHdrOutput: raw['isNativeHdrOutput'] == true ||
          (raw['isNativeHdrOutput'] == null && isHdr && !isDv),
    );
    _telemetryCtrl.add(_lastTelemetry);
  }
}
