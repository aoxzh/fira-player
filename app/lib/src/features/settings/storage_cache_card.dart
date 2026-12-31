// GAP-06: Storage & Data Management settings card (FNTV / Plezy parity + #60).
//
// Delegates orphan purge & 2-step app data reset to [app_data_maintenance_actions.dart]
// and cache stats/config utilities to [storage_cache_helpers.dart].

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_cache_rpc_ext.dart';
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
    this.loadBlockCacheStats,
    this.clearBlockCache,
    this.onPurgeOrphans,
    this.onResetAllAppData,
    this.appSupportDirOverride,
    this.offlineBytesOverride,
  });

  final Future<FiraCacheStats> Function()? loadCacheStats;
  final Future<int> Function()? clearCache;
  final Future<FiraShaderCacheStats> Function()? loadShaderCacheStats;
  final Future<int> Function()? clearShaderCache;
  final Future<FiraDiskCacheStats> Function()? loadBlockCacheStats;
  final Future<FiraDiskCacheClearResult> Function()? clearBlockCache;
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
  FiraDiskCacheStats _blockStats = const FiraDiskCacheStats();
  bool _loading = true;
  bool _clearing = false;
  bool _clearingShaders = false;
  bool _clearingBlockCache = false;
  bool _clearingAllCaches = false;
  bool _purgingOrphans = false;
  bool _resettingData = false;
  bool _playbackCacheEnabled = true;
  int _playbackCacheMaxGb = 2;
  int _cellularCapMb = kDefaultPlaybackCacheCellularCapMb;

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
      final blockStats = widget.loadBlockCacheStats != null
          ? await widget.loadBlockCacheStats!()
          : await core.playbackCacheStats();
      final shaderStats = widget.loadShaderCacheStats != null
          ? await widget.loadShaderCacheStats!()
          : null;
      if (!mounted) return;
      setState(() {
        _playbackCacheEnabled = blockStats.available
            ? blockStats.enabled
            : cacheConfig.enabled;
        _playbackCacheMaxGb = blockStats.available
            ? blockStats.maxGb
            : cacheConfig.maxGb;
        _cellularCapMb = blockStats.available
            ? blockStats.cellularCapMb
            : cacheConfig.cellularCapMb;
        _stats = stats;
        _blockStats = blockStats;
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
    setState(() {
      _playbackCacheEnabled = enabled;
      _blockStats = _blockStats.copyWith(enabled: enabled);
    });
    try {
      await ref.read(firaCoreProvider).playbackCacheSetConfig(enabled: enabled);
      ref.invalidate(playbackCacheConfigProvider);
      ref.invalidate(playbackCacheStatsProvider);
    } catch (_) {}
  }

  Future<void> _setPlaybackCacheMaxGb(int gb) async {
    setState(() {
      _playbackCacheMaxGb = gb;
      _blockStats = _blockStats.copyWith(maxGb: gb, maxBytes: gb * (1 << 30));
    });
    try {
      await ref
          .read(firaCoreProvider)
          .playbackCacheSetConfig(maxGb: gb, maxBytes: gb * (1 << 30));
      ref.invalidate(playbackCacheConfigProvider);
      ref.invalidate(playbackCacheStatsProvider);
    } catch (_) {}
  }

  Future<void> _setCellularCapMb(int mb) async {
    final capBytes = mb * (1 << 20);
    setState(() {
      _cellularCapMb = mb;
      _blockStats = _blockStats.copyWith(
        cellularCapMb: mb,
        cellularCapBytes: capBytes,
        cellularCapReached:
            _blockStats.meteredActive &&
            (mb == 0 || _blockStats.meteredPrefetchBytesUsed >= capBytes),
      );
    });
    try {
      await ref
          .read(firaCoreProvider)
          .playbackCacheSetConfig(
            cellularCapMb: mb,
            cellularCapBytes: capBytes,
          );
      ref.invalidate(playbackCacheConfigProvider);
      ref.invalidate(playbackCacheStatsProvider);
    } catch (_) {}
  }

  Future<void> _clearBlockCache() async {
    if (_clearingBlockCache) return;
    final locale = Localizations.localeOf(context);
    setState(() => _clearingBlockCache = true);
    try {
      final result = widget.clearBlockCache != null
          ? await widget.clearBlockCache!()
          : await ref.read(firaCoreProvider).playbackCacheClear();
      final nextStats = widget.loadBlockCacheStats != null
          ? await widget.loadBlockCacheStats!()
          : await ref.read(firaCoreProvider).playbackCacheStats();
      if (!mounted) return;
      setState(() {
        _blockStats = nextStats.copyWith(
          usedBytes: widget.clearBlockCache != null ? 0 : nextStats.usedBytes,
          entryCount: widget.clearBlockCache != null ? 0 : nextStats.entryCount,
          blockCount: widget.clearBlockCache != null ? 0 : nextStats.blockCount,
        );
      });
      ref.invalidate(playbackCacheStatsProvider);
      final freedText = formatCacheSize(result.freedBytes);
      _snack(
        _t(
          locale,
          en: 'Cleared disk block cache ($freedText freed, ${result.removedBlocks} blocks)',
          zhHans: '已清空磁盘块缓存（释放 $freedText，共 ${result.removedBlocks} 块）',
          zhHant: '已清除磁碟區塊快取（釋放 $freedText，共 ${result.removedBlocks} 區塊）',
          ja: 'ディスクブロックキャッシュを削除しました（$freedText 解放・${result.removedBlocks} ブロック）',
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _clearingBlockCache = false);
    }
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
    if (_clearingAllCaches ||
        _clearing ||
        _clearingShaders ||
        _clearingBlockCache) {
      return;
    }
    final locale = Localizations.localeOf(context);
    setState(() => _clearingAllCaches = true);
    try {
      final freedImage = await (widget.clearCache ?? defaultClearFiraCache)();
      final freedShaders =
          await (widget.clearShaderCache ?? defaultClearGpuShaderCache)();
      final blockResult = widget.clearBlockCache != null
          ? await widget.clearBlockCache!()
          : await ref.read(firaCoreProvider).playbackCacheClear();
      final nextStats = widget.loadCacheStats != null
          ? const FiraCacheStats()
          : await defaultLoadFiraCacheStats();
      final nextShaderStats = widget.loadShaderCacheStats != null
          ? const FiraShaderCacheStats()
          : await defaultLoadGpuShaderCacheStats();
      final nextBlockStats = widget.loadBlockCacheStats != null
          ? await widget.loadBlockCacheStats!()
          : await ref.read(firaCoreProvider).playbackCacheStats();
      if (!mounted) return;
      setState(() {
        _stats = nextStats;
        _shaderStats = nextShaderStats;
        _blockStats = widget.clearBlockCache != null
            ? nextBlockStats.copyWith(
                usedBytes: 0,
                entryCount: 0,
                blockCount: 0,
              )
            : nextBlockStats;
      });
      ref.invalidate(playbackCacheStatsProvider);
      final freedText = formatCacheSize(
        freedImage + freedShaders + blockResult.freedBytes,
      );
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
        setState(() {
          _stats = const FiraCacheStats();
          _shaderStats = const FiraShaderCacheStats();
          _blockStats = const FiraDiskCacheStats();
        });
        ref.invalidate(playbackCacheStatsProvider);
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
        _clearingBlockCache ||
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
            blockCacheBytes: _blockStats.usedBytes,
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
            if (_blockStats.available ||
                _blockStats.usedBytes > 0 ||
                _blockStats.meteredActive)
              Container(
                key: const Key('settings_block_cache_telemetry'),
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
                padding: const EdgeInsets.all(FiraSpacing.sm + 2),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(color: colors.hairlineBorder, width: 0.75),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs + 2,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FiraMetaTag(
                          key: const Key('settings_block_cache_hit_rate'),
                          label: _t(
                            locale,
                            en: 'Hit ${_blockStats.diskHitRatePct.toStringAsFixed(1)}%',
                            zhHans: '命中 ${_blockStats.diskHitRatePct.toStringAsFixed(1)}%',
                            zhHant: '命中 ${_blockStats.diskHitRatePct.toStringAsFixed(1)}%',
                            ja: 'ヒット ${_blockStats.diskHitRatePct.toStringAsFixed(1)}%',
                          ),
                          tone: _blockStats.diskHitRatePct >= 50
                              ? FiraMetaTagTone.success
                              : FiraMetaTagTone.neutral,
                        ),
                        FiraMetaTag(
                          label:
                              '${formatCacheSize(_blockStats.usedBytes)} / ${formatCacheSize(_playbackCacheMaxGb * (1 << 30))}',
                        ),
                        if (_blockStats.meteredActive)
                          FiraMetaTag(
                            key: const Key('settings_block_cache_metered_badge'),
                            label: _t(
                              locale,
                              en: 'METERED',
                              zhHans: '蜂窝流量',
                              zhHant: '行動網路',
                              ja: '従量課金',
                            ),
                            tone: _blockStats.cellularCapReached
                                ? FiraMetaTagTone.danger
                                : FiraMetaTagTone.accent,
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      _t(
                        locale,
                        en: '${_blockStats.entryCount} entries · ${_blockStats.blockCount} blocks'
                            '${_blockStats.meteredActive ? ' · Metered prefetch ${formatCacheSize(_blockStats.meteredPrefetchBytesUsed)} / ${_cellularCapMb == 0 ? 'Off' : formatCacheSize(_cellularCapMb * (1 << 20))}' : ''}',
                        zhHans: '${_blockStats.entryCount} 个条目 · ${_blockStats.blockCount} 个数据块'
                            '${_blockStats.meteredActive ? ' · 流量预读 ${formatCacheSize(_blockStats.meteredPrefetchBytesUsed)} / ${_cellularCapMb == 0 ? '关闭' : formatCacheSize(_cellularCapMb * (1 << 20))}' : ''}',
                        zhHant: '${_blockStats.entryCount} 個項目 · ${_blockStats.blockCount} 個區塊'
                            '${_blockStats.meteredActive ? ' · 流量預讀 ${formatCacheSize(_blockStats.meteredPrefetchBytesUsed)} / ${_cellularCapMb == 0 ? '關閉' : formatCacheSize(_cellularCapMb * (1 << 20))}' : ''}',
                        ja: '${_blockStats.entryCount} エントリ · ${_blockStats.blockCount} ブロック'
                            '${_blockStats.meteredActive ? ' · 従量先読み ${formatCacheSize(_blockStats.meteredPrefetchBytesUsed)} / ${_cellularCapMb == 0 ? 'オフ' : formatCacheSize(_cellularCapMb * (1 << 20))}' : ''}',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (_blockStats.cellularCapReached) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        key: const Key('settings_block_cache_cap_reached'),
                        _t(
                          locale,
                          en: 'Metered prefetch cap reached — speculative lookahead paused (direct playback continues).',
                          zhHans: '已达流量预读上限 — 暂停后台预读（当前播放不受影响）。',
                          zhHant: '已達流量預讀上限 — 暫停背景預讀（目前播放不受影響）。',
                          ja: '従量先読み上限に到達 — 先読みを一時停止中（再生は継続）。',
                        ),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: colors.danger),
                      ),
                    ],
                  ],
                ),
              ),
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _t(
                    locale,
                    en: 'Quota',
                    zhHans: '缓存上限',
                    zhHant: '快取上限',
                    ja: 'キャッシュ上限',
                  ),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final gb in kPlaybackCacheQuotaOptionsGb)
                  ChoiceChip(
                    key: Key('settings_cache_quota_${gb}gb'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text('$gb GB'),
                    selected: _playbackCacheMaxGb == gb,
                    onSelected: (_) => _setPlaybackCacheMaxGb(gb),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs + 2),
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _t(
                    locale,
                    en: 'Cellular Cap',
                    zhHans: '流量预读上限',
                    zhHant: '流量預讀上限',
                    ja: '従量先読み上限',
                  ),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final mb in kPlaybackCacheCellularCapOptionsMb)
                  ChoiceChip(
                    key: Key('settings_cache_cellular_cap_${mb}mb'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(
                      mb == 0
                          ? _t(
                              locale,
                              en: 'Off',
                              zhHans: '关闭',
                              zhHant: '關閉',
                              ja: 'オフ',
                            )
                          : (mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB'),
                    ),
                    selected: _cellularCapMb == mb,
                    onSelected: (_) => _setCellularCapMb(mb),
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
              if (_blockStats.available || _blockStats.usedBytes > 0)
                SettingsInteractiveRow(
                  key: const Key('settings_clear_block_cache_btn'),
                  icon: Icons.layers_clear_outlined,
                  title: _t(
                    locale,
                    en: 'Clear Disk Block Cache',
                    zhHans: '清空持久化磁盘块缓存',
                    zhHant: '清除持久化磁碟區塊快取',
                    ja: 'ディスクブロックキャッシュを削除',
                  ),
                  subtitle: _t(
                    locale,
                    en: '${formatCacheSize(_blockStats.usedBytes)} across ${_blockStats.blockCount} blocks (active streams protected).',
                    zhHans:
                        '当前占用 ${formatCacheSize(_blockStats.usedBytes)}（${_blockStats.blockCount} 个块；正在播放的流受保护）。',
                    zhHant:
                        '目前佔用 ${formatCacheSize(_blockStats.usedBytes)}（${_blockStats.blockCount} 個區塊；播放中的串流受保護）。',
                    ja: '${formatCacheSize(_blockStats.usedBytes)}（${_blockStats.blockCount} ブロック・再生中ストリームは保護）。',
                  ),
                  badge: FiraMetaTag(
                    label: formatCacheSize(_blockStats.usedBytes),
                    tone: FiraMetaTagTone.neutral,
                  ),
                  enabled: !anyBusy,
                  trailing: _clearingBlockCache
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: _clearBlockCache,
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
