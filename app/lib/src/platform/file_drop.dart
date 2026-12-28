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

/// Supported lowercase external subtitle file extensions accepted by drag-and-drop.
const Set<String> kFiraSubtitleExtensions = <String>{
  '.srt',
  '.ass',
  '.ssa',
  '.vtt',
  '.sup',
  '.sub',
  '.idx',
};

/// Supported lowercase local video playlist extensions (strictly video-oriented;
/// excludes `.cue` audio CD sheets).
const Set<String> kFiraPlaylistExtensions = <String>{
  '.m3u',
  '.m3u8',
  '.xspf',
  '.pls',
};

/// Supported network stream URI schemes accepted via CLI / Open-With / drop.
const Set<String> kFiraNetworkUriSchemes = <String>{
  'http',
  'https',
  'rtsp',
  'rtmp',
  'rtmps',
  'rtp',
  'udp',
};

/// Classified result of a desktop file/folder/subtitle/playlist drop or CLI Open-With event.
@immutable
class FiraDroppedPayload {
  const FiraDroppedPayload({
    required this.videoFiles,
    required this.directories,
    this.subtitleFiles = const <String>[],
    this.playlistFiles = const <String>[],
    this.networkUrls = const <String>[],
  });

  /// Video files matching [kFiraVideoExtensions].
  final List<String> videoFiles;

  /// Existing local directories dropped onto the window.
  final List<String> directories;

  /// External subtitle files matching [kFiraSubtitleExtensions].
  final List<String> subtitleFiles;

  /// Local video playlist files matching [kFiraPlaylistExtensions].
  final List<String> playlistFiles;

  /// Direct network stream URLs (`http(s)://`, `rtsp://`, `rtmp://`, etc.).
  final List<String> networkUrls;

  bool get isEmpty =>
      videoFiles.isEmpty &&
      directories.isEmpty &&
      subtitleFiles.isEmpty &&
      playlistFiles.isEmpty &&
      networkUrls.isEmpty;

  bool get isNotEmpty => !isEmpty;

  bool get hasSubtitles => subtitleFiles.isNotEmpty;

  bool get hasPlaylists => playlistFiles.isNotEmpty;

  bool get hasNetworkUrls => networkUrls.isNotEmpty;

  /// Whether the payload contains only external subtitle files (no videos,
  /// playlists, folders, or network URLs).
  bool get isSubtitleOnly =>
      subtitleFiles.isNotEmpty &&
      videoFiles.isEmpty &&
      directories.isEmpty &&
      playlistFiles.isEmpty &&
      networkUrls.isEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FiraDroppedPayload &&
        listEquals(other.videoFiles, videoFiles) &&
        listEquals(other.directories, directories) &&
        listEquals(other.subtitleFiles, subtitleFiles) &&
        listEquals(other.playlistFiles, playlistFiles) &&
        listEquals(other.networkUrls, networkUrls);
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAll(videoFiles),
    Object.hashAll(directories),
    Object.hashAll(subtitleFiles),
    Object.hashAll(playlistFiles),
    Object.hashAll(networkUrls),
  );

  @override
  String toString() =>
      'FiraDroppedPayload(videoFiles: $videoFiles, directories: $directories, '
      'subtitleFiles: $subtitleFiles, playlistFiles: $playlistFiles, '
      'networkUrls: $networkUrls)';
}

String? _extractLowercaseExtension(String path) {
  final normalized = path.trim();
  if (normalized.isEmpty) return null;
  final sep = normalized.lastIndexOf(RegExp(r'[/\\]'));
  final dot = normalized.lastIndexOf('.');
  if (dot <= sep || dot < 0 || dot == normalized.length - 1) {
    return null;
  }
  return normalized.substring(dot).toLowerCase();
}

/// Returns whether [path] ends with a supported video file extension.
bool isSupportedVideoPath(String path) {
  final ext = _extractLowercaseExtension(path);
  return ext != null && kFiraVideoExtensions.contains(ext);
}

/// Returns whether [path] ends with a supported subtitle file extension.
bool isSupportedSubtitlePath(String path) {
  final ext = _extractLowercaseExtension(path);
  return ext != null && kFiraSubtitleExtensions.contains(ext);
}

/// Returns whether [path] ends with a supported video playlist extension.
bool isSupportedPlaylistPath(String path) {
  final ext = _extractLowercaseExtension(path);
  return ext != null && kFiraPlaylistExtensions.contains(ext);
}

/// Returns whether [input] is an Android Storage Access Framework / MediaStore `content://` URI.
bool isSupportedContentUri(String input) {
  final trimmed = input.trim();
  if (trimmed.length <= 10) return false;
  return trimmed.substring(0, 10).toLowerCase() == 'content://';
}

/// Returns whether [input] is a supported direct network video URI.
bool isSupportedNetworkUri(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) return false;
  final scheme = uri.scheme.toLowerCase();
  if (!kFiraNetworkUriSchemes.contains(scheme)) return false;
  return uri.host.isNotEmpty;
}

/// Normalizes a dropped path or `file://` URI into a clean local path or URL.
String normalizeDroppedInput(String raw) {
  var trimmed = raw.trim();
  if (trimmed.length >= 2 &&
      ((trimmed.startsWith('"') && trimmed.endsWith('"')) ||
          (trimmed.startsWith("'") && trimmed.endsWith("'")))) {
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  if (trimmed.toLowerCase().startsWith('file://')) {
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.scheme.toLowerCase() == 'file') {
      // Reject non-local file:// hosts (e.g., file://evilhost/share/a.mkv).
      if (uri.host.isNotEmpty && uri.host.toLowerCase() != 'localhost') {
        return '';
      }
      try {
        var decoded = Uri.decodeComponent(uri.path);
        // Strip leading slash on Windows drive paths like `/C:/Videos/a.mkv`.
        if (decoded.length >= 3 &&
            decoded.startsWith('/') &&
            RegExp(r'^[A-Za-z]:').hasMatch(decoded.substring(1))) {
          decoded = decoded.substring(1);
        }
        return decoded;
      } catch (_) {
        return '';
      }
    }
  }
  return trimmed;
}

/// Pure helper that classifies dropped filesystem paths or CLI launch arguments
/// into videos, directories, external subtitles, local video playlists, and
/// direct network stream URLs.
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
  final subtitleFiles = <String>[];
  final playlistFiles = <String>[];
  final networkUrls = <String>[];
  final seen = <String>{};

  for (final raw in paths) {
    final normalized = normalizeDroppedInput(raw);
    if (normalized.isEmpty || !seen.add(normalized)) {
      continue;
    }
    if (isSupportedNetworkUri(normalized)) {
      // Exclude audio-only `.cue` URLs.
      final uri = Uri.tryParse(normalized);
      final ext = uri != null ? _extractLowercaseExtension(uri.path) : null;
      if (ext == '.cue') continue;
      networkUrls.add(normalized);
    } else if (isSupportedContentUri(normalized)) {
      // Android ACTION_VIEW content:// URIs may be extensionless MediaStore / SAF video URIs.
      final uri = Uri.tryParse(normalized);
      final ext = _extractLowercaseExtension(uri?.path ?? normalized);
      if (ext == '.cue') continue;
      if (ext != null && kFiraPlaylistExtensions.contains(ext)) {
        playlistFiles.add(normalized);
      } else if (ext != null && kFiraSubtitleExtensions.contains(ext)) {
        subtitleFiles.add(normalized);
      } else {
        videoFiles.add(normalized);
      }
    } else if (dirCheck(normalized)) {
      directories.add(normalized);
    } else if (isSupportedPlaylistPath(normalized)) {
      playlistFiles.add(normalized);
    } else if (isSupportedSubtitlePath(normalized)) {
      subtitleFiles.add(normalized);
    } else if (isSupportedVideoPath(normalized)) {
      videoFiles.add(normalized);
    }
  }

  return FiraDroppedPayload(
    videoFiles: List<String>.unmodifiable(videoFiles),
    directories: List<String>.unmodifiable(directories),
    subtitleFiles: List<String>.unmodifiable(subtitleFiles),
    playlistFiles: List<String>.unmodifiable(playlistFiles),
    networkUrls: List<String>.unmodifiable(networkUrls),
  );
}

/// Callback registered by an active video player to consume dropped subtitle
/// files directly (e.g. loading `.srt`/`.ass`/`.vtt` onto the playing video).
typedef FiraActivePlayerSubtitleHandler =
    FutureOr<bool> Function(List<String> subtitlePaths);

/// Canonical alias for [FileDropListener] used by `main.dart` and desktop Open-With wiring.
typedef FiraFileDropChannel = FileDropListener;

/// Cross-platform desktop drag-and-drop & CLI Open-With channel bridging native
/// Windows (`WM_DROPFILES`), macOS (`NSDraggingDestination`), and Linux (GTK
/// `drag-data-received`) events over `MethodChannel('dev.fira.player/file_drop')`.
class FileDropListener {
  FileDropListener._({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _controller = StreamController<FiraDroppedPayload>.broadcast(
      onListen: _attachIfSupported,
      onCancel: _detachIfIdle,
    );
    _subtitleController = StreamController<List<String>>.broadcast(
      onListen: _attachIfSupported,
      onCancel: _detachIfIdle,
    );
  }

  /// MethodChannel name shared with the native desktop runners.
  static const String channelName = 'dev.fira.player/file_drop';

  /// Method invoked by the native runner with a `List<String>` of UTF-8 paths.
  static const String onFilesDroppedMethod = 'onFilesDropped';

  /// Method invoked by Dart on Android to drain buffered `ACTION_VIEW` launch URIs.
  static const String getInitialFilesMethod = 'getInitialFiles';

  /// Global singleton instance.
  static final FileDropListener instance = FileDropListener._();

  /// Test-only constructor allowing a custom [MethodChannel].
  @visibleForTesting
  factory FileDropListener.forTesting(MethodChannel channel) =>
      FileDropListener._(channel: channel);

  final MethodChannel _channel;
  late final StreamController<FiraDroppedPayload> _controller;
  late final StreamController<List<String>> _subtitleController;
  FiraActivePlayerSubtitleHandler? _activePlayerSubtitleHandler;
  FiraDroppedPayload? _initialLaunchPayload;
  bool _attached = false;
  bool _explicitlyStarted = false;
  bool _nativeInitialFilesQueried = false;

  static bool get _isDesktopHost =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  static bool get _isAndroidHost =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get _isSupportedHost => _isDesktopHost || _isAndroidHost;

  /// Broadcast stream emitting non-empty [FiraDroppedPayload] events.
  Stream<FiraDroppedPayload> get stream => _controller.stream;

  /// Broadcast stream emitting dropped subtitle file path lists whenever an
  /// external subtitle file is dropped onto the app window.
  Stream<List<String>> get subtitleDropStream => _subtitleController.stream;

  /// Whether an active player has registered a subtitle drop handler.
  bool get hasActivePlayerSubtitleHandler =>
      _activePlayerSubtitleHandler != null;

  /// Unconsumed CLI / desktop Open-With launch payload stored during `main(args)`.
  FiraDroppedPayload? get pendingInitialLaunchPayload => _initialLaunchPayload;

  /// Registers the currently active player's subtitle drop handler so dropping
  /// `.srt`/`.ass`/`.vtt`/`.sup`/`.sub`/`.idx` attaches subtitles immediately.
  void registerActivePlayerSubtitleHandler(
    FiraActivePlayerSubtitleHandler handler,
  ) {
    _activePlayerSubtitleHandler = handler;
    _attachIfSupported();
  }

  /// Unregisters the active player's subtitle drop handler on player dispose.
  void unregisterActivePlayerSubtitleHandler(
    FiraActivePlayerSubtitleHandler handler,
  ) {
    if (identical(_activePlayerSubtitleHandler, handler)) {
      _activePlayerSubtitleHandler = null;
      _detachIfIdle();
    }
  }

  /// Stores classified CLI launch arguments from `main(List<String> args)` so
  /// desktop "Open With" works out of the box when the UI shell subscribes.
  ///
  /// Command-line flags starting with `-` (e.g. `--profile`, `-v`) are ignored.
  FiraDroppedPayload? setInitialLaunchArgs(
    List<String> args, {
    bool Function(String path)? isDirectory,
  }) {
    final candidates = <String>[];
    for (final arg in args) {
      final trimmed = arg.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) continue;
      candidates.add(trimmed);
    }
    if (candidates.isEmpty) {
      _initialLaunchPayload = null;
      return null;
    }
    final payload = classifyDroppedPaths(candidates, isDirectory: isDirectory);
    if (payload.isEmpty) {
      _initialLaunchPayload = null;
      return null;
    }
    _initialLaunchPayload = payload;
    return payload;
  }

  /// Consumes and clears any buffered initial CLI / Open-With launch payload.
  FiraDroppedPayload? consumeInitialLaunchPayload() {
    final pending = _initialLaunchPayload;
    _initialLaunchPayload = null;
    return pending;
  }

  /// Clears any buffered initial launch payload without delivering it.
  @visibleForTesting
  void clearInitialLaunchPayload() {
    _initialLaunchPayload = null;
  }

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
  ///
  /// When [deliverInitialPayload] is `true` (default) and CLI Open-With launch
  /// arguments were buffered in `main(args)`, they are delivered on the next
  /// microtask once subscribed.
  StreamSubscription<FiraDroppedPayload> listen(
    void Function(FiraDroppedPayload payload) onDrop, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
    bool deliverInitialPayload = true,
  }) {
    final sub = stream.listen(
      onDrop,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
    if (deliverInitialPayload && _initialLaunchPayload != null) {
      final pending = consumeInitialLaunchPayload();
      if (pending != null && pending.isNotEmpty) {
        scheduleMicrotask(() {
          if (!_controller.isClosed) {
            unawaited(_dispatchPayload(pending));
          }
        });
      }
    }
    return sub;
  }

  void _attachIfSupported() {
    if (_attached || !_isSupportedHost) return;
    _channel.setMethodCallHandler(handleMethodCall);
    _attached = true;
    if (_isAndroidHost && !_nativeInitialFilesQueried) {
      _nativeInitialFilesQueried = true;
      unawaited(fetchInitialFilesFromNative());
    }
  }

  /// Queries the native runner (Android `MainActivity`) for any `ACTION_VIEW`
  /// file/content URIs buffered before Flutter attached its method channel.
  @visibleForTesting
  Future<FiraDroppedPayload?> fetchInitialFilesFromNative() async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(getInitialFilesMethod);
      if (raw is! List) return null;
      final paths = raw.whereType<String>().toList(growable: false);
      if (paths.isEmpty) return null;
      final payload = classifyDroppedPaths(paths);
      if (payload.isEmpty) return null;
      if (_controller.hasListener ||
          _subtitleController.hasListener ||
          _activePlayerSubtitleHandler != null) {
        await _dispatchPayload(payload);
      } else {
        _initialLaunchPayload = _initialLaunchPayload == null
            ? payload
            : FiraDroppedPayload(
                videoFiles: <String>[
                  ..._initialLaunchPayload!.videoFiles,
                  ...payload.videoFiles,
                ],
                directories: <String>[
                  ..._initialLaunchPayload!.directories,
                  ...payload.directories,
                ],
                subtitleFiles: <String>[
                  ..._initialLaunchPayload!.subtitleFiles,
                  ...payload.subtitleFiles,
                ],
                playlistFiles: <String>[
                  ..._initialLaunchPayload!.playlistFiles,
                  ...payload.playlistFiles,
                ],
                networkUrls: <String>[
                  ..._initialLaunchPayload!.networkUrls,
                  ...payload.networkUrls,
                ],
              );
      }
      return payload;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  void _detachIfIdle() {
    if (!_attached ||
        _explicitlyStarted ||
        _controller.hasListener ||
        _subtitleController.hasListener ||
        _activePlayerSubtitleHandler != null) {
      return;
    }
    _channel.setMethodCallHandler(null);
    _attached = false;
  }

  Future<void> _dispatchPayload(FiraDroppedPayload payload) async {
    if (payload.isEmpty) return;
    var subtitleHandledByActivePlayer = false;
    if (payload.hasSubtitles) {
      if (!_subtitleController.isClosed) {
        _subtitleController.add(payload.subtitleFiles);
      }
      final handler = _activePlayerSubtitleHandler;
      if (handler != null) {
        try {
          subtitleHandledByActivePlayer = await handler(payload.subtitleFiles);
        } catch (_) {
          subtitleHandledByActivePlayer = false;
        }
      }
    }
    if (subtitleHandledByActivePlayer && payload.isSubtitleOnly) {
      return;
    }
    if (!_controller.isClosed) {
      _controller.add(payload);
    }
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
    await _dispatchPayload(payload);
  }

  /// Detaches the channel handler and closes the stream controllers.
  Future<void> dispose() async {
    _explicitlyStarted = false;
    _activePlayerSubtitleHandler = null;
    _initialLaunchPayload = null;
    if (_attached) {
      _channel.setMethodCallHandler(null);
      _attached = false;
    }
    if (!_controller.isClosed) {
      await _controller.close();
    }
    if (!_subtitleController.isClosed) {
      await _subtitleController.close();
    }
  }
}
