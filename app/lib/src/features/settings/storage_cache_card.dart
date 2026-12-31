// GAP-06: Storage & Data Management settings card (FNTV / Plezy parity + #60).
//
// Delegates orphan purge & 2-step app data reset to [app_data_maintenance_actions.dart]
// and cache stats/config utilities to [storage_cache_helpers.dart].

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'app_data_maintenance_actions.dart';
import 'settings_card_primitives.dart';
import 'storage_cache_helpers.dart';
import 'storage_overview_bar.dart';

export 'app_data_maintenance_actions.dart'
    show clearLocalDartAppData, kLocalAppDataEntries;
export 'storage_cache_helpers.dart';
export 'storage_overview_bar.dart';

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
    this.offlineBytesOverride,
  });

  final Future<FiraCacheStats> Function()? loadCacheStats;
  final Future<int> Function()? clearCache;
  final Future<FiraShaderCacheStats> Function()? loadShaderCacheStats;
  final Future<int> Function()? clearShaderCache;
  final Future<int> Function()? onPurgeOrphans;
  final Future<void> Function()? onResetAllAppData;
  final Directory? appSupportDirOverride;
  final int? offlineBytesOverride;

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
  bool _clearingAllCaches = false;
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
            child: Text(
              _t(locale, en: 'Cancel', zhHans: '取消', zhHant: '取消', ja: 'キャンセル'),
            ),
          ),
          FilledButton(
            key: const Key('settings_clear_cache_confirm_btn'),
            style: FilledButton.styleFrom(backgroundColor: colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              _t(
                locale,
                en: 'Clear Cache',
                zhHans: '清空缓存',
                zhHant: '清除快取',
                ja: 'キャッシュを削除',
              ),
            ),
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
      final freed =
          await (widget.clearShaderCache ?? defaultClearGpuShaderCache)();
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

  Future<void> _clearAllCaches() async {
    if (_clearingAllCaches || _clearing || _clearingShaders) return;
    final locale = Localizations.localeOf(context);
    setState(() => _clearingAllCaches = true);
    try {
      final freedImage = await (widget.clearCache ?? defaultClearFiraCache)();
      final freedShaders =
          await (widget.clearShaderCache ?? defaultClearGpuShaderCache)();
      final nextStats = widget.loadCacheStats != null
          ? const FiraCacheStats()
          : await defaultLoadFiraCacheStats();
      final nextShaderStats = widget.loadShaderCacheStats != null
          ? const FiraShaderCacheStats()
          : await defaultLoadGpuShaderCacheStats();
      if (!mounted) return;
      setState(() {
        _stats = nextStats;
        _shaderStats = nextShaderStats;
      });
      final freedText = formatCacheSize(freedImage + freedShaders);
      _snack(
        _t(
          locale,
          en: 'Cleared all caches ($freedText freed; offline downloads & database kept)',
          zhHans: '已清空全部缓存（释放 $freedText；保留离线下载与片库数据库）',
          zhHant: '已清除全部快取（釋放 $freedText；保留離線下載與片庫資料庫）',
          ja: 'すべてのキャッシュを削除しました（$freedText 解放・オフライン保存と DB は保持）',
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _clearingAllCaches = false);
    }
  }

  Future<void> _purgeOrphanedItems() async {
    if (_purgingOrphans) return;
    setState(() => _purgingOrphans = true);
    try {
      await runPurgeOrphanMediaWithFeedback(
        context,
        ref,
        overridePurge: widget.onPurgeOrphans,
      );
    } finally {
      if (mounted) setState(() => _purgingOrphans = false);
    }
  }

  Future<void> _confirmAndResetAllData() async {
    if (_resettingData) return;
    try {
      final wiped = await confirmAndResetAllAppData(
        context,
        ref,
        requireAckCheckbox: true,
        clearNsfwDownloadQueue: false,
        onWipeStarted: () {
          if (mounted) setState(() => _resettingData = true);
        },
        overrideReset: widget.onResetAllAppData,
        clearCache: widget.clearCache ?? defaultClearFiraCache,
        supportDirProvider: widget.appSupportDirOverride != null
            ? () async => widget.appSupportDirOverride!
            : null,
      );
      if (wiped && mounted) {
        setState(() => _stats = const FiraCacheStats());
      }
    } finally {
      if (mounted && _resettingData) setState(() => _resettingData = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final sizeLabel = _loading ? '…' : formatCacheSize(_stats.totalBytes);
    final shaderSizeLabel = _loading
        ? '…'
        : formatCacheSize(_shaderStats.bytes);
    final offlineBytes =
        widget.offlineBytesOverride ??
        ref.watch(offlineStorageProvider).asData?.value.usedBytes ??
        0;
    final anyBusy =
        _clearing ||
        _clearingShaders ||
        _clearingAllCaches ||
        _purgingOrphans ||
        _resettingData;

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
          FiraStorageOverviewBar(
            imageCacheBytes: _stats.totalBytes,
            shaderCacheBytes: _shaderStats.bytes,
            offlineBytes: offlineBytes,
            loading: _loading,
            clearingAll: _clearingAllCaches,
            onClearAllCaches: anyBusy ? null : _clearAllCaches,
          ),
          const SizedBox(height: FiraSpacing.xs),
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
                    ? _t(
                        locale,
                        en: 'Calculating cache size…',
                        zhHans: '正在统计缓存占用…',
                        zhHant: '正在計算快取佔用…',
                        ja: 'キャッシュサイズを計算中…',
                      )
                    : _t(
                        locale,
                        en: 'Estimated $sizeLabel · Memory ${formatCacheSize(_stats.imageMemoryBytes)} · Disk ${formatCacheSize(_stats.diskCacheBytes)}',
                        zhHans:
                            '预计占用 $sizeLabel · 内存 ${formatCacheSize(_stats.imageMemoryBytes)} · 磁盘 ${formatCacheSize(_stats.diskCacheBytes)}',
                        zhHant:
                            '預估佔用 $sizeLabel · 記憶體 ${formatCacheSize(_stats.imageMemoryBytes)} · 磁碟 ${formatCacheSize(_stats.diskCacheBytes)}',
                        ja: '推定 $sizeLabel · メモリ ${formatCacheSize(_stats.imageMemoryBytes)} · ディスク ${formatCacheSize(_stats.diskCacheBytes)}',
                      ),
                enabled: !anyBusy,
                trailing: _clearing
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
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
                        zhHans:
                            '$shaderSizeLabel（${_shaderStats.fileCount} 个文件）· 下次播放按需自动重建',
                        zhHant:
                            '$shaderSizeLabel（${_shaderStats.fileCount} 個檔案）· 下次播放按需自動重建',
                        ja: '$shaderSizeLabel（${_shaderStats.fileCount} ファイル）· 次回再生時に自動再生成',
                      ),
                badge: FiraMetaTag(
                  key: const Key('settings_shader_cache_size_badge'),
                  label: shaderSizeLabel,
                  tone: FiraMetaTagTone.neutral,
                ),
                enabled: !anyBusy,
                trailing: _clearingShaders
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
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
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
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
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.danger,
                        ),
                      )
                    : Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.danger,
                      ),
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
  }) => FiraLocaleText.resolve(
    locale,
    en: en,
    zhHans: zhHans,
    zhHant: zhHant,
    ja: ja,
  );
}
