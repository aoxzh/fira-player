// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Desktop Platform Parity bridge (`dev.fira.player/desktop_platform`):
// - Windows, macOS & Linux (X11 XRandR) Auto Frame-Rate (AFR) display refresh matching + restore
// - macOS MPNowPlayingInfoCenter & Linux MPRIS2 D-Bus media controls
// - Windows, macOS & Linux aspect-locked frameless Desktop PiP mini-window
// - macOS IOKit & Linux D-Bus ScreenSaver/SessionManager playback keep-screen-on wakelock

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/media_session_bridge.dart';
import '../../theme/theme.dart';
import 'player_platform_session.dart';

const double _kMinDesktopFps = 10.0;
const double _kMaxDesktopFps = 240.0;
const double _kMinDesktopHz = 15.0;
const double _kMaxDesktopHz = 480.0;
const int _kMaxDesktopMultiple = 8;
const double _kDesktopMatchTolerance = 0.005;
const double _kDesktopPreciseTolerance = 0.0005;

/// Converts Windows integer-truncated NTSC refresh frequencies (23, 29, 47, 59,
/// 71, 119) into their true 1000/1001 nominal Hz values.
double normalizeDesktopDisplayHz(double rawHz, {bool win32Truncated = false}) {
  if (!win32Truncated) return rawHz;
  final rounded = rawHz.round();
  if ((rawHz - rounded).abs() < 0.001 &&
      (rounded == 23 ||
          rounded == 29 ||
          rounded == 47 ||
          rounded == 59 ||
          rounded == 71 ||
          rounded == 119)) {
    return (rounded + 1) * (1000.0 / 1001.0);
  }
  return rawHz;
}

/// Pure-Dart desktop refresh-rate matcher mirroring the Win32 and CoreGraphics
/// native mode selectors.
///
/// Matches exact or clean integer multiples (1×..8×):
/// - `23.976` -> `23.976` / `24` / `48` / `72` / `120` Hz (rejects `60` Hz)
/// - `25.0` -> `25` / `50` / `100` Hz
/// - `29.97` -> `59.94` / `60` / `120` Hz
double? pickBestDesktopRefreshRate(
  double videoFps,
  List<double> supportedHz, {
  bool win32Truncated = false,
}) {
  if (!videoFps.isFinite ||
      videoFps < _kMinDesktopFps ||
      videoFps > _kMaxDesktopFps ||
      supportedHz.isEmpty) {
    return null;
  }

  double? bestRaw;
  var bestPrecise = false;
  var bestMultiple = 1 << 30;
  var bestRelError = double.infinity;

  for (final raw in supportedHz) {
    if (!raw.isFinite || raw < _kMinDesktopHz || raw > _kMaxDesktopHz) {
      continue;
    }
    final hz = normalizeDesktopDisplayHz(raw, win32Truncated: win32Truncated);
    if (hz < videoFps * 0.99) continue;

    final multiple = (hz / videoFps).round();
    if (multiple < 1 || multiple > _kMaxDesktopMultiple) continue;

    final expected = multiple * videoFps;
    final relError = (hz - expected).abs() / expected;
    if (relError > _kDesktopMatchTolerance) continue;

    final isPrecise = relError <= _kDesktopPreciseTolerance;
    final better = bestRaw == null ||
        (isPrecise != bestPrecise
            ? isPrecise
            : (multiple != bestMultiple
                ? multiple < bestMultiple
                : relError < bestRelError));
    if (better) {
      bestRaw = raw;
      bestPrecise = isPrecise;
      bestMultiple = multiple;
      bestRelError = relError;
    }
  }
  return bestRaw;
}

/// Result returned by native `setAutoFrameRate` on `dev.fira.player/desktop_platform`.
@immutable
class DesktopAfrResult {
  const DesktopAfrResult({
    required this.matched,
    required this.appliedHz,
    required this.originalHz,
    required this.strategy,
  });

  factory DesktopAfrResult.fromMap(Map<Object?, Object?> map) {
    return DesktopAfrResult(
      matched: map['matched'] == true,
      appliedHz: (map['appliedHz'] as num?)?.toDouble() ?? 0.0,
      originalHz: (map['originalHz'] as num?)?.toDouble() ?? 0.0,
      strategy: map['strategy']?.toString() ?? 'unknown',
    );
  }

  static const DesktopAfrResult unmatched = DesktopAfrResult(
    matched: false,
    appliedHz: 0.0,
    originalHz: 0.0,
    strategy: 'unsupported',
  );

  final bool matched;
  final double appliedHz;
  final double originalHz;
  final String strategy;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DesktopAfrResult &&
          other.matched == matched &&
          other.appliedHz == appliedHz &&
          other.originalHz == originalHz &&
          other.strategy == strategy;

  @override
  int get hashCode => Object.hash(matched, appliedHz, originalHz, strategy);
}

/// Unified MethodChannel bridge for Desktop Platform Parity features on
/// Windows, macOS, and Linux.
class DesktopPlatformBridge {
  DesktopPlatformBridge._([
    MethodChannel? channel,
    this._platformOverride,
    this._isWebOverride,
    DateTime Function()? clock,
  ])  : _channel = channel ?? defaultChannel,
        _clock = clock ?? DateTime.now {
    _actionController = StreamController<FiraMediaSessionAction>.broadcast(
      onListen: _ensureAttached,
    );
  }

  static const Duration _kPositionSyncInterval = Duration(seconds: 4);
  static const Duration _kSeekJumpThreshold = Duration(seconds: 2);

  static const String channelName = 'dev.fira.player/desktop_platform';
  static const MethodChannel defaultChannel = MethodChannel(channelName);
  static final DesktopPlatformBridge instance = DesktopPlatformBridge._();

  @visibleForTesting
  factory DesktopPlatformBridge.forTesting({
    required MethodChannel channel,
    TargetPlatform platformOverride = TargetPlatform.windows,
    bool isWebOverride = false,
    DateTime Function()? clock,
  }) {
    return DesktopPlatformBridge._(
      channel,
      platformOverride,
      isWebOverride,
      clock,
    );
  }

  final MethodChannel _channel;
  final TargetPlatform? _platformOverride;
  final bool? _isWebOverride;
  final DateTime Function() _clock;

  late final StreamController<FiraMediaSessionAction> _actionController;

  /// Reactive PiP state notifier for hiding normal OSD chrome & showing compact
  /// Desktop PiP overlay controls.
  final ValueNotifier<bool> isPipActiveVN = ValueNotifier<bool>(false);

  /// Reactive playing state mirrored from macOS Now Playing / Linux MPRIS2
  /// session calls for global hotkey and desktop chrome listeners.
  final ValueNotifier<bool> isPlayingVN = ValueNotifier<bool>(false);

  bool _attached = false;
  bool _disposed = false;
  bool _mutedByLocalToggle = false;

  // AFR state
  bool _afrActive = false;
  double? _lastAfrFps;
  double? _lastAppliedHz;
  String _lastAfrStrategy = 'inactive';

  // Keep-screen-on (wakelock) state (macOS IOKit / Linux D-Bus)
  bool _keepScreenOn = false;

  // Media session throttling state (macOS Now Playing / Linux MPRIS2)
  bool _mediaSessionActive = false;
  bool _redactActiveSession = false;
  DateTime? _lastStatePushAt;
  bool? _lastIsPlaying;
  Duration _lastPosition = Duration.zero;
  double _lastSpeed = 1.0;
  bool _lastCanSkipNext = false;
  bool _lastCanSkipPrev = false;
  Duration? _lastDuration;

  TargetPlatform get _platform => _platformOverride ?? defaultTargetPlatform;
  bool get _isWeb => _isWebOverride ?? kIsWeb;

  bool get isDesktop =>
      !_isWeb &&
      (_platform == TargetPlatform.windows ||
          _platform == TargetPlatform.macOS ||
          _platform == TargetPlatform.linux);

  /// Windows (Win32 CDS), macOS (CoreGraphics CGDisplayMode), and Linux
  /// (X11 XRandR; Wayland gracefully returns `matched: false`) support AFR.
  bool get isAfrSupported => isDesktop;

  /// macOS (IOKit IOPMAssertion) and Linux (D-Bus ScreenSaver/SessionManager
  /// Inhibit) handle keep-screen-on via this bridge; Windows uses kernel32
  /// `SetThreadExecutionState` directly in `FiraWakelock`.
  bool get isKeepScreenOnSupported =>
      !_isWeb &&
      (_platform == TargetPlatform.macOS || _platform == TargetPlatform.linux);

  /// macOS (MPNowPlayingInfoCenter) and Linux (MPRIS2 D-Bus) use this bridge.
  /// Windows uses existing SMTC over `dev.fira.player/media_session`.
  bool get isDesktopMediaSessionSupported =>
      !_isWeb &&
      (_platform == TargetPlatform.macOS || _platform == TargetPlatform.linux);

  /// Aspect-locked frameless Desktop PiP is supported on all 3 desktop OSes.
  bool get isPipSupported => isDesktop;

  bool get isAfrActive => _afrActive;
  bool get isKeepScreenOnActive => _keepScreenOn;
  bool get isPipActive => isPipActiveVN.value;
  bool get isMediaSessionActive => _mediaSessionActive;

  Stream<FiraMediaSessionAction> get mediaActions => _actionController.stream;

  /// Dispatches a local global hotkey or desktop action string onto
  /// [mediaActions] without editing `video_player_page.dart`.
  bool dispatchMediaAction(String action) {
    if (_disposed || _actionController.isClosed) return false;
    final trimmed = action.trim();
    final parsed = FiraMediaSessionAction.fromLocalActionName(
      trimmed,
      muteCurrentlyActive: _mutedByLocalToggle,
    );
    if (parsed == null) return false;
    if (trimmed == 'toggle_mute') {
      _mutedByLocalToggle = !_mutedByLocalToggle;
    }
    _actionController.add(parsed);
    return true;
  }

  void attach() => _ensureAttached();

  /// Subscribes to native media actions (macOS MPRemoteCommandCenter / Linux
  /// MPRIS2) and routes them to player callbacks.
  StreamSubscription<FiraMediaSessionAction>? bindMediaActions({
    required VoidCallback onPlay,
    required VoidCallback onPause,
    required VoidCallback onTogglePlayPause,
    required ValueChanged<Duration> onSeekTo,
    required ValueChanged<Duration> onSeekRelative,
    required VoidCallback onNext,
    required VoidCallback onPrevious,
    required VoidCallback onStop,
  }) {
    if (_disposed || !isDesktopMediaSessionSupported) return null;
    _ensureAttached();
    return mediaActions.listen((action) {
      switch (action.type) {
        case FiraMediaSessionActionType.play:
          onPlay();
        case FiraMediaSessionActionType.pause:
        case FiraMediaSessionActionType.audioBecomingNoisy:
          onPause();
        case FiraMediaSessionActionType.togglePlayPause:
          onTogglePlayPause();
        case FiraMediaSessionActionType.seekTo:
          if (action.position != null) onSeekTo(action.position!);
        case FiraMediaSessionActionType.seekRelative:
          if (action.offset != null) onSeekRelative(action.offset!);
        case FiraMediaSessionActionType.next:
          onNext();
        case FiraMediaSessionActionType.previous:
          onPrevious();
        case FiraMediaSessionActionType.stop:
          onStop();
        case FiraMediaSessionActionType.duckVolume:
        case FiraMediaSessionActionType.restoreVolume:
          break;
      }
    });
  }

  /// Matches the display refresh rate of the monitor hosting the Flutter window.
  Future<DesktopAfrResult> setAutoFrameRate(double fps) async {
    if (_disposed || !isAfrSupported) return DesktopAfrResult.unmatched;
    if (!fps.isFinite || fps < _kMinDesktopFps || fps > _kMaxDesktopFps) {
      return const DesktopAfrResult(
        matched: false,
        appliedHz: 0.0,
        originalHz: 0.0,
        strategy: 'invalid_fps',
      );
    }
    try {
      final raw = await _channel.invokeMethod<Object?>(
        'setAutoFrameRate',
        <String, Object>{'fps': fps},
      );
      if (raw is Map) {
        final parsed = DesktopAfrResult.fromMap(raw);
        _afrActive = parsed.matched;
        return parsed;
      }
      return DesktopAfrResult.unmatched;
    } on MissingPluginException {
      return DesktopAfrResult.unmatched;
    } on PlatformException {
      return DesktopAfrResult.unmatched;
    } catch (_) {
      return DesktopAfrResult.unmatched;
    }
  }

  /// Applies or restores desktop AFR and returns a [FiraAfrStatus] for HUD/badge.
  Future<FiraAfrStatus> maybeApplyAfr({
    required double? videoFps,
    required bool enabled,
  }) async {
    if (_disposed) return FiraAfrStatus.inactive;
    if (!enabled || !isAfrSupported) {
      if (_afrActive) await restoreDisplayMode();
      return FiraAfrStatus.inactive;
    }
    if (videoFps == null ||
        !videoFps.isFinite ||
        videoFps < _kMinDesktopFps ||
        videoFps > _kMaxDesktopFps) {
      return FiraAfrStatus.inactive;
    }
    if (_afrActive &&
        _lastAfrFps != null &&
        (_lastAfrFps! - videoFps).abs() < 0.01) {
      return FiraAfrStatus(
        active: true,
        videoFps: _lastAfrFps,
        appliedHz: _lastAppliedHz,
        strategy: _lastAfrStrategy,
      );
    }

    final res = await setAutoFrameRate(videoFps);
    _lastAfrFps = videoFps;
    _lastAppliedHz = res.matched ? res.appliedHz : null;
    _lastAfrStrategy = res.strategy;
    return FiraAfrStatus(
      active: res.matched,
      videoFps: videoFps,
      appliedHz: _lastAppliedHz,
      strategy: res.strategy,
    );
  }

  /// Restores the monitor's original display mode after AFR playback.
  Future<bool> restoreDisplayMode() async {
    _afrActive = false;
    _lastAfrFps = null;
    _lastAppliedHz = null;
    _lastAfrStrategy = 'inactive';
    if (_disposed || !isAfrSupported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('restoreDisplayMode');
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Starts macOS Now Playing or Linux MPRIS2 media session.
  Future<bool> startMediaSession({
    required String title,
    String? subtitle,
    String? artworkUrl,
    Duration duration = Duration.zero,
    bool isPlaying = true,
    Duration position = Duration.zero,
    double speed = 1.0,
    bool canSkipNext = false,
    bool canSkipPrev = false,
    bool isSensitive = false,
    bool redactMetadata = false,
  }) async {
    if (_disposed || !isDesktopMediaSessionSupported) return false;
    _ensureAttached();

    final shouldRedact = isSensitive || redactMetadata;
    _redactActiveSession = shouldRedact;
    final cleanTitle = shouldRedact
        ? FiraMediaSessionBridge.redactedTitle
        : (title.trim().isEmpty ? 'Fira Player' : title.trim());
    final cleanSubtitle = shouldRedact ? '' : (subtitle?.trim() ?? '');
    final safeDurMs = duration.inMilliseconds < 0 ? 0 : duration.inMilliseconds;
    final safePosMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final safeSpeed = (speed.isFinite && speed > 0) ? speed : 1.0;
    final cleanArt = shouldRedact ? null : artworkUrl?.trim();

    try {
      isPlayingVN.value = isPlaying;
      final ok = await _channel.invokeMethod<bool>(
        'startMediaSession',
        <String, Object>{
          'title': cleanTitle,
          'subtitle': cleanSubtitle,
          if (cleanArt != null && cleanArt.isNotEmpty) 'artworkUrl': cleanArt,
          'durationMs': safeDurMs,
          'isPlaying': isPlaying,
          'positionMs': safePosMs,
          'speed': safeSpeed,
          'canSkipNext': canSkipNext,
          'canSkipPrev': canSkipPrev,
        },
      );
      _mediaSessionActive = ok == true;
      _lastStatePushAt = _clock();
      _lastIsPlaying = isPlaying;
      _lastPosition = position;
      _lastSpeed = safeSpeed;
      _lastCanSkipNext = canSkipNext;
      _lastCanSkipPrev = canSkipPrev;
      _lastDuration = duration;
      return _mediaSessionActive;
    } on MissingPluginException {
      _mediaSessionActive = false;
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Updates macOS Now Playing or Linux MPRIS2 state with smart throttling.
  Future<bool> updateMediaSession({
    required bool isPlaying,
    required Duration position,
    double speed = 1.0,
    bool canSkipNext = false,
    bool canSkipPrev = false,
    Duration? duration,
    String? title,
    String? subtitle,
    String? artworkUrl,
    bool force = false,
    bool isSensitive = false,
    bool redactMetadata = false,
  }) async {
    if (_disposed || !isDesktopMediaSessionSupported) return false;
    _ensureAttached();

    final shouldRedact = isSensitive || redactMetadata || _redactActiveSession;
    if (isSensitive || redactMetadata) {
      _redactActiveSession = true;
    }
    final now = _clock();
    final safeSpeed = (speed.isFinite && speed > 0) ? speed : 1.0;
    final cleanArt = shouldRedact ? null : artworkUrl?.trim();
    final stateChanged = _lastIsPlaying != isPlaying ||
        (_lastSpeed - safeSpeed).abs() > 0.01 ||
        _lastCanSkipNext != canSkipNext ||
        _lastCanSkipPrev != canSkipPrev ||
        (duration != null && duration != _lastDuration) ||
        shouldRedact ||
        title != null ||
        subtitle != null ||
        (cleanArt != null && cleanArt.isNotEmpty);
    final elapsed = _lastStatePushAt == null
        ? _kPositionSyncInterval
        : now.difference(_lastStatePushAt!);
    final expectedAdvance = (_lastIsPlaying == true)
        ? Duration(milliseconds: (elapsed.inMilliseconds * _lastSpeed).round())
        : Duration.zero;
    final drift = (position - (_lastPosition + expectedAdvance)).abs();
    final sought = drift >= _kSeekJumpThreshold;
    final intervalElapsed = elapsed >= _kPositionSyncInterval;

    if (!force && !stateChanged && !sought && !intervalElapsed) {
      return false;
    }

    _lastStatePushAt = now;
    _lastIsPlaying = isPlaying;
    _lastPosition = position;
    _lastSpeed = safeSpeed;
    _lastCanSkipNext = canSkipNext;
    _lastCanSkipPrev = canSkipPrev;
    if (duration != null) _lastDuration = duration;

    final safePosMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    try {
      isPlayingVN.value = isPlaying;
      final ok = await _channel.invokeMethod<bool>(
        'updateMediaSession',
        <String, Object>{
          'isPlaying': isPlaying,
          'positionMs': safePosMs,
          'speed': safeSpeed,
          'canSkipNext': canSkipNext,
          'canSkipPrev': canSkipPrev,
          if (duration != null)
            'durationMs':
                duration.inMilliseconds < 0 ? 0 : duration.inMilliseconds,
          if (shouldRedact)
            'title': FiraMediaSessionBridge.redactedTitle
          else if (title != null)
            'title': title.trim(),
          if (shouldRedact)
            'subtitle': ''
          else if (subtitle != null)
            'subtitle': subtitle.trim(),
          if (cleanArt != null && cleanArt.isNotEmpty) 'artworkUrl': cleanArt,
        },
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

  /// Clears macOS Now Playing / Linux MPRIS2 playback session cleanly.
  Future<bool> stopMediaSession() async {
    _mediaSessionActive = false;
    _redactActiveSession = false;
    _mutedByLocalToggle = false;
    if (!_disposed) {
      isPlayingVN.value = false;
    }
    if (_disposed || !isDesktopMediaSessionSupported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('stopMediaSession');
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Enters aspect-locked frameless always-on-top Desktop PiP mini-window.
  Future<bool> enterDesktopPip({double aspectRatio = 16.0 / 9.0}) async {
    if (_disposed || !isPipSupported) return false;
    _ensureAttached();
    final safeRatio = (aspectRatio.isFinite && aspectRatio > 0)
        ? aspectRatio.clamp(0.5, 3.0)
        : (16.0 / 9.0);
    try {
      final ok = await _channel.invokeMethod<bool>(
        'enterDesktopPip',
        <String, Object>{'aspectRatio': safeRatio},
      );
      if (ok == true) {
        isPipActiveVN.value = true;
        return true;
      }
      return false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Exits Desktop PiP and restores original window style, size, and position.
  Future<bool> exitDesktopPip() async {
    final wasActive = isPipActiveVN.value;
    isPipActiveVN.value = false;
    if (_disposed || !isPipSupported) return false;
    if (!wasActive) {
      // Still send best-effort restore if called during safety teardown? No-op
      // when we know PiP is inactive to avoid unnecessary channel chatter.
      return true;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('exitDesktopPip');
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Toggles aspect-locked Desktop PiP mini-window mode.
  Future<bool> toggleDesktopPip({double aspectRatio = 16.0 / 9.0}) async {
    if (isPipActiveVN.value) {
      await exitDesktopPip();
    } else {
      await enterDesktopPip(aspectRatio: aspectRatio);
    }
    return isPipActiveVN.value;
  }

  /// Starts native window move drag while in frameless Desktop PiP mode.
  Future<bool> startWindowDrag() async {
    if (_disposed || !isPipSupported || !isPipActiveVN.value) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('startWindowDrag');
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Enables or releases native display sleep inhibition on macOS & Linux.
  Future<bool> setKeepScreenOn(bool keepOn) async {
    if (_disposed || !isKeepScreenOnSupported) return false;
    if (_keepScreenOn == keepOn) return true;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setKeepScreenOn',
        <String, Object>{'keepOn': keepOn},
      );
      if (ok == true) {
        _keepScreenOn = keepOn;
        return true;
      }
      if (!keepOn) {
        _keepScreenOn = false;
      }
      return false;
    } on MissingPluginException {
      if (!keepOn) _keepScreenOn = false;
      return false;
    } on PlatformException {
      if (!keepOn) _keepScreenOn = false;
      return false;
    } catch (_) {
      if (!keepOn) _keepScreenOn = false;
      return false;
    }
  }

  /// Guaranteed cleanup on player exit / dispose: exits Desktop PiP, restores
  /// display refresh mode, releases keep-screen-on wakelock, and clears
  /// macOS/Linux media session.
  Future<void> restoreAll({bool handoffToNextPlayer = false}) async {
    if (handoffToNextPlayer) return;
    if (isPipActiveVN.value) {
      try {
        await exitDesktopPip();
      } catch (_) {}
    }
    if (isAfrSupported) {
      try {
        await restoreDisplayMode();
      } catch (_) {}
    }
    if (_keepScreenOn && isKeepScreenOnSupported) {
      try {
        await setKeepScreenOn(false);
      } catch (_) {}
    }
    if (isDesktopMediaSessionSupported) {
      try {
        await stopMediaSession();
      } catch (_) {}
    }
  }

  void _ensureAttached() {
    if (_disposed || _attached || !isDesktop) return;
    _channel.setMethodCallHandler(handleMethodCall);
    _attached = true;
  }

  @visibleForTesting
  Future<void> handleMethodCall(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'onMediaAction') {
      final action = FiraMediaSessionAction.fromPlatformPayload(call.arguments);
      if (action != null && !_actionController.isClosed) {
        _actionController.add(action);
      }
      return;
    }
    if (call.method == 'onDesktopPipChanged') {
      final args = call.arguments;
      if (args is Map && args['active'] is bool) {
        isPipActiveVN.value = args['active'] as bool;
      }
    }
  }

  /// Releases test bridge resources (do not call on production [instance]).
  @visibleForTesting
  void disposeForTesting() {
    if (_disposed) return;
    _disposed = true;
    _mutedByLocalToggle = false;
    isPlayingVN.value = false;
    if (_attached) {
      _channel.setMethodCallHandler(null);
      _attached = false;
    }
    if (!_actionController.isClosed) {
      unawaited(_actionController.close());
    }
    isPipActiveVN.dispose();
    isPlayingVN.dispose();
  }
}

/// Minimal frameless Desktop PiP hover/tap overlay with drag-to-move,
/// play/pause, and 1-click Exit PiP button to restore the normal window.
class DesktopPipOverlay extends StatefulWidget {
  const DesktopPipOverlay({
    super.key,
    required this.playingListenable,
    required this.onPlayOrPause,
    required this.onExitPip,
    this.onStartDrag,
  });

  final ValueListenable<bool> playingListenable;
  final VoidCallback onPlayOrPause;
  final VoidCallback onExitPip;
  final VoidCallback? onStartDrag;

  @override
  State<DesktopPipOverlay> createState() => _DesktopPipOverlayState();
}

class _DesktopPipOverlayState extends State<DesktopPipOverlay> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => setState(() => _hovered = !_hovered),
            onPanStart: (_) => widget.onStartDrag?.call(),
            onDoubleTap: widget.onExitPip,
          ),
          AnimatedOpacity(
            opacity: _hovered ? 1.0 : 0.0,
            duration: FiraDurations.fast,
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.xs),
                child: FiraGlassSurface(
                  key: const Key('desktop_pip_controls_pill'),
                  tier: FiraGlassTier.pill,
                  enableDesktopBlur: false,
                  tintColor: FiraPalette.darkSurfaceElevated,
                  opacity: 0.82,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ValueListenableBuilder<bool>(
                        valueListenable: widget.playingListenable,
                        builder: (_, playing, _) => IconButton(
                          key: const Key('desktop_pip_play_pause_btn'),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onPlayOrPause,
                          icon: Icon(
                            playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('desktop_pip_exit_btn'),
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onExitPip,
                        icon: const Icon(
                          Icons.open_in_full_rounded,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
