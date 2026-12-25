// In-Player Liquid Glass Queue / Playlist Drawer with Shuffle/Unshuffle, Loop Modes & Reorder (IINA 1.5 #6171 parity).
// Zero hardcoded hex colors; zero nested FiraGlassSurface; full 4-locale copy (en / zh / zh-Hant / ja).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_cinema_drawers.dart';
import 'player_features.dart';
import 'video_player_hud.dart';

@immutable
class _QueueDrawerCopy {
  const _QueueDrawerCopy._({
    required this.title,
    required this.shuffleOff,
    required this.shuffleOn,
    required this.loopOff,
    required this.loopOne,
    required this.loopAll,
    required this.nowPlaying,
    required this.emptyQueue,
    required this.dragHint,
  });

  final String title;
  final String shuffleOff;
  final String shuffleOn;
  final String loopOff;
  final String loopOne;
  final String loopAll;
  final String nowPlaying;
  final String emptyQueue;
  final String dragHint;

  static _QueueDrawerCopy of(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => const _QueueDrawerCopy._(
        title: '播放佇列',
        shuffleOff: '隨機播放',
        shuffleOn: '已隨機（點擊還原）',
        loopOff: '循環：關閉',
        loopOne: '單曲循環',
        loopAll: '清單循環',
        nowPlaying: '正在播放',
        emptyQueue: '目前播放佇列為空',
        dragHint: '點選跳轉 · 拖曳可調整播放順序',
      ),
      'zh' => const _QueueDrawerCopy._(
        title: '播放队列',
        shuffleOff: '随机播放',
        shuffleOn: '已随机（点击还原）',
        loopOff: '循环：关闭',
        loopOne: '单集循环',
        loopAll: '列表循环',
        nowPlaying: '正在播放',
        emptyQueue: '当前播放队列为空',
        dragHint: '点选跳转 · 拖拽可调整播放顺序',
      ),
      'ja' => const _QueueDrawerCopy._(
        title: '再生キュー',
        shuffleOff: 'シャッフル',
        shuffleOn: 'シャッフル中（解除）',
        loopOff: 'ループ：オフ',
        loopOne: '1曲リピート',
        loopAll: '全曲リピート',
        nowPlaying: '再生中',
        emptyQueue: '再生キューは空です',
        dragHint: 'タップで移動 · ドラッグで並べ替え',
      ),
      _ => const _QueueDrawerCopy._(
        title: 'Playback Queue',
        shuffleOff: 'Shuffle',
        shuffleOn: 'Shuffled (Restore)',
        loopOff: 'Loop: Off',
        loopOne: 'Loop: One',
        loopAll: 'Loop: All',
        nowPlaying: 'Now Playing',
        emptyQueue: 'Playback queue is empty',
        dragHint: 'Tap to jump · Drag handle to reorder',
      ),
    };
  }
}

/// 4-locale short label for the Queue entry in Top Bar `•••` menu and Drawer chips.
String playerQueueMenuLabel(Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => '播放佇列',
    'zh' => '播放队列',
    'ja' => '再生キュー',
    _ => 'Playback Queue',
  };
}

/// Sleek Liquid Glass Playlist / Queue Drawer widget.
class PlayerQueueDrawer extends StatelessWidget {
  const PlayerQueueDrawer({
    super.key,
    required this.queue,
    required this.onJumpToIndex,
    required this.onToggleShuffle,
    required this.onCycleLoopMode,
    this.onMoveItem,
    this.onClose,
  });

  final FiraPlaybackQueue queue;
  final ValueChanged<int> onJumpToIndex;
  final VoidCallback onToggleShuffle;
  final VoidCallback onCycleLoopMode;
  final void Function(int oldIndex, int newIndex)? onMoveItem;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final copy = _QueueDrawerCopy.of(context);
    final colors = context.firaColors;
    final total = queue.items.length;
    final currentDisplay = total == 0 ? 0 : (queue.currentIndex + 1).clamp(1, total);

    final (IconData loopIcon, String loopLabel, bool loopActive) = switch (queue.loopMode) {
      FiraQueueLoopMode.off => (Icons.repeat_rounded, copy.loopOff, false),
      FiraQueueLoopMode.one => (Icons.repeat_one_rounded, copy.loopOne, true),
      FiraQueueLoopMode.all => (Icons.repeat_rounded, copy.loopAll, true),
    };

    return Material(
      key: const Key('player_queue_drawer'),
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerDrawerHeader(
              icon: Icons.queue_music_rounded,
              title: copy.title,
              accentColor: colors.cinemaCyan,
              badgeLabel: total > 0 ? '$currentDisplay / $total' : null,
              onClose: onClose ??
                  (Navigator.of(context).canPop()
                      ? () => Navigator.of(context).pop()
                      : null),
            ),
            // Shuffle + Loop mode toolbar
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                0,
                FiraSpacing.lg,
                FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _QueueControlButton(
                      buttonKey: const Key('queue_shuffle_btn'),
                      icon: Icons.shuffle_rounded,
                      label: queue.isShuffled ? copy.shuffleOn : copy.shuffleOff,
                      active: queue.isShuffled,
                      onPressed: total > 1 ? onToggleShuffle : null,
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: _QueueControlButton(
                      buttonKey: const Key('queue_loop_btn'),
                      icon: loopIcon,
                      label: loopLabel,
                      active: loopActive,
                      onPressed: total > 0 ? onCycleLoopMode : null,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (queue.items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(FiraSpacing.xxl),
                child: Text(
                  copy.emptyQueue,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: onMoveItem != null
                    ? ReorderableListView.builder(
                        shrinkWrap: true,
                        buildDefaultDragHandles: false,
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.lg,
                          FiraSpacing.sm,
                          FiraSpacing.lg,
                          FiraSpacing.md,
                        ),
                        itemCount: queue.items.length,
                        onReorderItem: (oldIndex, newIndex) {
                          if (newIndex != oldIndex) {
                            onMoveItem!(oldIndex, newIndex);
                          }
                        },
                        itemBuilder: (ctx, i) => _QueueItemTile(
                          key: ValueKey('queue_row_${queue.items[i].uid}_$i'),
                          tileKey: Key('queue_item_$i'),
                          index: i,
                          item: queue.items[i],
                          isCurrent: i == queue.currentIndex,
                          nowPlayingLabel: copy.nowPlaying,
                          showDragHandle: true,
                          onTap: () => onJumpToIndex(i),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.lg,
                          FiraSpacing.sm,
                          FiraSpacing.lg,
                          FiraSpacing.md,
                        ),
                        itemCount: queue.items.length,
                        itemBuilder: (ctx, i) => _QueueItemTile(
                          key: ValueKey('queue_row_${queue.items[i].uid}_$i'),
                          tileKey: Key('queue_item_$i'),
                          index: i,
                          item: queue.items[i],
                          isCurrent: i == queue.currentIndex,
                          nowPlayingLabel: copy.nowPlaying,
                          showDragHandle: false,
                          onTap: () => onJumpToIndex(i),
                        ),
                      ),
              ),
            if (queue.items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.xs,
                  FiraSpacing.lg,
                  FiraSpacing.md,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 13,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Expanded(
                      child: Text(
                        copy.dragHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 11,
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
  }
}

class _QueueControlButton extends StatelessWidget {
  const _QueueControlButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.active,
    this.onPressed,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final fg = active ? colors.accent : colors.onSurface;
    return Material(
      color: active
          ? colors.accent.withValues(alpha: 0.14)
          : colors.surfaceVariant.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(FiraRadius.control),
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(FiraRadius.control),
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.sm + 2,
            vertical: FiraSpacing.sm,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(
              color: active
                  ? colors.accent.withValues(alpha: 0.45)
                  : colors.hairlineBorder,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: FiraSpacing.xs + 2),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueueItemTile extends StatelessWidget {
  const _QueueItemTile({
    super.key,
    required this.tileKey,
    required this.index,
    required this.item,
    required this.isCurrent,
    required this.nowPlayingLabel,
    required this.showDragHandle,
    required this.onTap,
  });

  final Key tileKey;
  final int index;
  final FiraMediaItem item;
  final bool isCurrent;
  final String nowPlayingLabel;
  final bool showDragHandle;
  final VoidCallback onTap;

  String _subtitleText() {
    final parts = <String>[];
    if (item.seasonNo != null && item.episodeNo != null) {
      final s = item.seasonNo!.toString().padLeft(2, '0');
      final e = item.episodeNo!.toString().padLeft(2, '0');
      parts.add('S${s}E$e');
    } else if (item.episodeNo != null) {
      parts.add('EP ${item.episodeNo}');
    }
    if (item.durationMs > 0) {
      parts.add(formatPlayerDuration(Duration(milliseconds: item.durationMs)));
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final sub = _subtitleText();
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: Material(
        color: isCurrent
            ? colors.accent.withValues(alpha: 0.14)
            : colors.surfaceVariant.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        child: InkWell(
          key: tileKey,
          borderRadius: BorderRadius.circular(FiraRadius.control),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FiraRadius.control),
              border: Border.all(
                color: isCurrent
                    ? colors.accent.withValues(alpha: 0.42)
                    : colors.hairlineBorder.withValues(alpha: 0.65),
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: isCurrent
                      ? Icon(
                          Icons.equalizer_rounded,
                          size: 18,
                          color: colors.accent,
                        )
                      : Text(
                          '${index + 1}'.padLeft(2, '0'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              isCurrent ? FontWeight.w700 : FontWeight.w500,
                          color: isCurrent ? colors.accent : null,
                        ),
                      ),
                      if (sub.isNotEmpty || isCurrent) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (isCurrent) ...[
                              PlayerTrackBadgePill(
                                label: nowPlayingLabel,
                                tone: PlayerTrackBadgeTone.accent,
                              ),
                              if (sub.isNotEmpty) const SizedBox(width: 6),
                            ],
                            if (sub.isNotEmpty)
                              Flexible(
                                child: Text(
                                  sub,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 11.5,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (showDragHandle)
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.only(left: FiraSpacing.xs),
                      child: Icon(
                        Icons.drag_handle_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Presents [PlayerQueueDrawer] inside an adaptive Liquid Glass side/bottom sheet.
Future<void> showPlayerQueueDrawer(
  BuildContext context, {
  required FiraPlaybackQueue Function() getQueue,
  required ValueChanged<int> onJumpToIndex,
  required VoidCallback onToggleShuffle,
  required VoidCallback onCycleLoopMode,
  void Function(int oldIndex, int newIndex)? onMoveItem,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (sheetCtx) => StatefulBuilder(
      builder: (ctx, setSheetState) => PlayerQueueDrawer(
        queue: getQueue(),
        onJumpToIndex: (index) {
          Navigator.of(sheetCtx).pop();
          onJumpToIndex(index);
        },
        onToggleShuffle: () {
          onToggleShuffle();
          setSheetState(() {});
        },
        onCycleLoopMode: () {
          onCycleLoopMode();
          setSheetState(() {});
        },
        onMoveItem: onMoveItem == null
            ? null
            : (oldIdx, newIdx) {
                onMoveItem(oldIdx, newIdx);
                setSheetState(() {});
              },
        onClose: () => Navigator.of(sheetCtx).pop(),
      ),
    ),
  );
}
