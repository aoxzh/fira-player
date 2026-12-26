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

/// Abstract headless frame extractor (injectable for pure-Dart unit tests).
abstract class LiveThumbnailFrameExtractor {
  Future<void> ensureOpened(String uri, {Map<String, String>? httpHeaders});
  Future<Uint8List?> extractFrame(Duration position);
  Future<void> dispose();
}

/// Isolated background-Isolate libmpv frame extractor (HC-Player ThumbnailBridge).
class MpvLiveThumbnailExtractor implements LiveThumbnailFrameExtractor {
  MpvLiveThumbnailExtractor({this.libmpvPath});

  final String? libmpvPath;

  Isolate? _isolate;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _portSub;
  SendPort? _workerPort;
  Completer<void>? _openCompleter;
  Completer<void>? _disposeAckCompleter;
  final Map<int, Completer<Uint8List?>> _pending = {};
  int _nextReqId = 1;
  bool _opened = false;
  bool _ready = false;
  bool _disposed = false;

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
    if (_openCompleter != null) {
      return _openCompleter!.future;
    }
    if (_opened) return;
    _opened = true;

    final path = libmpvPath?.trim();
    if (path == null || path.isEmpty || _isUnsupportedUri(uri)) {
      return;
    }
    ensureMediaKitInitialized();

    final completer = Completer<void>();
    _openCompleter = completer;

    try {
      final rx = ReceivePort();
      _receivePort = rx;
      final handshakeCompleter = Completer<SendPort?>();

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

      _isolate = await Isolate.spawn(
        _thumbnailWorkerEntry,
        rx.sendPort,
        debugName: 'fira_thumb_worker',
      );
      if (_disposed) {
        if (!completer.isCompleted) completer.complete();
        await dispose();
        return;
      }

      final workerPort = await handshakeCompleter.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
      if (_disposed || workerPort == null) {
        if (!completer.isCompleted) completer.complete();
        if (workerPort != null) {
          try {
            workerPort.send(const <String, Object?>{'type': 'dispose'});
          } catch (_) {}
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
  Future<void> dispose() async {
    if (_disposed && _isolate == null && _receivePort == null) return;
    _disposed = true;
    _ready = false;
    if (_openCompleter != null && !_openCompleter!.isCompleted) {
      _openCompleter!.complete();
    }
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(null);
    }
    _pending.clear();

    final port = _workerPort;
    _workerPort = null;
    final iso = _isolate;
    _isolate = null;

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
        // of force-killing after 250ms while native mpv_wait_event/open is active.
        await ack.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () {},
        );
      } catch (_) {
      } finally {
        try {
          iso.removeOnExitListener(exitRx.sendPort);
        } catch (_) {}
        try {
          await exitSub?.cancel();
        } catch (_) {}
        try {
          exitRx.close();
        } catch (_) {}
      }
      if (!ack.isCompleted) {
        // Last-resort kill only if the isolate failed to tear down within 5s.
        try {
          iso.kill(priority: Isolate.beforeNextEvent);
        } catch (_) {}
      }
    } else if (iso != null) {
      try {
        iso.kill(priority: Isolate.beforeNextEvent);
      } catch (_) {}
    }

    try {
      await _portSub?.cancel();
    } catch (_) {}
    _portSub = null;
    try {
      _receivePort?.close();
    } catch (_) {}
    _receivePort = null;
  }
}

/// Entrypoint for the isolated background libmpv thumbnail worker.
void _thumbnailWorkerEntry(SendPort mainPort) {
  final workerRx = ReceivePort();
  mainPort.send(workerRx.sendPort);

  generated.MPV? mpv;
  ffi.Pointer<generated.mpv_handle> ctx = ffi.nullptr;

  void setOption(String name, String value) {
    if (mpv == null || ctx == ffi.nullptr) return;
    final n = name.toNativeUtf8();
    final v = value.toNativeUtf8();
    try {
      mpv!.mpv_set_option_string(ctx, n.cast(), v.cast());
    } finally {
      calloc.free(n);
      calloc.free(v);
    }
  }

  void setProperty(String name, String value) {
    if (mpv == null || ctx == ffi.nullptr) return;
    final n = name.toNativeUtf8();
    final v = value.toNativeUtf8();
    try {
      mpv!.mpv_set_property_string(ctx, n.cast(), v.cast());
    } finally {
      calloc.free(n);
      calloc.free(v);
    }
  }

  int runCommand(List<String> args) {
    if (mpv == null || ctx == ffi.nullptr) return -1;
    final ptrs = args.map((a) => a.toNativeUtf8()).toList();
    final arr = calloc<ffi.Pointer<ffi.Int8>>(ptrs.length + 1);
    try {
      for (var i = 0; i < ptrs.length; i++) {
        arr[i] = ptrs[i].cast<ffi.Int8>();
      }
      arr[ptrs.length] = ffi.nullptr;
      return mpv!.mpv_command(ctx, arr);
    } finally {
      calloc.free(arr);
      for (final p in ptrs) {
        calloc.free(p);
      }
    }
  }

  void drainEvents() {
    if (mpv == null || ctx == ffi.nullptr) return;
    for (var i = 0; i < 64; i++) {
      final ev = mpv!.mpv_wait_event(ctx, 0.0);
      if (ev == ffi.nullptr ||
          ev.ref.event_id == generated.mpv_event_id.MPV_EVENT_NONE) {
        break;
      }
    }
  }

  double? getDoubleProp(String name) {
    if (mpv == null || ctx == ffi.nullptr) return null;
    final n = name.toNativeUtf8();
    final out = calloc<ffi.Double>();
    try {
      final rc = mpv!.mpv_get_property(
        ctx,
        n.cast(),
        generated.mpv_format.MPV_FORMAT_DOUBLE,
        out.cast(),
      );
      return rc >= 0 ? out.value : null;
    } finally {
      calloc.free(n);
      calloc.free(out);
    }
  }

  bool? getFlagProp(String name) {
    if (mpv == null || ctx == ffi.nullptr) return null;
    final n = name.toNativeUtf8();
    final out = calloc<ffi.Int32>();
    try {
      final rc = mpv!.mpv_get_property(
        ctx,
        n.cast(),
        generated.mpv_format.MPV_FORMAT_FLAG,
        out.cast(),
      );
      return rc >= 0 ? out.value != 0 : null;
    } finally {
      calloc.free(n);
      calloc.free(out);
    }
  }

  Uint8List? captureBmpOnce(List<String> cmd) {
    if (mpv == null || ctx == ffi.nullptr) return null;
    final ptrs = cmd.map((a) => a.toNativeUtf8()).toList();
    final arr = calloc<ffi.Pointer<ffi.Int8>>(ptrs.length + 1);
    final node = calloc<generated.mpv_node>();
    var needFreeNode = false;
    try {
      for (var i = 0; i < ptrs.length; i++) {
        arr[i] = ptrs[i].cast<ffi.Int8>();
      }
      arr[ptrs.length] = ffi.nullptr;
      final rc = mpv!.mpv_command_ret(ctx, arr, node);
      if (rc < 0) return null;
      needFreeNode = true;

      if (node.ref.format != generated.mpv_format.MPV_FORMAT_NODE_MAP ||
          node.ref.u.list == ffi.nullptr) {
        return null;
      }

      var width = 0;
      var height = 0;
      var stride = 0;
      var format = '';
      ffi.Pointer<generated.mpv_byte_array> ba = ffi.nullptr;

      final list = node.ref.u.list.ref;
      for (var i = 0; i < list.num; i++) {
        if (list.keys == ffi.nullptr) break;
        final keyPtr = list.keys[i];
        if (keyPtr == ffi.nullptr) continue;
        final key = keyPtr.cast<Utf8>().toDartString();
        final val = list.values[i];
        if (key == 'w' &&
            val.format == generated.mpv_format.MPV_FORMAT_INT64) {
          width = val.u.int64;
        } else if (key == 'h' &&
            val.format == generated.mpv_format.MPV_FORMAT_INT64) {
          height = val.u.int64;
        } else if (key == 'stride' &&
            val.format == generated.mpv_format.MPV_FORMAT_INT64) {
          stride = val.u.int64;
        } else if (key == 'format' &&
            val.format == generated.mpv_format.MPV_FORMAT_STRING &&
            val.u.string != ffi.nullptr) {
          format = val.u.string.cast<Utf8>().toDartString();
        } else if (key == 'data' &&
            val.format == generated.mpv_format.MPV_FORMAT_BYTE_ARRAY) {
          ba = val.u.ba;
        }
      }

      if (width <= 0 ||
          height <= 0 ||
          stride <= 0 ||
          ba == ffi.nullptr ||
          ba.ref.data == ffi.nullptr) {
        return null;
      }
      // Accept both bgra and bgr0 (identical B,G,R channel layout in bytes 0..2).
      if (format != 'bgra' && format != 'bgr0') {
        return null;
      }
      final required = stride * (height - 1) + width * 4;
      final byteSize = ffi.sizeOf<ffi.IntPtr>() == 4
          ? (ba.ref.size & 0xFFFFFFFF)
          : ba.ref.size;
      if (byteSize < required) return null;

      final pixels = ba.ref.data.cast<ffi.Uint8>().asTypedList(required);
      return encodeBgraToBmp24(
        bgraBytes: pixels,
        width: width,
        height: height,
        stride: stride,
      );
    } finally {
      if (needFreeNode) {
        mpv!.mpv_free_node_contents(node);
      }
      calloc.free(node);
      calloc.free(arr);
      for (final p in ptrs) {
        calloc.free(p);
      }
    }
  }

  void shutdown() {
    if (mpv != null && ctx != ffi.nullptr) {
      try {
        mpv!.mpv_terminate_destroy(ctx);
      } catch (_) {}
      ctx = ffi.nullptr;
    }
  }

  var disposeRequested = false;
  var disposedSent = false;
  var busy = false;
  var workQueue = Future<void>.value();

  void finishDispose() {
    shutdown();
    if (!disposedSent) {
      disposedSent = true;
      try {
        mainPort.send(const {'type': 'disposed'});
      } catch (_) {}
    }
    workerRx.close();
  }

  Future<void> handleOpen(Map<dynamic, dynamic> raw) async {
    if (disposeRequested) return;
    final libPath = raw['libmpvPath'] as String?;
    final uri = raw['uri'] as String?;
    final headers = (raw['headers'] as Map?)?.cast<String, String>();
    if (libPath == null || uri == null) {
      mainPort.send(const {'type': 'opened', 'ok': false});
      return;
    }
    try {
      shutdown();
      mpv = generated.MPV(ffi.DynamicLibrary.open(libPath));
      ctx = mpv!.mpv_create();
      if (ctx == ffi.nullptr) {
        mainPort.send(const {'type': 'opened', 'ok': false});
        return;
      }

      // HC-Player ThumbnailBridge isolated software scanner options.
      setOption('config', 'no');
      setOption('terminal', 'no');
      setOption('input-default-bindings', 'no');
      setOption('input-vo-keyboard', 'no');
      setOption('load-scripts', 'no');
      setOption('osc', 'no');
      setOption('load-stats-overlay', 'no');
      setOption('load-console', 'no');
      setOption('load-commands', 'no');
      setOption('load-auto-profiles', 'no');
      setOption('load-select', 'no');
      setOption('load-context-menu', 'no');
      setOption('load-positioning', 'no');
      setOption('ytdl', 'no');
      setOption('access-references', 'no');
      setOption('autoload-files', 'no');
      setOption('sub-auto', 'no');
      setOption('audio', 'no');
      setOption('aid', 'no');
      setOption('sid', 'no');
      setOption('vid', 'auto');
      setOption('osd-level', '0');
      setOption('pause', 'yes');
      setOption('keep-open', 'yes');
      setOption('idle', 'yes');
      setOption('hwdec', 'no');
      setOption('vo', 'null');
      setOption('screenshot-sw', 'yes');
      setOption('vd-lavc-threads', '2');
      setOption('vd-lavc-skiploopfilter', 'all');
      setOption('vd-lavc-fast', 'yes');
      setOption('sws-scaler', 'fast-bilinear');
      setOption('sws-fast', 'yes');
      setOption(
        'vf',
        'lavfi=[scale=320:180:force_original_aspect_ratio=decrease:force_divisible_by=2]',
      );

      final lowerUri = uri.trim().toLowerCase();
      final isNetwork =
          lowerUri.startsWith('http://') ||
          lowerUri.startsWith('https://') ||
          lowerUri.startsWith('rtmp://') ||
          lowerUri.startsWith('rtsp://');
      if (isNetwork) {
        setOption('cache', 'yes');
        setOption('demuxer-max-bytes', '4MiB');
        setOption('demuxer-readahead-secs', '2');
        setOption('network-timeout', '8');
        setOption('load-unsafe-playlists', 'yes');
        setOption(
          'demuxer-lavf-o',
          'seg_max_retry=3,strict=experimental,allowed_extensions=ALL,'
          'protocol_whitelist=[file,http,https,tcp,tls,crypto,data,pipe,rtmp,rtsp,udp,rtp]',
        );
        for (final entry in buildMpvThumbnailHeaderOptions(headers)) {
          setOption(entry.key, entry.value);
        }
      } else {
        setOption('cache', 'no');
        setOption('demuxer-max-bytes', '256KiB');
        setOption('demuxer-readahead-secs', '0');
      }

      if (mpv!.mpv_initialize(ctx) < 0) {
        shutdown();
        mainPort.send(const {'type': 'opened', 'ok': false});
        return;
      }

      if (runCommand(['loadfile', uri, 'replace']) < 0) {
        shutdown();
        mainPort.send(const {'type': 'opened', 'ok': false});
        return;
      }

      // Wait briefly for demuxer metadata (duration > 0) while yielding to the
      // isolate event loop so 'dispose' can abort immediately without leaking ctx.
      for (var i = 0; i < 160; i++) {
        if (disposeRequested) {
          shutdown();
          return;
        }
        drainEvents();
        final dur = getDoubleProp('duration');
        if (dur != null && dur.isFinite && dur > 0.0) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      if (disposeRequested) {
        shutdown();
        return;
      }
      setProperty('pause', 'yes');
      drainEvents();
      mainPort.send(const {'type': 'opened', 'ok': true});
    } catch (_) {
      shutdown();
      if (!disposeRequested) {
        mainPort.send(const {'type': 'opened', 'ok': false});
      }
    }
  }

  Future<void> handleExtract(Map<dynamic, dynamic> raw) async {
    final id = raw['id'] as int;
    final seconds = (raw['seconds'] as num?)?.toDouble() ?? 0.0;
    if (disposeRequested || mpv == null || ctx == ffi.nullptr) {
      if (!disposeRequested) {
        mainPort.send({'type': 'frame', 'id': id, 'data': null});
      }
      return;
    }

    try {
      drainEvents();
      final secArg = (seconds.isFinite && seconds > 0.0 ? seconds : 0.0)
          .toStringAsFixed(3);
      if (runCommand(['seek', secArg, 'absolute+keyframes']) < 0) {
        mainPort.send({'type': 'frame', 'id': id, 'data': null});
        return;
      }
      setProperty('pause', 'yes');

      for (var i = 0; i < 55; i++) {
        if (disposeRequested) {
          shutdown();
          return;
        }
        drainEvents();
        final seeking = getFlagProp('seeking');
        if (seeking == false) break;
        await Future<void>.delayed(const Duration(milliseconds: 6));
      }

      Uint8List? bmp;
      for (var attempt = 0; attempt < 18; attempt++) {
        if (disposeRequested) {
          shutdown();
          return;
        }
        drainEvents();
        bmp = captureBmpOnce(const ['screenshot-raw', 'video', 'bgra']);
        if (bmp == null && attempt == 3) {
          bmp = captureBmpOnce(const ['screenshot-raw', 'video']);
        }
        if (bmp != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 8));
      }

      if (!disposeRequested) {
        mainPort.send({
          'type': 'frame',
          'id': id,
          'data': bmp == null ? null : TransferableTypedData.fromList([bmp]),
        });
      }
    } catch (_) {
      if (!disposeRequested) {
        mainPort.send({'type': 'frame', 'id': id, 'data': null});
      }
    }
  }

  workerRx.listen((dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type'];
    if (type == 'dispose') {
      disposeRequested = true;
      if (!busy) {
        finishDispose();
      }
      return;
    }

    if (disposeRequested) return;
    workQueue = workQueue.then((_) async {
      if (disposeRequested) {
        finishDispose();
        return;
      }
      busy = true;
      try {
        if (type == 'open') {
          await handleOpen(raw);
        } else if (type == 'extract') {
          await handleExtract(raw);
        }
      } finally {
        busy = false;
        if (disposeRequested) {
          finishDispose();
        }
      }
    });
  });
}

/// Lazy, debounced, single-flight, LRU-cached real-time seekbar thumbnail controller.
class LiveThumbnailPreviewController {
  LiveThumbnailPreviewController({
    required this.uri,
    this.httpHeaders,
    String? libmpvPath,
    LiveThumbnailFrameExtractor? extractor,
    this.bucketSeconds = 2,
    this.maxCacheEntries = 48,
    this.debounceDuration = const Duration(milliseconds: 55),
  }) : _extractor =
           extractor ?? MpvLiveThumbnailExtractor(libmpvPath: libmpvPath);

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
        if (_disposed) {
          if (!completer.isCompleted) completer.complete(null);
          break;
        }
        if (gen != _generation && _queuedPosition != null) {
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
