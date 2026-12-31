// Zero-FRB JSON RPC extensions for Track 6 Cross-Session Persistent Disk Block
// Cache & Cellular Prefetch Cap.
//
// Keeps exact wire compatibility with the Rust `playback` RPC namespace while
// falling back gracefully to persisted SQLite setting keys when running against
// mocks or older core builds.

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';

/// Zero-FRB query keys for persistent playback disk block cache.
const String kQueryPlaybackCacheStats = '__fira_query__:playback:cache_stats';
const String kQueryPlaybackCacheConfig = '__fira_query__:playback:cache_config';

/// Zero-FRB command keys for persistent playback disk block cache.
const String kCmdPlaybackCacheSetConfig =
    '__fira_cmd__:playback:cache_set_config';
const String kCmdPlaybackCacheClear = '__fira_cmd__:playback:cache_clear';
const String kCmdResultPlaybackCacheClear =
    '__fira_cmd_result__:playback:cache_clear';
const String kCmdPlaybackCacheSetMetered =
    '__fira_cmd__:playback:cache_set_metered';

/// Persisted SQLite fallback setting keys synced with Rust `FiraCore`.
const String kPlaybackCacheEnabledSettingKey = 'playback.cache_enabled';
const String kPlaybackCacheMaxGbSettingKey = 'playback.cache_max_gb';
const String kPlaybackCacheCellularCapMbSettingKey =
    'playback.cache_cellular_cap_mb';

/// Default and supported persistent block cache capacity options (GB).
const List<int> kDiskCacheQuotaOptionsGb = <int>[1, 2, 5, 10, 20];
const int kDefaultDiskCacheMaxGb = 2;

/// Default and supported cellular / metered prefetch cap options (MB).
const List<int> kDiskCacheCellularCapOptionsMb = <int>[
  0,
  50,
  250,
  500,
  1024,
  2048,
];
const int kDefaultDiskCacheCellularCapMb = 50;

int _cacheClearSeq = 0;

int _asInt(Object? v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? fallback;
}

double _asDouble(Object? v, [double fallback = 0.0]) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? fallback;
}

bool _asBool(Object? v, {bool fallback = false}) {
  if (v is bool) return v;
  if (v == null) return fallback;
  final norm = '$v'.trim().toLowerCase();
  if (norm == 'true' || norm == '1' || norm == 'yes' || norm == 'on') {
    return true;
  }
  if (norm == 'false' || norm == '0' || norm == 'no' || norm == 'off') {
    return false;
  }
  return fallback;
}

/// Live telemetry snapshot returned by `__fira_query__:playback:cache_stats`.
@immutable
class FiraDiskCacheStats {
  const FiraDiskCacheStats({
    this.enabled = true,
    this.maxBytes = kDefaultDiskCacheMaxGb * (1 << 30),
    this.maxGb = kDefaultDiskCacheMaxGb,
    this.usedBytes = 0,
    this.entryCount = 0,
    this.blockCount = 0,
    this.blockSizeBytes = 1048576,
    this.diskHits = 0,
    this.diskMisses = 0,
    this.diskHitRatePct = 0.0,
    this.ramWeightedBytes = 0,
    this.ramCapacityBytes = 33554432,
    this.evictedBlocks = 0,
    this.evictedBytes = 0,
    this.integrityFailures = 0,
    this.meteredActive = false,
    this.cellularCapBytes = kDefaultDiskCacheCellularCapMb * (1 << 20),
    this.cellularCapMb = kDefaultDiskCacheCellularCapMb,
    this.meteredPrefetchBytesUsed = 0,
    this.meteredDirectBytesUsed = 0,
    this.cellularCapReached = false,
    this.cacheDir = '',
    this.available = false,
  });

  final bool enabled;
  final int maxBytes;
  final int maxGb;
  final int usedBytes;
  final int entryCount;
  final int blockCount;
  final int blockSizeBytes;
  final int diskHits;
  final int diskMisses;
  final double diskHitRatePct;
  final int ramWeightedBytes;
  final int ramCapacityBytes;
  final int evictedBlocks;
  final int evictedBytes;
  final int integrityFailures;
  final bool meteredActive;
  final int cellularCapBytes;
  final int cellularCapMb;
  final int meteredPrefetchBytesUsed;
  final int meteredDirectBytesUsed;
  final bool cellularCapReached;
  final String cacheDir;

  /// `true` when loaded from the live Rust RPC (vs SQLite fallback defaults).
  final bool available;

  factory FiraDiskCacheStats.fromJson(Map<String, dynamic> json) {
    final maxGb = _asInt(json['max_gb'], kDefaultDiskCacheMaxGb).clamp(1, 50);
    final maxBytes = _asInt(json['max_bytes'], maxGb * (1 << 30));
    final capMb = _asInt(
      json['cellular_cap_mb'],
      kDefaultDiskCacheCellularCapMb,
    ).clamp(0, 2048);
    final capBytes = _asInt(json['cellular_cap_bytes'], capMb * (1 << 20));
    final hits = _asInt(json['disk_hits']);
    final misses = _asInt(json['disk_misses']);
    final computedRate = (hits + misses) > 0
        ? (hits * 100.0) / (hits + misses)
        : 0.0;

    return FiraDiskCacheStats(
      enabled: _asBool(json['enabled'], fallback: true),
      maxBytes: maxBytes,
      maxGb: maxGb,
      usedBytes: _asInt(json['used_bytes']),
      entryCount: _asInt(json['entry_count']),
      blockCount: _asInt(json['block_count']),
      blockSizeBytes: _asInt(json['block_size_bytes'], 1048576),
      diskHits: hits,
      diskMisses: misses,
      diskHitRatePct: _asDouble(json['disk_hit_rate_pct'], computedRate),
      ramWeightedBytes: _asInt(json['ram_weighted_bytes']),
      ramCapacityBytes: _asInt(json['ram_capacity_bytes'], 33554432),
      evictedBlocks: _asInt(json['evicted_blocks']),
      evictedBytes: _asInt(json['evicted_bytes']),
      integrityFailures: _asInt(json['integrity_failures']),
      meteredActive: _asBool(json['metered_active']),
      cellularCapBytes: capBytes,
      cellularCapMb: capMb,
      meteredPrefetchBytesUsed: _asInt(json['metered_prefetch_bytes_used']),
      meteredDirectBytesUsed: _asInt(json['metered_direct_bytes_used']),
      cellularCapReached: _asBool(json['cellular_cap_reached']),
      cacheDir: json['cache_dir']?.toString() ?? '',
      available: true,
    );
  }

  FiraDiskCacheStats copyWith({
    bool? enabled,
    int? maxBytes,
    int? maxGb,
    int? usedBytes,
    int? entryCount,
    int? blockCount,
    double? diskHitRatePct,
    bool? meteredActive,
    int? cellularCapBytes,
    int? cellularCapMb,
    int? meteredPrefetchBytesUsed,
    int? meteredDirectBytesUsed,
    bool? cellularCapReached,
    bool? available,
  }) => FiraDiskCacheStats(
    enabled: enabled ?? this.enabled,
    maxBytes: maxBytes ?? this.maxBytes,
    maxGb: maxGb ?? this.maxGb,
    usedBytes: usedBytes ?? this.usedBytes,
    entryCount: entryCount ?? this.entryCount,
    blockCount: blockCount ?? this.blockCount,
    blockSizeBytes: blockSizeBytes,
    diskHits: diskHits,
    diskMisses: diskMisses,
    diskHitRatePct: diskHitRatePct ?? this.diskHitRatePct,
    ramWeightedBytes: ramWeightedBytes,
    ramCapacityBytes: ramCapacityBytes,
    evictedBlocks: evictedBlocks,
    evictedBytes: evictedBytes,
    integrityFailures: integrityFailures,
    meteredActive: meteredActive ?? this.meteredActive,
    cellularCapBytes: cellularCapBytes ?? this.cellularCapBytes,
    cellularCapMb: cellularCapMb ?? this.cellularCapMb,
    meteredPrefetchBytesUsed:
        meteredPrefetchBytesUsed ?? this.meteredPrefetchBytesUsed,
    meteredDirectBytesUsed:
        meteredDirectBytesUsed ?? this.meteredDirectBytesUsed,
    cellularCapReached: cellularCapReached ?? this.cellularCapReached,
    cacheDir: cacheDir,
    available: available ?? this.available,
  );
}

/// Configuration snapshot returned by `__fira_query__:playback:cache_config`.
@immutable
class FiraDiskCacheConfig {
  const FiraDiskCacheConfig({
    this.enabled = true,
    this.maxBytes = kDefaultDiskCacheMaxGb * (1 << 30),
    this.maxGb = kDefaultDiskCacheMaxGb,
    this.cellularCapBytes = kDefaultDiskCacheCellularCapMb * (1 << 20),
    this.cellularCapMb = kDefaultDiskCacheCellularCapMb,
    this.meteredActive = false,
    this.quotaOptionsGb = kDiskCacheQuotaOptionsGb,
  });

  final bool enabled;
  final int maxBytes;
  final int maxGb;
  final int cellularCapBytes;
  final int cellularCapMb;
  final bool meteredActive;
  final List<int> quotaOptionsGb;

  factory FiraDiskCacheConfig.fromJson(Map<String, dynamic> json) {
    final maxGb = _asInt(json['max_gb'], kDefaultDiskCacheMaxGb).clamp(1, 50);
    final capMb = _asInt(
      json['cellular_cap_mb'],
      kDefaultDiskCacheCellularCapMb,
    ).clamp(0, 2048);
    final rawOptions = json['quota_options_gb'];
    final options = <int>[
      if (rawOptions is List)
        for (final o in rawOptions)
          if (_asInt(o, -1) > 0) _asInt(o),
    ];
    return FiraDiskCacheConfig(
      enabled: _asBool(json['enabled'], fallback: true),
      maxBytes: _asInt(json['max_bytes'], maxGb * (1 << 30)),
      maxGb: maxGb,
      cellularCapBytes: _asInt(json['cellular_cap_bytes'], capMb * (1 << 20)),
      cellularCapMb: capMb,
      meteredActive: _asBool(json['metered_active']),
      quotaOptionsGb: options.isEmpty ? kDiskCacheQuotaOptionsGb : options,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraDiskCacheConfig &&
          other.enabled == enabled &&
          other.maxBytes == maxBytes &&
          other.maxGb == maxGb &&
          other.cellularCapBytes == cellularCapBytes &&
          other.cellularCapMb == cellularCapMb &&
          other.meteredActive == meteredActive &&
          listEquals(other.quotaOptionsGb, quotaOptionsGb);

  @override
  int get hashCode => Object.hash(
    enabled,
    maxBytes,
    maxGb,
    cellularCapBytes,
    cellularCapMb,
    meteredActive,
    Object.hashAll(quotaOptionsGb),
  );
}

/// Result returned by `__fira_cmd_result__:playback:cache_clear`.
@immutable
class FiraDiskCacheClearResult {
  const FiraDiskCacheClearResult({
    this.freedBytes = 0,
    this.removedBlocks = 0,
    this.removedEntries = 0,
  });

  final int freedBytes;
  final int removedBlocks;
  final int removedEntries;

  factory FiraDiskCacheClearResult.fromJson(Map<String, dynamic> json) =>
      FiraDiskCacheClearResult(
        freedBytes: _asInt(json['freed_bytes']),
        removedBlocks: _asInt(json['removed_blocks']),
        removedEntries: _asInt(json['removed_entries']),
      );
}

extension FiraCacheRpcExt on FiraCoreService {
  /// Queries live persistent disk block cache telemetry, falling back cleanly
  /// to SQLite configuration keys when the RPC is unavailable.
  Future<FiraDiskCacheStats> playbackCacheStats() async {
    try {
      final raw = await getSetting(kQueryPlaybackCacheStats);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return FiraDiskCacheStats.fromJson(decoded);
        }
      }
    } catch (_) {}

    final cfg = await _loadSqliteCacheFallback();
    return FiraDiskCacheStats(
      enabled: cfg.enabled,
      maxGb: cfg.maxGb,
      maxBytes: cfg.maxBytes,
      cellularCapMb: cfg.cellularCapMb,
      cellularCapBytes: cfg.cellularCapBytes,
      available: false,
    );
  }

  /// Queries persistent disk block cache configuration with SQLite fallback.
  Future<FiraDiskCacheConfig> playbackCacheConfig() async {
    try {
      final raw = await getSetting(kQueryPlaybackCacheConfig);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return FiraDiskCacheConfig.fromJson(decoded);
        }
      }
    } catch (_) {}
    return _loadSqliteCacheFallback();
  }

  Future<FiraDiskCacheConfig> _loadSqliteCacheFallback() async {
    String? enabledRaw;
    String? maxGbRaw;
    String? capMbRaw;
    try {
      final values = await Future.wait<String?>([
        getSetting(kPlaybackCacheEnabledSettingKey),
        getSetting(kPlaybackCacheMaxGbSettingKey),
        getSetting(kPlaybackCacheCellularCapMbSettingKey),
      ]);
      enabledRaw = values[0];
      maxGbRaw = values[1];
      capMbRaw = values[2];
    } catch (_) {}

    final enabled = _asBool(enabledRaw, fallback: true);
    final parsedGb = int.tryParse(maxGbRaw?.trim() ?? '');
    final maxGb =
        (parsedGb != null && kDiskCacheQuotaOptionsGb.contains(parsedGb))
        ? parsedGb
        : kDefaultDiskCacheMaxGb;
    final parsedCapMb = int.tryParse(capMbRaw?.trim() ?? '');
    final capMb =
        (parsedCapMb != null &&
            parsedCapMb >= 0 &&
            parsedCapMb <= 2048)
        ? parsedCapMb
        : kDefaultDiskCacheCellularCapMb;

    return FiraDiskCacheConfig(
      enabled: enabled,
      maxGb: maxGb,
      maxBytes: maxGb * (1 << 30),
      cellularCapMb: capMb,
      cellularCapBytes: capMb * (1 << 20),
    );
  }

  /// Patches persistent disk block cache config via Zero-FRB RPC and keeps
  /// SQLite fallback keys in sync.
  Future<void> playbackCacheSetConfig({
    bool? enabled,
    int? maxGb,
    int? maxBytes,
    int? cellularCapMb,
    int? cellularCapBytes,
    bool? meteredActive,
    bool? resetMeteredCounters,
  }) async {
    final payload = <String, Object?>{
      'enabled': ?enabled,
      'max_gb': ?maxGb,
      'max_bytes': ?maxBytes,
      'cellular_cap_mb': ?cellularCapMb,
      'cellular_cap_bytes': ?cellularCapBytes,
      'metered_active': ?meteredActive,
      'reset_metered_counters': ?resetMeteredCounters,
    };

    try {
      await setSetting(kCmdPlaybackCacheSetConfig, jsonEncode(payload));
    } catch (_) {}

    if (enabled != null) {
      try {
        await setSetting(
          kPlaybackCacheEnabledSettingKey,
          enabled ? 'true' : 'false',
        );
      } catch (_) {}
    }
    if (maxGb != null) {
      try {
        await setSetting(kPlaybackCacheMaxGbSettingKey, '$maxGb');
      } catch (_) {}
    }
    if (cellularCapMb != null) {
      try {
        await setSetting(
          kPlaybackCacheCellularCapMbSettingKey,
          '$cellularCapMb',
        );
      } catch (_) {}
    }
  }

  /// Clears RAM + persistent disk block cache and reads back freed counts.
  Future<FiraDiskCacheClearResult> playbackCacheClear({
    bool includePinned = false,
    String? reqId,
  }) async {
    final effectiveReqId =
        reqId ??
        'cc_${DateTime.now().microsecondsSinceEpoch}_${++_cacheClearSeq}';
    try {
      await setSetting(
        kCmdPlaybackCacheClear,
        jsonEncode({
          'req_id': effectiveReqId,
          'include_pinned': includePinned,
        }),
      );
      final keyedRaw = await getSetting(
        '$kCmdResultPlaybackCacheClear:$effectiveReqId',
      );
      final raw = (keyedRaw != null && keyedRaw.trim().isNotEmpty)
          ? keyedRaw
          : await getSetting(kCmdResultPlaybackCacheClear);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return FiraDiskCacheClearResult.fromJson(decoded);
        }
      }
    } catch (_) {}
    return const FiraDiskCacheClearResult();
  }

  /// Updates the active metered/cellular state in the stream proxy cache.
  Future<void> playbackCacheSetMetered(
    bool metered, {
    bool resetCounters = false,
  }) async {
    try {
      await setSetting(
        kCmdPlaybackCacheSetMetered,
        jsonEncode({
          'metered': metered,
          'reset_counters': resetCounters,
        }),
      );
    } catch (_) {}
  }
}

/// Riverpod provider exposing live [FiraDiskCacheStats].
final playbackCacheStatsProvider = FutureProvider<FiraDiskCacheStats>(
  (ref) => ref.read(firaCoreProvider).playbackCacheStats(),
);

/// Riverpod provider exposing [FiraDiskCacheConfig] from RPC with SQLite fallback.
final playbackCacheConfigRpcProvider = FutureProvider<FiraDiskCacheConfig>(
  (ref) => ref.read(firaCoreProvider).playbackCacheConfig(),
);
