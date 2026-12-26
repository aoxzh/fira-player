// Android Picture-in-Picture (PLY-11) platform channel controller.
//
// Communicates with `MainActivity.kt` over `MethodChannel('dev.fira.player/platform')`:
// - `isPipSupported()` -> `bool`
// - `enterPip({aspectWidth, aspectHeight, playing, sourceRectLeft/Top/Right/Bottom})` -> `bool`
// - `setAutoPipEnabled({enabled, aspectWidth, aspectHeight, playing, sourceRectLeft/Top/Right/Bottom})` -> `bool`
// - `updatePipPlaybackState({playing, aspectWidth, aspectHeight, sourceRectLeft/Top/Right/Bottom})` -> `bool`
// - Native -> Dart callback `onPipModeChanged(bool isInPictureInPictureMode)`
//
// Graceful no-op on desktop, web, iOS, and headless widget tests.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Controller for Android Picture-in-Picture mode (`PLY-11`).
class AndroidPipController {
  AndroidPipController({
    MethodChannel? channel,
    this.isAndroidOverride,
    this.onPipAction,
  }) : _channel = channel ?? defaultChannel;

  static const String channelName = 'dev.fira.player/platform';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final bool? isAndroidOverride;
  ValueChanged<String>? onPipAction;
  final ValueNotifier<bool> isInPipMode = ValueNotifier<bool>(false);

  bool _supported = false;
  bool _attached = false;
  bool _disposed = false;
  bool? _lastAutoPipEnabled;
  bool? _lastPlaying;
  int? _lastAspectW;
  int? _lastAspectH;
  Rect? _lastSourceRect;

  bool get isAndroid => isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get isSupported => _supported;

  /// Registers the native -> Dart `onPipModeChanged` handler and queries device PiP support.
  Future<bool> initialize() async {
    if (_disposed || !isAndroid) {
      _supported = false;
      return false;
    }
    if (!_attached) {
      _attached = true;
      _channel.setMethodCallHandler(_handleNativeCall);
    }
    _supported = await isPipSupported();
    return _supported;
  }

  /// Queries Android API 26+ & `PackageManager.FEATURE_PICTURE_IN_PICTURE`.
  Future<bool> isPipSupported() async {
    if (_disposed || !isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>('isPipSupported');
      _supported = result == true;
      return _supported;
    } on MissingPluginException {
      _supported = false;
      return false;
    } on PlatformException {
      _supported = false;
      return false;
    } catch (_) {
      _supported = false;
      return false;
    }
  }

  /// Explicitly enters Android Picture-in-Picture with optional video aspect ratio,
  /// playing state, and physical-pixel [sourceRectHint] for API 31+ seamless transition.
  Future<bool> enterPip({
    int? aspectWidth,
    int? aspectHeight,
    bool? playing,
    Rect? sourceRectHint,
  }) async {
    if (_disposed || !isAndroid) return false;
    try {
      final args = <String, Object>{
        ..._buildAspectArgs(aspectWidth, aspectHeight),
        ..._buildSourceRectArgs(sourceRectHint),
        'playing': ?playing,
      };
      final ok = await _channel.invokeMethod<bool>(
        'enterPip',
        args.isEmpty ? null : args,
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

  /// Configures automatic PiP entry when the user leaves the player while playing
  /// (API 31+ `setAutoEnterEnabled` + `setSourceRectHint` + API 26–30 fallback).
  Future<bool> setAutoPipEnabled({
    required bool enabled,
    int? aspectWidth,
    int? aspectHeight,
    bool? playing,
    Rect? sourceRectHint,
  }) async {
    if (_disposed || !isAndroid) return false;
    final cleanW = (aspectWidth != null && aspectWidth > 0) ? aspectWidth : null;
    final cleanH = (aspectHeight != null && aspectHeight > 0) ? aspectHeight : null;
    final cleanRect = _normalizeSourceRect(sourceRectHint);
    if (_lastAutoPipEnabled == enabled &&
        _lastPlaying == playing &&
        _lastAspectW == cleanW &&
        _lastAspectH == cleanH &&
        _lastSourceRect == cleanRect) {
      return true;
    }
    _lastAutoPipEnabled = enabled;
    _lastPlaying = playing;
    _lastAspectW = cleanW;
    _lastAspectH = cleanH;
    _lastSourceRect = cleanRect;
    try {
      final args = <String, Object>{
        'enabled': enabled,
        ..._buildAspectArgs(cleanW, cleanH),
        ..._buildSourceRectArgs(cleanRect),
        'playing': ?playing,
      };
      final ok = await _channel.invokeMethod<bool>('setAutoPipEnabled', args);
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Updates the Play/Pause RemoteAction button icon & optional video bounds while in PiP mode.
  Future<bool> updatePlaybackState({
    required bool playing,
    int? aspectWidth,
    int? aspectHeight,
    Rect? sourceRectHint,
  }) async {
    if (_disposed || !isAndroid) return false;
    final cleanRect = _normalizeSourceRect(sourceRectHint);
    if (_lastPlaying == playing &&
        (aspectWidth == null || _lastAspectW == aspectWidth) &&
        (aspectHeight == null || _lastAspectH == aspectHeight) &&
        (cleanRect == null || _lastSourceRect == cleanRect)) {
      return true;
    }
    _lastPlaying = playing;
    if (aspectWidth != null && aspectWidth > 0) _lastAspectW = aspectWidth;
    if (aspectHeight != null && aspectHeight > 0) _lastAspectH = aspectHeight;
    if (cleanRect != null) _lastSourceRect = cleanRect;
    try {
      final args = <String, Object>{
        'playing': playing,
        ..._buildAspectArgs(aspectWidth, aspectHeight),
        ..._buildSourceRectArgs(cleanRect),
      };
      final ok = await _channel.invokeMethod<bool>(
        'updatePipPlaybackState',
        args,
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Map<String, int> _buildAspectArgs(int? width, int? height) {
    if (width != null && width > 0 && height != null && height > 0) {
      return {'aspectWidth': width, 'aspectHeight': height};
    }
    return const {};
  }

  Rect? _normalizeSourceRect(Rect? rect) {
    if (rect == null || !rect.isFinite || rect.width <= 0 || rect.height <= 0) {
      return null;
    }
    return Rect.fromLTRB(
      rect.left.roundToDouble(),
      rect.top.roundToDouble(),
      rect.right.roundToDouble(),
      rect.bottom.roundToDouble(),
    );
  }

  Map<String, int> _buildSourceRectArgs(Rect? rect) {
    final normalized = _normalizeSourceRect(rect);
    if (normalized == null) return const {};
    return {
      'sourceRectLeft': normalized.left.round(),
      'sourceRectTop': normalized.top.round(),
      'sourceRectRight': normalized.right.round(),
      'sourceRectBottom': normalized.bottom.round(),
    };
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onPipModeChanged') {
      final active = call.arguments == true;
      if (isInPipMode.value != active) {
        isInPipMode.value = active;
      }
    } else if (call.method == 'onPipAction') {
      final action = call.arguments?.toString();
      if (action != null && action.isNotEmpty) {
        onPipAction?.call(action);
      }
    }
    return null;
  }

  /// Disables auto-PiP (unless handing off to another player page), detaches handler, and disposes state.
  Future<void> dispose({bool disableAutoPip = true}) async {
    if (_disposed) return;
    if (disableAutoPip && isAndroid) {
      _lastAutoPipEnabled = null;
      try {
        await _channel.invokeMethod<bool>('setAutoPipEnabled', const {
          'enabled': false,
        });
      } catch (_) {}
    }
    _disposed = true;
    if (_attached) {
      _attached = false;
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
    }
    isInPipMode.dispose();
  }
}
