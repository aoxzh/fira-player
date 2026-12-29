// 离线缓存与下载管理页（进度队列、批量控制、取消/删除、离线空间配额与本地直放）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../player/video_player_page.dart';
import 'downloads_queue_widgets.dart';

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

bool isSourceChangedError(String? error) =>
    error != null && error.toLowerCase().contains('source_changed');

enum _DownloadFilter { all, active, completed }

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  Timer? _pollTimer;
  bool _cleaningWatched = false;
  bool _bulkBusy = false;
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

  void _refresh() {
    ref.invalidate(offlineDownloadsProvider);
    ref.invalidate(offlineStorageProvider);
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _autoCleanWatched() async {
    if (_cleaningWatched) return;
    setState(() => _cleaningWatched = true);
    final l10n = AppLocalizations.of(context);
    try {
      final cleanedIds = await ref
          .read(firaCoreProvider)
          .autoCleanWatchedDownloads();
      _refresh();
      if (!mounted) return;
      _snack(
        cleanedIds.isEmpty
            ? l10n.downloadsNoWatchedToClean
            : l10n.downloadsCleanedCount(cleanedIds.length),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _cleaningWatched = false);
    }
  }

  Future<void> _playOffline(FiraOfflineDownload item) async {
    final core = ref.read(firaCoreProvider);
    final target = await core.resolvePlayback(item.itemId);
    if (!mounted || target == null) return;
    var effectiveProfileId =
        target.profileId ??
        ref.read(activeFamilyProfileProvider).asData?.value.id;
    if (effectiveProfileId == null) {
      try {
        effectiveProfileId = (await core.getActiveProfile()).id;
      } catch (_) {}
    }
    if (!mounted) return;
    final scopedTarget = target.profileId != null
        ? target
        : target.copyWith(profileId: effectiveProfileId);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(target: scopedTarget),
      ),
    );
  }

  Future<void> _pauseDownload(FiraOfflineDownload item) async {
    try {
      await ref.read(firaCoreProvider).offlinePause(item.itemId);
      _refresh();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _resumeDownload(FiraOfflineDownload item) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(firaCoreProvider).offlineResume(item.itemId);
      _refresh();
    } catch (e) {
      final errText = '$e';
      _snack(
        isWifiOnlyMeteredError(errText)
            ? l10n.downloadsMeteredResumeBlocked
            : errText,
      );
    }
  }

  Future<void> _runBulkAction(
    List<FiraOfflineDownload> targets, {
    required Future<void> Function(FiraCoreService core, FiraOfflineDownload d)
    operation,
    required String Function(AppLocalizations l10n, int count) successMsg,
  }) async {
    if (_bulkBusy) return;
    final l10n = AppLocalizations.of(context);
    if (targets.isEmpty) {
      _snack(l10n.downloadsBulkNoneAffected);
      return;
    }
    setState(() => _bulkBusy = true);
    var succeeded = 0;
    String? firstError;
    try {
      final core = ref.read(firaCoreProvider);
      for (final item in targets) {
        try {
          await operation(core, item);
          succeeded++;
        } catch (e) {
          firstError ??= '$e';
        }
      }
      _refresh();
      if (!mounted) return;
      if (succeeded > 0) {
        _snack(successMsg(l10n, succeeded));
      } else if (firstError != null) {
        _snack(
          isWifiOnlyMeteredError(firstError)
              ? l10n.downloadsMeteredResumeBlocked
              : firstError,
        );
      } else {
        _snack(l10n.downloadsBulkNoneAffected);
      }
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final bottomPad = MediaQuery.paddingOf(context).bottom + FiraSpacing.lg;
    final listAsync = ref.watch(offlineDownloadsProvider);
    final allItems = listAsync.asData?.value ?? const <FiraOfflineDownload>[];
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
    final committedBytes = storage.totalCommittedBytes;
    final usedFraction = quotaBytes > 0
        ? (committedBytes / quotaBytes).clamp(0.0, 1.0)
        : 0.0;

    final activeItems = allItems.where((d) => d.isActive).toList(growable: false);
    final pausedItems = allItems.where((d) => d.isPaused).toList(growable: false);
    final failedItems = allItems
        .where((d) => d.status == 'failed' || d.status == 'cancelled')
        .toList(growable: false);
    final completedItems = allItems
        .where((d) => d.status == 'completed')
        .toList(growable: false);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: FiraPageHeader(
                leading: canPop
                    ? IconButton(
                        key: const Key('downloads_back_btn'),
                        tooltip: l10n.playerBack,
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                      )
                    : null,
                title: l10n.offlineTitle,
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  gutter,
                  FiraSpacing.xs,
                ),
                actions: [
                  IconButton(
                    key: const Key('downloads_refresh_btn'),
                    tooltip: l10n.connectRefresh,
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xs,
                  gutter,
                  FiraSpacing.xs,
                ),
                child: FiraSurfaceCard(
                padding: const EdgeInsets.all(FiraSpacing.sm + 2),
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
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: FiraSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${l10n.offlineUsed}: ${formatDownloadBytes(storage.usedBytes)} · ${l10n.downloadsReservedLabel}: ${formatDownloadBytes(storage.reservedBytes)}',
                                    key: const Key(
                                      'downloads_storage_used_text',
                                    ),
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
                                    : colors.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Divider(height: FiraSpacing.sm),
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
                                l10n.downloadsWifiOnlyToggle,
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
                          label: Text(l10n.downloadsCleanWatchedBtn),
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
                    const SizedBox(height: FiraSpacing.xs),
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
                                l10n.downloadsAutoCleanWatchedToggle,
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
                            labelText: l10n.downloadsAutoDownloadLabel,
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
                                      ? l10n.downloadsAutoDownloadOff
                                      : l10n.downloadsAutoDownloadNextCount(
                                          count,
                                        ),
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
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.libraryAll),
                        selected: _filter == _DownloadFilter.all,
                        onSelected: (_) =>
                            setState(() => _filter = _DownloadFilter.all),
                      ),
                      ChoiceChip(
                        label: Text(l10n.downloadsFilterActive),
                        selected: _filter == _DownloadFilter.active,
                        onSelected: (_) =>
                            setState(() => _filter = _DownloadFilter.active),
                      ),
                      ChoiceChip(
                        label: Text(l10n.downloadsFilterCompleted),
                        selected: _filter == _DownloadFilter.completed,
                        onSelected: (_) =>
                            setState(() => _filter = _DownloadFilter.completed),
                      ),
                      if (allItems.isNotEmpty)
                        DownloadsBulkActionsBar(
                          activeCount: activeItems.length,
                          pausedCount: pausedItems.length,
                          failedCount: failedItems.length,
                          completedCount: completedItems.length,
                          busy: _bulkBusy,
                          onPauseAll: () => unawaited(
                            _runBulkAction(
                              activeItems,
                              operation: (core, d) =>
                                  core.offlinePause(d.itemId),
                              successMsg: (l, n) =>
                                  l.downloadsBulkPausedCount(n),
                            ),
                          ),
                          onResumeAll: () => unawaited(
                            _runBulkAction(
                              pausedItems,
                              operation: (core, d) =>
                                  core.offlineResume(d.itemId),
                              successMsg: (l, n) =>
                                  l.downloadsBulkResumedCount(n),
                            ),
                          ),
                          onRetryFailed: () => unawaited(
                            _runBulkAction(
                              failedItems,
                              operation: (core, d) =>
                                  core.offlineResume(d.itemId),
                              successMsg: (l, n) =>
                                  l.downloadsBulkRetriedCount(n),
                            ),
                          ),
                          onClearCompleted: () => unawaited(
                            _runBulkAction(
                              completedItems,
                              operation: (core, d) =>
                                  core.offlineRemove(d.itemId),
                              successMsg: (l, n) =>
                                  l.downloadsBulkClearedCount(n),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            ...listAsync.when(
              loading: () => const [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
              error: (e, _) => [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: Text('$e')),
                ),
              ],
              data: (loadedItems) {
                final items = switch (_filter) {
                  _DownloadFilter.all => loadedItems,
                  _DownloadFilter.active => loadedItems
                      .where((d) => d.isActive || d.isPaused)
                      .toList(growable: false),
                  _DownloadFilter.completed => loadedItems
                      .where((d) => d.status == 'completed')
                      .toList(growable: false),
                };
                if (items.isEmpty) {
                  return [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Padding(
                        padding: EdgeInsets.only(bottom: bottomPad),
                        child: FiraEmptyState(
                          key: ValueKey('dl_empty_${_filter.name}'),
                          pose: FiraMascotPose.happy,
                          title: l10n.offlineEmpty,
                        ),
                      ),
                    ),
                  ];
                }
                return [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, bottomPad),
                    sliver: SliverList.separated(
                      key: ValueKey('dl_list_${_filter.name}_${items.length}'),
                      itemCount: items.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: FiraSpacing.sm),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return DownloadQueueItemCard(
                          item: item,
                          onPlay: () => unawaited(_playOffline(item)),
                          onPause: () => unawaited(_pauseDownload(item)),
                          onResume: () => unawaited(_resumeDownload(item)),
                          onCancel: () => unawaited(() async {
                            await ref
                                .read(firaCoreProvider)
                                .offlineCancel(item.itemId);
                            _refresh();
                          }()),
                          onRemove: () => unawaited(() async {
                            await ref
                                .read(firaCoreProvider)
                                .offlineRemove(item.itemId);
                            _refresh();
                          }()),
                        );
                      },
                    ),
                  ),
                ];
              },
            ),
          ],
        ),
      ),
    );
  }
}
