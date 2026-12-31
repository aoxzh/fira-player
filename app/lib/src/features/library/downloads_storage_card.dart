// Storage quota, Wi-Fi-only guard, and auto-clean/auto-download controls card
// extracted from `downloads_page.dart` to keep feature modules modular (<1000 lines).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../downloads/downloads_l10n.dart';
import 'downloads_page.dart'
    show offlineAutoCleanWatchedProvider, offlineAutoDownloadCountProvider, OfflineAutoDownloadCountNotifier;
import 'downloads_queue_widgets.dart' show formatDownloadBytes;

class DownloadsStorageCard extends ConsumerWidget {
  const DownloadsStorageCard({
    super.key,
    required this.storage,
    required this.webAndYtCompletedBytes,
    required this.webAndYtCompletedCount,
    required this.cleaningWatched,
    required this.onAutoCleanWatched,
    required this.onQuotaChanged,
  });

  final FiraOfflineStorage storage;
  final int webAndYtCompletedBytes;
  final int webAndYtCompletedCount;
  final bool cleaningWatched;
  final VoidCallback onAutoCleanWatched;
  final Future<void> Function(int quotaMb) onQuotaChanged;

  static const List<int> _quotaOptions = <int>[0, 10240, 20480, 51200, 102400];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final dlL10n = DownloadsL10n.of(context);
    final colors = context.firaColors;
    final wifiOnly = ref.watch(offlineWifiOnlyProvider);
    final autoDownloadCount = ref.watch(offlineAutoDownloadCountProvider);
    final autoCleanWatched = ref.watch(offlineAutoCleanWatchedProvider);

    final effectiveQuota = _quotaOptions.contains(storage.quotaMb)
        ? storage.quotaMb
        : 20480;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final quotaBytes = storage.quotaMb > 0
        ? storage.quotaMb * 1024 * 1024
        : 0;
    final usedFraction = quotaBytes > 0
        ? (storage.totalCommittedBytes / quotaBytes).clamp(0.0, 1.0)
        : 0.0;

    return FiraSurfaceCard(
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
                          key: const Key('downloads_storage_used_text'),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${l10n.offlineDownloaded}: ${storage.completedCount}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                        if (webAndYtCompletedCount > 0) ...[
                          const SizedBox(height: 2),
                          Text(
                            dlL10n.webAndYtUsageSummary(
                              formatDownloadBytes(webAndYtCompletedBytes),
                              webAndYtCompletedCount,
                            ),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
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
                  for (final mb in _quotaOptions)
                    DropdownMenuItem(
                      value: mb,
                      child: Text(
                        mb == 0 ? l10n.offlineUnlimited : '${mb ~/ 1024} GB',
                      ),
                    ),
                ],
                onChanged: (v) async {
                  if (v == null) return;
                  await onQuotaChanged(v);
                },
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    storageSummary,
                    const SizedBox(height: FiraSpacing.sm),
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
            const SizedBox(height: FiraSpacing.xs),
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
                mainAxisSize: compactRow ? MainAxisSize.max : MainAxisSize.min,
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
                    onChanged: (v) =>
                        ref.read(offlineWifiOnlyProvider.notifier).set(v),
                  ),
                ],
              );
              final autoCleanBtn = OutlinedButton.icon(
                key: const Key('downloads_autoclean_btn'),
                onPressed: cleaningWatched ? null : onAutoCleanWatched,
                icon: cleaningWatched
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cleaning_services_outlined, size: 17),
                label: Text(l10n.downloadsCleanWatchedBtn),
              );
              if (compactRow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    wifiToggle,
                    const SizedBox(height: FiraSpacing.xs),
                    Align(alignment: Alignment.centerRight, child: autoCleanBtn),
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
                mainAxisSize: compactAuto ? MainAxisSize.max : MainAxisSize.min,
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
                    key: const Key('downloads_auto_clean_watched_switch'),
                    value: autoCleanWatched,
                    onChanged: (v) => ref
                        .read(offlineAutoCleanWatchedProvider.notifier)
                        .set(v),
                  ),
                ],
              );
              final autoCountDropdown = DropdownButtonFormField<int>(
                key: const Key('downloads_auto_download_count_dropdown'),
                initialValue: autoDownloadCount,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l10n.downloadsAutoDownloadLabel,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final count
                      in OfflineAutoDownloadCountNotifier.allowedCounts)
                    DropdownMenuItem(
                      value: count,
                      child: Text(
                        count == 0
                            ? l10n.downloadsAutoDownloadOff
                            : l10n.downloadsAutoDownloadNextCount(count),
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  ref.read(offlineAutoDownloadCountProvider.notifier).set(v);
                },
              );
              if (compactAuto) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    autoCleanToggle,
                    const SizedBox(height: FiraSpacing.xs),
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
    );
  }
}
