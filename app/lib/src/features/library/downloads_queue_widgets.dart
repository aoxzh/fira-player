// Modular widgets extracted from downloads_page.dart:
// - Bulk queue action bar (Pause All, Resume All, Retry Failed, Clear Completed)
//   with >=48dp touch targets and responsive wrapping.
// - Individual offline download card with status tag, progress bar, notices, and actions.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'downloads_page.dart' show isSourceChangedError, isWifiOnlyMeteredError;

/// Formats a byte count concisely for download storage and progress labels.
String formatDownloadBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}

/// Bulk queue action strip rendered above the download list when items exist.
/// Every button guarantees a >=48dp minimum touch target.
class DownloadsBulkActionsBar extends StatelessWidget {
  const DownloadsBulkActionsBar({
    super.key,
    required this.activeCount,
    required this.pausedCount,
    required this.failedCount,
    required this.completedCount,
    required this.busy,
    required this.onPauseAll,
    required this.onResumeAll,
    required this.onRetryFailed,
    required this.onClearCompleted,
  });

  final int activeCount;
  final int pausedCount;
  final int failedCount;
  final int completedCount;
  final bool busy;
  final VoidCallback onPauseAll;
  final VoidCallback onResumeAll;
  final VoidCallback onRetryFailed;
  final VoidCallback onClearCompleted;

  static final ButtonStyle _touchStyle = OutlinedButton.styleFrom(
    minimumSize: const Size(FiraSizes.touchTargetMin, FiraSizes.touchTargetMin),
    padding: const EdgeInsets.symmetric(
      horizontal: FiraSpacing.sm + 2,
      vertical: FiraSpacing.xs,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return Wrap(
      key: const Key('downloads_bulk_actions_bar'),
      spacing: FiraSpacing.xs,
      runSpacing: FiraSpacing.xs,
      children: [
        OutlinedButton.icon(
          key: const Key('downloads_pause_all_btn'),
          style: _touchStyle,
          onPressed: (!busy && activeCount > 0) ? onPauseAll : null,
          icon: const Icon(Icons.pause_circle_outline_rounded, size: 17),
          label: Text(
            activeCount > 0
                ? '${l10n.downloadsPauseAllBtn} ($activeCount)'
                : l10n.downloadsPauseAllBtn,
          ),
        ),
        OutlinedButton.icon(
          key: const Key('downloads_resume_all_btn'),
          style: _touchStyle,
          onPressed: (!busy && pausedCount > 0) ? onResumeAll : null,
          icon: const Icon(Icons.play_circle_outline_rounded, size: 17),
          label: Text(
            pausedCount > 0
                ? '${l10n.downloadsResumeAllBtn} ($pausedCount)'
                : l10n.downloadsResumeAllBtn,
          ),
        ),
        OutlinedButton.icon(
          key: const Key('downloads_retry_failed_btn'),
          style: _touchStyle,
          onPressed: (!busy && failedCount > 0) ? onRetryFailed : null,
          icon: const Icon(Icons.replay_rounded, size: 17),
          label: Text(
            failedCount > 0
                ? '${l10n.downloadsRetryFailedBtn} ($failedCount)'
                : l10n.downloadsRetryFailedBtn,
          ),
        ),
        OutlinedButton.icon(
          key: const Key('downloads_clear_completed_btn'),
          style: _touchStyle.copyWith(
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.disabled)
                  ? null
                  : colors.danger,
            ),
          ),
          onPressed: (!busy && completedCount > 0) ? onClearCompleted : null,
          icon: const Icon(Icons.delete_sweep_outlined, size: 17),
          label: Text(
            completedCount > 0
                ? '${l10n.downloadsClearCompletedBtn} ($completedCount)'
                : l10n.downloadsClearCompletedBtn,
          ),
        ),
      ],
    );
  }
}

/// Single offline download queue card with progress, error banners, and item actions.
class DownloadQueueItemCard extends StatelessWidget {
  const DownloadQueueItemCard({
    super.key,
    required this.item,
    required this.onPlay,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onRemove,
  });

  final FiraOfflineDownload item;
  final VoidCallback onPlay;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final statusLabel = switch (item.status) {
      'completed' => l10n.offlineDownloaded,
      'downloading' => l10n.offlineDownloading,
      'queued' => l10n.offlineQueued,
      'paused' => l10n.connectPaused,
      'cancelled' => l10n.offlineCancelled,
      _ => l10n.offlineFailed,
    };
    final tone = switch (item.status) {
      'completed' => FiraMetaTagTone.success,
      'downloading' || 'queued' => FiraMetaTagTone.accent,
      'paused' || 'cancelled' => FiraMetaTagTone.neutral,
      _ => FiraMetaTagTone.danger,
    };
    final meteredBlocked = isWifiOnlyMeteredError(item.error);
    final sourceChanged = isSourceChangedError(item.error);
    final progress = item.bytesTotal > 0
        ? (item.bytesDone / item.bytesTotal).clamp(0.0, 1.0)
        : null;

    return FiraSurfaceCard(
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
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              FiraMetaTag(label: statusLabel, tone: tone),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          Text(
            item.bytesTotal > 0
                ? '${formatDownloadBytes(item.bytesDone)} / ${formatDownloadBytes(item.bytesTotal)}'
                : formatDownloadBytes(item.bytesDone),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (item.isActive || item.isPaused) ...[
            const SizedBox(height: FiraSpacing.xs),
            LinearProgressIndicator(
              value: progress,
              color: item.isPaused ? colors.onSurfaceVariant : colors.accent,
            ),
          ],
          if (meteredBlocked) ...[
            const SizedBox(height: FiraSpacing.xs),
            _DownloadNoticeBox(
              key: Key('download_metered_notice_${item.itemId}'),
              color: colors.warning,
              icon: Icons.wifi_off_rounded,
              message: l10n.downloadsMeteredPausedNotice,
            ),
          ] else if (sourceChanged) ...[
            const SizedBox(height: FiraSpacing.xs),
            _DownloadNoticeBox(
              key: Key('download_source_changed_notice_${item.itemId}'),
              color: colors.danger,
              icon: Icons.sync_problem_rounded,
              message: l10n.downloadsSourceChangedNotice,
            ),
          ] else if (item.error != null && item.error!.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              item.error!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.danger,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.xs),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (item.status == 'completed')
                  FilledButton.tonalIcon(
                    onPressed: onPlay,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(l10n.actionPlay),
                  ),
                if (item.isActive)
                  OutlinedButton.icon(
                    key: Key('download_pause_${item.itemId}'),
                    onPressed: onPause,
                    icon: const Icon(Icons.pause_rounded, size: 18),
                    label: Text(l10n.connectPause),
                  ),
                if (item.isPaused || item.status == 'failed')
                  FilledButton.tonalIcon(
                    key: Key(
                      sourceChanged
                          ? 'download_redownload_${item.itemId}'
                          : 'download_resume_${item.itemId}',
                    ),
                    onPressed: onResume,
                    icon: Icon(
                      sourceChanged
                          ? Icons.refresh_rounded
                          : Icons.play_arrow_rounded,
                      size: 18,
                    ),
                    label: Text(
                      sourceChanged
                          ? l10n.downloadsRedownloadBtn
                          : l10n.actionResume,
                    ),
                  ),
                if (item.isActive)
                  TextButton(
                    onPressed: onCancel,
                    child: Text(l10n.connectCancel),
                  )
                else
                  TextButton(
                    onPressed: onRemove,
                    child: Text(
                      l10n.offlineRemove,
                      style: TextStyle(color: colors.danger),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DownloadNoticeBox extends StatelessWidget {
  const _DownloadNoticeBox({
    super.key,
    required this.color,
    required this.icon,
    required this.message,
  });

  final Color color;
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.sm,
        vertical: FiraSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: FiraSpacing.xs),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
