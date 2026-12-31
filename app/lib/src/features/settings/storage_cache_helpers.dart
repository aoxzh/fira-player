// Disk cache measurement, playback cache quota config, and GPU shader cache
// helpers extracted from [storage_cache_card.dart] for clean modularization.

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';

/// Persisted setting keys for playback cache quota (GAP-06 + Track 6).
const String kPlaybackCacheEnabledKey = 'playback.cache_enabled';
const String kPlaybackCacheMaxGbKey = 'playback.cache_max_gb';
const String kPlaybackCacheCellularCapMbKey = 'playback.cache_cellular_cap_mb';

/// Reserved maintenance command keys aligned with `core-orphan-reset` (#59).
const String kPurgeOrphansCmdKey = '__fira_cmd__:purge_orphans';
const String kPurgeOrphansResultKey = '__fira_cmd_result__:purge_orphans';
const String kResetAllDataCmdKey = '__fira_cmd__:reset_all_data';

/// Supported playback cache size limits in GB (aligned with Track 6 / FNTV 1.5.2).
const List<int> kPlaybackCacheQuotaOptionsGb = <int>[1, 2, 5, 10, 20];

/// Supported cellular / metered prefetch cap limits in MB (`0` = off).
const List<int> kPlaybackCacheCellularCapOptionsMb = <int>[
  0,
  50,
  250,
  500,
  1024,
  2048,
];

/// Default playback disk cache settings when unconfigured.
const bool kDefaultPlaybackCacheEnabled = true;
const int kDefaultPlaybackCacheMaxGb = 2;
const int kDefaultPlaybackCacheCellularCapMb = 50;

/// Resolved local playback disk cache configuration persisted under
/// [kPlaybackCacheEnabledKey], [kPlaybackCacheMaxGbKey], and
/// [kPlaybackCacheCellularCapMbKey].
@immutable
class PlaybackCacheConfig {
  const PlaybackCacheConfig({
    this.enabled = kDefaultPlaybackCacheEnabled,
    this.maxGb = kDefaultPlaybackCacheMaxGb,
    this.cellularCapMb = kDefaultPlaybackCacheCellularCapMb,
  });

  final bool enabled;
  final int maxGb;
  final int cellularCapMb;

  /// Effective disk cache quota in bytes (`0` when [enabled] is `false`).
  int get maxBytes => enabled ? maxGb * (1 << 30) : 0;

  /// Effective disk cache quota in MiB (`0` when [enabled] is `false`).
  int get maxMiB => enabled ? maxGb * 1024 : 0;

  /// Effective cellular/metered prefetch cap in bytes (`0` = disabled).
  int get cellularCapBytes => cellularCapMb * (1 << 20);

  factory PlaybackCacheConfig.fromRaw({
    String? enabledRaw,
    String? maxGbRaw,
    String? cellularCapMbRaw,
  }) {
    var enabled = kDefaultPlaybackCacheEnabled;
    if (enabledRaw != null && enabledRaw.trim().isNotEmpty) {
      final norm = enabledRaw.trim().toLowerCase();
      enabled = norm != 'false' && norm != '0' && norm != 'no' && norm != 'off';
    }
    final parsedGb = int.tryParse(maxGbRaw?.trim() ?? '');
    final maxGb =
        (parsedGb != null && kPlaybackCacheQuotaOptionsGb.contains(parsedGb))
        ? parsedGb
        : kDefaultPlaybackCacheMaxGb;
    final parsedCapMb = int.tryParse(cellularCapMbRaw?.trim() ?? '');
    final cellularCapMb =
        (parsedCapMb != null &&
            kPlaybackCacheCellularCapOptionsMb.contains(parsedCapMb))
        ? parsedCapMb
        : kDefaultPlaybackCacheCellularCapMb;
    return PlaybackCacheConfig(
      enabled: enabled,
      maxGb: maxGb,
      cellularCapMb: cellularCapMb,
    );
  }

  static Future<PlaybackCacheConfig> load(FiraCoreService core) async {
    try {
      final values = await Future.wait<String?>([
        core.getSetting(kPlaybackCacheEnabledKey),
        core.getSetting(kPlaybackCacheMaxGbKey),
        core.getSetting(kPlaybackCacheCellularCapMbKey),
      ]);
      return PlaybackCacheConfig.fromRaw(
        enabledRaw: values[0],
        maxGbRaw: values[1],
        cellularCapMbRaw: values[2],
      );
    } catch (_) {
      return const PlaybackCacheConfig();
    }
  }

  Future<void> save(FiraCoreService core) async {
    await core.setSetting(kPlaybackCacheEnabledKey, enabled ? 'true' : 'false');
    await core.setSetting(kPlaybackCacheMaxGbKey, '$maxGb');
    await core.setSetting(kPlaybackCacheCellularCapMbKey, '$cellularCapMb');
  }

  PlaybackCacheConfig copyWith({
    bool? enabled,
    int? maxGb,
    int? cellularCapMb,
  }) => PlaybackCacheConfig(
    enabled: enabled ?? this.enabled,
    maxGb: maxGb ?? this.maxGb,
    cellularCapMb: cellularCapMb ?? this.cellularCapMb,
  );

  @override
  bool operator ==(Object other) =>
      other is PlaybackCacheConfig &&
      other.enabled == enabled &&
      other.maxGb == maxGb &&
      other.cellularCapMb == cellularCapMb;

  @override
  int get hashCode => Object.hash(enabled, maxGb, cellularCapMb);

  @override
  String toString() =>
      'PlaybackCacheConfig(enabled: $enabled, maxGb: $maxGb, cellularCapMb: $cellularCapMb)';
}

/// Shared Riverpod provider exposing the current [PlaybackCacheConfig].
final playbackCacheConfigProvider = FutureProvider<PlaybackCacheConfig>(
  (ref) => PlaybackCacheConfig.load(ref.read(firaCoreProvider)),
);

/// Disk cache subdirectories scanned and purged by [defaultLoadFiraCacheStats]
/// and [defaultClearFiraCache] across temporary and application cache roots.
const List<String> kFiraDiskCacheDirNames = <String>[
  'fira_cache',
  'trickplay',
  'artwork',
  'fira_mpv_cache',
  'fira_mpv_shaders',
  'fira_media3_cache',
];

String _normalizeDirKey(String path) {
  final slash = path.replaceAll('\\', '/').replaceFirst(RegExp(r'/+$'), '');
  return Platform.isWindows ? slash.toLowerCase() : slash;
}

Future<List<Directory>> _resolveFiraCacheBaseDirs({
  Directory? tempDirOverride,
  Directory? appCacheDirOverride,
}) async {
  final candidates = <Directory>[];
  if (tempDirOverride != null || appCacheDirOverride != null) {
    if (tempDirOverride != null) candidates.add(tempDirOverride);
    if (appCacheDirOverride != null) candidates.add(appCacheDirOverride);
  } else {
    try {
      candidates.add(await getTemporaryDirectory());
    } catch (_) {}
    try {
      candidates.add(await getApplicationCacheDirectory());
    } catch (_) {}
  }
  final seen = <String>{};
  return [
    for (final d in candidates)
      if (seen.add(_normalizeDirKey(d.path))) d,
  ];
}

Future<(int bytes, int files)> _measureCacheDirs(
  List<Directory> bases,
  List<String> names,
) async {
  var totalBytes = 0;
  var totalFiles = 0;
  for (final base in bases) {
    for (final name in names) {
      final dir = Directory('${base.path}${Platform.pathSeparator}$name');
      if (!dir.existsSync()) continue;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            totalBytes += await entity.length();
            totalFiles++;
          } catch (_) {}
        }
      }
    }
  }
  return (totalBytes, totalFiles);
}

Future<void> _deleteCacheDirs(
  List<Directory> bases,
  List<String> names,
) async {
  for (final base in bases) {
    for (final name in names) {
      final dir = Directory('${base.path}${Platform.pathSeparator}$name');
      if (dir.existsSync()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }
}

/// Snapshot of local artwork, image, trickplay, and playback disk cache usage.
@immutable
class FiraCacheStats {
  const FiraCacheStats({
    this.imageMemoryBytes = 0,
    this.diskCacheBytes = 0,
    this.diskFileCount = 0,
  });

  final int imageMemoryBytes;
  final int diskCacheBytes;
  final int diskFileCount;

  int get totalBytes => imageMemoryBytes + diskCacheBytes;
}

/// Formats [bytes] into a concise human-readable storage size string.
String formatCacheSize(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
  return '$bytes B';
}

/// Estimates cache bytes inside temp and app-cache directories.
Future<FiraCacheStats> defaultLoadFiraCacheStats({
  Directory? tempDirOverride,
  Directory? appCacheDirOverride,
}) async {
  var memBytes = 0;
  try {
    memBytes = PaintingBinding.instance.imageCache.currentSizeBytes;
  } catch (_) {}
  var diskBytes = 0;
  var fileCount = 0;
  try {
    final bases = await _resolveFiraCacheBaseDirs(
      tempDirOverride: tempDirOverride,
      appCacheDirOverride: appCacheDirOverride,
    );
    (diskBytes, fileCount) = await _measureCacheDirs(
      bases,
      kFiraDiskCacheDirNames,
    );
  } catch (_) {}
  return FiraCacheStats(
    imageMemoryBytes: memBytes,
    diskCacheBytes: diskBytes,
    diskFileCount: fileCount,
  );
}

/// Clears Flutter in-memory image cache and Fira preview/artwork/playback cache folders.
Future<int> defaultClearFiraCache({
  Directory? tempDirOverride,
  Directory? appCacheDirOverride,
}) async {
  final before = await defaultLoadFiraCacheStats(
    tempDirOverride: tempDirOverride,
    appCacheDirOverride: appCacheDirOverride,
  );
  try {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  } catch (_) {}
  try {
    final bases = await _resolveFiraCacheBaseDirs(
      tempDirOverride: tempDirOverride,
      appCacheDirOverride: appCacheDirOverride,
    );
    await _deleteCacheDirs(bases, kFiraDiskCacheDirNames);
  } catch (_) {}
  return before.totalBytes;
}

/// Snapshot of local GPU Shader / Anime4K GLSL cache usage.
@immutable
class FiraShaderCacheStats {
  const FiraShaderCacheStats({this.bytes = 0, this.fileCount = 0});

  final int bytes;
  final int fileCount;
}

/// Temp / cache directory names storing materialized Anime4K / libplacebo GPU shaders.
const List<String> kGpuShaderCacheDirNames = <String>[
  'fira_shaders_v2',
  'fira_shaders',
  'fira_mpv_shaders',
  'gpu_shader_cache',
  'shader_cache',
];

/// Inspects GPU Shader / Anime4K cache folders inside [baseDirOverride].
Future<FiraShaderCacheStats> defaultLoadGpuShaderCacheStats({
  Directory? baseDirOverride,
}) async {
  try {
    final bases = baseDirOverride != null
        ? <Directory>[baseDirOverride]
        : await _resolveFiraCacheBaseDirs();
    final (bytes, files) = await _measureCacheDirs(
      bases,
      kGpuShaderCacheDirNames,
    );
    return FiraShaderCacheStats(bytes: bytes, fileCount: files);
  } catch (_) {
    return const FiraShaderCacheStats();
  }
}

/// Clears materialized GPU Shader / Anime4K cache folders and returns bytes freed.
Future<int> defaultClearGpuShaderCache({Directory? baseDirOverride}) async {
  final before = await defaultLoadGpuShaderCacheStats(
    baseDirOverride: baseDirOverride,
  );
  try {
    final bases = baseDirOverride != null
        ? <Directory>[baseDirOverride]
        : await _resolveFiraCacheBaseDirs();
    await _deleteCacheDirs(bases, kGpuShaderCacheDirNames);
  } catch (_) {}
  return before.bytes;
}
