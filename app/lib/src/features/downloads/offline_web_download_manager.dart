// General Offline Web Video Download Manager (`OfflineWebDownloadManager`).
//
// Persists non-NSFW web-sniffed downloads strictly under
// `<appSupportDir>/fira_offline_web/downloads/` and `web_downloads_state.json`,
// completely isolated from `<appSupportDir>/fira_nsfw_online/downloads/`.
//
// Plays completed files in `VideoPlayerPage` with non-NSFW `itemUid: 'webdl:<id>'`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import 'web_hls_downloader.dart';
import 'web_sniffer_store.dart';
import 'web_ssrf_guard.dart';
import 'web_video_sniffer_session.dart';

enum WebDownloadStatus {
  queued('queued'),
  downloading('downloading'),
  paused('paused'),
  completed('completed'),
  failed('failed'),
  cancelled('cancelled');

  const WebDownloadStatus(this.wireValue);
  final String wireValue;

  static WebDownloadStatus fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.wireValue == normalized || v.name.toLowerCase() == normalized) {
        return v;
      }
    }
    return WebDownloadStatus.failed;
  }
}

/// Persisted metadata for one general Offline Web video download.
@immutable
class WebDownloadTask {
  const WebDownloadTask({
    required this.id,
    required this.title,
    required this.pageUrl,
    required this.streamLabel,
    required this.streamUrl,
    required this.localPath,
    required this.partPath,
    this.posterUrl,
    this.format = 'mp4',
    this.headers = const {},
    this.allowLan = false,
    this.bytesReceived = 0,
    this.totalBytes = 0,
    this.status = WebDownloadStatus.queued,
    this.errorMessage,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String title;
  final String pageUrl;
  final String streamLabel;
  final String streamUrl;
  final String localPath;
  final String partPath;
  final String? posterUrl;
  final String format;
  final Map<String, String> headers;
  final bool allowLan;
  final int bytesReceived;
  final int totalBytes;
  final WebDownloadStatus status;
  final String? errorMessage;
  final int createdAtMs;
  final int updatedAtMs;

  bool get isActive =>
      status == WebDownloadStatus.queued ||
      status == WebDownloadStatus.downloading;
  bool get isPaused => status == WebDownloadStatus.paused;
  bool get isCompleted => status == WebDownloadStatus.completed;
  bool get isFailed =>
      status == WebDownloadStatus.failed ||
      status == WebDownloadStatus.cancelled;

  double get progress {
    if (status == WebDownloadStatus.completed) return 1.0;
    if (totalBytes <= 0 || bytesReceived <= 0) return 0.0;
    return (bytesReceived / totalBytes).clamp(0.0, 1.0);
  }

  bool get isCompleteFileReady =>
      status == WebDownloadStatus.completed &&
      localPath.isNotEmpty &&
      File(localPath).existsSync();

  WebDownloadTask copyWith({
    int? bytesReceived,
    int? totalBytes,
    WebDownloadStatus? status,
    String? errorMessage,
    bool clearError = false,
    int? updatedAtMs,
  }) => WebDownloadTask(
    id: id,
    title: title,
    pageUrl: pageUrl,
    streamLabel: streamLabel,
    streamUrl: streamUrl,
    localPath: localPath,
    partPath: partPath,
    posterUrl: posterUrl,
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
    final safeHeaders = <String, String>{};
    for (final e in headers.entries) {
      if (kSensitiveWebHeaderNames.contains(e.key.trim().toLowerCase())) {
        continue;
      }
      safeHeaders[e.key] = e.value;
    }
    return {
      'id': id,
      'title': title,
      'pageUrl': pageUrl,
      'streamLabel': streamLabel,
      'streamUrl': streamUrl,
      'localPath': localPath,
      'partPath': partPath,
      if (posterUrl != null && posterUrl!.isNotEmpty) 'posterUrl': posterUrl,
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

  static WebDownloadTask fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        headers[e.key.toString()] = e.value.toString();
      }
    }
    var status = WebDownloadStatus.fromWire(json['status']?.toString());
    if (status == WebDownloadStatus.downloading ||
        status == WebDownloadStatus.queued) {
      status = WebDownloadStatus.paused;
    }
    return WebDownloadTask(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      pageUrl: (json['pageUrl'] ?? '').toString(),
      streamLabel: (json['streamLabel'] ?? 'Video').toString(),
      streamUrl: (json['streamUrl'] ?? '').toString(),
      localPath: (json['localPath'] ?? '').toString(),
      partPath: (json['partPath'] ?? '').toString(),
      posterUrl: json['posterUrl']?.toString(),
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

/// Provider for the general streaming download transport (overrideable in tests).
final webDownloadTransportProvider = Provider<WebDownloadTransport>(
  (_) => defaultWebDownloadTransport,
);

/// Manages general Offline Web downloads under `<appSupportDir>/fira_offline_web/downloads/`.
class OfflineWebDownloadManager extends Notifier<List<WebDownloadTask>> {
  final Map<String, WebDownloadCancelHandle> _activeHandles = {};
  final Map<String, Completer<void>> _activeCompletions = {};
  Future<void>? _hydrateFuture;
  int _mutationGeneration = 0;
  int _resetEpoch = 0;

  @override
  List<WebDownloadTask> build() {
    final gen = ++_mutationGeneration;
    _hydrateFuture = _hydrate(gen);
    ref.onDispose(() {
      for (final h in _activeHandles.values) {
        h.pause();
      }
      _activeHandles.clear();
    });
    return const [];
  }

  Future<void> _hydrate(int expectedGen) async {
    final loaded = await _loadTasksFromDisk();
    if (!ref.mounted || _mutationGeneration != expectedGen) return;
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
      ref.read(offlineWebStoreProvider).downloadsDirectory();

  Future<File?> _stateFile() =>
      ref.read(offlineWebStoreProvider).stateFile('web_downloads_state.json');

  Future<List<WebDownloadTask>> _loadTasksFromDisk() async {
    try {
      final f = await _stateFile();
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => WebDownloadTask.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveTasksToDisk(int expectedGen) async {
    final snapshot = state;
    try {
      final f = await _stateFile();
      if (f == null || !ref.mounted || _mutationGeneration != expectedGen) {
        return;
      }
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          snapshot.map((t) => t.toJson()).toList(growable: false),
        ),
        flush: true,
      );
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  static String _sanitizeSegment(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty
        ? 'video'
        : cleaned.substring(0, cleaned.length.clamp(0, 40));
  }

  static String _extensionFor(WebMediaKind kind, String url) {
    final lower = '${kind.defaultExt} $url'.toLowerCase();
    if (lower.contains('webm')) return 'webm';
    if (lower.contains('mkv')) return 'mkv';
    if (lower.contains('m3u8') || kind == WebMediaKind.hls) return 'ts';
    return 'mp4';
  }

  /// Enqueues a sniffed [WebDetectedMedia] into general Offline Web Downloads.
  Future<WebDownloadTask> enqueueSniffedMedia({
    required WebDetectedMedia media,
    required Map<String, String> headers,
    bool allowLan = false,
  }) async {
    await _ensureHydrated();
    final validatedUri = WebSsrfGuard.parseAndValidate(
      media.url,
      allowLan: allowLan,
    );

    final dir = await _downloadsDir();
    if (dir == null) {
      throw const WebRequestFailure(
        code: WebFailureCode.network,
        message: 'Offline web download storage is unavailable.',
      );
    }
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final ext = _extensionFor(media.kind, media.url);
    final label = '${media.kind.badge}_${media.qualityLabel}';
    final taskId =
        'web_${_sanitizeSegment(media.title)}_${media.url.hashCode.abs().toRadixString(36)}';
    final finalPath = '${dir.path}${Platform.pathSeparator}$taskId.$ext';
    final partPath = '$finalPath.part';
    final now = DateTime.now().millisecondsSinceEpoch;

    final existing = state.where((t) => t.id == taskId).firstOrNull;
    if (existing != null && existing.isCompleteFileReady) {
      return existing;
    }

    final task = WebDownloadTask(
      id: taskId,
      title: media.title,
      pageUrl: media.pageUrl,
      streamLabel: label,
      streamUrl: validatedUri.toString(),
      localPath: finalPath,
      partPath: partPath,
      posterUrl: media.posterUrl,
      format: ext,
      headers: Map.unmodifiable(headers),
      allowLan: allowLan,
      totalBytes: media.effectiveSizeBytes ?? 0,
      status: WebDownloadStatus.queued,
      createdAtMs: existing?.createdAtMs ?? now,
      updatedAtMs: now,
    );

    final gen = ++_mutationGeneration;
    state = [task, ...state.where((t) => t.id != taskId)];
    await _saveTasksToDisk(gen);
    unawaited(_runTask(task));
    return task;
  }

  /// Waits for an active download task to settle (useful in tests).
  Future<void> waitForTask(String taskId) async {
    final comp = _activeCompletions[taskId];
    if (comp != null) await comp.future;
  }

  Future<void> _runTask(WebDownloadTask initial) async {
    if (_activeHandles.containsKey(initial.id)) return;
    final runEpoch = _resetEpoch;
    final handle = WebDownloadCancelHandle();
    final completer = Completer<void>();
    _activeHandles[initial.id] = handle;
    _activeCompletions[initial.id] = completer;

    _updateTask(
      initial.id,
      (t) => t.copyWith(
        status: WebDownloadStatus.downloading,
        clearError: true,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );

    final partFile = File(initial.partPath);
    final finalFile = File(initial.localPath);
    var lastPersistMs = 0;

    try {
      final uri = WebSsrfGuard.parseAndValidate(
        initial.streamUrl,
        allowLan: initial.allowLan,
      );
      if (!partFile.parent.existsSync()) {
        partFile.parent.createSync(recursive: true);
      }

      final transport = ref.read(webDownloadTransportProvider);
      await transport(
        uri: uri,
        partFile: partFile,
        headers: initial.headers,
        allowLan: initial.allowLan,
        cancelHandle: handle,
        onProgress: (received, total) {
          if (!ref.mounted || handle.isStopped || _resetEpoch != runEpoch) {
            return;
          }
          final now = DateTime.now().millisecondsSinceEpoch;
          _updateTask(
            initial.id,
            (t) => t.copyWith(
              bytesReceived: received,
              totalBytes: total > 0 ? total : t.totalBytes,
              status: WebDownloadStatus.downloading,
              updatedAtMs: now,
            ),
          );
          if (now - lastPersistMs > 1000) {
            lastPersistMs = now;
            final gen = ++_mutationGeneration;
            unawaited(_saveTasksToDisk(gen));
          }
        },
      );

      if (!ref.mounted || _resetEpoch != runEpoch) return;
      if (handle.isCancelled) {
        _safeDelete(partFile);
        final gen = ++_mutationGeneration;
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            status: WebDownloadStatus.cancelled,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _saveTasksToDisk(gen);
        return;
      }
      if (handle.isPaused) {
        final partialLen = partFile.existsSync() ? partFile.lengthSync() : 0;
        final gen = ++_mutationGeneration;
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            bytesReceived: partialLen,
            status: WebDownloadStatus.paused,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _saveTasksToDisk(gen);
        return;
      }

      if (!partFile.existsSync()) {
        throw const WebRequestFailure(
          code: WebFailureCode.network,
          message: 'Download finished without creating partial file.',
        );
      }

      if (finalFile.existsSync()) _safeDelete(finalFile);
      partFile.renameSync(finalFile.path);
      final finalSize = finalFile.lengthSync();
      final gen = ++_mutationGeneration;
      _updateTask(
        initial.id,
        (t) => t.copyWith(
          bytesReceived: finalSize,
          totalBytes: finalSize,
          status: WebDownloadStatus.completed,
          clearError: true,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _saveTasksToDisk(gen);
    } catch (e) {
      if (!ref.mounted || _resetEpoch != runEpoch) return;
      final gen = ++_mutationGeneration;
      if (handle.isCancelled) {
        _safeDelete(partFile);
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            status: WebDownloadStatus.cancelled,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      } else if (handle.isPaused) {
        final partialLen = partFile.existsSync() ? partFile.lengthSync() : 0;
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            bytesReceived: partialLen,
            status: WebDownloadStatus.paused,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      } else {
        final failure = classifyWebException(e);
        _updateTask(
          initial.id,
          (t) => t.copyWith(
            status: WebDownloadStatus.failed,
            errorMessage: failure.message,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
      await _saveTasksToDisk(gen);
    } finally {
      if (_activeHandles[initial.id] == handle) {
        _activeHandles.remove(initial.id);
      }
      if (_activeCompletions[initial.id] == completer) {
        _activeCompletions.remove(initial.id);
      }
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<void> pauseDownload(String taskId) async {
    await _ensureHydrated();
    final handle = _activeHandles[taskId];
    if (handle != null) {
      handle.pause();
    } else {
      final gen = ++_mutationGeneration;
      _updateTask(
        taskId,
        (t) => t.copyWith(
          status: WebDownloadStatus.paused,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _saveTasksToDisk(gen);
    }
  }

  Future<void> resumeDownload(String taskId) async {
    await _ensureHydrated();
    final pending = _activeCompletions[taskId]?.future;
    if (pending != null) {
      await pending.catchError((_) {});
    }
    if (!ref.mounted) return;
    final task = state.where((t) => t.id == taskId).firstOrNull;
    if (task == null || task.status == WebDownloadStatus.completed) return;
    unawaited(_runTask(task));
  }

  Future<void> cancelDownload(String taskId) async {
    await _ensureHydrated();
    final handle = _activeHandles[taskId];
    final pending = _activeCompletions[taskId]?.future;
    if (handle != null) handle.cancel();
    if (pending != null) {
      await pending.catchError((_) {});
    }
    if (!ref.mounted) return;
    final task = state.where((t) => t.id == taskId).firstOrNull;
    if (task != null) {
      _safeDelete(File(task.partPath));
      final gen = ++_mutationGeneration;
      _updateTask(
        taskId,
        (t) => t.copyWith(
          status: WebDownloadStatus.cancelled,
          bytesReceived: 0,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await _saveTasksToDisk(gen);
    }
  }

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
    final gen = ++_mutationGeneration;
    state = state.where((t) => t.id != taskId).toList(growable: false);
    await _saveTasksToDisk(gen);
  }

  Future<void> clearAllDownloads({bool skipDisk = false}) async {
    ++_mutationGeneration;
    _resetEpoch++;
    if (!skipDisk) {
      await _ensureHydrated();
    }
    final handles = List<WebDownloadCancelHandle>.from(_activeHandles.values);
    final pending = [for (final c in _activeCompletions.values) c.future];
    for (final h in handles) {
      h.cancel();
    }
    if (pending.isNotEmpty) {
      await Future.wait(pending).catchError((_) => const <void>[]);
    }
    _activeHandles.clear();
    _activeCompletions.clear();
    if (!ref.mounted) return;
    ++_mutationGeneration;
    if (!skipDisk) {
      for (final t in state) {
        _safeDelete(File(t.partPath));
        _safeDelete(File(t.localPath));
      }
    }
    state = const [];
    if (!skipDisk) {
      try {
        final dir = await _downloadsDir();
        if (dir != null && dir.existsSync()) dir.deleteSync(recursive: true);
        final sf = await _stateFile();
        if (sf != null && sf.existsSync()) sf.deleteSync();
      } catch (_) {}
    }
  }

  /// Builds a non-NSFW local [FiraPlaybackTarget] (`itemUid: 'webdl:<id>'`).
  static FiraPlaybackTarget buildOfflinePlaybackTarget(WebDownloadTask task) {
    final f = File(task.localPath);
    final sizeBytes = f.existsSync() ? f.lengthSync() : task.totalBytes;
    return FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'webdl:${task.id}',
      title: task.title,
      subtitle: '${task.streamLabel} · Offline',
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
    WebDownloadTask Function(WebDownloadTask current) transform,
  ) {
    if (!ref.mounted) return;
    state = [for (final t in state) t.id == taskId ? transform(t) : t];
  }

  static void _safeDelete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}

final offlineWebDownloadManagerProvider =
    NotifierProvider<OfflineWebDownloadManager, List<WebDownloadTask>>(
      OfflineWebDownloadManager.new,
    );
