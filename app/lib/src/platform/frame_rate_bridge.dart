// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Minimum and maximum supported video frame rates for Auto Frame-Rate (AFR).
const double _kMinValidVideoFps = 10.0;
const double _kMaxValidVideoFps = 240.0;
const double _kMinValidDisplayHz = 15.0;
const double _kMaxValidDisplayHz = 480.0;
const int _kMaxIntegerMultiple = 8;

/// 0.5% relative tolerance allows NTSC 1000/1001 nominal matches (e.g.
/// 23.976fps -> 24Hz / 48Hz / 72Hz / 120Hz, 0.1% diff) while strictly
/// rejecting 3:2 pulldown judder (24fps -> 60Hz is 16.7%–25% off).
const double _kMatchRelTolerance = 0.005;

/// 0.05% tolerance separates exact fractional cinema rates (23.976Hz / 47.952Hz /
/// 119.88Hz) from nominal integer rates (24.0Hz / 48.0Hz / 120.0Hz).
const double _kPreciseRelTolerance = 0.0005;

const double _kSeamlessHzEpsilon = 0.08;

class _ScoredRate {
  const _ScoredRate({
    required this.hz,
    required this.isPrecise,
    required this.multiple,
    required this.relError,
  });

  final double hz;
  final bool isPrecise;
  final int multiple;
  final double relError;
}

/// Pure-Dart cinema & broadcast refresh-rate selector shared in spirit with
/// `FiraFrameRateController.kt`.
///
/// Handles 23.976, 24.0, 25.0, 29.97, 30.0, 50.0, 59.94, and 60.0 fps video:
/// - Prefers exact fractional matches (e.g. 23.976Hz / 47.952Hz / 119.88Hz for
///   23.976fps) over nominal matches (24Hz / 48Hz / 72Hz / 120Hz).
/// - Accepts clean integer multiples (1×, 2×, 3×, 4×, 5×, 6× up to 8×) so
///   120Hz phones match 23.976/24p at 5× (120Hz) and 144Hz panels match at 6×.
/// - Rejects non-integer multiples such as 60Hz for 23.976/24p (avoids 3:2
///   pulldown judder) and returns `null` when no judder-free mode exists.
/// - When [seamlessHz] is provided and [allowNonSeamless] is `false`, restricts
///   selection to seamless refresh rates only.
double? pickBestRefreshRate(
  double videoFps,
  List<double> supportedHz, {
  List<double>? seamlessHz,
  bool allowNonSeamless = false,
}) {
  if (!videoFps.isFinite ||
      videoFps < _kMinValidVideoFps ||
      videoFps > _kMaxValidVideoFps ||
      supportedHz.isEmpty) {
    return null;
  }

  final restrictToSeamless =
      !allowNonSeamless && seamlessHz != null && seamlessHz.isNotEmpty;

  final candidates = <_ScoredRate>[];
  for (final hz in supportedHz) {
    if (!hz.isFinite ||
        hz < _kMinValidDisplayHz ||
        hz > _kMaxValidDisplayHz ||
        hz < videoFps * 0.99) {
      continue;
    }
    if (restrictToSeamless &&
        !seamlessHz.any((s) => (s - hz).abs() <= _kSeamlessHzEpsilon)) {
      continue;
    }

    final multiple = (hz / videoFps).round();
    if (multiple < 1 || multiple > _kMaxIntegerMultiple) continue;

    final expected = multiple * videoFps;
    final relError = (hz - expected).abs() / expected;
    if (relError <= _kMatchRelTolerance) {
      candidates.add(
        _ScoredRate(
          hz: hz,
          isPrecise: relError <= _kPreciseRelTolerance,
          multiple: multiple,
          relError: relError,
        ),
      );
    }
  }

  if (candidates.isEmpty) return null;

  candidates.sort((a, b) {
    final preciseCmp = (a.isPrecise ? 0 : 1).compareTo(b.isPrecise ? 0 : 1);
    if (preciseCmp != 0) return preciseCmp;
    final multCmp = a.multiple.compareTo(b.multiple);
    if (multCmp != 0) return multCmp;
    return a.relError.compareTo(b.relError);
  });

  return candidates.first.hz;
}

/// Result of a native `matchFrameRate` request on `dev.fira.player/frame_rate`.
@immutable
class FiraFrameRateMatchResult {
  const FiraFrameRateMatchResult({
    required this.matched,
    required this.appliedHz,
    required this.modeId,
    required this.strategy,
  });

  factory FiraFrameRateMatchResult.fromMap(Map<Object?, Object?> map) {
    return FiraFrameRateMatchResult(
      matched: map['matched'] == true,
      appliedHz: (map['appliedHz'] as num?)?.toDouble() ?? 0.0,
      modeId: (map['modeId'] as num?)?.toInt() ?? 0,
      strategy: map['strategy']?.toString() ?? 'unknown',
    );
  }

  static const FiraFrameRateMatchResult unmatched = FiraFrameRateMatchResult(
    matched: false,
    appliedHz: 0.0,
    modeId: 0,
    strategy: 'unsupported_platform',
  );

  final bool matched;
  final double appliedHz;
  final int modeId;
  final String strategy;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FiraFrameRateMatchResult &&
        other.matched == matched &&
        other.appliedHz == appliedHz &&
        other.modeId == modeId &&
        other.strategy == strategy;
  }

  @override
  int get hashCode => Object.hash(matched, appliedHz, modeId, strategy);

  @override
  String toString() =>
      'FiraFrameRateMatchResult(matched: $matched, appliedHz: $appliedHz, modeId: $modeId, strategy: $strategy)';
}

/// Snapshot of display refresh-rate capabilities for Stats HUD & Settings UI.
@immutable
class FiraDisplayRefreshCapabilities {
  const FiraDisplayRefreshCapabilities({
    required this.supported,
    required this.seamlessSupported,
    required this.currentHz,
    required this.currentModeId,
    required this.defaultModeId,
    required this.supportedHz,
    required this.seamlessHz,
    required this.physicalWidth,
    required this.physicalHeight,
    required this.afrActive,
    this.appliedFps,
  });

  factory FiraDisplayRefreshCapabilities.fromMap(Map<Object?, Object?> map) {
    List<double> parseRates(Object? raw) {
      if (raw is! List) return const <double>[];
      return List<double>.unmodifiable(
        raw.whereType<num>().map((e) => e.toDouble()),
      );
    }

    return FiraDisplayRefreshCapabilities(
      supported: map['supported'] == true,
      seamlessSupported: map['seamlessSupported'] == true,
      currentHz: (map['currentHz'] as num?)?.toDouble() ?? 0.0,
      currentModeId: (map['currentModeId'] as num?)?.toInt() ?? 0,
      defaultModeId: (map['defaultModeId'] as num?)?.toInt() ?? 0,
      supportedHz: parseRates(map['supportedHz']),
      seamlessHz: parseRates(map['seamlessHz']),
      physicalWidth: (map['physicalWidth'] as num?)?.toInt() ?? 0,
      physicalHeight: (map['physicalHeight'] as num?)?.toInt() ?? 0,
      afrActive: map['afrActive'] == true,
      appliedFps: (map['appliedFps'] as num?)?.toDouble(),
    );
  }

  static const FiraDisplayRefreshCapabilities unsupported =
      FiraDisplayRefreshCapabilities(
    supported: false,
    seamlessSupported: false,
    currentHz: 0.0,
    currentModeId: 0,
    defaultModeId: 0,
    supportedHz: <double>[],
    seamlessHz: <double>[],
    physicalWidth: 0,
    physicalHeight: 0,
    afrActive: false,
  );

  final bool supported;
  final bool seamlessSupported;
  final double currentHz;
  final int currentModeId;
  final int defaultModeId;
  final List<double> supportedHz;
  final List<double> seamlessHz;
  final int physicalWidth;
  final int physicalHeight;
  final bool afrActive;
  final double? appliedFps;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FiraDisplayRefreshCapabilities &&
        other.supported == supported &&
        other.seamlessSupported == seamlessSupported &&
        other.currentHz == currentHz &&
        other.currentModeId == currentModeId &&
        other.defaultModeId == defaultModeId &&
        listEquals(other.supportedHz, supportedHz) &&
        listEquals(other.seamlessHz, seamlessHz) &&
        other.physicalWidth == physicalWidth &&
        other.physicalHeight == physicalHeight &&
        other.afrActive == afrActive &&
        other.appliedFps == appliedFps;
  }

  @override
  int get hashCode => Object.hash(
        supported,
        seamlessSupported,
        currentHz,
        currentModeId,
        defaultModeId,
        Object.hashAll(supportedHz),
        Object.hashAll(seamlessHz),
        physicalWidth,
        physicalHeight,
        afrActive,
        appliedFps,
      );

  @override
  String toString() =>
      'FiraDisplayRefreshCapabilities(supported: $supported, currentHz: $currentHz, supportedHz: $supportedHz, afrActive: $afrActive)';
}

/// Platform bridge for Android Auto Frame-Rate Matching (AFR) over
/// `MethodChannel('dev.fira.player/frame_rate')`.
///
/// Gracefully no-ops on non-Android platforms and headless tests.
class FiraFrameRateBridge {
  FiraFrameRateBridge._([
    MethodChannel? channel,
    this._isAndroidOverride,
  ]) : _channel = channel ?? defaultChannel;

  /// MethodChannel shared with `MainActivity.kt` / `FiraFrameRateController.kt`.
  static const String channelName = 'dev.fira.player/frame_rate';

  /// Default production MethodChannel.
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  /// Global singleton instance.
  static final FiraFrameRateBridge instance = FiraFrameRateBridge._();

  /// Test constructor with injectable [MethodChannel] and platform override.
  @visibleForTesting
  factory FiraFrameRateBridge.forTesting({
    required MethodChannel channel,
    bool isAndroidOverride = true,
  }) {
    return FiraFrameRateBridge._(channel, isAndroidOverride);
  }

  final MethodChannel _channel;
  final bool? _isAndroidOverride;

  bool get isSupported =>
      _isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  /// Matches the Android display refresh rate to [fps].
  Future<FiraFrameRateMatchResult> matchFrameRate(
    double fps, {
    bool allowNonSeamless = false,
  }) async {
    if (!isSupported) return FiraFrameRateMatchResult.unmatched;
    if (!fps.isFinite ||
        fps < _kMinValidVideoFps ||
        fps > _kMaxValidVideoFps) {
      return const FiraFrameRateMatchResult(
        matched: false,
        appliedHz: 0.0,
        modeId: 0,
        strategy: 'invalid_fps',
      );
    }

    try {
      final raw = await _channel.invokeMethod<Object?>(
        'matchFrameRate',
        <String, Object>{
          'fps': fps,
          'allowNonSeamless': allowNonSeamless,
        },
      );
      if (raw is Map) {
        return FiraFrameRateMatchResult.fromMap(raw);
      }
      return FiraFrameRateMatchResult.unmatched;
    } on MissingPluginException {
      return FiraFrameRateMatchResult.unmatched;
    } on PlatformException {
      return FiraFrameRateMatchResult.unmatched;
    } catch (_) {
      return FiraFrameRateMatchResult.unmatched;
    }
  }

  /// Restores the original / high-refresh-rate display mode on player exit.
  Future<bool> restoreDefaultFrameRate() async {
    if (!isSupported) return false;
    try {
      final raw = await _channel.invokeMethod<Object?>(
        'restoreDefaultFrameRate',
      );
      if (raw is bool) return raw;
      if (raw is Map) return raw['restored'] == true;
      return false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Queries display refresh capabilities for Player Stats HUD & Settings UI.
  Future<FiraDisplayRefreshCapabilities> getDisplayRefreshCapabilities() async {
    if (!isSupported) return FiraDisplayRefreshCapabilities.unsupported;
    try {
      final raw = await _channel.invokeMethod<Object?>(
        'getDisplayRefreshCapabilities',
      );
      if (raw is Map) {
        return FiraDisplayRefreshCapabilities.fromMap(raw);
      }
      return FiraDisplayRefreshCapabilities.unsupported;
    } on MissingPluginException {
      return FiraDisplayRefreshCapabilities.unsupported;
    } on PlatformException {
      return FiraDisplayRefreshCapabilities.unsupported;
    } catch (_) {
      return FiraDisplayRefreshCapabilities.unsupported;
    }
  }
}
