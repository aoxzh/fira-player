// Desktop right-click context menu & mobile/TV long-press quick action sheet
// shared across PosterCard, ContinueWatchingCard, LibraryListTile, and EpisodeCard.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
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
  playFromStart,
  toggleFavorite,
  toggleWatched,
  addToCollection,
  fixMatch,
  editMetadata,
  mediaInfo,
  removeFromContinueWatching,
}

String _ctxLocaleText(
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

enum _QuickActionGroup { playback, organize, metadata, destructive }

/// Builds the localized quick action descriptor groups for [item].
List<List<_QuickActionSpec>> _buildGroupedQuickActionSpecs(
  BuildContext context, {
  required FiraMediaItem item,
  required bool showAddToCollection,
  required bool showFixMatch,
  required bool showEditMetadata,
  required bool showMediaInfo,
  bool showRemoveFromContinueWatching = false,
}) {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context);
  final canResume = item.positionMs > 0 && !item.isWatched;

  final playback = <_QuickActionSpec>[
    _QuickActionSpec(
      action: MediaQuickAction.playOrResume,
      group: _QuickActionGroup.playback,
      icon: Icons.play_arrow_rounded,
      label: canResume ? l10n.actionResume : l10n.actionPlay,
      isPrimary: true,
    ),
    if (canResume)
      _QuickActionSpec(
        action: MediaQuickAction.playFromStart,
        group: _QuickActionGroup.playback,
        icon: Icons.replay_rounded,
        label: _ctxLocaleText(
          locale,
          en: 'Play from Start',
          zhHans: '从头播放',
          zhHant: '從頭播放',
          ja: '最初から再生',
        ),
      ),
  ];

  final organize = <_QuickActionSpec>[
    if (!item.isFavorite)
      _QuickActionSpec(
        action: MediaQuickAction.toggleFavorite,
        group: _QuickActionGroup.organize,
        icon: Icons.favorite_border_rounded,
        label: l10n.mediaActionAddToFavorites,
      ),
    _QuickActionSpec(
      action: MediaQuickAction.toggleWatched,
      group: _QuickActionGroup.organize,
      icon: item.isWatched
          ? Icons.visibility_off_outlined
          : Icons.check_circle_outline_rounded,
      label: item.isWatched
          ? l10n.mediaActionMarkUnwatched
          : l10n.mediaActionMarkWatched,
    ),
    if (showAddToCollection && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.addToCollection,
        group: _QuickActionGroup.organize,
        icon: Icons.playlist_add_rounded,
        label: l10n.collectionsAddToList,
      ),
  ];

  final metadata = <_QuickActionSpec>[
    if (showFixMatch && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.fixMatch,
        group: _QuickActionGroup.metadata,
        icon: Icons.auto_fix_high_rounded,
        label: l10n.mediaActionFixMatch,
      ),
    if (showEditMetadata && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.editMetadata,
        group: _QuickActionGroup.metadata,
        icon: Icons.edit_note_rounded,
        label: l10n.mediaActionEditMetadata,
      ),
    if (showMediaInfo)
      _QuickActionSpec(
        action: MediaQuickAction.mediaInfo,
        group: _QuickActionGroup.metadata,
        icon: Icons.info_outline_rounded,
        label: l10n.mediaActionMediaInfo,
      ),
  ];

  final destructive = <_QuickActionSpec>[
    if ((showRemoveFromContinueWatching || canResume) && item.id > 0)
      _QuickActionSpec(
        action: MediaQuickAction.removeFromContinueWatching,
        group: _QuickActionGroup.destructive,
        icon: Icons.playlist_remove_rounded,
        label: _ctxLocaleText(
          locale,
          en: 'Remove from Continue Watching',
          zhHans: '从继续观看移除',
          zhHant: '從繼續觀看移除',
          ja: '視聴中から削除',
        ),
        isDestructive: true,
      ),
    if (item.isFavorite)
      _QuickActionSpec(
        action: MediaQuickAction.toggleFavorite,
        group: _QuickActionGroup.destructive,
        icon: Icons.heart_broken_outlined,
        label: l10n.mediaActionRemoveFromFavorites,
        isDestructive: true,
      ),
  ];

  return [
    if (playback.isNotEmpty) playback,
    if (organize.isNotEmpty) organize,
    if (metadata.isNotEmpty) metadata,
    if (destructive.isNotEmpty) destructive,
  ];
}

class _QuickActionSpec {
  const _QuickActionSpec({
    required this.action,
    required this.group,
    required this.icon,
    required this.label,
    this.isPrimary = false,
    this.isDestructive = false,
  });

  final MediaQuickAction action;
  final _QuickActionGroup group;
  final IconData icon;
  final String label;
  final bool isPrimary;
  final bool isDestructive;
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
  bool showRemoveFromContinueWatching = false,
}) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final overlaySize = overlay?.size ?? MediaQuery.sizeOf(context);
  final colors = context.firaColors;
  final textTheme = Theme.of(context).textTheme;
  final groups = _buildGroupedQuickActionSpecs(
    context,
    item: item,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
    showRemoveFromContinueWatching: showRemoveFromContinueWatching,
  );

  final entries = <PopupMenuEntry<MediaQuickAction>>[];
  for (var g = 0; g < groups.length; g++) {
    if (g > 0) {
      entries.add(const PopupMenuDivider(height: 8));
    }
    for (final spec in groups[g]) {
      final iconColor = spec.isDestructive
          ? colors.danger
          : spec.isPrimary
          ? colors.accent
          : colors.onSurfaceVariant;
      final labelColor = spec.isDestructive ? colors.danger : colors.onSurface;
      entries.add(
        PopupMenuItem<MediaQuickAction>(
          key: Key('media_ctx_${spec.action.name}'),
          value: spec.action,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(spec.icon, size: 18, color: iconColor),
              const SizedBox(width: FiraSpacing.sm + 2),
              Flexible(
                child: Text(
                  spec.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: spec.isPrimary
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: labelColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
  }

  return showMenu<MediaQuickAction>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
      Offset.zero & overlaySize,
    ),
    items: entries,
  );
}

/// Mobile / TV long-press quick actions adaptive sheet.
Future<MediaQuickAction?> showMediaQuickActionsSheet(
  BuildContext context, {
  required FiraMediaItem item,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
  bool showRemoveFromContinueWatching = false,
}) {
  final groups = _buildGroupedQuickActionSpecs(
    context,
    item: item,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
    showRemoveFromContinueWatching: showRemoveFromContinueWatching,
  );
  final subtitleParts = <String>[
    if (item.year != null) '${item.year}',
    if (item.resolutionBadge?.isNotEmpty == true) item.resolutionBadge!,
    if (item.hdrBadge?.isNotEmpty == true) item.hdrBadge!,
  ];

  return showFiraAdaptiveSheet<MediaQuickAction>(
    context: context,
    title: item.title,
    subtitle: subtitleParts.isNotEmpty ? subtitleParts.join(' · ') : null,
    preferSideSheetOnWide: false,
    maxDialogWidth: 420,
    builder: (ctx) {
      final colors = ctx.firaColors;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.md,
          FiraSpacing.lg,
          FiraSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var g = 0; g < groups.length; g++) ...[
              if (g > 0) const SizedBox(height: FiraSpacing.sm + 2),
              FiraGroupedList(
                children: [
                  for (final spec in groups[g])
                    FiraListRow(
                      key: Key('media_sheet_${spec.action.name}'),
                      icon: spec.icon,
                      title: spec.label,
                      destructive: spec.isDestructive,
                      trailing: spec.isPrimary
                          ? Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: colors.accent,
                            )
                          : const SizedBox.shrink(),
                      onTap: () => Navigator.of(ctx).pop(spec.action),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Dispatches a selected [MediaQuickAction] for [item].
Future<void> executeMediaQuickAction({
  required BuildContext context,
  required WidgetRef ref,
  required FiraMediaItem item,
  required MediaQuickAction action,
  VoidCallback? onPlay,
  VoidCallback? onPlayFromStart,
  Future<void> Function()? onToggleWatched,
  Future<void> Function()? onRemoveFromContinueWatching,
  VoidCallback? onShowMediaInfo,
}) async {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context);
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
            SnackBar(content: Text(l10n.mediaPlaybackUnavailable)),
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
        final activeProfileId =
            target.profileId ??
            ref.read(activeFamilyProfileProvider).asData?.value.id;
        final scopedTarget = target.profileId != null
            ? target
            : target.copyWith(profileId: activeProfileId);
        await Navigator.of(context).push(
          FiraCinemaPageRoute<void>(
            builder: (_) => VideoPlayerPage(target: scopedTarget),
          ),
        );
      } catch (e) {
        if (context.mounted) {
          messenger?.showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    case MediaQuickAction.playFromStart:
      if (onPlayFromStart != null) {
        onPlayFromStart();
        return;
      }
      try {
        final target = await core.resolvePlayback(item.id);
        if (!context.mounted) return;
        if (target == null) {
          messenger?.showSnackBar(
            SnackBar(content: Text(l10n.mediaPlaybackUnavailable)),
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
        final activeProfileId =
            target.profileId ??
            ref.read(activeFamilyProfileProvider).asData?.value.id;
        final scopedTarget = target.profileId != null
            ? target
            : target.copyWith(profileId: activeProfileId);
        await Navigator.of(context).push(
          FiraCinemaPageRoute<void>(
            builder: (_) => VideoPlayerPage(
              target: scopedTarget,
              startFromBeginning: true,
            ),
          ),
        );
      } catch (e) {
        if (context.mounted) {
          messenger?.showSnackBar(SnackBar(content: Text('$e')));
        }
      }
    case MediaQuickAction.removeFromContinueWatching:
      if (onRemoveFromContinueWatching != null) {
        await onRemoveFromContinueWatching();
        return;
      }
      try {
        await core.clearWatchProgress(item.id);
        ref.read(libraryRefreshTickProvider.notifier).bump();
        ref.invalidate(continueWatchingProvider);
        ref.invalidate(mediaDetailProvider(item.id));
        if (context.mounted) {
          messenger?.showSnackBar(
            SnackBar(
              content: Text(
                _ctxLocaleText(
                  locale,
                  en: 'Removed from Continue Watching',
                  zhHans: '已从继续观看移除',
                  zhHant: '已從繼續觀看移除',
                  ja: '視聴中から削除しました',
                ),
              ),
            ),
          );
        }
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
                    ? l10n.mediaSnackAddedFavorites
                    : l10n.mediaSnackRemovedFavorites,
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
                    ? l10n.mediaSnackMarkedWatched
                    : l10n.mediaSnackMarkedUnwatched,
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
                l10n.mediaSnackMatched(
                  result.title,
                  result.provider.toUpperCase(),
                  result.providerId,
                ),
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
            SnackBar(content: Text(l10n.mediaSnackMetadataSaved)),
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
  VoidCallback? onPlayFromStart,
  Future<void> Function()? onToggleWatched,
  Future<void> Function()? onRemoveFromContinueWatching,
  VoidCallback? onShowMediaInfo,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
  bool showRemoveFromContinueWatching = false,
}) async {
  final action = await showMediaContextMenuAt(
    context,
    globalPosition: globalPosition,
    item: item,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
    showRemoveFromContinueWatching: showRemoveFromContinueWatching,
  );
  if (action == null || !context.mounted) return;
  await executeMediaQuickAction(
    context: context,
    ref: ref,
    item: item,
    action: action,
    onPlay: onPlay,
    onPlayFromStart: onPlayFromStart,
    onToggleWatched: onToggleWatched,
    onRemoveFromContinueWatching: onRemoveFromContinueWatching,
    onShowMediaInfo: onShowMediaInfo,
  );
}

/// Convenience helper: opens mobile/TV quick action sheet and runs the chosen action.
Future<void> handleMediaCardLongPress({
  required BuildContext context,
  required WidgetRef ref,
  required FiraMediaItem item,
  VoidCallback? onPlay,
  VoidCallback? onPlayFromStart,
  Future<void> Function()? onToggleWatched,
  Future<void> Function()? onRemoveFromContinueWatching,
  VoidCallback? onShowMediaInfo,
  bool showAddToCollection = true,
  bool showFixMatch = true,
  bool showEditMetadata = true,
  bool showMediaInfo = true,
  bool showRemoveFromContinueWatching = false,
}) async {
  final action = await showMediaQuickActionsSheet(
    context,
    item: item,
    showAddToCollection: showAddToCollection,
    showFixMatch: showFixMatch,
    showEditMetadata: showEditMetadata,
    showMediaInfo: showMediaInfo,
    showRemoveFromContinueWatching: showRemoveFromContinueWatching,
  );
  if (action == null || !context.mounted) return;
  await executeMediaQuickAction(
    context: context,
    ref: ref,
    item: item,
    action: action,
    onPlay: onPlay,
    onPlayFromStart: onPlayFromStart,
    onToggleWatched: onToggleWatched,
    onRemoveFromContinueWatching: onRemoveFromContinueWatching,
    onShowMediaInfo: onShowMediaInfo,
  );
}
