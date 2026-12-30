// Clean-room MPL-2.0 Android TV & Low-RAM device memory profiler client.
//
// Communicates with Android `FiraDeviceProfilePlugin` over MethodChannel
// `dev.fira.player/device_profile` and derives safe `ImageCache` and `libmpv`
// demuxer/scaler budgets with zero-crash fallbacks on desktop and unit tests.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/painting.dart' show ImageCache, PaintingBinding;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../platform/memory_budget.dart';

/// Adaptive memory tier used to right-size Flutter `ImageCache` and `libmpv`
/// buffers/scalers across 1.5–2 GB TV sticks, mainstream phones, and desktops.
enum FiraDeviceMemoryTier {
  /// Low-RAM Android TV box/stick (`<= 2.5 GB` RAM or `isLowRamDevice`) —
  /// tightest demuxer/ImageCache budget + lightweight bilinear GPU scaling.
  lowRamTv,

  /// Low-RAM non-TV Android handset/tablet (`<= 2.5 GB` RAM or `isLowRamDevice`).
  lowRam,

  /// Mid-range or flagship Android device (e.g. 4–8+ GB phone/tablet or 4+ GB TV).
  standard,

  /// Desktop (Windows / macOS / Linux) or high-headroom host; preserves full
  /// default desktop buffer sizes and cinema scalers.
  highRam,
}

extension FiraDeviceMemoryTierX on FiraDeviceMemoryTier {
  /// Whether this tier requires tight RAM caps and lightweight GPU scaling.
  bool get isConstrained =>
      this == FiraDeviceMemoryTier.lowRamTv ||
      this == FiraDeviceMemoryTier.lowRam;

  /// Whether `libmpv` should switch to lightweight bilinear scaling and skip
  /// heavy 16-bit FBOs / peak-computation shaders.
  bool get useLightweightScaling => isConstrained;

  /// Recommended `libmpv` forward demuxer RAM buffer ceiling in MiB.
  int get recommendedMpvBufferMb => switch (this) {
    FiraDeviceMemoryTier.lowRamTv => 24,
    FiraDeviceMemoryTier.lowRam => 32,
    FiraDeviceMemoryTier.standard => 128,
    FiraDeviceMemoryTier.highRam => 256,
  };

  /// Recommended `libmpv` backward seek buffer ceiling in MiB.
  int get recommendedMpvBackBufferMb => switch (this) {
    FiraDeviceMemoryTier.lowRamTv => 8,
    FiraDeviceMemoryTier.lowRam => 12,
    FiraDeviceMemoryTier.standard => 42,
    FiraDeviceMemoryTier.highRam => 85,
  };

  /// Recommended `libmpv` `demuxer-readahead-secs` ceiling.
  int get recommendedMpvReadaheadSecs => switch (this) {
    FiraDeviceMemoryTier.lowRamTv => 15,
    FiraDeviceMemoryTier.lowRam => 20,
    FiraDeviceMemoryTier.standard => 30,
    FiraDeviceMemoryTier.highRam => 60,
  };

  /// Recommended Flutter `ImageCache.maximumSizeBytes`.
  ///
  /// Desktop ([highRam]) defers to [FiraMemoryBudget.desktopImageCacheMaxBytes]
  /// (44 MiB) so the startup probe never clobbers the desktop raster cap.
  int get recommendedImageCacheMaxBytes => switch (this) {
    FiraDeviceMemoryTier.lowRamTv => 24 * 1024 * 1024,
    FiraDeviceMemoryTier.lowRam => 32 * 1024 * 1024,
    FiraDeviceMemoryTier.standard => 80 * 1024 * 1024,
    FiraDeviceMemoryTier.highRam => FiraMemoryBudget.desktopImageCacheMaxBytes,
  };

  /// Recommended Flutter `ImageCache.maximumSize` (image count).
  ///
  /// Desktop ([highRam]) defers to [FiraMemoryBudget.desktopImageCacheMaxEntries]
  /// (180 entries) so the startup probe never clobbers the desktop raster cap.
  int get recommendedImageCacheMaxEntries => switch (this) {
    FiraDeviceMemoryTier.lowRamTv => 60,
    FiraDeviceMemoryTier.lowRam => 80,
    FiraDeviceMemoryTier.standard => 200,
    FiraDeviceMemoryTier.highRam => FiraMemoryBudget.desktopImageCacheMaxEntries,
  };
}

/// Consolidated adaptive resource budget derived from [FiraDeviceProfile].
@immutable
class FiraAdaptiveMemoryBudget {
  const FiraAdaptiveMemoryBudget({
    required this.tier,
    required this.imageCacheMaxBytes,
    required this.imageCacheMaxEntries,
    required this.mpvDemuxerMaxMb,
    required this.mpvDemuxerBackMb,
    required this.mpvReadaheadSecs,
    required this.useLightweightScaling,
  });

  final FiraDeviceMemoryTier tier;
  final int imageCacheMaxBytes;
  final int imageCacheMaxEntries;
  final int mpvDemuxerMaxMb;
  final int mpvDemuxerBackMb;
  final int mpvReadaheadSecs;
  final bool useLightweightScaling;

  factory FiraAdaptiveMemoryBudget.forTier(FiraDeviceMemoryTier tier) =>
      FiraAdaptiveMemoryBudget(
        tier: tier,
        imageCacheMaxBytes: tier.recommendedImageCacheMaxBytes,
        imageCacheMaxEntries: tier.recommendedImageCacheMaxEntries,
        mpvDemuxerMaxMb: tier.recommendedMpvBufferMb,
        mpvDemuxerBackMb: tier.recommendedMpvBackBufferMb,
        mpvReadaheadSecs: tier.recommendedMpvReadaheadSecs,
        useLightweightScaling: tier.useLightweightScaling,
      );
}

/// Snapshot of host hardware & memory characteristics returned by Android's
/// `FiraDeviceProfilePlugin` (or safe platform fallback on non-Android/tests).
@immutable
class FiraDeviceProfile {
  const FiraDeviceProfile({
    required this.isTv,
    required this.totalRamMb,
    required this.availRamMb,
    required this.isLowRam,
    required this.primaryAbi,
    required this.sdkInt,
    required this.model,
    this.isAndroid = true,
    this.probed = false,
  });

  final bool isTv;
  final int totalRamMb;
  final int availRamMb;
  final bool isLowRam;
  final String primaryAbi;
  final int sdkInt;
  final String model;
  final bool isAndroid;
  final bool probed;

  /// Safe default profile used on non-Android hosts or headless unit tests.
  factory FiraDeviceProfile.fallback({bool isAndroid = false}) =>
      FiraDeviceProfile(
        isTv: false,
        totalRamMb: isAndroid ? 4096 : 16384,
        availRamMb: isAndroid ? 2048 : 8192,
        isLowRam: false,
        primaryAbi: '',
        sdkInt: isAndroid ? 34 : 0,
        model: '',
        isAndroid: isAndroid,
        probed: false,
      );

  /// Parses the map returned by `dev.fira.player/device_profile`.
  factory FiraDeviceProfile.fromMap(
    Map<Object?, Object?> raw, {
    bool isAndroid = true,
  }) {
    int readInt(String key, int fallback) {
      final v = raw[key];
      if (v is int) return v;
      if (v is num) return v.round();
      if (v is String) return int.tryParse(v.trim()) ?? fallback;
      return fallback;
    }

    bool readBool(String key, bool fallback) {
      final v = raw[key];
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) {
        final s = v.trim().toLowerCase();
        if (s == 'true' || s == '1') return true;
        if (s == 'false' || s == '0') return false;
      }
      return fallback;
    }

    String readString(String key) => (raw[key]?.toString() ?? '').trim();

    return FiraDeviceProfile(
      isTv: readBool('isTv', false),
      totalRamMb: readInt('totalRamMb', 0).clamp(0, 1024 * 1024),
      availRamMb: readInt('availRamMb', 0).clamp(0, 1024 * 1024),
      isLowRam: readBool('isLowRam', false),
      primaryAbi: readString('primaryAbi'),
      sdkInt: readInt('sdkInt', 0).clamp(0, 999),
      model: readString('model'),
      isAndroid: isAndroid,
      probed: readBool('probed', true),
    );
  }

  /// Derives the adaptive memory tier for this device.
  ///
  /// - Non-Android (desktop) -> [FiraDeviceMemoryTier.highRam].
  /// - Android TV with `isLowRam` or `<= 3072 MB` RAM -> [FiraDeviceMemoryTier.lowRamTv].
  /// - Non-TV Android with `isLowRam` or `<= 2560 MB` RAM -> [FiraDeviceMemoryTier.lowRam].
  /// - Other Android (4–8+ GB phones/tablets or 4+ GB TVs) -> [FiraDeviceMemoryTier.standard].
  FiraDeviceMemoryTier get memoryTier {
    if (!isAndroid) return FiraDeviceMemoryTier.highRam;
    if (isTv && (isLowRam || (totalRamMb > 0 && totalRamMb <= 3072))) {
      return FiraDeviceMemoryTier.lowRamTv;
    }
    if (isLowRam || (totalRamMb > 0 && totalRamMb <= 2560)) {
      return FiraDeviceMemoryTier.lowRam;
    }
    return FiraDeviceMemoryTier.standard;
  }

  /// Adaptive Flutter `ImageCache` and `libmpv` budget for this device.
  FiraAdaptiveMemoryBudget get budget =>
      FiraAdaptiveMemoryBudget.forTier(memoryTier);

  /// True when the device is a constrained low-RAM phone/tablet or low-RAM TV.
  bool get isConstrained => memoryTier.isConstrained;

  /// Compact hardware summary string suitable for badges and diagnostics
  /// (e.g. `TV · 2.0 GB` or `Low-RAM · 2.0 GB`).
  String formatCompactHardwareSummary() {
    final ramGb = totalRamMb > 0
        ? '${(totalRamMb / 1024.0).toStringAsFixed(1)} GB'
        : null;
    final parts = <String>[
      if (isTv) 'TV',
      ?ramGb,
      if (isConstrained) '≤${budget.mpvDemuxerMaxMb} MiB',
    ];
    return parts.join(' · ');
  }

  @override
  bool operator ==(Object other) =>
      other is FiraDeviceProfile &&
      other.isTv == isTv &&
      other.totalRamMb == totalRamMb &&
      other.availRamMb == availRamMb &&
      other.isLowRam == isLowRam &&
      other.primaryAbi == primaryAbi &&
      other.sdkInt == sdkInt &&
      other.model == model &&
      other.isAndroid == isAndroid &&
      other.probed == probed;

  @override
  int get hashCode => Object.hash(
    isTv,
    totalRamMb,
    availRamMb,
    isLowRam,
    primaryAbi,
    sdkInt,
    model,
    isAndroid,
    probed,
  );
}

/// MethodChannel client for `dev.fira.player/device_profile`.
abstract final class FiraDeviceProfileClient {
  static const String channelName = 'dev.fira.player/device_profile';
  static const MethodChannel _channel = MethodChannel(channelName);

  static FiraDeviceProfile? _cachedProfile;

  /// Returns the cached profile if already probed during this session.
  static FiraDeviceProfile? get cachedProfile => _cachedProfile;

  /// Clears cached profile (intended for tests).
  static void resetCacheForTest() {
    _cachedProfile = null;
  }

  /// Queries Android hardware memory characteristics, falling back safely on
  /// desktop, web, or headless test environments without throwing.
  static Future<FiraDeviceProfile> probe({
    bool forceRefresh = false,
    bool? isAndroidOverride,
    Future<Map<Object?, Object?>?> Function()? invokeOverride,
  }) async {
    if (!forceRefresh && _cachedProfile != null && invokeOverride == null) {
      return _cachedProfile!;
    }
    final android = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    if (!android) {
      final fallback = FiraDeviceProfile.fallback(isAndroid: false);
      if (invokeOverride == null) _cachedProfile = fallback;
      return fallback;
    }

    try {
      final raw = invokeOverride != null
          ? await invokeOverride()
          : await _channel.invokeMapMethod<Object?, Object?>('getDeviceProfile');
      if (raw != null && raw.isNotEmpty) {
        final parsed = FiraDeviceProfile.fromMap(raw, isAndroid: true);
        if (invokeOverride == null && parsed.probed) {
          _cachedProfile = parsed;
        }
        return parsed;
      }
    } catch (_) {
      // MissingPluginException or test environment -> safe fallback.
    }

    // Do not permanently cache an unprobed Android fallback so transient boot
    // or channel-attach failures can recover on a subsequent probe().
    return FiraDeviceProfile.fallback(isAndroid: true);
  }

  /// Applies [profile]'s adaptive `ImageCache` limits to [imageCacheOverride]
  /// (or Flutter's global `PaintingBinding.instance.imageCache`).
  ///
  /// Returns the applied [FiraAdaptiveMemoryBudget].
  static FiraAdaptiveMemoryBudget applyImageCacheBudget(
    FiraDeviceProfile profile, {
    ImageCache? imageCacheOverride,
  }) {
    final budget = profile.budget;
    try {
      final cache = imageCacheOverride ?? PaintingBinding.instance.imageCache;
      cache.maximumSize = budget.imageCacheMaxEntries;
      cache.maximumSizeBytes = budget.imageCacheMaxBytes;
    } catch (_) {
      // Safe no-op if Flutter binding is not initialized in pure-Dart tests.
    }
    return budget;
  }
}

/// Riverpod provider exposing the detected [FiraDeviceProfile] with immediate
/// safe fallback state and non-blocking Android native probe.
final deviceProfileProvider =
    NotifierProvider<DeviceProfileNotifier, FiraDeviceProfile>(
      DeviceProfileNotifier.new,
    );

class DeviceProfileNotifier extends Notifier<FiraDeviceProfile> {
  bool _probing = false;

  @override
  FiraDeviceProfile build() {
    final cached = FiraDeviceProfileClient.cachedProfile;
    if (cached != null) return cached;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    if (isAndroid && !_probing) {
      _probing = true;
      unawaited(refresh());
    }
    return FiraDeviceProfile.fallback(isAndroid: isAndroid);
  }

  Future<void> refresh() async {
    final probed = await FiraDeviceProfileClient.probe(forceRefresh: true);
    if (!ref.mounted) return;
    state = probed;
  }
}
