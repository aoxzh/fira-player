// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Transport & system audio actions forwarded from Android `MediaSession` /
/// `FiraMediaPlaybackService` and Windows SMTC over `dev.fira.player/media_session`.
enum FiraMediaSessionActionType {
  play,
  pause,
  togglePlayPause,
  seekTo,
  seekRelative,
  next,
  previous,
  stop,
  audioBecomingNoisy,
  duckVolume,
  restoreVolume,
}

/// Immutable media session control event emitted by [FiraMediaSessionBridge.actions].
@immutable
class FiraMediaSessionAction {
  const FiraMediaSessionAction({
    required this.type,
    this.position,
    this.offset,
    this.volumeFactor,
  });

  const FiraMediaSessionAction.play() : this(type: FiraMediaSessionActionType.play);

  const FiraMediaSessionAction.pause() : this(type: FiraMediaSessionActionType.pause);

  const FiraMediaSessionAction.togglePlayPause()
      : this(type: FiraMediaSessionActionType.togglePlayPause);

  const FiraMediaSessionAction.seekTo(Duration position)
      : this(type: FiraMediaSessionActionType.seekTo, position: position);

  const FiraMediaSessionAction.seekRelative(Duration offset)
      : this(type: FiraMediaSessionActionType.seekRelative, offset: offset);

  const FiraMediaSessionAction.next() : this(type: FiraMediaSessionActionType.next);

  const FiraMediaSessionAction.previous()
      : this(type: FiraMediaSessionActionType.previous);

  const FiraMediaSessionAction.stop() : this(type: FiraMediaSessionActionType.stop);

  const FiraMediaSessionAction.audioBecomingNoisy()
      : this(type: FiraMediaSessionActionType.audioBecomingNoisy);

  const FiraMediaSessionAction.duckVolume({double factor = 0.25})
      : this(
          type: FiraMediaSessionActionType.duckVolume,
          volumeFactor: factor,
        );

  const FiraMediaSessionAction.restoreVolume()
      : this(
          type: FiraMediaSessionActionType.restoreVolume,
          volumeFactor: 1.0,
        );

  /// Action category.
  final FiraMediaSessionActionType type;

  /// Absolute seek target when [type] is [FiraMediaSessionActionType.seekTo].
  final Duration? position;

  /// Relative seek delta when [type] is [FiraMediaSessionActionType.seekRelative]
  /// (e.g. `-10s` for rewind, `+10s` for fast-forward).
  final Duration? offset;

  /// Relative audio gain hint (`0.0..1.0`) when [type] is
  /// [FiraMediaSessionActionType.duckVolume] or
  /// [FiraMediaSessionActionType.restoreVolume].
  final double? volumeFactor;

  /// Decodes a native `onMediaAction` payload (`Map` or legacy `String`).
  static FiraMediaSessionAction? fromPlatformPayload(Object? raw) {
    if (raw is String) {
      return _fromTypeAndFields(raw, const {});
    }
    if (raw is Map) {
      final typeStr = raw['type']?.toString();
      if (typeStr == null || typeStr.isEmpty) return null;
      return _fromTypeAndFields(typeStr, raw);
    }
    return null;
  }

  /// Decodes a taskbar toolbar or global hotkey snake_case/camelCase action
  /// string into a [FiraMediaSessionAction].
  static FiraMediaSessionAction? fromLocalActionName(
    String action, {
    bool muteCurrentlyActive = false,
  }) {
    switch (action.trim()) {
      case 'play_pause':
        return const FiraMediaSessionAction.togglePlayPause();
      case 'seek_forward':
        return const FiraMediaSessionAction.seekRelative(Duration(seconds: 10));
      case 'seek_backward':
        return const FiraMediaSessionAction.seekRelative(
          Duration(seconds: -10),
        );
      case 'next_episode':
        return const FiraMediaSessionAction.next();
      case 'toggle_mute':
        return muteCurrentlyActive
            ? const FiraMediaSessionAction.restoreVolume()
            : const FiraMediaSessionAction.duckVolume(factor: 0.0);
      default:
        return fromPlatformPayload(action);
    }
  }

  static FiraMediaSessionAction? _fromTypeAndFields(
    String typeStr,
    Map<Object?, Object?> fields,
  ) {
    switch (typeStr) {
      case 'play':
        return const FiraMediaSessionAction.play();
      case 'pause':
        return const FiraMediaSessionAction.pause();
      case 'togglePlayPause':
        return const FiraMediaSessionAction.togglePlayPause();
      case 'seekTo':
        final rawPos = fields['positionMs'];
        final posMs = rawPos is num ? rawPos.toInt() : 0;
        return FiraMediaSessionAction.seekTo(
          Duration(milliseconds: posMs < 0 ? 0 : posMs),
        );
      case 'seekRelative':
        final rawOffset = fields['offsetMs'];
        final offsetMs = rawOffset is num ? rawOffset.toInt() : 0;
        return FiraMediaSessionAction.seekRelative(
          Duration(milliseconds: offsetMs),
        );
      case 'next':
        return const FiraMediaSessionAction.next();
      case 'previous':
        return const FiraMediaSessionAction.previous();
      case 'stop':
        return const FiraMediaSessionAction.stop();
      case 'audioBecomingNoisy':
        return const FiraMediaSessionAction.audioBecomingNoisy();
      case 'duckVolume':
        final rawFactor = fields['volumeFactor'];
        final factor = rawFactor is num
            ? rawFactor.toDouble().clamp(0.0, 1.0)
            : 0.25;
        return FiraMediaSessionAction.duckVolume(factor: factor);
      case 'restoreVolume':
        return const FiraMediaSessionAction.restoreVolume();
      default:
        return null;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FiraMediaSessionAction &&
        other.type == type &&
        other.position == position &&
        other.offset == offset &&
        other.volumeFactor == volumeFactor;
  }

  @override
  int get hashCode => Object.hash(type, position, offset, volumeFactor);

  @override
  String toString() =>
      'FiraMediaSessionAction(type: $type, position: $position, offset: $offset, volumeFactor: $volumeFactor)';
}

/// Unified platform bridge for Android `MediaSession` foreground playback
/// service (background audio + lock-screen/Bluetooth controls + audio focus)
/// and Windows System Media Transport Controls (SMTC).
///
/// Communicates over `MethodChannel('dev.fira.player/media_session')`.
/// Gracefully no-ops on unsupported platforms and in headless tests.
class FiraMediaSessionBridge {
  FiraMediaSessionBridge._([
    MethodChannel? channel,
    this._isSupportedOverride,
  ]) : _channel = channel ?? defaultChannel {
    _controller = StreamController<FiraMediaSessionAction>.broadcast(
      onListen: _ensureAttached,
    );
  }

  /// MethodChannel shared between Dart, Android (`MainActivity.kt`), and
  /// Windows (`flutter_window.cpp`).
  static const String channelName = 'dev.fira.player/media_session';

  /// Default production MethodChannel.
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  /// Native -> Dart callback method name.
  static const String onMediaActionMethod = 'onMediaAction';

  /// Placeholder title sent to OS media sessions when metadata is redacted for
  /// sensitive (NSFW / Vault) playback so zero real title/artwork leaks.
  static const String redactedTitle = 'Private Playback';

  /// Global singleton instance for production code.
  static final FiraMediaSessionBridge instance = FiraMediaSessionBridge._();

  /// Creates an isolated bridge bound to a custom [MethodChannel] for unit tests.
  @visibleForTesting
  factory FiraMediaSessionBridge.forTesting({
    required MethodChannel channel,
    bool isSupportedOverride = true,
  }) {
    return FiraMediaSessionBridge._(channel, isSupportedOverride);
  }

  final MethodChannel _channel;
  final bool? _isSupportedOverride;
  late final StreamController<FiraMediaSessionAction> _controller;

  bool _attached = false;
  bool _disposed = false;
  bool _sessionActive = false;
  bool _redactActiveSession = false;
  bool _mutedByLocalToggle = false;

  /// Reactive playing state mirrored from active `startSession` /
  /// `updatePlaybackState` / `stopSession` calls (consumed by Windows taskbar
  /// thumbnail toolbar without editing `video_player_page.dart`).
  final ValueNotifier<bool> isPlayingVN = ValueNotifier<bool>(false);

  /// Whether the current host platform implements `dev.fira.player/media_session`.
  bool get isSupported =>
      _isSupportedOverride ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.windows));

  /// Whether a native media session has been started and not yet stopped.
  bool get isSessionActive => _sessionActive;

  /// Broadcast stream of transport/system actions received from native controls.
  Stream<FiraMediaSessionAction> get actions => _controller.stream;

  /// Explicitly attaches the native -> Dart callback handler if supported.
  void attach() {
    _ensureAttached();
  }

  /// Starts (or replaces) the native media session and foreground notification /
  /// Windows SMTC flyout card.
  Future<bool> startSession({
    required String title,
    String? subtitle,
    Duration duration = Duration.zero,
    String? artworkPath,
    bool backgroundAudioEnabled = true,
    bool isPlaying = true,
    Duration position = Duration.zero,
    double speed = 1.0,
    bool canSkipNext = false,
    bool canSkipPrev = false,
    bool isSensitive = false,
    bool redactMetadata = false,
  }) async {
    if (_disposed || !isSupported) return false;
    _ensureAttached();

    final shouldRedact = isSensitive || redactMetadata;
    _redactActiveSession = shouldRedact;
    final cleanTitle = shouldRedact
        ? redactedTitle
        : (title.trim().isEmpty ? 'Fira Player' : title.trim());
    final cleanSubtitle = shouldRedact ? '' : (subtitle?.trim() ?? '');
    final safeArtwork = shouldRedact ? null : artworkPath?.trim();
    final safeDurationMs = duration.inMilliseconds < 0 ? 0 : duration.inMilliseconds;
    final safePositionMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final safeSpeed = (speed.isFinite && speed > 0) ? speed : 1.0;

    final args = <String, Object?>{
      'title': cleanTitle,
      'subtitle': cleanSubtitle,
      'durationMs': safeDurationMs,
      'artworkPath': safeArtwork,
      'backgroundAudioEnabled': backgroundAudioEnabled,
      'isPlaying': isPlaying,
      'positionMs': safePositionMs,
      'speed': safeSpeed,
      'canSkipNext': canSkipNext,
      'canSkipPrev': canSkipPrev,
    };

    try {
      isPlayingVN.value = isPlaying;
      final ok = await _channel.invokeMethod<bool>('startSession', args);
      _sessionActive = ok == true;
      return _sessionActive;
    } on MissingPluginException {
      _sessionActive = false;
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Updates the active session's playback state, timeline position, speed,
  /// skip capabilities, and optional metadata fields.
  Future<bool> updatePlaybackState({
    required bool isPlaying,
    required Duration position,
    double speed = 1.0,
    bool canSkipNext = false,
    bool canSkipPrev = false,
    Duration? duration,
    String? title,
    String? subtitle,
    String? artworkPath,
    bool? backgroundAudioEnabled,
    bool isSensitive = false,
    bool redactMetadata = false,
  }) async {
    if (_disposed || !isSupported) return false;
    _ensureAttached();

    final shouldRedact = isSensitive || redactMetadata || _redactActiveSession;
    if (isSensitive || redactMetadata) {
      _redactActiveSession = true;
    }
    final safePositionMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final safeSpeed = (speed.isFinite && speed > 0) ? speed : 1.0;

    final args = <String, Object?>{
      'isPlaying': isPlaying,
      'positionMs': safePositionMs,
      'speed': safeSpeed,
      'canSkipNext': canSkipNext,
      'canSkipPrev': canSkipPrev,
      if (duration != null)
        'durationMs': duration.inMilliseconds < 0 ? 0 : duration.inMilliseconds,
      if (shouldRedact) 'title': redactedTitle else if (title != null) 'title': title.trim(),
      if (shouldRedact) 'subtitle': '' else if (subtitle != null) 'subtitle': subtitle.trim(),
      if (!shouldRedact && artworkPath != null) 'artworkPath': artworkPath.trim(),
      'backgroundAudioEnabled': ?backgroundAudioEnabled,
    };

    try {
      isPlayingVN.value = isPlaying;
      final ok = await _channel.invokeMethod<bool>('updatePlaybackState', args);
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Toggles whether leaving the app keeps background audio playing on Android.
  Future<bool> setBackgroundAudioEnabled(bool enabled) async {
    if (_disposed || !isSupported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setBackgroundAudioEnabled',
        <String, Object>{'enabled': enabled},
      );
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Stops the active media session, removes foreground notification / SMTC
  /// flyout, and abandons audio focus cleanly.
  Future<bool> stopSession() async {
    _sessionActive = false;
    _redactActiveSession = false;
    _mutedByLocalToggle = false;
    if (!_disposed) {
      isPlayingVN.value = false;
    }
    if (_disposed || !isSupported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('stopSession');
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Dispatches a local taskbar toolbar or global hotkey [action] string to
  /// active [actions] subscribers without touching `video_player_page.dart`.
  bool dispatchLocalAction(String action) {
    if (_disposed || _controller.isClosed) return false;
    final trimmed = action.trim();
    final parsed = FiraMediaSessionAction.fromLocalActionName(
      trimmed,
      muteCurrentlyActive: _mutedByLocalToggle,
    );
    if (parsed == null) return false;
    if (trimmed == 'toggle_mute') {
      _mutedByLocalToggle = !_mutedByLocalToggle;
    }
    _controller.add(parsed);
    return true;
  }

  void _ensureAttached() {
    if (_disposed || _attached || !isSupported) return;
    _channel.setMethodCallHandler(handleMethodCall);
    _attached = true;
  }

  /// Handles incoming method calls from native Android/Windows hosts.
  @visibleForTesting
  Future<void> handleMethodCall(MethodCall call) async {
    if (_disposed || call.method != onMediaActionMethod) return;
    final action = FiraMediaSessionAction.fromPlatformPayload(call.arguments);
    if (action != null && !_controller.isClosed) {
      _controller.add(action);
    }
  }

  /// Detaches the channel handler and closes the stream controller.
  /// Intended for test instances; avoid disposing [instance] in production.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sessionActive = false;
    _mutedByLocalToggle = false;
    isPlayingVN.value = false;
    if (_attached) {
      _channel.setMethodCallHandler(null);
      _attached = false;
    }
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
    isPlayingVN.dispose();
  }
}
