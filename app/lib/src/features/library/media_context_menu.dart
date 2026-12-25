// Desktop right-click context menu & mobile/TV long-press quick action sheet
// shared across PosterCard, ContinueWatchingCard, LibraryListTile, and EpisodeCard.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import 'collection_picker_sheet.dart';
import 'edit_metadata_dialog.dart';
import 'fix_match_dialog.dart';
import 'media_info_sheet.dart';

/// Fires `autoCleanWatchedDownloads` in the background when `offline.auto_clean_watched`
/// is `'true'` or `'1'`, swallowing errors gracefully.
Future<void> triggerAutoCleanWatchedIfEnabled(FiraCoreService core) async {
  try {
    final enabled = (await core.getSetting('offline.auto_clean_watched'))
        ?.trim()
        .toLowerCase();
    if (enabled == 'true' || enabled == '1') {
      await core.autoCleanWatchedDownloads();
    }
  } catch (_) {}
}

/// Parses `offline.auto_download_count` setting with fallback `3` (clamped 1..50).
int parseAutoDownloadCount(String? raw, {int fallback = 3}) {
  final parsed = int.tryParse((raw ?? '').trim());
  if (parsed == null || parsed <= 0) return fallback;
  return parsed.clamp(1, 50);
}

/// Returns true when an offline download error is caused by Wi-Fi-only metered enforcement.
bool isWifiOnlyMeteredError(Object error) =>
    '$error'.toLowerCase().contains('wifi_only_metered');

/// Quick actions surfaced via desktop right-click or mobile/TV long-press.
enum MediaQuickAction {
  playOrResume,
  toggleFavorite,
  toggleWatched,
  addToCollection,
  fixMatch,
  editMetadata,
  mediaInfo,
}

/// Builds the localized quick action descriptor list for [item].
List<_QuickActionSpec> _buildQuickActionSpecs(
  BuildContext context, {
  required FiraMediaItem item,
  required bool isZh,
  required bool showAddToCollection,
  required bool showFixMatch,
  required bool showEditMetadata,
  required bool showMediaInfo,
}) {
  final l10n = AppLocalizations.of(context);
  final canResume = item.positionMs > 0 && !item.isWatched;
  return [
    _QuickActionSpec(
      action: MediaQuickAction.playOrResume,
      icon: Icons.play_arrow_rounded,
      label: canResume ? l10n.actionResume : l10n.actionPlay,
    ),
    _QuickActionSpec(
      action: MediaQuickAction.toggleFavorite,
      icon: item.isFavorite
          ? Icons.favorite_rounded
          : Icons.favorite_border_rounded,
      label: item.isFavorite
          ? (isZh ? '取消收藏' : 'Remove from Favorites')
          : (isZh ? '加入收藏' : 'Add to Favorites'),
    ),
    _QuickActionSpec(
      action: MediaQuickAction.toggleWatched,
      icon: item.isWatched
          ? Icons.visibility_off_outlined
          : Icons.check_circle_outline_rounded,
      label: item.isWatched
          ? (isZh ? '标记为未看' : 'Mark Unwatched')
          : (isZh ? '标记为已看' : 'Mark Watched'),
    ),
    if (showAddToCollection && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.addToCollection,
        icon: Icons.playlist_add_rounded,
        label: l10n.collectionsAddToList,
      ),
    if (showFixMatch && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.fixMatch,
        icon: Icons.auto_fix_high_rounded,
        label: isZh ? '手动匹配' : 'Fix Match',
      ),
    if (showEditMetadata && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.editMetadata,
        icon: Icons.edit_note_rounded,
        label: isZh ? '编辑元数据' : 'Edit Metadata',
      ),
    if (showMediaInfo)
      _QuickActionSpec(
        action: MediaQuickAction.mediaInfo,
        icon: Icons.info_outline_rounded,
        label: isZh ? '媒体规格' : 'Media Info',
      ),
  ];
}

class _QuickActionSpec {
  const _QuickActionSpec({
    required this.action,
    required this.icon,
    required this.label,
  });

  final MediaQuickAction action;
  final IconData icon;
  final String label;
}

/// Desktop right-click context menu anchored at [globalPosition].
Future<MediaQuickAction?> showMediaContextMenuAt(
  BuildContext context, {
  required Offset globalPosition,
  required FiraMediaItem item,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
}) {
  final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final overlay =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  final overlaySize = overlay?.size ?? MediaQuery.sizeOf(context);
  final specs = _buildQuickActionSpecs(
    context,
    item: item,
    isZh: isZh,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
  );
  return showMenu<MediaQuickAction>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
      Offset.zero & overlaySize,
    ),
    items: [
      for (final spec in specs)
        PopupMenuItem<MediaQuickAction>(
          key: Key('media_ctx_${spec.action.name}'),
          value: spec.action,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(spec.icon, size: 18),
              const SizedBox(width: FiraSpacing.sm),
              Flexible(
                child: Text(
                  spec.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// Mobile / TV long-press quick actions bottom sheet.
Future<MediaQuickAction?> showMediaQuickActionsSheet(
  BuildContext context, {
  required FiraMediaItem item,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
}) {
  final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final colors = context.firaColors;
  final specs = _buildQuickActionSpecs(
    context,
    item: item,
    isZh: isZh,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
  );
  return showModalBottomSheet<MediaQuickAction>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              0,
              FiraSpacing.lg,
              FiraSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (item.year != null)
                  Text(
                    '${item.year}',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          for (final spec in specs)
            ListTile(
              key: Key('media_sheet_${spec.action.name}'),
              leading: Icon(spec.icon),
              title: Text(spec.label),
              onTap: () => Navigator.of(ctx).pop(spec.action),
            ),
          const SizedBox(height: FiraSpacing.sm),
        ],
      ),
    ),
  );
}

/// Dispatches a selected [MediaQuickAction] for [item].
Future<void> executeMediaQuickAction({
  required BuildContext context,
  required WidgetRef ref,
  required FiraMediaItem item,
  required MediaQuickAction action,
  VoidCallback? onPlay,
  Future<void> Function()? onToggleWatched,
  VoidCallback? onShowMediaInfo,
}) async {
  final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final core = ref.read(firaCoreProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);

  switch (action) {
    case MediaQuickAction.playOrResume:
      if (onPlay != null) {
        onPlay();
        return;
      }
      try {
        final target = await core.resolvePlayback(item.id);
        if (!context.mounted) return;
        if (target == null) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                isZh ? '当前媒体暂无可用播放源' : 'Playback source unavailable',
              ),
            ),
          );
          return;
        }
        if (await tryOpenLocalOpticalDiscForTarget(
          context,
          target: target,
          ref: ref,
          mediaItemId: item.id,
        )) {
          return;
        }
        if (!context.mounted) return;
        await Navigator.of(context).push(
          FiraCinemaPageRoute<void>(
            builder: (_) => VideoPlayerPage(target: target),
          ),
        );
      } catch (e) {
        if (context.mounted) {
          messenger?.showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    case MediaQuickAction.toggleFavorite:
      final next = !item.isFavorite;
      try {
        await core.setFavorite(item.id, next);
        ref.read(libraryRefreshTickProvider.notifier).bump();
        ref.invalidate(mediaDetailProvider(item.id));
        if (context.mounted) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                next
                    ? (isZh ? '已加入收藏' : 'Added to Favorites')
                    : (isZh ? '已取消收藏' : 'Removed from Favorites'),
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          messenger?.showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    case MediaQuickAction.toggleWatched:
      if (onToggleWatched != null) {
        await onToggleWatched();
        return;
      }
      final next = !item.isWatched;
      try {
        await core.setItemWatched(item.id, watched: next);
        if (next) unawaited(triggerAutoCleanWatchedIfEnabled(core));
        ref.read(libraryRefreshTickProvider.notifier).bump();
        ref.invalidate(mediaDetailProvider(item.id));
        if (context.mounted) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                next
                    ? (isZh ? '已标记为已看' : 'Marked as watched')
                    : (isZh ? '已标记为未看' : 'Marked as unwatched'),
              ),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          messenger?.showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    case MediaQuickAction.addToCollection:
      if (item.id > 0) {
        await showCollectionPickerSheet(context, itemId: item.id);
      }
    case MediaQuickAction.fixMatch:
      if (item.id > 0) {
        final result = await showFixMatchDialog(context, item: item);
        if (result != null && context.mounted) {
          ref.read(libraryRefreshTickProvider.notifier).bump();
          ref.invalidate(mediaDetailProvider(item.id));
          ref.invalidate(enrichCandidatesProvider);
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                isZh
                    ? '已绑定匹配：${result.title} (${result.provider.toUpperCase()} ${result.providerId})'
                    : 'Matched: ${result.title} (${result.provider.toUpperCase()} ${result.providerId})',
              ),
            ),
          );
        }
      }
    case MediaQuickAction.editMetadata:
      if (item.id > 0) {
        final saved = await showEditMetadataDialog(context, item: item);
        if (saved == true && context.mounted) {
          ref.read(libraryRefreshTickProvider.notifier).bump();
          ref.invalidate(mediaDetailProvider(item.id));
          messenger?.showSnackBar(
            SnackBar(
              content: Text(isZh ? '已保存元数据更改' : 'Metadata changes saved'),
            ),
          );
        }
      }
    case MediaQuickAction.mediaInfo:
      if (onShowMediaInfo != null) {
        onShowMediaInfo();
        return;
      }
      FiraMediaDetail detail;
      List<FiraMediaVersion> versions = const [];
      try {
        detail =
            (await core.getMediaDetail(item.id)) ??
            FiraMediaDetail(summary: item);
        versions = await core.listItemVersions(item.id);
      } catch (_) {
        detail = FiraMediaDetail(summary: item);
      }
      if (!context.mounted) return;
      await showMediaInfoSheet(
        context,
        detail: detail,
        primaryPlayItem: detail.summary,
        versions: versions,
      );
  }
}

/// Convenience helper: opens desktop context menu at [globalPosition] and runs the chosen action.
Future<void> handleMediaCardSecondaryTap({
  required BuildContext context,
  required WidgetRef ref,
  required FiraMediaItem item,
  required Offset globalPosition,
  VoidCallback? onPlay,
  Future<void> Function()? onToggleWatched,
  VoidCallback? onShowMediaInfo,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
}) async {
  final action = await showMediaContextMenuAt(
    context,
    globalPosition: globalPosition,
    item: item,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
  );
  if (action == null || !context.mounted) return;
  await executeMediaQuickAction(
    context: context,
    ref: ref,
    item: item,
    action: action,
    onPlay: onPlay,
    onToggleWatched: onToggleWatched,
    onShowMediaInfo: onShowMediaInfo,
  );
}

/// Convenience helper: opens mobile/TV quick action sheet and runs the chosen action.
Future<void> handleMediaCardLongPress({
  required BuildContext context,
  required WidgetRef ref,
  required FiraMediaItem item,
  VoidCallback? onPlay,
  Future<void> Function()? onToggleWatched,
  VoidCallback? onShowMediaInfo,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
}) async {
  final action = await showMediaQuickActionsSheet(
    context,
    item: item,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
  );
  if (action == null || !context.mounted) return;
  await executeMediaQuickAction(
    context: context,
    ref: ref,
    item: item,
    action: action,
    onPlay: onPlay,
    onToggleWatched: onToggleWatched,
    onShowMediaInfo: onShowMediaInfo,
  );
}
