// Frozen Android device controls MethodChannel bridge (`fira.player/android_device_controls`)
// plus Android hardware/software hybrid volume mapping (0..100% AudioManager + 100..200% boost).
//
// Safe no-op / null fallbacks on non-Android platforms and headless unit tests.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Immutable battery telemetry snapshot from Android `BatteryManager`.
@immutable
class AndroidBatteryStatus {
  const AndroidBatteryStatus({
    required this.level,
    required this.charging,
  });

  /// Battery percentage (`0..100`).
  final int level;

  /// Whether the device is plugged in / actively charging.
  final bool charging;

  /// Record representation matching the frozen bridge signature.
  ({int level, bool charging}) toRecord() => (level: level, charging: charging);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AndroidBatteryStatus &&
          other.level == level &&
          other.charging == charging;

  @override
  int get hashCode => Object.hash(level, charging);
}

/// Thin MethodChannel client for the frozen Android device controls contract:
/// `'fira.player/android_device_controls'`.
///
/// Supported native methods:
/// - `getMediaVolume` -> `double?` (`0.0..1.0`)
/// - `setMediaVolume({"volume": double 0.0..1.0})` -> `bool`
/// - `getBatteryStatus` -> `Map{"level": int 0..100, "charging": bool}`
/// - `requestNotificationPermission` -> `bool`
class AndroidPlayerDeviceBridge {
  AndroidPlayerDeviceBridge({
    MethodChannel? channel,
    this.isAndroidOverride,
  }) : _channel = channel ?? defaultChannel;

  static const String channelName = 'fira.player/android_device_controls';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final bool? isAndroidOverride;

  static bool _notificationPermissionRequestedOnce = false;

  bool get isAndroid => isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  /// Resets the process-wide one-shot notification request guard (tests only).
  @visibleForTesting
  static void resetNotificationPermissionGuardForTesting() {
    _notificationPermissionRequestedOnce = false;
  }

  /// Queries Android `AudioManager.STREAM_MUSIC` volume normalized to `0.0..1.0`.
  /// Returns `null` on non-Android platforms or if the native plugin is absent.
  Future<double?> getMediaVolume() async {
    if (!isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<num>('getMediaVolume');
      if (raw == null) return null;
      final value = raw.toDouble();
      if (!value.isFinite) return null;
      return value.clamp(0.0, 1.0);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Sets Android `AudioManager.STREAM_MUSIC` volume normalized to `0.0..1.0`.
  /// Returns `false` on non-Android platforms or if the native plugin is absent.
  Future<bool> setMediaVolume(double volume) async {
    if (!isAndroid) return false;
    final clamped = volume.isFinite ? volume.clamp(0.0, 1.0) : 0.0;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setMediaVolume',
        <String, Object>{'volume': clamped},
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

  /// Queries Android `BatteryManager` status as `({int level, bool charging})?`.
  /// Returns `null` on non-Android platforms or if unavailable.
  Future<({int level, bool charging})?> getBatteryStatus() async {
    if (!isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('getBatteryStatus');
      if (raw is! Map) return null;
      final rawLevel = raw['level'];
      if (rawLevel is! num || !rawLevel.isFinite) return null;
      final level = rawLevel.round().clamp(0, 100);
      final charging = raw['charging'] == true;
      return (level: level, charging: charging);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Requests Android 13+ (API 33+) `POST_NOTIFICATIONS` permission at most once
  /// per app session unless [force] is `true`.
  /// Returns `true` on non-Android platforms or when already granted.
  Future<bool> requestNotificationPermission({bool force = false}) async {
    if (!isAndroid) return true;
    if (!force && _notificationPermissionRequestedOnce) return true;
    _notificationPermissionRequestedOnce = true;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'requestNotificationPermission',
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
}

/// Splits unified UI volume percentage (`0..200%`) into:
/// - `hardwareVolume` (`0.0..1.0`) for Android `AudioManager.STREAM_MUSIC`
/// - `softwareVolume` (`100.0..200.0`) for libmpv / Media3 software boost
///
/// Within `0..100%`, software playback stays at unity `100.0%` so hardware
/// volume keys and right-side swipe gestures remain 1:1 synchronized.
/// Above `100%`, hardware stream pins at `1.0` and software boost scales `100..200%`.
({double hardwareVolume, double softwareVolume}) splitAndroidVolumeLevel(
  double percent,
) {
  final clamped = percent.isFinite ? percent.clamp(0.0, 200.0) : 100.0;
  if (clamped <= 100.0) {
    return (
      hardwareVolume: (clamped / 100.0).clamp(0.0, 1.0),
      softwareVolume: 100.0,
    );
  }
  return (hardwareVolume: 1.0, softwareVolume: clamped);
}

/// Combines an Android `AudioManager` stream fraction (`0.0..1.0`) with the
/// player's current software volume (`0..200%`) into the unified UI percentage.
double combineAndroidVolumeLevel({
  required double hardwareVolume,
  double currentSoftwareVolume = 100.0,
}) {
  final hw = hardwareVolume.isFinite ? hardwareVolume.clamp(0.0, 1.0) : 0.0;
  if (hw >= 0.995 && currentSoftwareVolume > 100.5) {
    return currentSoftwareVolume.clamp(100.0, 200.0);
  }
  return (hw * 100.0).clamp(0.0, 100.0);
}
