// Real-time seekbar video preview thumbnail generator (HC-Player ThumbnailBridge /
// thumbfast architecture).
//
// Lazily spins up a dedicated background Isolate with a private `mpv_handle`
// (`vid=auto`, `vo=null`, `screenshot-sw=yes`, `hwdec=no`, software 320x180
// downscale filter) ONLY on the first seekbar hover/drag when no pre-generated
// BIF/VTT Trickplay exists.
//
// Why an isolated libmpv handle in a background Isolate:
// - Zero `NativePlayer.lock` contention with the main 4K playback Player.
// - Zero GPU/D3D11/Vulkan contention (`hwdec=no`, `vo=null`, `screenshot-sw=yes`).
// - Pre-scaled 320x180 raw BGRA wrapped directly into a 24-bit top-down BMP
//   (~0.15ms, zero JPEG encode CPU, natively decoded by Flutter `Image.memory`).
// - 2-second bucket quantization + bounded LRU cache + strict cleanup on dispose.

import 'dart:async';
import 'dart:collection';
import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as generated;

import 'media_kit_lazy_init.dart';
import 'player_seekbar_track.dart';

part 'live_thumbnail_preview_worker.dart';

/// Encodes raw 32-bit BGRA / BGR0 pixels (as returned by libmpv `screenshot-raw`)
/// into a standard uncompressed 24-bit top-down Windows BMP (`Uint8List`) that
/// Flutter's `Image.memory` decodes natively in < 1ms with zero alpha artifacts.
Uint8List? encodeBgraToBmp24({
  required Uint8List bgraBytes,
  required int width,
  required int height,
  required int stride,
}) {
  if (width <= 0 || height <= 0 || stride <= 0) return null;
  final srcRowBytes = width * 4;
  if (stride < srcRowBytes) return null;
  final requiredSrc = stride * (height - 1) + srcRowBytes;
  if (bgraBytes.length < requiredSrc) return null;

  final dstRowBytes = (width * 3 + 3) & ~3;
  final imageSize = dstRowBytes * height;
  final fileSize = 54 + imageSize;
  final out = Uint8List(fileSize);
  final header = ByteData.sublistView(out, 0, 54);

  // BITMAPFILEHEADER (14 bytes)
  out[0] = 0x42; // 'B'
  out[1] = 0x4D; // 'M'
  header.setUint32(2, fileSize, Endian.little);
  header.setUint32(10, 54, Endian.little); // pixel data offset

  // BITMAPINFOHEADER (40 bytes)
  header.setUint32(14, 40, Endian.little); // biSize
  header.setInt32(18, width, Endian.little); // biWidth
  header.setInt32(22, -height, Endian.little); // negative => top-down DIB
  header.setUint16(26, 1, Endian.little); // biPlanes
  header.setUint16(28, 24, Endian.little); // biBitCount (BGR24)
  header.setUint32(30, 0, Endian.little); // biCompression (BI_RGB)
  header.setUint32(34, imageSize, Endian.little); // biSizeImage

  for (var y = 0; y < height; y++) {
    var srcIdx = y * stride;
    var dstIdx = 54 + y * dstRowBytes;
    for (var x = 0; x < width; x++) {
      out[dstIdx] = bgraBytes[srcIdx]; // B
      out[dstIdx + 1] = bgraBytes[srcIdx + 1]; // G
      out[dstIdx + 2] = bgraBytes[srcIdx + 2]; // R
      srcIdx += 4;
      dstIdx += 3;
    }
  }
  return out;
}

/// Builds ordered `(optionName, optionValue)` pairs for libmpv HTTP headers
/// without joining comma-containing headers (such as `Cookie` or `Accept`) into
/// a comma-delimited `http-header-fields` string.
///
/// Uses `http-header-fields-append` (one verbatim header per option call), which
/// libmpv appends literally without splitting on `,`, and strips CR/LF characters
/// to prevent header injection.
List<MapEntry<String, String>> buildMpvThumbnailHeaderOptions(
  Map<String, String>? headers,
) {
  if (headers == null || headers.isEmpty) return const [];
  String sanitize(String raw) => raw.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

  final options = <MapEntry<String, String>>[];
  headers.forEach((rawKey, rawVal) {
    final key = sanitize(rawKey);
    if (key.isEmpty) return;
    final val = sanitize(rawVal);
    final kl = key.toLowerCase();
    if (kl == 'user-agent') {
      options.add(MapEntry('user-agent', val));
    } else if (kl == 'referer' || kl == 'referrer') {
      options.add(MapEntry('referrer', val));
    } else {
      options.add(MapEntry('http-header-fields-append', '$key: $val'));
    }
  });
  return options;
}

/// Builds the isolated software thumbnail worker's libmpv options.
///
/// Uses `vd-lavc-threads=1` to avoid software 4K HEVC frame-threading DPB
/// bloat and `demuxer-max-back-bytes=0` since single-keyframe snapshots do not
/// need a backward seek cache.
Map<String, String> buildMpvThumbnailWorkerOptions({required bool isNetwork}) {
  return <String, String>{
    'config': 'no',
    'terminal': 'no',
    'input-default-bindings': 'no',
    'input-vo-keyboard': 'no',
    'load-scripts': 'no',
    'osc': 'no',
    'load-stats-overlay': 'no',
    'load-console': 'no',
    'load-commands': 'no',
    'load-auto-profiles': 'no',
    'load-select': 'no',
    'load-context-menu': 'no',
    'load-positioning': 'no',
    'ytdl': 'no',
    'access-references': 'no',
    'autoload-files': 'no',
    'sub-auto': 'no',
    'audio': 'no',
    'aid': 'no',
    'sid': 'no',
    'vid': 'auto',
    'osd-level': '0',
    'pause': 'yes',
    'keep-open': 'yes',
    'idle': 'yes',
    'hwdec': 'no',
    'vo': 'null',
    'screenshot-sw': 'yes',
    'vd-lavc-threads': '1',
    'vd-lavc-skiploopfilter': 'all',
    'vd-lavc-fast': 'yes',
    'demuxer-max-back-bytes': '0',
    'sws-scaler': 'fast-bilinear',
    'sws-fast': 'yes',
    'vf':
        'lavfi=[scale=320:180:force_original_aspect_ratio=decrease:force_divisible_by=2]',
    if (isNetwork) ...const <String, String>{
      'cache': 'yes',
      'demuxer-max-bytes': '4MiB',
      'demuxer-readahead-secs': '2',
      'network-timeout': '8',
      'load-unsafe-playlists': 'yes',
      'demuxer-lavf-o':
          'seg_max_retry=3,strict=experimental,allowed_extensions=ALL,'
          'protocol_whitelist=[file,http,https,tcp,tls,crypto,data,pipe,rtmp,rtsp,udp,rtp]',
    } else ...const <String, String>{
      'cache': 'no',
      'demuxer-max-bytes': '256KiB',
      'demuxer-readahead-secs': '0',
    },
  };
}

/// Abstract headless frame extractor (injectable for pure-Dart unit tests).
abstract class LiveThumbnailFrameExtractor {
  Future<void> ensureOpened(String uri, {Map<String, String>? httpHeaders});
  Future<Uint8List?> extractFrame(Duration position);
  Future<void> dispose();
}

/// Optional capability for extractors that can tear down their background
/// worker / native handle on idle and transparently reopen on next hover.
abstract interface class IdleReleasableThumbnailExtractor
    implements LiveThumbnailFrameExtractor {
  Future<void> releaseWorker();
}

void _ignoreError(void Function() fn) {
  try {
    fn();
  } catch (_) {}
}

/// Isolated background-Isolate libmpv frame extractor (HC-Player ThumbnailBridge).
class MpvLiveThumbnailExtractor implements IdleReleasableThumbnailExtractor {
  MpvLiveThumbnailExtractor({this.libmpvPath});

  final String? libmpvPath;

  Isolate? _isolate;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _portSub;
  SendPort? _workerPort;
  Completer<void>? _openCompleter;
  Completer<SendPort?>? _handshakeCompleter;
  Completer<void>? _disposeAckCompleter;
  Future<void>? _teardownFuture;
  final Map<int, Completer<Uint8List?>> _pending = {};
  int _nextReqId = 1;
  int _sessionEpoch = 0;
  bool _opened = false;
  bool _ready = false;
  bool _disposed = false;

  bool get isWorkerRunning =>
      _isolate != null || _workerPort != null || _openCompleter != null;

  static bool _isUnsupportedUri(String uri) {
    final lower = uri.trim().toLowerCase();
    if (lower.isEmpty) return true;
    // Interactive disc menus / raw optical URIs are not seekable single files.
    if (lower.startsWith('bd://') || lower.startsWith('dvd://')) return true;
    return false;
  }

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    if (_disposed) return;
    while (_teardownFuture != null) {
      await _teardownFuture;
      if (_disposed) return;
    }
    if (_openCompleter != null) return _openCompleter!.future;
    if (_opened) return;
    _opened = true;

    final path = libmpvPath?.trim();
    if (path == null || path.isEmpty || _isUnsupportedUri(uri)) {
      return;
    }
    ensureMediaKitInitialized();

    final epoch = _sessionEpoch;
    final completer = Completer<void>();
    _openCompleter = completer;

    try {
      final rx = ReceivePort();
      _receivePort = rx;
      final handshakeCompleter = Completer<SendPort?>();
      _handshakeCompleter = handshakeCompleter;

      _portSub = rx.listen((dynamic message) {
        if (message is SendPort) {
          if (!handshakeCompleter.isCompleted) {
            handshakeCompleter.complete(message);
          }
          return;
        }
        if (message is Map) {
          final type = message['type'];
          if (type == 'disposed') {
            final ack = _disposeAckCompleter;
            if (ack != null && !ack.isCompleted) ack.complete();
            return;
          }
          if (epoch != _sessionEpoch) return;
          if (type == 'opened') {
            _ready = message['ok'] == true;
            if (!completer.isCompleted) completer.complete();
            return;
          }
          if (type == 'frame') {
            final id = message['id'] as int?;
            final req = id == null ? null : _pending.remove(id);
            if (req != null && !req.isCompleted) {
              final data = message['data'];
              if (data is TransferableTypedData) {
                req.complete(data.materialize().asUint8List());
              } else if (data is Uint8List) {
                req.complete(data);
              } else {
                req.complete(null);
              }
            }
          }
        }
      });

      final spawnedIso = await Isolate.spawn(
        _thumbnailWorkerEntry,
        rx.sendPort,
        debugName: 'fira_thumb_worker',
      );
      if (_disposed || epoch != _sessionEpoch) {
        _ignoreError(() => spawnedIso.kill(priority: Isolate.beforeNextEvent));
        if (!completer.isCompleted) completer.complete();
        return;
      }
      _isolate = spawnedIso;

      final workerPort = await handshakeCompleter.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
      if (identical(_handshakeCompleter, handshakeCompleter)) {
        _handshakeCompleter = null;
      }
      if (_disposed || epoch != _sessionEpoch || workerPort == null) {
        if (!completer.isCompleted) completer.complete();
        if (workerPort != null) {
          _ignoreError(() => workerPort.send(const <String, Object?>{'type': 'dispose'}));
        }
        if (!_disposed && epoch == _sessionEpoch) {
          final failedEpoch = _sessionEpoch + 1;
          await _teardownWorker();
          if (!_disposed && _sessionEpoch == failedEpoch) _opened = true;
        }
        return;
      }
      _workerPort = workerPort;
      workerPort.send(<String, Object?>{
        'type': 'open',
        'libmpvPath': path,
        'uri': uri,
        'headers': httpHeaders,
      });

      await completer.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () {},
      );
    } catch (_) {
      _ready = false;
      if (!completer.isCompleted) completer.complete();
    } finally {
      if (!completer.isCompleted) completer.complete();
      if (identical(_openCompleter, completer)) _openCompleter = null;
    }

    if (!_ready && !_disposed && epoch == _sessionEpoch) {
      final failedEpoch = _sessionEpoch + 1;
      await _teardownWorker();
      if (!_disposed && _sessionEpoch == failedEpoch) _opened = true;
    }
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async {
    if (_disposed || !_ready || _workerPort == null) return null;
    final id = _nextReqId++;
    final completer = Completer<Uint8List?>();
    _pending[id] = completer;
    try {
      _workerPort!.send(<String, Object?>{
        'type': 'extract',
        'id': id,
        'seconds': position.inMilliseconds / 1000.0,
      });
      return await completer.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          _pending.remove(id);
          return null;
        },
      );
    } catch (_) {
      _pending.remove(id);
      return null;
    }
  }

  @override
  Future<void> releaseWorker() {
    if (_disposed) return _teardownFuture ?? Future<void>.value();
    return _teardownWorker();
  }

  @override
  Future<void> dispose() {
    _disposed = true;
    return _teardownWorker();
  }

  Future<void> _teardownWorker() {
    _sessionEpoch++;
    _opened = false;
    _ready = false;
    if (_openCompleter != null && !_openCompleter!.isCompleted) {
      _openCompleter!.complete();
    }
    _openCompleter = null;
    if (_handshakeCompleter != null && !_handshakeCompleter!.isCompleted) {
      _handshakeCompleter!.complete(null);
    }
    _handshakeCompleter = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pending.clear();

    final existing = _teardownFuture;
    if (existing != null) return existing;

    final port = _workerPort;
    _workerPort = null;
    final iso = _isolate;
    _isolate = null;
    final portSub = _portSub;
    _portSub = null;
    final rx = _receivePort;
    _receivePort = null;

    if (port == null && iso == null && portSub == null && rx == null) {
      _disposeAckCompleter = null;
      return Future<void>.value();
    }

    final future = _shutdownCapturedResources(
      port: port,
      iso: iso,
      portSub: portSub,
      rx: rx,
    );
    _teardownFuture = future;
    future.whenComplete(() {
      if (identical(_teardownFuture, future)) _teardownFuture = null;
    });
    return future;
  }

  Future<void> _shutdownCapturedResources({
    required SendPort? port,
    required Isolate? iso,
    required StreamSubscription<dynamic>? portSub,
    required ReceivePort? rx,
  }) async {
    try {
      if (port != null && iso != null) {
        final ack = _disposeAckCompleter ??= Completer<void>();
        final exitRx = ReceivePort();
        StreamSubscription<dynamic>? exitSub;
        try {
          exitSub = exitRx.listen((_) {
            if (!ack.isCompleted) ack.complete();
          });
          iso.addOnExitListener(exitRx.sendPort);
          port.send(const <String, Object?>{'type': 'dispose'});
          // Wait for the worker to finish mpv_terminate_destroy cleanly instead
          // of force-killing while native mpv_wait_event/open is active.
          await ack.future.timeout(const Duration(seconds: 5), onTimeout: () {});
        } catch (_) {
        } finally {
          _ignoreError(() => iso.removeOnExitListener(exitRx.sendPort));
          try {
            await exitSub?.cancel();
          } catch (_) {}
          _ignoreError(exitRx.close);
        }
        if (!ack.isCompleted) {
          _ignoreError(() => iso.kill(priority: Isolate.beforeNextEvent));
        }
      } else if (iso != null) {
        _ignoreError(() => iso.kill(priority: Isolate.beforeNextEvent));
      }
      try {
        await portSub?.cancel();
      } catch (_) {}
      if (rx != null) _ignoreError(rx.close);
    } finally {
      _disposeAckCompleter = null;
    }
  }
}

/// Lazy, debounced, single-flight, LRU-cached real-time seekbar thumbnail controller.
///
/// Automatically releases its background libmpv worker after [idleReleaseTimeout]
/// of inactivity while retaining the small BMP [_lru] cache, transparently
/// reopening the worker on the next uncached hover.
class LiveThumbnailPreviewController {
  LiveThumbnailPreviewController({
    required this.uri,
    this.httpHeaders,
    String? libmpvPath,
    LiveThumbnailFrameExtractor? extractor,
    this.bucketSeconds = 2,
    this.maxCacheEntries = 32,
    this.debounceDuration = const Duration(milliseconds: 55),
    this.idleReleaseTimeout = const Duration(seconds: 20),
  }) : _extractor =
           extractor ?? MpvLiveThumbnailExtractor(libmpvPath: libmpvPath);

  final String uri;
  final Map<String, String>? httpHeaders;
  final LiveThumbnailFrameExtractor _extractor;
  final int bucketSeconds;
  final int maxCacheEntries;
  final Duration debounceDuration;
  final Duration idleReleaseTimeout;

  final LinkedHashMap<int, Uint8List> _lru = LinkedHashMap<int, Uint8List>();
  bool _disposed = false;
  bool _inFlight = false;
  bool _workerActive = false;
  int _generation = 0;
  int _workerEpoch = 0;
  Timer? _debounceTimer;
  Timer? _idleTimer;
  Future<void>? _idleReleaseFuture;
  Duration? _queuedPosition;
  Completer<TrickplayPreviewFrame?>? _queuedCompleter;

  bool get isDisposed => _disposed;
  bool get isWorkerActive => _workerActive;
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
      if (_workerActive && !_inFlight && _idleReleaseFuture == null) {
        _scheduleIdleRelease();
      }
      return Future<TrickplayPreviewFrame?>.value(
        TrickplayPreviewFrame(position: position, imageBytes: cached),
      );
    }

    // Active uncached scrub: suspend idle teardown and supersede stale request.
    _idleTimer?.cancel();
    _idleTimer = null;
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

  void _scheduleIdleRelease() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_disposed ||
        !_workerActive ||
        idleReleaseTimeout.isNegative ||
        _extractor is! IdleReleasableThumbnailExtractor) {
      return;
    }
    _idleTimer = Timer(idleReleaseTimeout, () {
      _idleTimer = null;
      if (_disposed || _inFlight || _queuedPosition != null || !_workerActive) {
        return;
      }
      unawaited(releaseWorker());
    });
  }

  /// Releases the background Isolate + `mpv_handle` while preserving [_lru] so
  /// already-extracted thumbnails stay instant and future uncached hovers reopen.
  ///
  /// No-op for extractors that do not implement [IdleReleasableThumbnailExtractor]
  /// so permanent [LiveThumbnailFrameExtractor.dispose] is never called on idle.
  Future<void> releaseWorker() {
    _idleTimer?.cancel();
    _idleTimer = null;
    final extractor = _extractor;
    if (extractor is! IdleReleasableThumbnailExtractor) {
      return Future<void>.value();
    }
    final pending = _idleReleaseFuture;
    if (pending != null) return pending;
    if (!_workerActive) return Future<void>.value();

    _workerEpoch++;
    _workerActive = false;
    final future = () async {
      try {
        await extractor.releaseWorker();
      } catch (_) {}
    }();
    _idleReleaseFuture = future;
    future.whenComplete(() {
      if (identical(_idleReleaseFuture, future)) _idleReleaseFuture = null;
    });
    return future;
  }

  Future<void> _drainQueue() async {
    if (_inFlight || _disposed) return;
    _inFlight = true;
    _idleTimer?.cancel();
    _idleTimer = null;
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

        // Await any in-progress idle teardown before reopening the worker.
        while (_idleReleaseFuture != null) {
          await _idleReleaseFuture;
          if (_disposed) break;
        }
        if (_disposed) {
          if (!completer.isCompleted) completer.complete(null);
          break;
        }
        if (gen != _generation && _queuedPosition != null) {
          if (!completer.isCompleted) completer.complete(null);
          continue;
        }

        final epoch = _workerEpoch;
        _workerActive = true;
        Uint8List? bytes;
        try {
          await _extractor.ensureOpened(uri, httpHeaders: httpHeaders);
          if (_disposed) {
            if (!completer.isCompleted) completer.complete(null);
            break;
          }
          if (epoch != _workerEpoch) {
            if (!completer.isCompleted) completer.complete(null);
            continue;
          }
          if (gen != _generation && _queuedPosition != null) {
            if (!completer.isCompleted) completer.complete(null);
            continue;
          }

          final targetPos = Duration(seconds: bucket * bucketSeconds);
          bytes = await _extractor.extractFrame(targetPos);
        } catch (_) {
          if (!completer.isCompleted) completer.complete(null);
          continue;
        }
        if (_disposed) {
          if (!completer.isCompleted) completer.complete(null);
          break;
        }
        if (epoch != _workerEpoch) {
          if (!completer.isCompleted) completer.complete(null);
          continue;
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
      if (!_disposed && _workerActive && _queuedPosition == null) {
        _scheduleIdleRelease();
      }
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
    if (_disposed) {
      final pending = _idleReleaseFuture;
      if (pending != null) await pending;
      return;
    }
    _disposed = true;
    _generation++;
    _workerEpoch++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_queuedCompleter != null && !_queuedCompleter!.isCompleted) {
      _queuedCompleter!.complete(null);
    }
    _queuedCompleter = null;
    _queuedPosition = null;
    _lru.clear();
    final pending = _idleReleaseFuture;
    if (pending != null) await pending;
    _workerActive = false;
    await _extractor.dispose();
  }
}
