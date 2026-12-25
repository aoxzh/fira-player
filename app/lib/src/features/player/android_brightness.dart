// Android real window screenBrightness MethodChannel bridge.
//
// Communicates with `MainActivity.kt` over `MethodChannel('dev.fira.player/platform')`:
// - `getScreenBrightness()` -> `double` (0.01..1.0)
// - `setScreenBrightness({brightness})` -> `bool`
// - `resetScreenBrightness()` -> `bool` (restores `BRIGHTNESS_OVERRIDE_NONE = -1f`)
//
// Gracefully reports unsupported on desktop, web, iOS, and headless widget tests so
// `VideoPlayerPage` keeps its fallback brightness overlay on those platforms.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidScreenBrightnessController {
  AndroidScreenBrightnessController({
    MethodChannel? channel,
    this.isAndroidOverride,
  }) : _channel = channel ?? defaultChannel;

  static const String channelName = 'dev.fira.player/platform';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final bool? isAndroidOverride;
  bool _supported = false;
  bool _modified = false;

  bool get isAndroid => isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get isSupported => _supported;

  /// Probes the Android window brightness channel and returns current brightness (`0.05..1.0`),
  /// or `null` if unavailable on this platform.
  Future<double?> initialize() async {
    if (!isAndroid) {
      _supported = false;
      return null;
    }
    try {
      final raw = await _channel.invokeMethod<num>('getScreenBrightness');
      if (raw == null) {
        _supported = false;
        return null;
      }
      _supported = true;
      return raw.toDouble().clamp(0.05, 1.0);
    } on MissingPluginException {
      _supported = false;
      return null;
    } on PlatformException {
      _supported = false;
      return null;
    } catch (_) {
      _supported = false;
      return null;
    }
  }

  /// Sets the Android Activity window `screenBrightness` (`0.01..1.0`).
  Future<bool> setBrightness(double value) async {
    if (!isAndroid) return false;
    try {
      final clamped = value.clamp(0.01, 1.0);
      final ok = await _channel.invokeMethod<bool>(
        'setScreenBrightness',
        <String, Object>{'brightness': clamped},
      );
      if (ok == true) {
        _supported = true;
        _modified = true;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Resets the Android Activity window brightness to system default (`-1f`).
  Future<bool> resetBrightness() async {
    if (!isAndroid || !_modified) return false;
    _modified = false;
    try {
      final ok = await _channel.invokeMethod<bool>('resetScreenBrightness');
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
