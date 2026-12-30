part of 'live_thumbnail_preview.dart';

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
      final lowerUri = uri.trim().toLowerCase();
      final isNetwork =
          lowerUri.startsWith('http://') ||
          lowerUri.startsWith('https://') ||
          lowerUri.startsWith('rtmp://') ||
          lowerUri.startsWith('rtsp://');
      final workerOpts = buildMpvThumbnailWorkerOptions(isNetwork: isNetwork);
      workerOpts.forEach(setOption);
      if (isNetwork) {
        for (final entry in buildMpvThumbnailHeaderOptions(headers)) {
          setOption(entry.key, entry.value);
        }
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
