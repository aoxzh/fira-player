// SPDX-License-Identifier: MPL-2.0
// Native EventChannel payload parsers split out of `android_media3_engine.dart`
// to keep each feature file well under the 1000-line architecture guard.

part of 'android_media3_engine.dart';

extension _AndroidMedia3EngineEventParsing on AndroidMedia3Engine {
  void _parseNativeEvent(dynamic raw) {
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
        if (w != null && h != null) {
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

    if (raw['video'] case final List rawVideos) {
      for (final item in rawVideos.whereType<Map<dynamic, dynamic>>()) {
        final vt = VideoTrack(
          item['id']?.toString() ?? '0', item['title']?.toString(),
          item['language']?.toString(), codec: item['codec']?.toString(),
          w: (item['width'] as num?)?.toInt(), h: (item['height'] as num?)?.toInt(),
          fps: (item['fps'] as num?)?.toDouble(),
        );
        videos.add(vt);
        if (item['selected'] == true) selectedVideo = vt;
      }
    }
    if (raw['audio'] case final List rawAudios) {
      for (final item in rawAudios.whereType<Map<dynamic, dynamic>>()) {
        final at = AudioTrack(
          item['id']?.toString() ?? '0', item['title']?.toString(),
          item['language']?.toString(), codec: item['codec']?.toString(),
          channelscount: (item['channels'] as num?)?.toInt(),
        );
        audios.add(at);
        if (item['selected'] == true) selectedAudio = at;
      }
    }
    final nextExternalSubUris = <String, String>{};
    if (raw['subtitle'] case final List rawSubs) {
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
        if (item['selected'] == true) selectedSub = st;
      }
    }

    _externalSubtitleUrisById
      ..clear()
      ..addAll(nextExternalSubUris);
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
