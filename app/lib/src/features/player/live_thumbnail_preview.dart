// Real-time seekbar video preview thumbnail generator (`thumbfast`-style).
//
// Lazily spins up a muted, subtitle-free secondary libmpv instance ONLY on the
// first seekbar hover/drag when no pre-generated BIF/VTT Trickplay exists.
// Features:
// - 2-second bucket quantization + bounded LRU memory cache (max 48 frames)
// - Debounced (~120ms) single-flight queue cancelling superseded seeks
// - Strict disposal inside PlayerTeardownCoordinator (zero leaked audio/threads)

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';

import 'player_seekbar_track.dart';

/// Abstract headless frame extractor (injectable for pure-Dart unit tests).
abstract class LiveThumbnailFrameExtractor {
  Future<void> ensureOpened(String uri, {Map<String, String>? httpHeaders});
  Future<Uint8List?> extractFrame(Duration position);
  Future<void> dispose();
}

/// Default `media_kit` headless libmpv frame extractor (`ao=null`, `aid=no`, `sid=no`).
class MpvLiveThumbnailExtractor implements LiveThumbnailFrameExtractor {
  Player? _player;
  bool _opened = false;
  bool _disposed = false;

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    if (_disposed || _opened) return;
    _opened = true;
    try {
      final p = Player(
        configuration: const PlayerConfiguration(
          title: 'Fira ThumbFast',
          bufferSize: 8 * 1024 * 1024,
          libass: false,
        ),
      );
      _player = p;
      final platform = p.platform;
      if (platform is NativePlayer) {
        const props = <String, String>{
          'ao': 'null',
          'aid': 'no',
          'sid': 'no',
          'pause': 'yes',
          'hr-seek': 'no',
          'hwdec': 'no',
          'vd-lavc-fast': 'yes',
          'vd-lavc-skiploopfilter': 'all',
          'load-unsafe-playlists': 'yes',
          'ytdl': 'no',
          'demuxer-lavf-o':
              'protocol_whitelist=file,http,https,tcp,tls,crypto,data,pipe,rtmp,rtsp,udp,rtp',
          'network-timeout': '8',
          'cache': 'yes',
          'demuxer-max-bytes': '8MiB',
        };
        for (final entry in props.entries) {
          try {
            await platform.setProperty(entry.key, entry.value);
          } catch (_) {}
        }
      }
      if (_disposed) {
        await _disposePlayer(p);
        return;
      }
      await p.open(Media(uri, httpHeaders: httpHeaders), play: false);
      if (_disposed) {
        await _disposePlayer(p);
      }
    } catch (_) {
      // Gracefully fail when libmpv is unavailable (e.g. headless VM test).
      final p = _player;
      _player = null;
      if (p != null) {
        await _disposePlayer(p);
      }
    }
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async {
    final p = _player;
    if (_disposed || p == null) return null;
    try {
      await p.seek(position);
      if (_disposed) return null;
      await Future<void>.delayed(const Duration(milliseconds: 35));
      if (_disposed) return null;
      final bytes = await p.screenshot(
        format: 'image/jpeg',
        includeLibassSubtitles: false,
      );
      if (_disposed || bytes == null || bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final p = _player;
    _player = null;
    if (p != null) {
      await _disposePlayer(p);
    }
  }

  Future<void> _disposePlayer(Player p) async {
    try {
      await p.stop();
    } catch (_) {}
    try {
      await p.dispose();
    } catch (_) {}
  }
}

/// Lazy, debounced, single-flight, LRU-cached real-time seekbar thumbnail controller.
class LiveThumbnailPreviewController {
  LiveThumbnailPreviewController({
    required this.uri,
    this.httpHeaders,
    LiveThumbnailFrameExtractor? extractor,
    this.bucketSeconds = 2,
    this.maxCacheEntries = 48,
    this.debounceDuration = const Duration(milliseconds: 120),
  }) : _extractor = extractor ?? MpvLiveThumbnailExtractor();

  final String uri;
  final Map<String, String>? httpHeaders;
  final LiveThumbnailFrameExtractor _extractor;
  final int bucketSeconds;
  final int maxCacheEntries;
  final Duration debounceDuration;

  final LinkedHashMap<int, Uint8List> _lru = LinkedHashMap<int, Uint8List>();
  bool _disposed = false;
  bool _inFlight = false;
  int _generation = 0;
  Timer? _debounceTimer;
  Duration? _queuedPosition;
  Completer<TrickplayPreviewFrame?>? _queuedCompleter;

  bool get isDisposed => _disposed;
  int get cacheLength => _lru.length;

  int bucketFor(Duration position) {
    final sec = position.inSeconds.clamp(0, 1 << 30);
    return sec ~/ bucketSeconds.clamp(1, 30);
  }

  /// Returns a cached frame immediately if present, or schedules a debounced
  /// single-flight frame extraction (cancelling any stale pending request).
  Future<TrickplayPreviewFrame?> requestFrame(Duration position) {
    if (_disposed || uri.trim().isEmpty) {
      return Future<TrickplayPreviewFrame?>.value(null);
    }
    final bucket = bucketFor(position);
    final cached = _lru.remove(bucket);
    if (cached != null) {
      _lru[bucket] = cached; // refresh LRU recency
      return Future<TrickplayPreviewFrame?>.value(
        TrickplayPreviewFrame(position: position, imageBytes: cached),
      );
    }

    // Cancel superseded pending request before queuing the new one.
    final gen = ++_generation;
    _debounceTimer?.cancel();
    if (_queuedCompleter != null && !_queuedCompleter!.isCompleted) {
      _queuedCompleter!.complete(null);
    }
    final completer = Completer<TrickplayPreviewFrame?>();
    _queuedCompleter = completer;
    _queuedPosition = position;

    _debounceTimer = Timer(debounceDuration, () {
      if (_disposed || gen != _generation) {
        if (!completer.isCompleted) completer.complete(null);
        return;
      }
      if (!_inFlight) {
        unawaited(_drainQueue());
      }
    });

    return completer.future;
  }

  Future<void> _drainQueue() async {
    if (_inFlight || _disposed) return;
    _inFlight = true;
    try {
      while (!_disposed && _queuedPosition != null && _queuedCompleter != null) {
        final pos = _queuedPosition!;
        final completer = _queuedCompleter!;
        final gen = _generation;
        _queuedPosition = null;
        _queuedCompleter = null;

        final bucket = bucketFor(pos);
        final cached = _lru.remove(bucket);
        if (cached != null) {
          _lru[bucket] = cached;
          if (!completer.isCompleted) {
            completer.complete(
              TrickplayPreviewFrame(position: pos, imageBytes: cached),
            );
          }
          continue;
        }

        await _extractor.ensureOpened(uri, httpHeaders: httpHeaders);
        if (_disposed || gen != _generation) {
          if (!completer.isCompleted) completer.complete(null);
          continue;
        }

        final targetPos = Duration(seconds: bucket * bucketSeconds);
        final bytes = await _extractor.extractFrame(targetPos);
        if (_disposed) {
          if (!completer.isCompleted) completer.complete(null);
          break;
        }
        if (bytes != null && bytes.isNotEmpty) {
          _putCache(bucket, bytes);
          if (!completer.isCompleted) {
            completer.complete(
              TrickplayPreviewFrame(position: pos, imageBytes: bytes),
            );
          }
        } else {
          if (!completer.isCompleted) completer.complete(null);
        }
      }
    } finally {
      _inFlight = false;
    }
  }

  void _putCache(int bucket, Uint8List bytes) {
    _lru.remove(bucket);
    _lru[bucket] = bytes;
    while (_lru.length > maxCacheEntries) {
      _lru.remove(_lru.keys.first);
    }
  }

  /// Creates a [TrickplayFrameLoader] that checks [primary] (e.g. pre-generated
  /// BIF/VTT) first and seamlessly falls back to live frame extraction.
  TrickplayFrameLoader composeWithPrimary(TrickplayFrameLoader? primary) {
    return (Duration position) async {
      if (_disposed) return null;
      if (primary != null) {
        try {
          final hit = await primary(position);
          if (hit != null && hit.hasArtwork) return hit;
        } catch (_) {}
      }
      return requestFrame(position);
    };
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (_queuedCompleter != null && !_queuedCompleter!.isCompleted) {
      _queuedCompleter!.complete(null);
    }
    _queuedCompleter = null;
    _queuedPosition = null;
    _lru.clear();
    await _extractor.dispose();
  }
}
