// 离线缓存与下载管理页（进度队列、取消/删除、离线空间配额与本地直放）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../player/video_player_page.dart';

/// Auto-download next N unwatched episodes preference (`offline.auto_download_count`).
final offlineAutoDownloadCountProvider =
    NotifierProvider<OfflineAutoDownloadCountNotifier, int>(
      OfflineAutoDownloadCountNotifier.new,
    );

class OfflineAutoDownloadCountNotifier extends Notifier<int> {
  static const String settingKey = 'offline.auto_download_count';
  static const List<int> allowedCounts = <int>[0, 1, 3, 5, 10];
  bool _loaded = false;

  @override
  int build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return 3;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      final parsed = int.tryParse(saved?.trim() ?? '');
      if (parsed != null && allowedCounts.contains(parsed)) {
        state = parsed;
      }
    } catch (_) {}
  }

  Future<void> set(int count) async {
    final normalized = allowedCounts.contains(count) ? count : 3;
    state = normalized;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(settingKey, '$normalized');
    } catch (_) {}
  }
}

/// Auto-clean watched offline downloads toggle (`offline.auto_clean_watched`).
final offlineAutoCleanWatchedProvider =
    NotifierProvider<OfflineAutoCleanWatchedNotifier, bool>(
      OfflineAutoCleanWatchedNotifier.new,
    );

class OfflineAutoCleanWatchedNotifier extends Notifier<bool> {
  static const String settingKey = 'offline.auto_clean_watched';
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      if (saved == 'true' || saved == '1') {
        state = true;
      } else if (saved == 'false' || saved == '0') {
        state = false;
      }
    } catch (_) {}
  }

  Future<void> set(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(settingKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }
}

bool isWifiOnlyMeteredError(String? error) =>
    error != null && error.toLowerCase().contains('wifi_only_metered');

enum _DownloadFilter { all, active, completed }

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  Timer? _pollTimer;
  bool _cleaningWatched = false;
  _DownloadFilter _filter = _DownloadFilter.all;

  @override
  void initState() {
    super.initState();
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final list = ref.read(offlineDownloadsProvider).asData?.value;
      if (list != null && list.any((d) => d.isActive)) {
        ref.invalidate(offlineDownloadsProvider);
        ref.invalidate(offlineStorageProvider);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    return '${(bytes / mb).toStringAsFixed(1)} MB';
  }

  void _refresh() {
    ref.invalidate(offlineDownloadsProvider);
    ref.invalidate(offlineStorageProvider);
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _autoCleanWatched() async {
    if (_cleaningWatched) return;
    setState(() => _cleaningWatched = true);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final cleanedIds = await ref
          .read(firaCoreProvider)
          .autoCleanWatchedDownloads();
      _refresh();
      if (!mounted) return;
      final msg = cleanedIds.isEmpty
          ? (isZh ? '没有可清理的已观看离线缓存' : 'No watched downloads to clean')
          : (isZh
                ? '已清理 ${cleanedIds.length} 个已观看离线缓存'
                : 'Cleaned ${cleanedIds.length} watched downloads');
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _cleaningWatched = false);
    }
  }

  Future<void> _playOffline(FiraOfflineDownload item) async {
    final target = await ref.read(firaCoreProvider).resolvePlayback(item.itemId);
    if (!mounted) return;
    if (target == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(target: target),
      ),
    );
  }

  Future<void> _pauseDownload(FiraOfflineDownload item) async {
    try {
      await ref.read(firaCoreProvider).offlinePause(item.itemId);
      _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  Future<void> _resumeDownload(FiraOfflineDownload item) async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      await ref.read(firaCoreProvider).offlineResume(item.itemId);
      _refresh();
    } catch (e) {
      if (!mounted) return;
      final errText = '$e';
      final msg = isWifiOnlyMeteredError(errText)
          ? (isZh
                ? '当前为计量/蜂窝网络且已开启「仅 Wi-Fi 下载」，无法继续。请连接 Wi-Fi 或关闭该开关。'
                : 'Download blocked on metered network while Wi-Fi-only is enabled. Connect to Wi-Fi or turn off Wi-Fi-only to resume.')
          : errText;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final listAsync = ref.watch(offlineDownloadsProvider);
    final storage =
        ref.watch(offlineStorageProvider).asData?.value ??
        const FiraOfflineStorage();
    final wifiOnly = ref.watch(offlineWifiOnlyProvider);
    final autoDownloadCount = ref.watch(offlineAutoDownloadCountProvider);
    final autoCleanWatched = ref.watch(offlineAutoCleanWatchedProvider);

    final quotaOptions = const <int>[0, 10240, 20480, 51200, 102400];
    final effectiveQuota = quotaOptions.contains(storage.quotaMb)
        ? storage.quotaMb
        : 20480;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final quotaBytes = storage.quotaMb > 0
        ? storage.quotaMb * 1024 * 1024
        : 0;
    final usedFraction = quotaBytes > 0
        ? (storage.usedBytes / quotaBytes).clamp(0.0, 1.0)
        : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.offlineTitle),
        actions: [
          IconButton(
            tooltip: l10n.connectRefresh,
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final compact = constraints.maxWidth < 440;
                        final storageSummary = Row(
                          children: [
                            Icon(
                              Icons.download_for_offline_rounded,
                              color: colors.cinemaCyan,
                            ),
                            const SizedBox(width: FiraSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${l10n.offlineUsed}: ${_fmtBytes(storage.usedBytes)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${l10n.offlineDownloaded}: ${storage.completedCount}',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                        final quotaDropdown = DropdownButtonFormField<int>(
                          initialValue: effectiveQuota,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: l10n.offlineQuota,
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                          items: [
                            for (final mb in quotaOptions)
                              DropdownMenuItem(
                                value: mb,
                                child: Text(
                                  mb == 0
                                      ? l10n.offlineUnlimited
                                      : '${mb ~/ 1024} GB',
                                ),
                              ),
                          ],
                          onChanged: (v) async {
                            if (v == null) return;
                            await ref
                                .read(firaCoreProvider)
                                .offlineSetQuotaMb(v);
                            _refresh();
                          },
                        );
                        if (compact) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              storageSummary,
                              const SizedBox(height: FiraSpacing.md),
                              quotaDropdown,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: storageSummary),
                            const SizedBox(width: FiraSpacing.md),
                            SizedBox(width: 170, child: quotaDropdown),
                          ],
                        );
                      },
                    ),
                    if (quotaBytes > 0) ...[
                      const SizedBox(height: FiraSpacing.sm),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                        child: Container(
                          height: 5,
                          color: colors.surfaceVariant,
                          alignment: Alignment.centerLeft,
                          child: AnimatedFractionallySizedBox(
                            duration: disableAnimations
                                ? Duration.zero
                                : FiraDurations.normal,
                            curve: Curves.easeOutCubic,
                            widthFactor: usedFraction,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: usedFraction > 0.85
                                    ? colors.danger
                                    : colors.cinemaCyan,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Divider(height: FiraSpacing.lg),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final compactRow = constraints.maxWidth < 460;
                        final wifiToggle = Row(
                          mainAxisSize: compactRow
                              ? MainAxisSize.max
                              : MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.wifi_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Flexible(
                              child: Text(
                                isZh
                                    ? '仅在 Wi-Fi 下离线下载'
                                    : 'Download on Wi-Fi only',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Switch(
                              key: const Key('downloads_wifi_only_switch'),
                              value: wifiOnly,
                              onChanged: (v) => ref
                                  .read(offlineWifiOnlyProvider.notifier)
                                  .set(v),
                            ),
                          ],
                        );
                        final autoCleanBtn = OutlinedButton.icon(
                          key: const Key('downloads_autoclean_btn'),
                          onPressed: _cleaningWatched
                              ? null
                              : _autoCleanWatched,
                          icon: _cleaningWatched
                              ? const SizedBox.square(
                                  dimension: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.cleaning_services_outlined,
                                  size: 17,
                                ),
                          label: Text(
                            isZh ? '清理已看缓存' : 'Auto-clean watched',
                          ),
                        );
                        if (compactRow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              wifiToggle,
                              const SizedBox(height: FiraSpacing.xs),
                              Align(
                                alignment: Alignment.centerRight,
                                child: autoCleanBtn,
                              ),
                            ],
                          );
                        }
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: wifiToggle),
                            const SizedBox(width: FiraSpacing.md),
                            autoCleanBtn,
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final compactAuto = constraints.maxWidth < 460;
                        final autoCleanToggle = Row(
                          mainAxisSize: compactAuto
                              ? MainAxisSize.max
                              : MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.auto_delete_outlined,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Flexible(
                              child: Text(
                                isZh
                                    ? '看完后自动清理缓存'
                                    : 'Auto-clean watched downloads',
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Switch(
                              key: const Key(
                                'downloads_auto_clean_watched_switch',
                              ),
                              value: autoCleanWatched,
                              onChanged: (v) => ref
                                  .read(
                                    offlineAutoCleanWatchedProvider.notifier,
                                  )
                                  .set(v),
                            ),
                          ],
                        );
                        final autoCountDropdown = DropdownButtonFormField<int>(
                          key: const Key(
                            'downloads_auto_download_count_dropdown',
                          ),
                          initialValue: autoDownloadCount,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: isZh
                                ? '自动缓存未看集数'
                                : 'Auto-download next unwatched',
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                          items: [
                            for (final count
                                in OfflineAutoDownloadCountNotifier
                                    .allowedCounts)
                              DropdownMenuItem(
                                value: count,
                                child: Text(
                                  count == 0
                                      ? (isZh ? '关闭' : 'Off')
                                      : (isZh ? '后续 $count 集' : 'Next $count'),
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            ref
                                .read(offlineAutoDownloadCountProvider.notifier)
                                .set(v);
                          },
                        );
                        if (compactAuto) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              autoCleanToggle,
                              const SizedBox(height: FiraSpacing.sm),
                              autoCountDropdown,
                            ],
                          );
                        }
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(child: autoCleanToggle),
                            const SizedBox(width: FiraSpacing.md),
                            SizedBox(width: 210, child: autoCountDropdown),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              0,
              FiraSpacing.lg,
              FiraSpacing.sm,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: FiraSpacing.xs,
                children: [
                  ChoiceChip(
                    label: Text(isZh ? '全部' : 'All'),
                    selected: _filter == _DownloadFilter.all,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.all),
                  ),
                  ChoiceChip(
                    label: Text(isZh ? '下载中' : 'Active'),
                    selected: _filter == _DownloadFilter.active,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.active),
                  ),
                  ChoiceChip(
                    label: Text(isZh ? '已完成' : 'Completed'),
                    selected: _filter == _DownloadFilter.completed,
                    onSelected: (_) =>
                        setState(() => _filter = _DownloadFilter.completed),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: listAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('$e')),
              data: (allItems) {
                final items = switch (_filter) {
                  _DownloadFilter.all => allItems,
                  _DownloadFilter.active => allItems
                      .where((d) => d.isActive || d.isPaused)
                      .toList(growable: false),
                  _DownloadFilter.completed => allItems
                      .where((d) => d.status == 'completed')
                      .toList(growable: false),
                };
                final Widget content = items.isEmpty
                    ? FiraEmptyState(
                        key: ValueKey('dl_empty_${_filter.name}'),
                        pose: FiraMascotPose.happy,
                        title: l10n.offlineEmpty,
                      )
                    : ListView.separated(
                        key: ValueKey(
                          'dl_list_${_filter.name}_${items.length}',
                        ),
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.lg,
                          0,
                          FiraSpacing.lg,
                          FiraSpacing.lg,
                        ),
                        itemCount: items.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: FiraSpacing.sm),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final statusLabel = switch (item.status) {
                            'completed' => l10n.offlineDownloaded,
                            'downloading' => l10n.offlineDownloading,
                            'queued' => l10n.offlineQueued,
                            'paused' => isZh ? '已暂停' : 'Paused',
                            'cancelled' => l10n.offlineCancelled,
                            _ => l10n.offlineFailed,
                          };
                          final tone = switch (item.status) {
                            'completed' => TechBadgeTone.gold,
                            'downloading' || 'queued' => TechBadgeTone.cyan,
                            'paused' => TechBadgeTone.neutral,
                            _ => TechBadgeTone.flame,
                          };
                          final meteredBlocked = isWifiOnlyMeteredError(
                            item.error,
                          );
                          final progress = item.bytesTotal > 0
                              ? (item.bytesDone / item.bytesTotal).clamp(
                                  0.0,
                                  1.0,
                                )
                              : null;
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(FiraSpacing.md),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: FiraSpacing.sm),
                                      TechBadge(label: statusLabel, tone: tone),
                                    ],
                                  ),
                                  const SizedBox(height: FiraSpacing.xs),
                                  Text(
                                    item.bytesTotal > 0
                                        ? '${_fmtBytes(item.bytesDone)} / ${_fmtBytes(item.bytesTotal)}'
                                        : _fmtBytes(item.bytesDone),
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                  if (item.isActive || item.isPaused) ...[
                                    const SizedBox(height: FiraSpacing.xs),
                                    LinearProgressIndicator(
                                      value: progress,
                                      color: item.isPaused
                                          ? colors.onSurfaceVariant
                                          : null,
                                    ),
                                  ],
                                  if (meteredBlocked) ...[
                                    const SizedBox(height: FiraSpacing.xs),
                                    Container(
                                      key: Key(
                                        'download_metered_notice_${item.itemId}',
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: FiraSpacing.sm,
                                        vertical: FiraSpacing.xs,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.flameGold.withValues(
                                          alpha: 0.12,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          FiraRadius.sm,
                                        ),
                                        border: Border.all(
                                          color: colors.flameGold.withValues(
                                            alpha: 0.4,
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            Icons.wifi_off_rounded,
                                            size: 16,
                                            color: colors.flameGold,
                                          ),
                                          const SizedBox(width: FiraSpacing.xs),
                                          Expanded(
                                            child: Text(
                                              isZh
                                                  ? '当前为计量/蜂窝网络，已因「仅 Wi-Fi 下载」暂停。连接 Wi-Fi 或关闭该开关后可继续。'
                                                  : 'Paused on metered network while Wi-Fi-only is enabled. Connect to Wi-Fi or turn off Wi-Fi-only to resume.',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: colors.flameGold,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ] else if (item.error != null &&
                                      item.error!.isNotEmpty) ...[
                                    const SizedBox(height: FiraSpacing.xs),
                                    Text(
                                      item.error!,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: colors.danger),
                                    ),
                                  ],
                                  const SizedBox(height: FiraSpacing.xs),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: Wrap(
                                      alignment: WrapAlignment.end,
                                      spacing: FiraSpacing.xs,
                                      runSpacing: FiraSpacing.xs,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        if (item.status == 'completed')
                                          FilledButton.tonalIcon(
                                            onPressed: () => _playOffline(item),
                                            icon: const Icon(
                                              Icons.play_arrow_rounded,
                                              size: 18,
                                            ),
                                            label: Text(l10n.actionPlay),
                                          ),
                                        if (item.isActive)
                                          OutlinedButton.icon(
                                            key: Key(
                                              'download_pause_${item.itemId}',
                                            ),
                                            onPressed: () =>
                                                _pauseDownload(item),
                                            icon: const Icon(
                                              Icons.pause_rounded,
                                              size: 18,
                                            ),
                                            label: Text(
                                              isZh ? '暂停' : 'Pause',
                                            ),
                                          ),
                                        if (item.isPaused ||
                                            item.status == 'failed')
                                          FilledButton.tonalIcon(
                                            key: Key(
                                              'download_resume_${item.itemId}',
                                            ),
                                            onPressed: () =>
                                                _resumeDownload(item),
                                            icon: const Icon(
                                              Icons.play_arrow_rounded,
                                              size: 18,
                                            ),
                                            label: Text(
                                              isZh ? '继续' : 'Resume',
                                            ),
                                          ),
                                        if (item.isActive)
                                          TextButton(
                                            onPressed: () async {
                                              await ref
                                                  .read(firaCoreProvider)
                                                  .offlineCancel(item.itemId);
                                              _refresh();
                                            },
                                            child: Text(l10n.connectCancel),
                                          )
                                        else
                                          TextButton(
                                            onPressed: () async {
                                              await ref
                                                  .read(firaCoreProvider)
                                                  .offlineRemove(item.itemId);
                                              _refresh();
                                            },
                                            child: Text(
                                              l10n.offlineRemove,
                                              style: TextStyle(
                                                color: colors.danger,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                return AnimatedSwitcher(
                  duration: disableAnimations
                      ? Duration.zero
                      : FiraDurations.fast,
                  switchInCurve: Curves.easeOutCubic,
                  child: content,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}