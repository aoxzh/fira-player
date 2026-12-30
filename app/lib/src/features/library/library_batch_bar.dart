// F1: Batch Multi-Select Library Floating Action Bar & Selectable Card Overlay.
//
// Strictly Obsidian Cinema tokens (`context.firaColors`, `FiraSpacing`, `FiraRadius`),
// zero hardcoded hex colors, 4-locale (`en`/`zh`/`zh_Hant`/`ja`) copy, and clean
// plug-in hooks for Phase 3 integration into `library_page.dart`.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import 'library_batch_controller.dart';

String _batchL10n(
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

/// Launches [VideoPlayerPage] with a [FiraPlaybackQueue] formed from [selectedItems]
/// while preserving the active family profile ID.
Future<bool> playSelectedLibraryQueue(
  BuildContext context,
  WidgetRef ref,
  List<FiraMediaItem> selectedItems, {
  void Function(VideoPlayerPage page)? onLaunchPlayerForTest,
}) async {
  final locale = Localizations.localeOf(context);
  final playable = selectedItems
      .where((m) => m.id > 0)
      .toList(growable: false);
  if (playable.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          _batchL10n(
            locale,
            en: 'Select at least one playable item.',
            zhHans: '请至少选择一部可播放的影片。',
            zhHant: '請至少選擇一部可播放的影片。',
            ja: '再生可能な項目を1つ以上選択してください。',
          ),
        ),
      ),
    );
    return false;
  }

  final core = ref.read(firaCoreProvider);
  final activeProfileId =
      ref.read(activeFamilyProfileProvider).asData?.value.id;
  FiraPlaybackTarget? resolvedTarget;
  var startIndex = 0;
  for (var i = 0; i < playable.length; i++) {
    try {
      final t = await core.resolvePlayback(
        playable[i].id,
        profileId: activeProfileId,
      );
      if (t != null) {
        resolvedTarget = t.profileId != null
            ? t
            : t.copyWith(profileId: activeProfileId);
        startIndex = i;
        break;
      }
    } catch (_) {}
  }

  if (!context.mounted) return false;
  if (resolvedTarget == null) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).mediaPlaybackUnavailable),
      ),
    );
    return false;
  }

  if (onLaunchPlayerForTest == null &&
      await tryOpenLocalOpticalDiscForTarget(
        context,
        target: resolvedTarget,
        ref: ref,
        mediaItemId: playable[startIndex].id,
      )) {
    return true;
  }
  if (!context.mounted) return false;

  final queue = FiraPlaybackQueue(items: playable, currentIndex: startIndex);
  final page = VideoPlayerPage(target: resolvedTarget, queue: queue);
  if (onLaunchPlayerForTest != null) {
    onLaunchPlayerForTest(page);
    return true;
  }
  await Navigator.of(
    context,
  ).push(FiraCinemaPageRoute<void>(builder: (_) => page));
  return true;
}

/// Wraps any library poster/backdrop/list tile to support batch selection
/// visuals and desktop Shift-range selection without duplicating card layouts.
class LibrarySelectableOverlay extends StatelessWidget {
  const LibrarySelectableOverlay({
    super.key,
    required this.selectionActive,
    required this.selected,
    required this.onToggle,
    required this.child,
    this.borderRadius = FiraRadius.posterGrid,
  });

  final bool selectionActive;
  final bool selected;
  final void Function({required bool shiftRange}) onToggle;
  final Widget child;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    if (!selectionActive) return child;
    final colors = context.firaColors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final shift = HardwareKeyboard.instance.isShiftPressed;
        onToggle(shiftRange: shift);
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          IgnorePointer(child: child),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: FiraMotion.resolveDuration(
                  context,
                  FiraDurations.fast,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(borderRadius),
                  border: Border.all(
                    color: selected
                        ? colors.accent
                        : colors.hairlineBorder.withValues(alpha: 0.7),
                    width: selected ? 2.5 : 1,
                  ),
                  color: selected
                      ? colors.accent.withValues(alpha: 0.14)
                      : Colors.transparent,
                ),
              ),
            ),
          ),
          Positioned(
            top: FiraSpacing.xs + 2,
            left: FiraSpacing.xs + 2,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? colors.accent
                    : colors.surfaceElevated.withValues(alpha: 0.85),
                border: Border.all(
                  color: selected ? colors.accent : colors.hairlineBorder,
                  width: 1.5,
                ),
              ),
              alignment: Alignment.center,
              child: selected
                  ? Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: colors.onAccent,
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Floating Obsidian Cinema bottom action bar for Library multi-select mode.
class LibraryBatchActionBar extends ConsumerWidget {
  const LibraryBatchActionBar({
    super.key,
    required this.visibleItems,
    this.onLaunchPlayerForTest,
  });

  final List<FiraMediaItem> visibleItems;
  @visibleForTesting
  final void Function(VideoPlayerPage page)? onLaunchPlayerForTest;

  void _snack(BuildContext context, String msg) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  String _reportMessage(
    Locale locale,
    FiraBatchActionReport report,
  ) {
    if (report.failed > 0) {
      return _batchL10n(
        locale,
        en: 'Updated ${report.succeeded}/${report.requested} items (${report.failed} failed)',
        zhHans: '已更新 ${report.succeeded}/${report.requested} 项（${report.failed} 项失败）',
        zhHant: '已更新 ${report.succeeded}/${report.requested} 項（${report.failed} 項失敗）',
        ja: '${report.succeeded}/${report.requested} 件を更新（${report.failed} 件失敗）',
      );
    }
    if (report.skipped > 0) {
      return _batchL10n(
        locale,
        en: 'Updated ${report.succeeded} items (${report.skipped} skipped)',
        zhHans: '已处理 ${report.succeeded} 项（跳过 ${report.skipped} 项）',
        zhHant: '已處理 ${report.succeeded} 項（略過 ${report.skipped} 項）',
        ja: '${report.succeeded} 件を処理（${report.skipped} 件スキップ）',
      );
    }
    return _batchL10n(
      locale,
      en: 'Updated ${report.succeeded} items',
      zhHans: '已批量更新 ${report.succeeded} 项',
      zhHant: '已批次更新 ${report.succeeded} 項',
      ja: '${report.succeeded} 件を一括更新しました',
    );
  }

  Future<void> _runBatch(
    BuildContext context,
    WidgetRef ref,
    FiraBatchActionKind kind, {
    int? collectionId,
  }) async {
    final locale = Localizations.localeOf(context);
    try {
      final report = await ref
          .read(libraryBatchControllerProvider.notifier)
          .executeAction(kind, collectionId: collectionId);
      if (!context.mounted || report == null) return;
      _snack(context, _reportMessage(locale, report));
    } catch (e) {
      if (!context.mounted) return;
      _snack(context, '$e');
    }
  }

  Future<void> _pickCollectionAndAdd(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final locale = Localizations.localeOf(context);
    List<FiraCollectionSummary> collections;
    try {
      collections = await ref.read(collectionsProvider.future);
    } catch (_) {
      collections = const [];
    }
    final manual = collections.where((c) => !c.isSmart).toList(growable: false);
    if (!context.mounted) return;
    if (manual.isEmpty) {
      _snack(
        context,
        _batchL10n(
          locale,
          en: 'Create a manual collection first.',
          zhHans: '请先创建一个手动片单。',
          zhHant: '請先建立一個手動片單。',
          ja: '先に手動コレクションを作成してください。',
        ),
      );
      return;
    }

    final chosen = await showDialog<FiraCollectionSummary>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('batch_add_collection_dialog'),
        title: Text(
          _batchL10n(
            locale,
            en: 'Add Selected to Collection',
            zhHans: '将已选影片加入片单',
            zhHant: '將已選影片加入片單',
            ja: '選択項目をコレクションに追加',
          ),
        ),
        content: SizedBox(
          width: 340,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: manual.length,
            itemBuilder: (_, idx) {
              final col = manual[idx];
              return ListTile(
                key: Key('batch_col_option_${col.id}'),
                leading: const Icon(Icons.video_collection_rounded),
                title: Text(col.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${col.itemCount}'),
                onTap: () => Navigator.of(ctx).pop(col),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(AppLocalizations.of(ctx).connectCancel),
          ),
        ],
      ),
    );
    if (chosen == null || !context.mounted) return;
    await _runBatch(
      context,
      ref,
      FiraBatchActionKind.addToCollection,
      collectionId: chosen.id,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batch = ref.watch(libraryBatchControllerProvider);
    if (!batch.active) return const SizedBox.shrink();

    final notifier = ref.read(libraryBatchControllerProvider.notifier);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final selectedOrdered = batch.orderedSelection(visibleItems);
    final allSelected =
        visibleItems.isNotEmpty &&
        visibleItems.every((m) => m.id <= 0 || batch.isSelected(m.id));
    final enabled = !batch.busy && batch.hasSelection;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.md,
          FiraSpacing.xs,
          FiraSpacing.md,
          FiraSpacing.md,
        ),
        child: FiraSurfaceCard(
          key: const Key('library_batch_action_bar'),
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.sm,
          ),
          child: Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FiraMetaTag(
                    label: _batchL10n(
                      locale,
                      en: '${batch.count} selected',
                      zhHans: '已选 ${batch.count} 项',
                      zhHant: '已選 ${batch.count} 項',
                      ja: '${batch.count} 件選択',
                    ),
                    tone: FiraMetaTagTone.accent,
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                  TextButton(
                    key: const Key('batch_select_all_btn'),
                    onPressed: batch.busy
                        ? null
                        : () => allSelected
                              ? notifier.clearSelection()
                              : notifier.selectAll(visibleItems),
                    child: Text(
                      allSelected
                          ? _batchL10n(
                              locale,
                              en: 'Clear',
                              zhHans: '清空',
                              zhHant: '清空',
                              ja: 'クリア',
                            )
                          : _batchL10n(
                              locale,
                              en: 'Select All',
                              zhHans: '全选',
                              zhHant: '全選',
                              ja: 'すべて選択',
                            ),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    key: const Key('batch_play_queue_btn'),
                    onPressed: enabled
                        ? () async {
                            final ok = await playSelectedLibraryQueue(
                              context,
                              ref,
                              selectedOrdered,
                              onLaunchPlayerForTest: onLaunchPlayerForTest,
                            );
                            if (ok) notifier.exit();
                          }
                        : null,
                    icon: const Icon(Icons.playlist_play_rounded, size: 18),
                    label: Text(
                      _batchL10n(
                        locale,
                        en: 'Play Queue',
                        zhHans: '队列播放',
                        zhHant: '佇列播放',
                        ja: 'キュー再生',
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('batch_mark_watched_btn'),
                    tooltip: _batchL10n(
                      locale,
                      en: 'Mark Watched',
                      zhHans: '标记已看',
                      zhHant: '標記已看',
                      ja: '視聴済みにする',
                    ),
                    onPressed: enabled
                        ? () => _runBatch(
                            context,
                            ref,
                            FiraBatchActionKind.markWatched,
                          )
                        : null,
                    icon: const Icon(Icons.check_circle_outline_rounded),
                  ),
                  IconButton(
                    key: const Key('batch_favorite_btn'),
                    tooltip: _batchL10n(
                      locale,
                      en: 'Add to Favorites',
                      zhHans: '批量收藏',
                      zhHant: '批次收藏',
                      ja: 'お気に入りに追加',
                    ),
                    onPressed: enabled
                        ? () => _runBatch(
                            context,
                            ref,
                            FiraBatchActionKind.setFavorite,
                          )
                        : null,
                    icon: const Icon(Icons.favorite_border_rounded),
                  ),
                  IconButton(
                    key: const Key('batch_add_collection_btn'),
                    tooltip: _batchL10n(
                      locale,
                      en: 'Add to Collection',
                      zhHans: '加入片单',
                      zhHant: '加入片單',
                      ja: 'コレクションに追加',
                    ),
                    onPressed: enabled
                        ? () => _pickCollectionAndAdd(context, ref)
                        : null,
                    icon: const Icon(Icons.playlist_add_rounded),
                  ),
                  PopupMenuButton<FiraBatchActionKind>(
                    key: const Key('batch_more_actions_btn'),
                    enabled: enabled,
                    tooltip: AppLocalizations.of(context).mediaActionMore,
                    onSelected: (kind) => _runBatch(context, ref, kind),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: FiraBatchActionKind.markUnwatched,
                        child: Text(
                          _batchL10n(
                            locale,
                            en: 'Mark Unwatched',
                            zhHans: '标记未看',
                            zhHant: '標記未看',
                            ja: '未視聴にする',
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: FiraBatchActionKind.unsetFavorite,
                        child: Text(
                          _batchL10n(
                            locale,
                            en: 'Remove from Favorites',
                            zhHans: '取消收藏',
                            zhHant: '取消收藏',
                            ja: 'お気に入り解除',
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: FiraBatchActionKind.clearProgress,
                        child: Text(
                          _batchL10n(
                            locale,
                            en: 'Clear Resume Progress',
                            zhHans: '清除续播断点',
                            zhHant: '清除續播斷點',
                            ja: '再生位置をクリア',
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: FiraBatchActionKind.exportNfo,
                        child: Text(
                          _batchL10n(
                            locale,
                            en: 'Export TMM .nfo Bundles',
                            zhHans: '批量导出 .nfo 元数据',
                            zhHant: '批次匯出 .nfo 中繼資料',
                            ja: '.nfo を一括エクスポート',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (batch.busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: FiraSpacing.xs),
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  IconButton(
                    key: const Key('batch_close_btn'),
                    tooltip: _batchL10n(
                      locale,
                      en: 'Done',
                      zhHans: '退出多选',
                      zhHant: '退出多選',
                      ja: '完了',
                    ),
                    onPressed: batch.busy ? null : notifier.exit,
                    icon: Icon(Icons.close_rounded, color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
