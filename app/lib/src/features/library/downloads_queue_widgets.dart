// Modular widgets for Offline Downloads Queue UX:
// - Bulk queue action bar (Pause All, Resume All, Retry Failed, Clear Completed)
//   with >=48dp touch targets and responsive wrapping.
// - Unified download item cards for Library, Web Sniffer, and `yt-download` (`yt-dlp`).
// - Shared delete confirmation dialog and right-click / long-press file actions
//   (Copy path, Show in folder via reveal_file.dart, Open with default app).

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_yt_download_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/reveal_file.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../downloads/downloads_l10n.dart';
import '../downloads/offline_web_download_manager.dart';
import 'downloads_page.dart' show isSourceChangedError, isWifiOnlyMeteredError;

/// Formats a byte count concisely for download storage and progress labels.
String formatDownloadBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  const kb = 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
  return '$bytes B';
}

/// Formats `yt-dlp` transfer speed & ETA concisely (e.g. `4.2 MB/s · ETA 01:15`).
String formatDownloadSpeedEta({int? speedBps, int? etaSeconds}) {
  final parts = <String>[];
  if (speedBps != null && speedBps > 0) {
    parts.add('${formatDownloadBytes(speedBps)}/s');
  }
  if (etaSeconds != null && etaSeconds >= 0) {
    final h = etaSeconds ~/ 3600;
    final m = (etaSeconds % 3600) ~/ 60;
    final s = etaSeconds % 60;
    final eta = h > 0
        ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    parts.add('ETA $eta');
  }
  return parts.join(' · ');
}

/// Opens a downloaded local file in the platform's default application (desktop).
Future<bool> openFileWithDefaultApp(String path) async {
  if (path.isEmpty || !canRevealFiles || !File(path).existsSync()) {
    return false;
  }
  try {
    if (Platform.isWindows) {
      await Process.start(
        'explorer.exe',
        [path],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isMacOS) {
      await Process.start('open', [path], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isLinux) {
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
      return true;
    }
  } catch (_) {
    return false;
  }
  return false;
}

/// Confirmation dialog before permanently removing an offline download file.
Future<bool> confirmDeleteOfflineItemDialog(
  BuildContext context, {
  required String title,
}) async {
  final l = DownloadsL10n.of(context);
  final colors = context.firaColors;
  final confirmed = await showFiraAdaptiveDialog<bool>(
    context: context,
    builder: (dialogCtx) => FiraAdaptiveDialog(
      key: const Key('downloads_confirm_delete_dialog'),
      title: Text(l.confirmDeleteTitle),
      content: Text(l.confirmDeleteBody(title)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogCtx).pop(false),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const Key('downloads_confirm_delete_btn'),
          style: FilledButton.styleFrom(backgroundColor: colors.danger),
          onPressed: () => Navigator.of(dialogCtx).pop(true),
          child: Text(l.delete),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Opens a right-click / long-press / overflow action sheet for an offline item.
Future<void> showDownloadItemActionsMenu(
  BuildContext context, {
  required String title,
  required String? localPath,
  VoidCallback? onDeleteConfirmed,
}) async {
  final l = DownloadsL10n.of(context);
  final colors = context.firaColors;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final cleanPath = localPath?.trim() ?? '';
  final hasPath = cleanPath.isNotEmpty;

  await showFiraAdaptiveSheet<void>(
    context: context,
    title: title,
    maxDialogWidth: 440,
    builder: (sheetCtx) => Material(
      type: MaterialType.transparency,
      child: Column(
        key: const Key('download_item_actions_sheet'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasPath)
            ListTile(
              key: const Key('download_action_copy_path'),
              leading: const Icon(Icons.content_copy_rounded),
              title: Text(l.actionCopyPath),
              subtitle: Text(
                cleanPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                unawaited(Clipboard.setData(ClipboardData(text: cleanPath)));
                messenger?.showSnackBar(
                  SnackBar(content: Text(l.pathCopiedSnack)),
                );
              },
            ),
          if (hasPath && canRevealFiles)
            ListTile(
              key: const Key('download_action_show_in_folder'),
              leading: const Icon(Icons.folder_open_rounded),
              title: Text(l.actionShowInFolder),
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final ok = await revealFile(cleanPath);
                if (!ok) {
                  messenger?.showSnackBar(
                    SnackBar(content: Text(l.couldNotRevealSnack)),
                  );
                }
              },
            ),
          if (hasPath && canRevealFiles)
            ListTile(
              key: const Key('download_action_open_default'),
              leading: const Icon(Icons.open_in_new_rounded),
              title: Text(l.actionOpenDefaultApp),
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                final ok = await openFileWithDefaultApp(cleanPath);
                if (!ok) {
                  messenger?.showSnackBar(
                    SnackBar(content: Text(l.couldNotOpenFileSnack)),
                  );
                }
              },
            ),
          if (onDeleteConfirmed != null)
            ListTile(
              key: const Key('download_action_delete'),
              leading: Icon(Icons.delete_outline_rounded, color: colors.danger),
              title: Text(l.delete, style: TextStyle(color: colors.danger)),
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                if (!context.mounted) return;
                final confirmed = await confirmDeleteOfflineItemDialog(
                  context,
                  title: title,
                );
                if (confirmed && context.mounted) onDeleteConfirmed();
              },
            ),
        ],
      ),
    ),
  );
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

/// Single Library offline download queue card with progress, error banners, and item actions.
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

    void openActions() => unawaited(
      showDownloadItemActionsMenu(
        context,
        title: item.title,
        localPath: item.localPath,
        onDeleteConfirmed: onRemove,
      ),
    );

    return GestureDetector(
      onSecondaryTapUp: (_) => openActions(),
      onLongPress: openActions,
      child: FiraSurfaceCard(
        key: Key('library_download_card_${item.itemId}'),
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
                IconButton(
                  key: Key('download_more_${item.itemId}'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  icon: const Icon(Icons.more_vert_rounded, size: 18),
                  onPressed: openActions,
                ),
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
      ),
    );
  }
}

/// Offline download queue card for a general Web Sniffer task (`webdl:<id>`).
class WebDownloadTaskCard extends StatelessWidget {
  const WebDownloadTaskCard({
    super.key,
    required this.task,
    required this.onPlay,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onDelete,
  });

  final WebDownloadTask task;
  final VoidCallback onPlay;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final dlL10n = DownloadsL10n.of(context);
    final colors = context.firaColors;
    final statusLabel = switch (task.status) {
      WebDownloadStatus.completed => l10n.offlineDownloaded,
      WebDownloadStatus.downloading => l10n.offlineDownloading,
      WebDownloadStatus.queued => l10n.offlineQueued,
      WebDownloadStatus.paused => l10n.connectPaused,
      WebDownloadStatus.cancelled => l10n.offlineCancelled,
      WebDownloadStatus.failed => l10n.offlineFailed,
    };
    final tone = switch (task.status) {
      WebDownloadStatus.completed => FiraMetaTagTone.success,
      WebDownloadStatus.downloading ||
      WebDownloadStatus.queued => FiraMetaTagTone.accent,
      WebDownloadStatus.paused ||
      WebDownloadStatus.cancelled => FiraMetaTagTone.neutral,
      WebDownloadStatus.failed => FiraMetaTagTone.danger,
    };
    final progress = task.totalBytes > 0 ? task.progress : null;

    void openActions() => unawaited(
      showDownloadItemActionsMenu(
        context,
        title: task.title,
        localPath: task.localPath,
        onDeleteConfirmed: onDelete,
      ),
    );

    return GestureDetector(
      onSecondaryTapUp: (_) => openActions(),
      onLongPress: openActions,
      child: FiraSurfaceCard(
        key: Key('web_download_card_${task.id}'),
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FiraMetaTag(label: dlL10n.badgeWeb, tone: FiraMetaTagTone.neutral),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FiraMetaTag(label: statusLabel, tone: tone),
                IconButton(
                  key: Key('web_download_more_${task.id}'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.more_vert_rounded, size: 18),
                  onPressed: openActions,
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              [
                task.streamLabel,
                task.totalBytes > 0
                    ? '${formatDownloadBytes(task.bytesReceived)} / ${formatDownloadBytes(task.totalBytes)}'
                    : formatDownloadBytes(task.bytesReceived),
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (task.isActive || task.isPaused) ...[
              const SizedBox(height: FiraSpacing.xs),
              LinearProgressIndicator(
                value: progress,
                color: task.isPaused ? colors.onSurfaceVariant : colors.accent,
              ),
            ],
            if (task.errorMessage != null && task.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs),
              Text(
                task.errorMessage!,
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
                children: [
                  if (task.isCompleted)
                    FilledButton.tonalIcon(
                      onPressed: onPlay,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(l10n.actionPlay),
                    ),
                  if (task.isActive)
                    OutlinedButton.icon(
                      onPressed: onPause,
                      icon: const Icon(Icons.pause_rounded, size: 18),
                      label: Text(l10n.connectPause),
                    ),
                  if (task.isPaused || task.isFailed)
                    FilledButton.tonalIcon(
                      onPressed: onResume,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(l10n.actionResume),
                    ),
                  if (task.isActive)
                    TextButton(
                      onPressed: onCancel,
                      child: Text(l10n.connectCancel),
                    )
                  else
                    TextButton(
                      onPressed: () async {
                        final ok = await confirmDeleteOfflineItemDialog(
                          context,
                          title: task.title,
                        );
                        if (ok && context.mounted) onDelete();
                      },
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
      ),
    );
  }
}

/// Offline download queue card for an optional `yt-download` (`yt-dlp`) task.
class YtDownloadTaskCard extends StatelessWidget {
  const YtDownloadTaskCard({
    super.key,
    required this.task,
    required this.onPlay,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
  });

  final FiraYtDownloadTask task;
  final VoidCallback onPlay;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final dlL10n = DownloadsL10n.of(context);
    final colors = context.firaColors;
    final statusLabel = switch (task.status) {
      'completed' => l10n.offlineDownloaded,
      'downloading' => l10n.offlineDownloading,
      'merging' => dlL10n.ytStatusMerging,
      'probing' => dlL10n.ytStatusProbing,
      'queued' => l10n.offlineQueued,
      'cancelled' => l10n.offlineCancelled,
      _ => l10n.offlineFailed,
    };
    final tone = switch (task.status) {
      'completed' => FiraMetaTagTone.success,
      'downloading' || 'merging' || 'probing' || 'queued' =>
        FiraMetaTagTone.accent,
      'cancelled' => FiraMetaTagTone.neutral,
      _ => FiraMetaTagTone.danger,
    };
    final speedEta = formatDownloadSpeedEta(
      speedBps: task.speedBps,
      etaSeconds: task.etaSeconds,
    );
    final subtitleParts = <String>[
      task.qualityLabel,
      if (task.bytesTotal > 0)
        '${formatDownloadBytes(task.bytesDone)} / ${formatDownloadBytes(task.bytesTotal)}'
      else if (task.bytesDone > 0)
        formatDownloadBytes(task.bytesDone),
      if (speedEta.isNotEmpty) speedEta,
    ];

    void openActions() => unawaited(
      showDownloadItemActionsMenu(
        context,
        title: task.title,
        localPath: task.localPath,
        onDeleteConfirmed: onRemove,
      ),
    );

    return GestureDetector(
      onSecondaryTapUp: (_) => openActions(),
      onLongPress: openActions,
      child: FiraSurfaceCard(
        key: Key('yt_download_card_${task.id}'),
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FiraMetaTag(
                  label: dlL10n.badgeYtDlp,
                  tone: FiraMetaTagTone.accent,
                ),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FiraMetaTag(label: statusLabel, tone: tone),
                IconButton(
                  key: Key('yt_download_more_${task.id}'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.more_vert_rounded, size: 18),
                  onPressed: openActions,
                ),
              ],
            ),
            if (subtitleParts.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs),
              Text(
                subtitleParts.join(' · '),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            if (task.isActive) ...[
              const SizedBox(height: FiraSpacing.xs),
              LinearProgressIndicator(
                value: task.status == 'downloading' && task.progress > 0
                    ? task.progress
                    : null,
                color: colors.accent,
              ),
            ],
            if (task.error != null && task.error!.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs),
              Text(
                task.error!,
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
                children: [
                  if (task.isCompleted)
                    FilledButton.tonalIcon(
                      onPressed: onPlay,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(l10n.actionPlay),
                    ),
                  if (task.isFailed)
                    FilledButton.tonalIcon(
                      key: Key('yt_retry_${task.id}'),
                      onPressed: onRetry,
                      icon: const Icon(Icons.replay_rounded, size: 18),
                      label: Text(dlL10n.retry),
                    ),
                  if (task.isActive)
                    TextButton(
                      key: Key('yt_cancel_${task.id}'),
                      onPressed: onCancel,
                      child: Text(l10n.connectCancel),
                    )
                  else
                    TextButton(
                      key: Key('yt_remove_${task.id}'),
                      onPressed: () async {
                        final ok = await confirmDeleteOfflineItemDialog(
                          context,
                          title: task.title,
                        );
                        if (ok && context.mounted) onRemove();
                      },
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
