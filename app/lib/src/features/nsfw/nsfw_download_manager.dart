// Isolated NSFW Offline Download Manager (`NsfwDownloadManager`).
//
// Inspired by Moeary/IwaraTool's video download queue:
// - Downloads any resolved NSFW stream (`Source` / `540p` / `360p` / etc.) strictly
//   into `<appSupportDir>/fira_nsfw_online/downloads/` via `.part` atomic rename.
// - Supports live progress %, pause, resume, cancel, delete, and direct offline
//   playback in `VideoPlayerPage` via `buildOfflinePlaybackTarget`.
// - Every download URL is validated through `NsfwSsrfGuard` before any network I/O.
// - Automatically wiped when vault data is cleared (`fira_nsfw_online/`).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import 'nsfw_online_store.dart';
import 'nsfw_surfsave_engine.dart';

enum NsfwDownloadStatus {
  queued('queued'),
  downloading('downloading'),
  paused('paused'),
  completed('completed'),
  failed('failed'),
  cancelled('cancelled');

  const NsfwDownloadStatus(this.wireValue);

  final String wireValue;

  static NsfwDownloadStatus fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.wireValue == normalized || v.name.toLowerCase() == normalized) {
        return v;
      }
    }
    return NsfwDownloadStatus.failed;
  }
}

/// Persisted metadata for one isolated NSFW offline video download.
@immutable
class NsfwDownloadTask {
  const NsfwDownloadTask({
    required this.id,
    required this.sourceId,
    required this.itemId,
    required this.title,
    required this.streamLabel,
    required this.streamUrl,
    required this.localPath,
    required this.partPath,
    this.creatorName,
    this.coverUrl,
    this.format = 'mp4',
    this.headers = const {},
    this.allowLan = false,
    this.bytesReceived = 0,
    this.totalBytes = 0,
    this.status = NsfwDownloadStatus.queued,
    this.errorMessage,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String sourceId;
  final String itemId;
  final String title;
  final String streamLabel;
  final String streamUrl;
  final String localPath;
  final String partPath;
  final String? creatorName;
  final String? coverUrl;
  final String format;
  final Map<String, String> headers;
  final bool allowLan;
  final int bytesReceived;
  final int totalBytes;
  final NsfwDownloadStatus status;
  final String? errorMessage;
  final int createdAtMs;
  final int updatedAtMs;

  double get progress {
    if (status == NsfwDownloadStatus.completed) return 1.0;
    if (totalBytes <= 0 || bytesReceived <= 0) return 0.0;
    return (bytesReceived / totalBytes).clamp(0.0, 1.0);
  }

  int get percent => (progress * 100).round().clamp(0, 100);

  bool get isCompleteFileReady =>
      status == NsfwDownloadStatus.completed &&
      localPath.isNotEmpty &&
      File(localPath).existsSync();

  NsfwDownloadTask copyWith({
    int? bytesReceived,
    int? totalBytes,
    NsfwDownloadStatus? status,
    String? errorMessage,
    bool clearError = false,
    int? updatedAtMs,
  }) => NsfwDownloadTask(
    id: id,
    sourceId: sourceId,
    itemId: itemId,
    title: title,
    streamLabel: streamLabel,
    streamUrl: streamUrl,
    localPath: localPath,
    partPath: partPath,
    creatorName: creatorName,
    coverUrl: coverUrl,
    format: format,
    headers: headers,
    allowLan: allowLan,
    bytesReceived: bytesReceived ?? this.bytesReceived,
    totalBytes: totalBytes ?? this.totalBytes,
    status: status ?? this.status,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    createdAtMs: createdAtMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, dynamic> toJson() {
    // Strip any sensitive headers before persisting task metadata on disk.
    final safeHeaders = <String, String>{};
    for (final e in headers.entries) {
      if (kSensitiveNsfwHeaderNames.contains(e.key.trim().toLowerCase())) {
        continue;
      }
      safeHeaders[e.key] = e.value;
    }
    return {
      'id': id,
      'sourceId': sourceId,
      'itemId': itemId,
      'title': title,
      'streamLabel': streamLabel,
      'streamUrl': streamUrl,
      'localPath': localPath,
      'partPath': partPath,
      if (creatorName != null && creatorName!.isNotEmpty)
        'creatorName': creatorName,
      if (coverUrl != null && coverUrl!.isNotEmpty) 'coverUrl': coverUrl,
      'format': format,
      if (safeHeaders.isNotEmpty) 'headers': safeHeaders,
      'allowLan': allowLan,
      'bytesReceived': bytesReceived,
      'totalBytes': totalBytes,
      'status': status.wireValue,
      if (errorMessage != null && errorMessage!.isNotEmpty)
        'errorMessage': errorMessage,
      'createdAtMs': createdAtMs,
      'updatedAtMs': updatedAtMs,
    };
  }

  static NsfwDownloadTask fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        headers[e.key.toString()] = e.value.toString();
      }
    }
    var status = NsfwDownloadStatus.fromWire(json['status']?.toString());
    // Any download interrupted mid-flight before restart restores as paused.
    if (status == NsfwDownloadStatus.downloading ||
        status == NsfwDownloadStatus.queued) {
      status = NsfwDownloadStatus.paused;
    }
    return NsfwDownloadTask(
      id: (json['id'] ?? '').toString(),
      sourceId: (json['sourceId'] ?? '').toString(),
      itemId: (json['itemId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      streamLabel: (json['streamLabel'] ?? 'Source').toString(),
      streamUrl: (json['streamUrl'] ?? '').toString(),
      localPath: (json['localPath'] ?? '').toString(),
      partPath: (json['partPath'] ?? '').toString(),
      creatorName: json['creatorName']?.toString(),
      coverUrl: json['coverUrl']?.toString(),
      format: (json['format'] ?? 'mp4').toString(),
      headers: Map.unmodifiable(headers),
      allowLan: json['allowLan'] == true,
      bytesReceived: (json['bytesReceived'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      status: status,
      errorMessage: json['errorMessage']?.toString(),
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Handle passed to [NsfwDownloadTransport] allowing pause/cancel interruption.
class NsfwDownloadCancelHandle {
  final CancelToken dioToken = CancelToken();
  bool _cancelled = false;
  bool _paused = false;
  final List<VoidCallback> _listeners = [];

  bool get isCancelled => _cancelled;
  bool get isPaused => _paused;
  bool get isStopped => _cancelled || _paused;

  void addListener(VoidCallback cb) => _listeners.add(cb);

  void pause() {
    if (_paused || _cancelled) return;
    _paused = true;
    if (!dioToken.isCancelled) dioToken.cancel('paused');
    for (final cb in List<VoidCallback>.from(_listeners)) {
      cb();
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!dioToken.isCancelled) dioToken.cancel('cancelled');
    for (final cb in List<VoidCallback>.from(_listeners)) {
      cb();
    }
  }
}

/// Streaming download transport callback (mockable for deterministic tests).
/// Writes bytes into [partFile] and invokes [onProgress] as bytes arrive.
typedef NsfwDownloadTransport = Future<void> Function({
  required Uri uri,
  required File partFile,
  required Map<String, String> headers,
  required bool allowLan,
  required NsfwDownloadCancelHandle cancelHandle,
  required void Function(int receivedBytes, int totalBytes) onProgress,
});

/// Default Dio streaming transport supporting `.part` resume via HTTP Range
/// and manual SSRF-guarded redirect traversal.
Future<void> defaultNsfwDownloadTransport({
  required Uri uri,
  required File partFile,
  required Map<String, String> headers,
  required bool allowLan,
  required NsfwDownloadCancelHandle cancelHandle,
  required void Function(int receivedBytes, int totalBytes) onProgress,
  Dio? dio,
}) async {
  var currentUri = NsfwSsrfGuard.validateUri(uri, allowLan: allowLan);
  final lowerUri = currentUri.toString().toLowerCase();
  final baseHeaders = <String, String>{
    'User-Agent': SurfSaveMediaSniffer.desktopUserAgent,
    'Accept': '*/*',
    'Accept-Language': 'en-US,en;q=0.9',
    ...headers,
  };
  final isHlsByHint =
      lowerUri.contains('.m3u8') ||
      lowerUri.contains('format=m3u8') ||
      partFile.path.toLowerCase().endsWith('.ts.part');
  if (isHlsByHint) {
    await SurfSaveHlsDownloader.downloadHlsToPartFile(
      playlistUrl: currentUri.toString(),
      partFile: partFile,
      headers: baseHeaders,
      allowLan: allowLan,
      cancelToken: cancelHandle.dioToken,
      onProgress: onProgress,
      dio: dio,
    );
    return;
  }
  var existingBytes = partFile.existsSync() ? partFile.lengthSync() : 0;
  final client =
      dio ??
      Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(minutes: 10),
          followRedirects: false,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
  try {
    final headerVariants = <Map<String, String>>[
      baseHeaders,
      if (baseHeaders.keys.any((k) => k.toLowerCase() == 'origin'))
        SurfSaveHlsDownloader.stripHeadersCaseInsensitive(
          baseHeaders,
          const {'origin'},
        ),
      if (baseHeaders.keys.any((k) => k.toLowerCase() == 'referer'))
        SurfSaveHlsDownloader.stripHeadersCaseInsensitive(
          baseHeaders,
          const {'origin', 'referer'},
        ),
    ];

    Response<ResponseBody>? finalRes;
    Uri finalRequestUri = currentUri;
    Map<String, String> winningHeaders = baseHeaders;
    NsfwSourceFailure? lastFailure;

    outer:
    for (var variantIdx = 0; variantIdx < headerVariants.length; variantIdx++) {
      for (var allowRange = existingBytes > 0 ? 1 : 0; allowRange >= 0; allowRange--) {
        final useRange = allowRange == 1 && existingBytes > 0;
        var hopUri = currentUri;
        var activeHeaders = <String, String>{
          ...headerVariants[variantIdx],
          if (useRange) 'Range': 'bytes=$existingBytes-',
        };
        var retryWithoutRange = false;
        var retryNextHeaderVariant = false;

        for (var hop = 0; hop <= kNsfwMaxRedirects; hop++) {
          NsfwSsrfGuard.validateUri(hopUri, allowLan: allowLan);
          final res = await client.getUri<ResponseBody>(
            hopUri,
            cancelToken: cancelHandle.dioToken,
            options: Options(
              headers: activeHeaders,
              responseType: ResponseType.stream,
              followRedirects: false,
              validateStatus: (_) => true,
            ),
          );
          final status = res.statusCode ?? 0;
          if (status == 301 ||
              status == 302 ||
              status == 303 ||
              status == 307 ||
              status == 308) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            final loc = res.headers.value(HttpHeaders.locationHeader)?.trim();
            if (loc == null || loc.isEmpty) {
              throw NsfwSourceFailure(
                code: NsfwSourceFailureCode.network,
                message: 'Redirect ($status) missing Location header.',
                statusCode: status,
                host: hopUri.host,
              );
            }
            if (hop == kNsfwMaxRedirects) {
              throw NsfwSourceFailure(
                code: NsfwSourceFailureCode.network,
                message: 'Too many redirects (>$kNsfwMaxRedirects).',
                statusCode: status,
                host: hopUri.host,
              );
            }
            final nextUri = hopUri.resolve(loc);
            NsfwSsrfGuard.validateUri(nextUri, allowLan: allowLan);
            activeHeaders = NsfwSsrfGuard.sanitizeHeadersForRedirect(
              fromUri: hopUri,
              toUri: nextUri,
              headers: activeHeaders,
            );
            hopUri = nextUri;
            continue;
          }

          if (status != 200 && status != 206) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            lastFailure = NsfwHttpClient.classifyHttpStatus(
              status,
              host: hopUri.host,
            );
            if (useRange && (status == 416 || status == 403)) {
              existingBytes = 0;
              retryWithoutRange = true;
              break;
            }
            if (status == 403 && variantIdx < headerVariants.length - 1) {
              retryNextHeaderVariant = true;
              break;
            }
            throw lastFailure;
          }

          final ct = (res.headers.value(Headers.contentTypeHeader) ?? '')
              .toLowerCase();
          if (ct.contains('mpegurl') ||
              ct.contains('m3u8') ||
              hopUri.toString().toLowerCase().contains('.m3u8')) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            await SurfSaveHlsDownloader.downloadHlsToPartFile(
              playlistUrl: hopUri.toString(),
              partFile: partFile,
              headers: activeHeaders,
              allowLan: allowLan,
              cancelToken: cancelHandle.dioToken,
              onProgress: onProgress,
              dio: client,
            );
            return;
          }
          if (ct.contains('text/html')) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            lastFailure = NsfwSourceFailure(
              code: NsfwSourceFailureCode.cloudflareChallenge,
              message:
                  'Server returned HTML instead of video stream on ${hopUri.host}.',
              statusCode: status,
              host: hopUri.host,
              challengeUrl: hopUri.toString(),
            );
            if (variantIdx < headerVariants.length - 1) {
              retryNextHeaderVariant = true;
              break;
            }
            throw lastFailure;
          }

          finalRes = res;
          finalRequestUri = hopUri;
          winningHeaders = activeHeaders;
          break outer;
        }
        if (retryNextHeaderVariant) break;
        if (!retryWithoutRange) break;
      }
    }

    if (finalRes == null) {
      throw lastFailure ??
          NsfwSourceFailure(
            code: NsfwSourceFailureCode.network,
            message: 'Exhausted redirect hops.',
            host: finalRequestUri.host,
          );
    }
    // Keep winningHeaders referenced cleanly for future diagnostics.
    assert(winningHeaders.isNotEmpty || winningHeaders.isEmpty);

    final status = finalRes.statusCode ?? 0;
    final body = finalRes.data;
    if (body == null) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.network,
        message: 'Empty download response stream.',
      );
    }

    final isPartial = status == 206 && existingBytes > 0;
    final startOffset = isPartial ? existingBytes : 0;
    final contentLen =
        int.tryParse(
          finalRes.headers.value(Headers.contentLengthHeader) ?? '',
        ) ??
        0;
    final totalBytes = contentLen > 0 ? startOffset + contentLen : 0;

    final sink = partFile.openWrite(
      mode: isPartial ? FileMode.append : FileMode.write,
    );
    var received = startOffset;
    try {
      await for (final chunk in body.stream) {
        if (cancelHandle.isStopped) break;
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, totalBytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  } finally {
    if (dio == null) client.close();
  }
}

/// Provider for the streaming download transport (overrideable in tests).
final nsfwDownloadTransportProvider = Provider<NsfwDownloadTransport>(
  (_) => defaultNsfwDownloadTransport,
);

/// Manages isolated NSFW offline video downloads under
/// `<appSupportDir>/fira_nsfw_online/downloads/`.
class NsfwDownloadManager extends Notifier<List<NsfwDownloadTask>> {
  final Map<String, NsfwDownloadCancelHandle> _activeHandles = {};
  final Map<String, Completer<void>> _activeCompletions = {};
  Future<void>? _hydrateFuture;

  @override
  List<NsfwDownloadTask> build() {
    _hydrateFuture = _hydrate();
    ref.onDispose(() {
      for (final h in _activeHandles.values) {
        h.pause();
      }
      _activeHandles.clear();
    });
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await _loadTasksFromDisk();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) {
      state = loaded;
    }
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<Directory?> _downloadsDir() =>
      ref.read(nsfwOnlineStoreProvider).downloadsDirectory();

  Future<File?> _stateFile() =>
      ref.read(nsfwOnlineStoreProvider).stateFile('downloads_state.json');

  Future<List<NsfwDownloadTask>> _loadTasksFromDisk() async {
    try {
      final f = await _stateFile();
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => NsfwDownloadTask.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveTasksToDisk() async {
    try {
      final f = await _stateFile();
      if (f == null) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          state.map((t) => t.toJson()).toList(growable: false),
        ),
        flush: true,
      );
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  static String _sanitizeFileSegment(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'video' : cleaned.substring(0, cleaned.length.clamp(0, 48));
  }

  static String _extensionForFormat(String format, String url) {
    final lower = '$format $url'.toLowerCase();
    if (lower.contains('webm')) return 'webm';
    if (lower.contains('mkv')) return 'mkv';
    if (lower.contains('m3u8') || lower.contains('hls')) return 'ts';
    return 'mp4';
  }

  /// Queues and starts downloading [stream] for [summary] into the isolated
  /// `<appSupportDir>/fira_nsfw_online/downloads/` directory.
  Future<NsfwDownloadTask> enqueueDownload({
    required NsfwVideoSummary summary,
    required NsfwStreamOption stream,
    bool allowLan = false,
  }) async {
    await _ensureHydrated();
    final validatedUri = NsfwSsrfGuard.parseAndValidate(
      stream.url,
      allowLan: allowLan,
    );

    final dir = await _downloadsDir();
    if (dir == null) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.network,
        message: 'Offline download storage is unavailable.',
      );
    }
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final ext = _extensionForFormat(stream.format, stream.url);
    final taskId =
        '${_sanitizeFileSegment(summary.sourceId)}_${_sanitizeFileSegment(summary.itemId)}_${_sanitizeFileSegment(stream.label)}';
    final finalPath = '${dir.path}${Platform.pathSeparator}$taskId.$ext';
    final partPath = '$finalPath.part';
    final now = DateTime.now().millisecondsSinceEpoch;

    // If an identical completed download already exists on disk, return it.
    final existing = state.where((t) => t.id == taskId).firstOrNull;
    if (existing != null && existing.isCompleteFileReady) {
      return existing;
    }

    final task = NsfwDownloadTask(
      id: taskId,
      sourceId: summary.sourceId,
      itemId: summary.itemId,
      title: summary.title,
      creatorName:
          summary.creatorName ??
          (summary.actors.isNotEmpty ? summary.actors.first : null),
      coverUrl: summary.bestArtworkUrl,
      streamLabel: stream.label,
      streamUrl: validatedUri.toString(),
      localPath: finalPath,
      partPath: partPath,
      format: ext,
      headers: Map.unmodifiable(stream.headers),
      allowLan: allowLan,
      status: NsfwDownloadStatus.queued,
      createdAtMs: existing?.createdAtMs ?? now,
      updatedAtMs: now,
    );

    state = [task, ...state.where((t) => t.id != taskId)];
    await _saveTasksToDisk();
    unawaited(_runTask(task));
    return task;
  }

  /// Waits for an active download task to settle (useful in tests).
  Future<void> waitForTask(String taskId) async {
    final comp = _activeCompletions[taskId];
    if (comp != null) await comp.future;
  }

  Future<void> _runTask(NsfwDownloadTask initial) async {
    if (_activeHandles.containsKey(initial.id)) return;
    final handle = NsfwDownloadCancelHandle();
    final completer = Completer<void>();
    _activeHandles[initial.id] = handle;
    _activeCompletions[initial.id] = completer;

    _updateTask(
      initial.id,
      (t) => t.copyWith(
        status: NsfwDownloadStatus.downloading,
        clearError: true,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );

    final partFile = File(initial.partPath);
    final finalFile = File(initial.localPath);
    var lastPersistMs = 0;

    try {
      final uri = NsfwSsrfGuard.parseAndValidate(
        initial.streamUrl,
        allowLan: initial.allowLan,
      );
      if (!partFile.parent.existsSync()) {
        partFile.parent.createSync(recursive: true);
      }

      final transport = ref.read(nsfwDownloadTransportProvider);
      await transport(
        uri: uri,
        partFile: partFile,
        headers: initial.headers,
        allowLan: initial.allowLan,
        cancelHandle: handle,
        onProgress: (received, total) {
          if (!ref.mounted || handle.isStopped) return;
          final now = DateTime.now().millisecondsSinceEpoch;
          _updateTask(
            initial.id,
            (t) => t.copyWith(
              bytesReceived: received,
              totalBytes: total > 0 ? total : t.totalBytes,
              status: NsfwDownloadStatus.downloading,
              updatedAtMs: now,
            ),
          );
          if (now - lastPersistMs > 1000) {
            lastPersistMs = now;
            unawaited(_saveTasksToDisk());
          }
        },
      );

      if (!ref.mounted) return;
      if (handle.isCancelled) {
        _safeDelete(partFile);
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            status: NsfwDownloadStatus.cancelled,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _saveTasksToDisk();
        return;
      }
      if (handle.isPaused) {
        final partialLen = partFile.existsSync() ? partFile.lengthSync() : 0;
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            bytesReceived: partialLen,
            status: NsfwDownloadStatus.paused,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _saveTasksToDisk();
        return;
      }

      if (!partFile.existsSync()) {
        throw const NsfwSourceFailure(
          code: NsfwSourceFailureCode.network,
          message: 'Download finished without creating partial file.',
        );
      }

      // Atomic rename from `.part` to final video file.
      if (finalFile.existsSync()) _safeDelete(finalFile);
      partFile.renameSync(finalFile.path);
      final finalSize = finalFile.lengthSync();
      _updateTask(
        initial.id,
        (t) => t.copyWith(
          bytesReceived: finalSize,
          totalBytes: finalSize,
          status: NsfwDownloadStatus.completed,
          clearError: true,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _saveTasksToDisk();
    } catch (e) {
      if (!ref.mounted) return;
      if (handle.isCancelled) {
        _safeDelete(partFile);
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            status: NsfwDownloadStatus.cancelled,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      } else if (handle.isPaused) {
        final partialLen = partFile.existsSync() ? partFile.lengthSync() : 0;
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            bytesReceived: partialLen,
            status: NsfwDownloadStatus.paused,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      } else {
        final failure = NsfwHttpClient.classifyException(e);
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            status: NsfwDownloadStatus.failed,
            errorMessage: failure.message,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
      await _saveTasksToDisk();
    } finally {
      _activeHandles.remove(initial.id);
      _activeCompletions.remove(initial.id);
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Pauses an active download while preserving its `.part` file for resume.
  Future<void> pauseDownload(String taskId) async {
    await _ensureHydrated();
    final handle = _activeHandles[taskId];
    if (handle != null) {
      handle.pause();
    } else {
      _updateTask(
        taskId,
        (t) => t.copyWith(
          status: NsfwDownloadStatus.paused,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _saveTasksToDisk();
    }
  }

  /// Resumes a paused, failed, or cancelled download.
  Future<void> resumeDownload(String taskId) async {
    await _ensureHydrated();
    final task = state.where((t) => t.id == taskId).firstOrNull;
    if (task == null || task.status == NsfwDownloadStatus.completed) return;
    unawaited(_runTask(task));
  }

  /// Cancels an active download and deletes any partial `.part` file.
  Future<void> cancelDownload(String taskId) async {
    await _ensureHydrated();
    final handle = _activeHandles[taskId];
    if (handle != null) {
      handle.cancel();
    }
    final task = state.where((t) => t.id == taskId).firstOrNull;
    if (task != null) {
      _safeDelete(File(task.partPath));
      _updateTask(
        taskId,
        (t) => t.copyWith(
          status: NsfwDownloadStatus.cancelled,
          bytesReceived: 0,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _saveTasksToDisk();
    }
  }

  /// Deletes a download task plus both its `.part` and completed video files.
  Future<void> deleteDownload(String taskId) async {
    await _ensureHydrated();
    final handle = _activeHandles[taskId];
    final pending = _activeCompletions[taskId]?.future;
    handle?.cancel();
    if (pending != null) {
      await pending.catchError((_) {});
    }
    if (!ref.mounted) return;
    final task = state.where((t) => t.id == taskId).firstOrNull;
    if (task != null) {
      _safeDelete(File(task.partPath));
      _safeDelete(File(task.localPath));
    }
    state = state.where((t) => t.id != taskId).toList(growable: false);
    await _saveTasksToDisk();
  }

  /// Wipes every download task and removes all files inside
  /// `<appSupportDir>/fira_nsfw_online/downloads/`.
  Future<void> clearAllDownloads() async {
    await _ensureHydrated();
    final handles = List<NsfwDownloadCancelHandle>.from(_activeHandles.values);
    final pending = [for (final c in _activeCompletions.values) c.future];
    for (final h in handles) {
      h.cancel();
    }
    if (pending.isNotEmpty) {
      await Future.wait(pending).catchError((_) => const <void>[]);
    }
    _activeHandles.clear();
    if (!ref.mounted) return;
    for (final t in state) {
      _safeDelete(File(t.partPath));
      _safeDelete(File(t.localPath));
    }
    state = const [];
    try {
      final dir = await _downloadsDir();
      if (dir != null && dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
      final sf = await _stateFile();
      if (sf != null && sf.existsSync()) sf.deleteSync();
    } catch (_) {}
  }

  /// Builds a local `FiraPlaybackTarget` for 1-tap offline playback in
  /// `VideoPlayerPage`.
  static FiraPlaybackTarget buildOfflinePlaybackTarget(NsfwDownloadTask task) {
    final f = File(task.localPath);
    final sizeBytes = f.existsSync() ? f.lengthSync() : task.totalBytes;
    return FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'nsfw_offline:${task.id}',
      title: task.title,
      subtitle: [
        task.streamLabel,
        if (task.creatorName != null && task.creatorName!.isNotEmpty)
          task.creatorName!,
        'Offline',
      ].join(' · '),
      uri: task.localPath,
      viaProxy: false,
      container: task.format,
      sizeBytes: sizeBytes,
      resumePositionMs: 0,
      durationMs: 0,
    );
  }

  void _updateTask(
    String taskId,
    NsfwDownloadTask Function(NsfwDownloadTask current) transform,
  ) {
    if (!ref.mounted) return;
    state = [
      for (final t in state) t.id == taskId ? transform(t) : t,
    ];
  }

  static void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}

final nsfwDownloadManagerProvider =
    NotifierProvider<NsfwDownloadManager, List<NsfwDownloadTask>>(
      NsfwDownloadManager.new,
    );
