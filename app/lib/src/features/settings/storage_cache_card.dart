// GAP-06: Storage & Data Management settings card (FNTV / Plezy parity + #60).
//
// Provides:
// 1. Estimated artwork/image/trickplay cache footprint & playback cache quota.
// 2. Three clean maintenance rows:
//    (a) Clear Image & Preview Cache (with confirmation dialog & SnackBar)
//    (b) Clean Orphaned Library Items (removes stale entries from deleted sources)
//    (c) Clear All App Data (Reset) with 2-step danger confirmation dialog.
// Strictly uses design tokens and 4-locale switch helpers.

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../library/library_state.dart';
import 'settings_card_primitives.dart';

/// Persisted setting keys for playback cache quota (GAP-06).
const String kPlaybackCacheEnabledKey = 'playback.cache_enabled';
const String kPlaybackCacheMaxGbKey = 'playback.cache_max_gb';

/// Reserved maintenance command keys aligned with `core-orphan-reset` (#59).
const String kPurgeOrphansCmdKey = '__fira_cmd__:purge_orphans';
const String kPurgeOrphansResultKey = '__fira_cmd_result__:purge_orphans';
const String kResetAllDataCmdKey = '__fira_cmd__:reset_all_data';

/// Supported playback cache size limits in GB.
const List<int> kPlaybackCacheQuotaOptionsGb = <int>[1, 2, 5, 10];

/// Default playback disk cache settings when unconfigured.
const bool kDefaultPlaybackCacheEnabled = true;
const int kDefaultPlaybackCacheMaxGb = 2;

/// Resolved local playback disk cache configuration persisted under
/// [kPlaybackCacheEnabledKey] and [kPlaybackCacheMaxGbKey].
///
/// Consumed by both [StorageCacheSettingsCard] and playback engines
/// (libmpv `cache-on-disk`/`demuxer-max-bytes` and Android Media3 `SimpleCache`).
@immutable
class PlaybackCacheConfig {
  const PlaybackCacheConfig({
    this.enabled = kDefaultPlaybackCacheEnabled,
    this.maxGb = kDefaultPlaybackCacheMaxGb,
  });

  final bool enabled;
  final int maxGb;

  /// Effective disk cache quota in bytes (`0` when [enabled] is `false`).
  int get maxBytes => enabled ? maxGb * (1 << 30) : 0;

  /// Effective disk cache quota in MiB (`0` when [enabled] is `false`).
  int get maxMiB => enabled ? maxGb * 1024 : 0;

  /// Parses raw SQLite setting values with safe defaults.
  factory PlaybackCacheConfig.fromRaw({
    String? enabledRaw,
    String? maxGbRaw,
  }) {
    var enabled = kDefaultPlaybackCacheEnabled;
    if (enabledRaw != null && enabledRaw.trim().isNotEmpty) {
      final norm = enabledRaw.trim().toLowerCase();
      enabled =
          norm != 'false' && norm != '0' && norm != 'no' && norm != 'off';
    }
    var maxGb = kDefaultPlaybackCacheMaxGb;
    final parsedGb = int.tryParse(maxGbRaw?.trim() ?? '');
    if (parsedGb != null && kPlaybackCacheQuotaOptionsGb.contains(parsedGb)) {
      maxGb = parsedGb;
    }
    return PlaybackCacheConfig(enabled: enabled, maxGb: maxGb);
  }

  /// Reads the persisted playback cache configuration from [FiraCoreService].
  static Future<PlaybackCacheConfig> load(FiraCoreService core) async {
    try {
      final values = await Future.wait<String?>([
        core.getSetting(kPlaybackCacheEnabledKey),
        core.getSetting(kPlaybackCacheMaxGbKey),
      ]);
      return PlaybackCacheConfig.fromRaw(
        enabledRaw: values[0],
        maxGbRaw: values[1],
      );
    } catch (_) {
      return const PlaybackCacheConfig();
    }
  }

  /// Persists this configuration into [FiraCoreService].
  Future<void> save(FiraCoreService core) async {
    await core.setSetting(kPlaybackCacheEnabledKey, enabled ? 'true' : 'false');
    await core.setSetting(kPlaybackCacheMaxGbKey, '$maxGb');
  }

  PlaybackCacheConfig copyWith({bool? enabled, int? maxGb}) =>
      PlaybackCacheConfig(
        enabled: enabled ?? this.enabled,
        maxGb: maxGb ?? this.maxGb,
      );

  @override
  bool operator ==(Object other) =>
      other is PlaybackCacheConfig &&
      other.enabled == enabled &&
      other.maxGb == maxGb;

  @override
  int get hashCode => Object.hash(enabled, maxGb);

  @override
  String toString() =>
      'PlaybackCacheConfig(enabled: $enabled, maxGb: $maxGb)';
}

/// Shared Riverpod provider exposing the current [PlaybackCacheConfig].
final playbackCacheConfigProvider = FutureProvider<PlaybackCacheConfig>((ref) {
  return PlaybackCacheConfig.load(ref.read(firaCoreProvider));
});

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
  final unique = <Directory>[];
  final seen = <String>{};
  for (final dir in candidates) {
    if (seen.add(_normalizeDirKey(dir.path))) {
      unique.add(dir);
    }
  }
  return unique;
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

/// Estimates cache bytes inside temp and app-cache directories
/// (artwork, trickplay, previews, libmpv disk/shader caches, Media3 disk cache).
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
    final baseDirs = await _resolveFiraCacheBaseDirs(
      tempDirOverride: tempDirOverride,
      appCacheDirOverride: appCacheDirOverride,
    );
    for (final base in baseDirs) {
      for (final name in kFiraDiskCacheDirNames) {
        final dir = Directory('${base.path}${Platform.pathSeparator}$name');
        if (!dir.existsSync()) continue;
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            try {
              diskBytes += await entity.length();
              fileCount++;
            } catch (_) {}
          }
        }
      }
    }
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
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  } catch (_) {}
  try {
    final baseDirs = await _resolveFiraCacheBaseDirs(
      tempDirOverride: tempDirOverride,
      appCacheDirOverride: appCacheDirOverride,
    );
    for (final base in baseDirs) {
      for (final name in kFiraDiskCacheDirNames) {
        final dir = Directory('${base.path}${Platform.pathSeparator}$name');
        if (dir.existsSync()) {
          try {
            await dir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
  } catch (_) {}
  return before.totalBytes;
}

/// Local Dart-side plugin/source data entries wiped during Clear All App Data.
const List<String> kLocalAppDataEntries = <String>[
  'fira_kazumi',
  'fira_nsfw_online',
  'fira_iptv',
  'iptv',
  'fira_community_sources.json',
];

/// Deletes isolated Dart-side local data directories/files inside [supportDir]
/// (defaults to `getApplicationSupportDirectory()`).
Future<void> clearLocalDartAppData({Directory? supportDir}) async {
  try {
    final base = supportDir ?? await getApplicationSupportDirectory();
    if (!base.existsSync()) return;
    for (final name in kLocalAppDataEntries) {
      final path = '${base.path}${Platform.pathSeparator}$name';
      final dir = Directory(path);
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
        continue;
      }
      final file = File(path);
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } catch (_) {}
      }
    }
  } catch (_) {}
}

/// Snapshot of local GPU Shader / Anime4K GLSL cache usage (Kazumi 2.5.1 parity).
@immutable
class FiraShaderCacheStats {
  const FiraShaderCacheStats({
    this.bytes = 0,
    this.fileCount = 0,
  });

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

/// Inspects GPU Shader / Anime4K cache folders inside [baseDirOverride]
/// (defaults to `getTemporaryDirectory()` and `getApplicationCacheDirectory()`).
Future<FiraShaderCacheStats> defaultLoadGpuShaderCacheStats({
  Directory? baseDirOverride,
}) async {
  var totalBytes = 0;
  var totalFiles = 0;
  try {
    final bases = baseDirOverride != null
        ? <Directory>[baseDirOverride]
        : await _resolveFiraCacheBaseDirs();
    for (final base in bases) {
      for (final name in kGpuShaderCacheDirNames) {
        final dir = Directory('${base.path}${Platform.pathSeparator}$name');
        if (!dir.existsSync()) continue;
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            try {
              totalBytes += await entity.length();
              totalFiles++;
            } catch (_) {}
          }
        }
      }
    }
  } catch (_) {}
  return FiraShaderCacheStats(bytes: totalBytes, fileCount: totalFiles);
}

/// Clears materialized GPU Shader / Anime4K cache folders and returns bytes freed.
/// Shaders are automatically re-extracted on demand on the next playback.
Future<int> defaultClearGpuShaderCache({Directory? baseDirOverride}) async {
  final before = await defaultLoadGpuShaderCacheStats(
    baseDirOverride: baseDirOverride,
  );
  try {
    final bases = baseDirOverride != null
        ? <Directory>[baseDirOverride]
        : await _resolveFiraCacheBaseDirs();
    for (final base in bases) {
      for (final name in kGpuShaderCacheDirNames) {
        final dir = Directory('${base.path}${Platform.pathSeparator}$name');
        if (dir.existsSync()) {
          try {
            await dir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
  } catch (_) {}
  return before.bytes;
}

/// Settings card for Storage, Cache & App Data Management (`GAP-06` + #60).
class StorageCacheSettingsCard extends ConsumerStatefulWidget {
  const StorageCacheSettingsCard({
    super.key,
    this.loadCacheStats,
    this.clearCache,
    this.loadShaderCacheStats,
    this.clearShaderCache,
    this.onPurgeOrphans,
    this.onResetAllAppData,
    this.appSupportDirOverride,
  });

  /// Optional test hook for deterministic cache size inspection.
  final Future<FiraCacheStats> Function()? loadCacheStats;

  /// Optional test hook for deterministic cache clearing (returns bytes freed).
  final Future<int> Function()? clearCache;

  /// Optional test hook for deterministic GPU shader / Anime4K cache inspection.
  final Future<FiraShaderCacheStats> Function()? loadShaderCacheStats;

  /// Optional test hook for deterministic GPU shader cache clearing (returns bytes freed).
  final Future<int> Function()? clearShaderCache;

  /// Optional callback for purging orphaned library entries (returns count purged).
  final Future<int> Function()? onPurgeOrphans;

  /// Optional callback for wiping all app data & resetting library/settings.
  final Future<void> Function()? onResetAllAppData;

  /// Optional override for `getApplicationSupportDirectory()` in tests.
  final Directory? appSupportDirOverride;

  @override
  ConsumerState<StorageCacheSettingsCard> createState() =>
      _StorageCacheSettingsCardState();
}

class _StorageCacheSettingsCardState
    extends ConsumerState<StorageCacheSettingsCard> {
  FiraCacheStats _stats = const FiraCacheStats();
  FiraShaderCacheStats _shaderStats = const FiraShaderCacheStats();
  bool _loading = true;
  bool _clearing = false;
  bool _clearingShaders = false;
  bool _purgingOrphans = false;
  bool _resettingData = false;
  bool _playbackCacheEnabled = true;
  int _playbackCacheMaxGb = 2;

  @override
  void initState() {
    super.initState();
    unawaited(_hydrate());
  }

  Future<void> _hydrate() async {
    try {
      final core = ref.read(firaCoreProvider);
      final cacheConfig = await PlaybackCacheConfig.load(core);
      final stats = await (widget.loadCacheStats ?? defaultLoadFiraCacheStats)();
      final shaderStats = widget.loadShaderCacheStats != null
          ? await widget.loadShaderCacheStats!()
          : null;
      if (!mounted) return;
      setState(() {
        _playbackCacheEnabled = cacheConfig.enabled;
        _playbackCacheMaxGb = cacheConfig.maxGb;
        _stats = stats;
        if (shaderStats != null) {
          _shaderStats = shaderStats;
        }
        _loading = false;
      });
      if (widget.loadShaderCacheStats == null) {
        unawaited(_hydrateShaderStats());
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _hydrateShaderStats() async {
    try {
      final shaderStats = await defaultLoadGpuShaderCacheStats();
      if (!mounted) return;
      setState(() => _shaderStats = shaderStats);
    } catch (_) {}
  }

  Future<void> _setPlaybackCacheEnabled(bool enabled) async {
    setState(() => _playbackCacheEnabled = enabled);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(kPlaybackCacheEnabledKey, enabled ? 'true' : 'false');
      ref.invalidate(playbackCacheConfigProvider);
    } catch (_) {}
  }

  Future<void> _setPlaybackCacheMaxGb(int gb) async {
    setState(() => _playbackCacheMaxGb = gb);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(kPlaybackCacheMaxGbKey, '$gb');
      ref.invalidate(playbackCacheConfigProvider);
    } catch (_) {}
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _confirmAndClearCache() async {
    if (_clearing) return;
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final confirmed = await showFiraAdaptiveDialog<bool>(
      context: context,
      builder: (ctx) => FiraAdaptiveDialog(
        key: const Key('settings_clear_cache_dialog'),
        title: Text(
          _t(
            locale,
            en: 'Clear Image & Preview Cache?',
            zhHans: '清空封面与预览缓存？',
            zhHant: '清除封面與預覽快取？',
            ja: '画像とプレビューのキャッシュを削除しますか？',
          ),
        ),
        content: Text(
          _t(
            locale,
            en: 'Removes cached posters, backdrops, and seek preview thumbnails. Your library metadata, watch progress, and media files are never deleted.',
            zhHans: '将清空本地缓存的海报、剧照与进度条预览缩略图。不会删除片库元数据、观看进度或原始媒体文件。',
            zhHant: '將清除本機快取的海報、劇照與進度條預覽縮圖。不會刪除片庫中繼資料、觀看進度或原始媒體檔案。',
            ja: 'キャッシュされたポスター、背景画像、シークプレビューを削除します。ライブラリのメタデータ、視聴履歴、メディアファイルは削除されません。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(_t(locale, en: 'Cancel', zhHans: '取消', zhHant: '取消', ja: 'キャンセル')),
          ),
          FilledButton(
            key: const Key('settings_clear_cache_confirm_btn'),
            style: FilledButton.styleFrom(backgroundColor: colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_t(locale, en: 'Clear Cache', zhHans: '清空缓存', zhHant: '清除快取', ja: 'キャッシュを削除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      final freed = await (widget.clearCache ?? defaultClearFiraCache)();
      final nextStats = widget.loadCacheStats != null
          ? const FiraCacheStats()
          : await defaultLoadFiraCacheStats();
      if (!mounted) return;
      setState(() => _stats = nextStats);
      final freedText = formatCacheSize(freed);
      _snack(
        _t(
          locale,
          en: 'Cleared image & preview cache ($freedText freed)',
          zhHans: '已清空封面与预览缓存（释放 $freedText）',
          zhHant: '已清除封面與預覽快取（釋放 $freedText）',
          ja: '画像・プレビューキャッシュを削除しました（$freedText 解放）',
        ),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _clearShaderCache() async {
    if (_clearingShaders) return;
    final locale = Localizations.localeOf(context);
    setState(() => _clearingShaders = true);
    try {
      final freed = await (widget.clearShaderCache ??
          defaultClearGpuShaderCache)();
      final nextStats = widget.loadShaderCacheStats != null
          ? const FiraShaderCacheStats()
          : await defaultLoadGpuShaderCacheStats();
      if (!mounted) return;
      setState(() => _shaderStats = nextStats);
      final freedText = formatCacheSize(freed);
      _snack(
        _t(
          locale,
          en: 'Cleared GPU Shader / Anime4K cache ($freedText freed)',
          zhHans: '已清空 GPU 着色器 / Anime4K 缓存（释放 $freedText）',
          zhHant: '已清除 GPU 著色器 / Anime4K 快取（釋放 $freedText）',
          ja: 'GPU シェーダー / Anime4K キャッシュを削除しました（$freedText 解放）',
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _clearingShaders = false);
    }
  }

  Future<void> _purgeOrphanedItems() async {
    if (_purgingOrphans) return;
    final locale = Localizations.localeOf(context);
    setState(() => _purgingOrphans = true);
    try {
      int purged = 0;
      if (widget.onPurgeOrphans != null) {
        purged = await widget.onPurgeOrphans!();
      } else {
        final core = ref.read(firaCoreProvider);
        await core.setSetting(kPurgeOrphansCmdKey, '1');
        final rawCount = await core.getSetting(kPurgeOrphansResultKey);
        purged = int.tryParse(rawCount?.trim() ?? '') ?? 0;
      }
      if (!mounted) return;
      invalidateAllLibraryProviders(ref);
      _snack(
        purged > 0
            ? _t(
                locale,
                en: 'Cleaned $purged orphaned library items',
                zhHans: '已清理 $purged 条失效/孤立片库记录',
                zhHant: '已清理 $purged 筆失效/孤立片庫記錄',
                ja: '孤立したライブラリ項目を $purged 件削除しました',
              )
            : _t(
                locale,
                en: 'Library is clean — no orphaned items found',
                zhHans: '片库状态良好，未发现孤立残留条目',
                zhHant: '片庫狀態良好，未發現孤立殘留項目',
                ja: 'ライブラリは正常です（孤立項目はありません）',
              ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _purgingOrphans = false);
    }
  }

  Future<void> _confirmAndResetAllData() async {
    if (_resettingData) return;
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    // Step 1: Warning dialog explaining scope of reset
    final step1 = await showFiraAdaptiveDialog<bool>(
      context: context,
      builder: (ctx) => FiraAdaptiveDialog(
        key: const Key('settings_reset_data_step1_dialog'),
        title: Text(
          _t(
            locale,
            en: 'Clear All App Data?',
            zhHans: '清除所有应用数据？',
            zhHant: '清除所有應用程式資料？',
            ja: 'すべてのアプリデータを消去しますか？',
          ),
        ),
        content: Text(
          _t(
            locale,
            en: 'This will permanently erase all media sources, indexed library entries, watch history, collections, and app preferences. Your original video files on disk or NAS are never deleted.',
            zhHans: '此操作将永久清除全部媒体源、片库索引、观看记录、合集与应用设置。磁盘或 NAS 上的原始视频文件绝不会被删除。',
            zhHant: '此操作將永久清除全部媒體來源、片庫索引、觀看記錄、合集與應用程式設定。磁碟或 NAS 上的原始影片檔案絕不會被刪除。',
            ja: 'すべてのメディアソース、ライブラリ索引、視聴履歴、コレクション、アプリ設定が完全に消去されます。ディスクや NAS 上の元の動画ファイルは削除されません。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(_t(locale, en: 'Cancel', zhHans: '取消', zhHant: '取消', ja: 'キャンセル')),
          ),
          FilledButton(
            key: const Key('settings_reset_data_step1_continue_btn'),
            style: FilledButton.styleFrom(backgroundColor: colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(_t(locale, en: 'Continue', zhHans: '继续', zhHant: '繼續', ja: '続行')),
          ),
        ],
      ),
    );
    if (step1 != true || !mounted) return;

    // Step 2: Explicit checkbox confirmation before destructive wipe
    var acknowledged = false;
    final step2 = await showFiraAdaptiveDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => FiraAdaptiveDialog(
          key: const Key('settings_reset_data_step2_dialog'),
          title: Text(
            _t(
              locale,
              en: 'Final Confirmation',
              zhHans: '最终确认',
              zhHant: '最終確認',
              ja: '最終確認',
            ),
          ),
          content: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(
                    locale,
                    en: 'Are you sure you want to reset Fira Player to a clean slate?',
                    zhHans: '确定要将焰狮影院重置为初始空状态吗？',
                    zhHant: '確定要將焰獅影院重設為初始空狀態嗎？',
                    ja: 'Fira Player を初期状態にリセットしてもよろしいですか？',
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                CheckboxListTile(
                  key: const Key('settings_reset_data_confirm_checkbox'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: acknowledged,
                  onChanged: (v) => setDlgState(() => acknowledged = v ?? false),
                  title: Text(
                    _t(
                      locale,
                      en: 'I understand this cannot be undone',
                      zhHans: '我了解此操作不可撤销',
                      zhHant: '我了解此操作無法復原',
                      ja: 'この操作は元に戻せないことを理解しました',
                    ),
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(_t(locale, en: 'Cancel', zhHans: '取消', zhHant: '取消', ja: 'キャンセル')),
            ),
            FilledButton(
              key: const Key('settings_reset_data_confirm_btn'),
              style: FilledButton.styleFrom(backgroundColor: colors.danger),
              onPressed: acknowledged ? () => Navigator.of(ctx).pop(true) : null,
              child: Text(
                _t(
                  locale,
                  en: 'Reset App Data',
                  zhHans: '确认清除全部数据',
                  zhHant: '確認清除全部資料',
                  ja: 'アプリデータをリセット',
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (step2 != true || !mounted) return;

    setState(() => _resettingData = true);
    try {
      if (widget.onResetAllAppData != null) {
        await widget.onResetAllAppData!();
      } else {
        await (widget.clearCache ?? defaultClearFiraCache)();
        await ref.read(firaCoreProvider).setSetting(kResetAllDataCmdKey, '1');
        await clearLocalDartAppData(supportDir: widget.appSupportDirOverride);
      }
      if (!mounted) return;
      ref.read(nsfwVaultUnlockedProvider.notifier).lock();
      ref.read(themeModeProvider.notifier).set(ThemeMode.dark);
      ref.read(oledBlackProvider.notifier).set(false);
      ref.invalidate(officialOnlineAnimePluginProvider);
      ref.invalidate(officialIptvPluginProvider);
      ref.invalidate(officialNsfwPluginConfigProvider);
      setState(() => _stats = const FiraCacheStats());
      invalidateAllLibraryProviders(ref);
      _snack(
        _t(
          locale,
          en: 'All app data cleared successfully',
          zhHans: '已清除全部应用数据',
          zhHant: '已清除全部應用程式資料',
          ja: 'すべてのアプリデータを消去しました',
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _resettingData = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final sizeLabel = _loading ? '…' : formatCacheSize(_stats.totalBytes);
    final shaderSizeLabel =
        _loading ? '…' : formatCacheSize(_shaderStats.bytes);
    final anyBusy =
        _clearing || _clearingShaders || _purgingOrphans || _resettingData;

    return SettingsCardSurface(
      key: const Key('settings_storage_cache_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.storage_rounded,
            title: _t(
              locale,
              en: 'Storage & Data Management',
              zhHans: '存储与数据管理',
              zhHant: '儲存與資料管理',
              ja: 'ストレージとデータ管理',
            ),
            subtitle: _t(
              locale,
              en: 'Manage artwork/preview cache, playback buffer quota, orphaned entries, and app reset.',
              zhHans: '管理封面与预览图缓存、本地播放缓存配额、清理孤立片库记录及应用数据重置。',
              zhHant: '管理封面與預覽圖快取、本機播放快取配額、清理孤立片庫記錄及應用程式資料重設。',
              ja: '画像キャッシュ、再生キャッシュ上限、孤立項目のクリーンアップ、アプリリセットを管理します。',
            ),
            trailing: FiraMetaTag(
              key: const Key('settings_cache_size_badge'),
              label: sizeLabel,
              tone: FiraMetaTagTone.neutral,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          SwitchListTile(
            key: const Key('settings_playback_cache_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              _t(
                locale,
                en: 'Local Playback Cache',
                zhHans: '本地播放磁盘缓存',
                zhHant: '本機播放磁碟快取',
                ja: 'ローカル再生キャッシュ',
              ),
            ),
            subtitle: Text(
              _t(
                locale,
                en: 'Buffer upcoming video chunks to reduce NAS & remote stutters.',
                zhHans: '缓存即将播放的视频分片以减少 NAS 与远程播放卡顿。',
                zhHant: '快取即將播放的影片分片以減少 NAS 與遠端播放卡頓。',
                ja: '再生先のデータをキャッシュして NAS やリモート再生の途切れを抑えます。',
              ),
            ),
            value: _playbackCacheEnabled,
            onChanged: _setPlaybackCacheEnabled,
          ),
          if (_playbackCacheEnabled) ...[
            SettingsSubLabel(
              _t(
                locale,
                en: 'Max Playback Cache Quota',
                zhHans: '播放缓存上限',
                zhHant: '播放快取上限',
                ja: '再生キャッシュ上限',
              ),
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final gb in kPlaybackCacheQuotaOptionsGb)
                  ChoiceChip(
                    key: Key('settings_cache_quota_${gb}gb'),
                    label: Text('$gb GB'),
                    selected: _playbackCacheMaxGb == gb,
                    onSelected: (_) => _setPlaybackCacheMaxGb(gb),
                  ),
              ],
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          SettingsGroupContainer(
            children: [
              SettingsInteractiveRow(
                key: const Key('settings_clear_cache_btn'),
                icon: Icons.cleaning_services_outlined,
                title: _t(
                  locale,
                  en: 'Clear Image & Preview Cache',
                  zhHans: '清空图片与预览缓存',
                  zhHant: '清除圖片與預覽快取',
                  ja: '画像とプレビューのキャッシュを削除',
                ),
                subtitle: _loading
                    ? _t(locale, en: 'Calculating cache size…', zhHans: '正在统计缓存占用…', zhHant: '正在計算快取佔用…', ja: 'キャッシュサイズを計算中…')
                    : _t(
                        locale,
                        en: 'Estimated $sizeLabel · Memory ${formatCacheSize(_stats.imageMemoryBytes)} · Disk ${formatCacheSize(_stats.diskCacheBytes)}',
                        zhHans: '预计占用 $sizeLabel · 内存 ${formatCacheSize(_stats.imageMemoryBytes)} · 磁盘 ${formatCacheSize(_stats.diskCacheBytes)}',
                        zhHant: '預估佔用 $sizeLabel · 記憶體 ${formatCacheSize(_stats.imageMemoryBytes)} · 磁碟 ${formatCacheSize(_stats.diskCacheBytes)}',
                        ja: '推定 $sizeLabel · メモリ ${formatCacheSize(_stats.imageMemoryBytes)} · ディスク ${formatCacheSize(_stats.diskCacheBytes)}',
                      ),
                enabled: !anyBusy,
                trailing: _clearing
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                onTap: _confirmAndClearCache,
              ),
              SettingsInteractiveRow(
                key: const Key('settings_clear_shader_cache_btn'),
                icon: Icons.auto_awesome_outlined,
                title: _t(
                  locale,
                  en: 'Clear GPU Shader / Anime4K Cache',
                  zhHans: '清空 GPU 着色器 / Anime4K 缓存',
                  zhHant: '清除 GPU 著色器 / Anime4K 快取',
                  ja: 'GPU シェーダー / Anime4K キャッシュを削除',
                ),
                subtitle: _loading
                    ? _t(
                        locale,
                        en: 'Scanning shader cache directory…',
                        zhHans: '正在统计着色器缓存目录…',
                        zhHant: '正在計算著色器快取目錄…',
                        ja: 'シェーダーキャッシュを確認中…',
                      )
                    : _t(
                        locale,
                        en: '$shaderSizeLabel (${_shaderStats.fileCount} files) · Auto-rebuilt on next playback',
                        zhHans: '$shaderSizeLabel（${_shaderStats.fileCount} 个文件）· 下次播放按需自动重建',
                        zhHant: '$shaderSizeLabel（${_shaderStats.fileCount} 個檔案）· 下次播放按需自動重建',
                        ja: '$shaderSizeLabel（${_shaderStats.fileCount} ファイル）· 次回再生時に自動再生成',
                      ),
                badge: FiraMetaTag(
                  key: const Key('settings_shader_cache_size_badge'),
                  label: shaderSizeLabel,
                  tone: FiraMetaTagTone.neutral,
                ),
                enabled: !anyBusy,
                trailing: _clearingShaders
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                onTap: _clearShaderCache,
              ),
              SettingsInteractiveRow(
                key: const Key('settings_purge_orphans_btn'),
                icon: Icons.auto_delete_outlined,
                title: _t(
                  locale,
                  en: 'Clean Orphaned Library Items',
                  zhHans: '清理已删除源的孤立影片记录',
                  zhHant: '清理已刪除來源的孤立影片記錄',
                  ja: '削除済みソースの孤立項目をクリーンアップ',
                ),
                subtitle: _t(
                  locale,
                  en: 'Remove stale library entries whose media source was previously removed.',
                  zhHans: '自动清理因旧版本移除媒体源而残留在片库中的失效影片与索引。',
                  zhHant: '自動清理因舊版本移除媒體來源而殘留在片庫中的失效影片與索引。',
                  ja: '削除されたソースに紐づく古いライブラリ項目を削除します。',
                ),
                enabled: !anyBusy,
                trailing: _purgingOrphans
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                onTap: _purgeOrphanedItems,
              ),
              SettingsInteractiveRow(
                key: const Key('settings_reset_all_data_btn'),
                icon: Icons.delete_forever_outlined,
                tint: colors.danger,
                title: _t(
                  locale,
                  en: 'Clear All App Data (Reset)',
                  zhHans: '清除所有应用数据（重置）',
                  zhHant: '清除所有應用程式資料（重設）',
                  ja: 'すべてのアプリデータを消去（リセット）',
                ),
                subtitle: _t(
                  locale,
                  en: 'Wipe sources, library index, history, and settings (disk media untouched).',
                  zhHans: '清空全部媒体源、片库索引、记录与设置（不会删除本地/NAS 原始视频）。',
                  zhHant: '清空全部媒體來源、片庫索引、記錄與設定（不會刪除本機/NAS 原始影片）。',
                  ja: 'ソース・ライブラリ・履歴・設定を初期化します（元動画ファイルは保持）。',
                ),
                enabled: !anyBusy,
                trailing: _resettingData
                    ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: colors.danger))
                    : Icon(Icons.chevron_right_rounded, size: 18, color: colors.danger),
                onTap: _confirmAndResetAllData,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _t(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}
