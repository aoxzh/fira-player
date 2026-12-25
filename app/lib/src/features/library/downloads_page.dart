// 离线缓存与下载管理页（进度队列、取消/删除、离线空间配额与本地直放）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../player/video_player_page.dart';

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  Timer? _pollTimer;
  bool _cleaningWatched = false;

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

    final quotaOptions = const <int>[0, 10240, 20480, 51200, 102400];
    final effectiveQuota = quotaOptions.contains(storage.quotaMb)
        ? storage.quotaMb
        : 20480;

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
                    Row(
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
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${l10n.offlineDownloaded}: ${storage.completedCount}',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 170,
                          child: DropdownButtonFormField<int>(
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
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: FiraSpacing.lg),
                    Wrap(
                      spacing: FiraSpacing.md,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.wifi_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Text(
                              isZh ? '仅在 Wi-Fi 下离线下载' : 'Download on Wi-Fi only',
                              style: Theme.of(context).textTheme.bodyMedium,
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
                        ),
                        OutlinedButton.icon(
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
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: listAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('$e')),
              data: (items) {
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      l10n.offlineEmpty,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                return ListView.separated(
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
                      'cancelled' => l10n.offlineCancelled,
                      _ => l10n.offlineFailed,
                    };
                    final tone = switch (item.status) {
                      'completed' => TechBadgeTone.gold,
                      'downloading' || 'queued' => TechBadgeTone.cyan,
                      _ => TechBadgeTone.flame,
                    };
                    final progress = item.bytesTotal > 0
                        ? (item.bytesDone / item.bytesTotal).clamp(0.0, 1.0)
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
                                        ?.copyWith(fontWeight: FontWeight.w700),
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
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                            if (item.isActive) ...[
                              const SizedBox(height: FiraSpacing.xs),
                              LinearProgressIndicator(value: progress),
                            ],
                            if (item.error != null && item.error!.isNotEmpty) ...[
                              const SizedBox(height: FiraSpacing.xs),
                              Text(
                                item.error!,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.danger),
                              ),
                            ],
                            const SizedBox(height: FiraSpacing.xs),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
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
                                      style: TextStyle(color: colors.danger),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}