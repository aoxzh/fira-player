// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Supported lowercase video file extensions accepted by desktop drag-and-drop.
const Set<String> kFiraVideoExtensions = <String>{
  '.mkv',
  '.mp4',
  '.mov',
  '.avi',
  '.webm',
  '.ts',
  '.m2ts',
  '.flv',
  '.wmv',
  '.m4v',
  '.mpg',
  '.mpeg',
  '.rmvb',
  '.iso',
};

/// Classified result of a desktop file/folder drop event.
@immutable
class FiraDroppedPayload {
  const FiraDroppedPayload({
    required this.videoFiles,
    required this.directories,
  });

  /// Video files matching [kFiraVideoExtensions].
  final List<String> videoFiles;

  /// Existing local directories dropped onto the window.
  final List<String> directories;

  bool get isEmpty => videoFiles.isEmpty && directories.isEmpty;

  bool get isNotEmpty => !isEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FiraDroppedPayload &&
        listEquals(other.videoFiles, videoFiles) &&
        listEquals(other.directories, directories);
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(videoFiles), Object.hashAll(directories));

  @override
  String toString() =>
      'FiraDroppedPayload(videoFiles: $videoFiles, directories: $directories)';
}

/// Returns whether [path] ends with a supported video file extension.
bool isSupportedVideoPath(String path) {
  final normalized = path.trim();
  if (normalized.isEmpty) return false;
  final sep = normalized.lastIndexOf(RegExp(r'[/\\]'));
  final dot = normalized.lastIndexOf('.');
  if (dot <= sep || dot < 0 || dot == normalized.length - 1) {
    return false;
  }
  final ext = normalized.substring(dot).toLowerCase();
  return kFiraVideoExtensions.contains(ext);
}

/// Pure helper that classifies dropped filesystem paths into video files and
/// directories.
///
/// Pass a custom [isDirectory] predicate in unit tests to avoid touching the
/// host filesystem; by default it checks `Directory(path).existsSync()`.
FiraDroppedPayload classifyDroppedPaths(
  List<String> paths, {
  bool Function(String path)? isDirectory,
}) {
  final dirCheck = isDirectory ?? (String p) => Directory(p).existsSync();
  final videoFiles = <String>[];
  final directories = <String>[];
  final seen = <String>{};

  for (final raw in paths) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !seen.add(trimmed)) {
      continue;
    }
    if (dirCheck(trimmed)) {
      directories.add(trimmed);
    } else if (isSupportedVideoPath(trimmed)) {
      videoFiles.add(trimmed);
    }
  }

  return FiraDroppedPayload(
    videoFiles: List<String>.unmodifiable(videoFiles),
    directories: List<String>.unmodifiable(directories),
  );
}

/// Desktop drag-and-drop listener bridging native `WM_DROPFILES` events over
/// `MethodChannel('dev.fira.player/file_drop')`.
class FileDropListener {
  FileDropListener._({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _controller = StreamController<FiraDroppedPayload>.broadcast(
      onListen: _attachIfSupported,
      onCancel: _detachIfIdle,
    );
  }

  /// MethodChannel name shared with the native desktop runner.
  static const String channelName = 'dev.fira.player/file_drop';

  /// Method invoked by the native runner with a `List<String>` of UTF-8 paths.
  static const String onFilesDroppedMethod = 'onFilesDropped';

  /// Global singleton instance.
  static final FileDropListener instance = FileDropListener._();

  /// Test-only constructor allowing a custom [MethodChannel].
  @visibleForTesting
  factory FileDropListener.forTesting(MethodChannel channel) =>
      FileDropListener._(channel: channel);

  final MethodChannel _channel;
  late final StreamController<FiraDroppedPayload> _controller;
  bool _attached = false;
  bool _explicitlyStarted = false;

  static bool get _isDesktopHost =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  /// Broadcast stream emitting non-empty [FiraDroppedPayload] events.
  Stream<FiraDroppedPayload> get stream => _controller.stream;

  /// Explicitly attaches the platform [MethodChannel] handler on desktop hosts.
  void start() {
    _explicitlyStarted = true;
    _attachIfSupported();
  }

  /// Detaches the platform [MethodChannel] handler if no listeners remain.
  void stop() {
    _explicitlyStarted = false;
    _detachIfIdle();
  }

  /// Convenience helper to subscribe a callback to dropped payloads.
  StreamSubscription<FiraDroppedPayload> listen(
    void Function(FiraDroppedPayload payload) onDrop, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return stream.listen(
      onDrop,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  void _attachIfSupported() {
    if (_attached || !_isDesktopHost) return;
    _channel.setMethodCallHandler(handleMethodCall);
    _attached = true;
  }

  void _detachIfIdle() {
    if (!_attached || _explicitlyStarted || _controller.hasListener) return;
    _channel.setMethodCallHandler(null);
    _attached = false;
  }

  /// Handles incoming calls from the native runner.
  @visibleForTesting
  Future<void> handleMethodCall(MethodCall call) async {
    if (call.method != onFilesDroppedMethod) return;
    final raw = call.arguments;
    if (raw is! List) return;
    final paths = raw.whereType<String>().toList(growable: false);
    if (paths.isEmpty) return;

    final payload = classifyDroppedPaths(paths);
    if (payload.isNotEmpty && !_controller.isClosed) {
      _controller.add(payload);
    }
  }

  /// Detaches the channel handler and closes the stream controller.
  Future<void> dispose() async {
    _explicitlyStarted = false;
    if (_attached) {
      _channel.setMethodCallHandler(null);
      _attached = false;
    }
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}
