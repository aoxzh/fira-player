// In-Player Liquid Glass Queue / Playlist Studio Drawer with Shuffle/Unshuffle,
// Loop Modes, Reorder, Remove, Add Local Files/Playlists, Save as Collection,
// and M3U8 Export (IINA 1.5 #6171 parity + F4 Queue Studio).
// Zero hardcoded hex colors; zero nested FiraGlassSurface; full 4-locale copy (en / zh / zh-Hant / ja).

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../sources/local_playlist_opener.dart';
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
    required this.removeItemTooltip,
    required this.addFiles,
    required this.saveCollection,
    required this.exportM3u8,
    required this.saveDialogTitle,
    required this.saveDialogNameHint,
    required this.cancel,
    required this.save,
    required this.savedCollectionToast,
    required this.noLibraryItemsToast,
    required this.exportedFileToast,
    required this.copiedM3u8Toast,
    required this.exportFailedToast,
    required this.addedItemsToast,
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
  final String removeItemTooltip;
  final String addFiles;
  final String saveCollection;
  final String exportM3u8;
  final String saveDialogTitle;
  final String saveDialogNameHint;
  final String cancel;
  final String save;
  final String savedCollectionToast;
  final String noLibraryItemsToast;
  final String exportedFileToast;
  final String copiedM3u8Toast;
  final String exportFailedToast;
  final String addedItemsToast;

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
        removeItemTooltip: '從佇列移除',
        addFiles: '加入檔案',
        saveCollection: '存為片單',
        exportM3u8: '匯出 M3U8',
        saveDialogTitle: '將佇列存為片單',
        saveDialogNameHint: '片單名稱',
        cancel: '取消',
        save: '儲存',
        savedCollectionToast: '已儲存至片單',
        noLibraryItemsToast: '佇列中沒有片庫項目可存入片單',
        exportedFileToast: '已匯出 M3U8 播放清單',
        copiedM3u8Toast: '已複製 M3U8 內容至剪貼簿',
        exportFailedToast: '匯出 M3U8 失敗',
        addedItemsToast: '已加入播放佇列',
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
        removeItemTooltip: '从队列移除',
        addFiles: '添加文件',
        saveCollection: '存为片单',
        exportM3u8: '导出 M3U8',
        saveDialogTitle: '将队列存为片单',
        saveDialogNameHint: '片单名称',
        cancel: '取消',
        save: '保存',
        savedCollectionToast: '已保存至片单',
        noLibraryItemsToast: '队列中没有片库条目可存入片单',
        exportedFileToast: '已导出 M3U8 播放列表',
        copiedM3u8Toast: '已复制 M3U8 内容到剪贴板',
        exportFailedToast: '导出 M3U8 失败',
        addedItemsToast: '已加入播放队列',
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
        removeItemTooltip: 'キューから削除',
        addFiles: 'ファイル追加',
        saveCollection: 'コレクション保存',
        exportM3u8: 'M3U8書き出し',
        saveDialogTitle: 'キューをコレクションとして保存',
        saveDialogNameHint: 'コレクション名',
        cancel: 'キャンセル',
        save: '保存',
        savedCollectionToast: 'コレクションに保存しました',
        noLibraryItemsToast: 'コレクション保存可能なライブラリ項目がありません',
        exportedFileToast: 'M3U8 プレイリストを書き出しました',
        copiedM3u8Toast: 'M3U8 をクリップボードにコピーしました',
        exportFailedToast: 'M3U8 の書き出しに失敗しました',
        addedItemsToast: '再生キューに追加しました',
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
        removeItemTooltip: 'Remove from queue',
        addFiles: 'Add Files',
        saveCollection: 'Save Collection',
        exportM3u8: 'Export M3U8',
        saveDialogTitle: 'Save Queue as Collection',
        saveDialogNameHint: 'Collection name',
        cancel: 'Cancel',
        save: 'Save',
        savedCollectionToast: 'Saved queue as collection',
        noLibraryItemsToast: 'No library items in queue to save as collection',
        exportedFileToast: 'Exported M3U8 playlist',
        copiedM3u8Toast: 'Copied M3U8 playlist to clipboard',
        exportFailedToast: 'Failed to export M3U8 playlist',
        addedItemsToast: 'Added to playback queue',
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

/// Sleek Liquid Glass Playlist / Queue Studio Drawer widget.
class PlayerQueueDrawer extends StatefulWidget {
  const PlayerQueueDrawer({
    super.key,
    required this.queue,
    required this.onJumpToIndex,
    required this.onToggleShuffle,
    required this.onCycleLoopMode,
    this.onMoveItem,
    this.onRemoveItem,
    this.onAppendItems,
    this.onSaveAsCollection,
    this.onExportM3u8,
    this.core,
    this.onClose,
    @visibleForTesting this.onPickAdditionalPathsForTest,
  });

  final FiraPlaybackQueue queue;
  final ValueChanged<int> onJumpToIndex;
  final VoidCallback onToggleShuffle;
  final VoidCallback onCycleLoopMode;
  final void Function(int oldIndex, int newIndex)? onMoveItem;

  /// Optional callback to remove an entry by queue index.
  final ValueChanged<int>? onRemoveItem;

  /// Optional callback to append local video files / playlist entries to the queue.
  final ValueChanged<List<FiraMediaItem>>? onAppendItems;

  /// Optional override when saving queue items as a collection.
  final Future<void> Function(String name, List<int> itemIds)?
  onSaveAsCollection;

  /// Optional override when exporting the queue as `.m3u8` text.
  final Future<void> Function(String m3u8Content)? onExportM3u8;

  /// Optional [FiraCoreService] for built-in Save Collection & Export M3U8.
  /// When null, resolved lazily from `ProviderScope` if available.
  final FiraCoreService? core;

  final VoidCallback? onClose;

  @visibleForTesting
  final Future<List<String>> Function()? onPickAdditionalPathsForTest;

  @override
  State<PlayerQueueDrawer> createState() => _PlayerQueueDrawerState();
}

class _PlayerQueueDrawerState extends State<PlayerQueueDrawer> {
  bool _busy = false;

  FiraCoreService? _resolveCore(BuildContext context) {
    if (widget.core != null) return widget.core;
    try {
      return ProviderScope.containerOf(context, listen: false).read(
        firaCoreProvider,
      );
    } catch (_) {
      return null;
    }
  }

  void _bumpRefreshIfPossible(BuildContext context) {
    try {
      ProviderScope.containerOf(context, listen: false)
          .read(libraryRefreshTickProvider.notifier)
          .bump();
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleAddFiles(_QueueDrawerCopy copy) async {
    if (_busy || widget.onAppendItems == null) return;
    setState(() => _busy = true);
    try {
      final added = await pickAdditionalQueueItems(
        _resolveCore(context),
        onPickPathsForTest: widget.onPickAdditionalPathsForTest,
      );
      if (!mounted || added.isEmpty) return;
      widget.onAppendItems!(added);
      _toast('${copy.addedItemsToast} (+${added.length})');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSaveAsCollection(_QueueDrawerCopy copy) async {
    if (_busy) return;
    final itemIds = [
      for (final item in widget.queue.items)
        if (item.id > 0) item.id,
    ];
    if (itemIds.isEmpty) {
      _toast(copy.noLibraryItemsToast);
      return;
    }

    final name = await showDialog<String>(
      context: context,
      builder: (_) => _SaveQueueCollectionDialog(
        initialName: widget.queue.currentItem?.title ?? '',
        title: copy.saveDialogTitle,
        nameHint: copy.saveDialogNameHint,
        cancelLabel: copy.cancel,
        saveLabel: copy.save,
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      if (widget.onSaveAsCollection != null) {
        await widget.onSaveAsCollection!(name, itemIds);
      } else {
        final core = _resolveCore(context);
        if (core == null) return;
        final colId = await core.createCollection(
          name: name,
          description: '',
          isSmart: false,
        );
        if (colId > 0) {
          for (final id in itemIds) {
            await core.addToCollection(collectionId: colId, itemId: id);
          }
        }
        if (mounted) _bumpRefreshIfPossible(context);
      }
      _toast(copy.savedCollectionToast);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleExportM3u8(_QueueDrawerCopy copy) async {
    if (_busy || widget.queue.items.isEmpty) return;
    setState(() => _busy = true);
    try {
      final m3u8 = await exportQueueAsM3u8(
        core: _resolveCore(context),
        items: widget.queue.items,
        playlistTitle: widget.queue.currentItem?.title,
      );
      if (!mounted) return;
      if (widget.onExportM3u8 != null) {
        await widget.onExportM3u8!(m3u8);
        _toast(copy.exportedFileToast);
        return;
      }

      Uri? savedUri;
      try {
        savedUri = await FilePicker.saveFile(
          dialogTitle: copy.exportM3u8,
          fileName: 'fireplayer_queue.m3u8',
          bytes: Uint8List.fromList(utf8.encode(m3u8)),
        );
      } catch (_) {
        savedUri = null;
      }

      if (savedUri != null) {
        _toast(copy.exportedFileToast);
      } else {
        await Clipboard.setData(ClipboardData(text: m3u8));
        _toast(copy.copiedM3u8Toast);
      }
    } catch (_) {
      _toast(copy.exportFailedToast);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = _QueueDrawerCopy.of(context);
    final colors = context.firaColors;
    final total = widget.queue.items.length;
    final currentDisplay =
        total == 0 ? 0 : (widget.queue.currentIndex + 1).clamp(1, total);
    final hasLibraryItems = widget.queue.items.any((e) => e.id > 0);
    final canSaveCollection =
        hasLibraryItems &&
        (widget.onSaveAsCollection != null || _resolveCore(context) != null);
    final showStudioBar =
        widget.onAppendItems != null ||
        canSaveCollection ||
        total > 0;

    final (IconData loopIcon, String loopLabel, bool loopActive) = switch (widget
        .queue
        .loopMode) {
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
              onClose: widget.onClose ??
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
                      label: widget.queue.isShuffled
                          ? copy.shuffleOn
                          : copy.shuffleOff,
                      active: widget.queue.isShuffled,
                      onPressed: total > 1 ? widget.onToggleShuffle : null,
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: _QueueControlButton(
                      buttonKey: const Key('queue_loop_btn'),
                      icon: loopIcon,
                      label: loopLabel,
                      active: loopActive,
                      onPressed: total > 0 ? widget.onCycleLoopMode : null,
                    ),
                  ),
                ],
              ),
            ),
            if (showStudioBar)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  0,
                  FiraSpacing.lg,
                  FiraSpacing.sm,
                ),
                child: Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    if (widget.onAppendItems != null)
                      _QueueStudioChip(
                        chipKey: const Key('queue_add_files_btn'),
                        icon: Icons.playlist_add_rounded,
                        label: copy.addFiles,
                        onPressed: _busy ? null : () => _handleAddFiles(copy),
                      ),
                    if (canSaveCollection)
                      _QueueStudioChip(
                        chipKey: const Key('queue_save_collection_btn'),
                        icon: Icons.video_collection_outlined,
                        label: copy.saveCollection,
                        onPressed:
                            _busy ? null : () => _handleSaveAsCollection(copy),
                      ),
                    if (total > 0)
                      _QueueStudioChip(
                        chipKey: const Key('queue_export_m3u8_btn'),
                        icon: Icons.file_download_outlined,
                        label: copy.exportM3u8,
                        onPressed: _busy ? null : () => _handleExportM3u8(copy),
                      ),
                  ],
                ),
              ),
            const Divider(height: 1),
            if (widget.queue.items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(FiraSpacing.xxl),
                child: Text(
                  copy.emptyQueue,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: widget.onMoveItem != null
                    ? ReorderableListView.builder(
                        shrinkWrap: true,
                        buildDefaultDragHandles: false,
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.lg,
                          FiraSpacing.sm,
                          FiraSpacing.lg,
                          FiraSpacing.md,
                        ),
                        itemCount: widget.queue.items.length,
                        onReorderItem: (oldIndex, newIndex) {
                          if (newIndex != oldIndex) {
                            widget.onMoveItem!(oldIndex, newIndex);
                          }
                        },
                        itemBuilder: (ctx, i) => _QueueItemTile(
                          key: ValueKey(
                            'queue_row_${widget.queue.items[i].uid}_$i',
                          ),
                          tileKey: Key('queue_item_$i'),
                          index: i,
                          item: widget.queue.items[i],
                          isCurrent: i == widget.queue.currentIndex,
                          nowPlayingLabel: copy.nowPlaying,
                          showDragHandle: true,
                          removeTooltip: copy.removeItemTooltip,
                          onRemove: widget.onRemoveItem == null
                              ? null
                              : () => widget.onRemoveItem!(i),
                          onTap: () => widget.onJumpToIndex(i),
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
                        itemCount: widget.queue.items.length,
                        itemBuilder: (ctx, i) => _QueueItemTile(
                          key: ValueKey(
                            'queue_row_${widget.queue.items[i].uid}_$i',
                          ),
                          tileKey: Key('queue_item_$i'),
                          index: i,
                          item: widget.queue.items[i],
                          isCurrent: i == widget.queue.currentIndex,
                          nowPlayingLabel: copy.nowPlaying,
                          showDragHandle: false,
                          removeTooltip: copy.removeItemTooltip,
                          onRemove: widget.onRemoveItem == null
                              ? null
                              : () => widget.onRemoveItem!(i),
                          onTap: () => widget.onJumpToIndex(i),
                        ),
                      ),
              ),
            if (widget.queue.items.isNotEmpty)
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

class _QueueStudioChip extends StatelessWidget {
  const _QueueStudioChip({
    required this.chipKey,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Key chipKey;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Material(
      color: colors.surfaceVariant.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: InkWell(
        key: chipKey,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.sm + 2,
            vertical: FiraSpacing.xs + 1,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            border: Border.all(color: colors.hairlineBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: colors.onSurfaceVariant),
              const SizedBox(width: FiraSpacing.xs),
              Text(
                label,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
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
    required this.removeTooltip,
    this.onRemove,
    required this.onTap,
  });

  final Key tileKey;
  final int index;
  final FiraMediaItem item;
  final bool isCurrent;
  final String nowPlayingLabel;
  final bool showDragHandle;
  final String removeTooltip;
  final VoidCallback? onRemove;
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
                if (onRemove != null)
                  IconButton(
                    key: Key('queue_remove_item_$index'),
                    tooltip: removeTooltip,
                    iconSize: 16,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: onRemove,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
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

class _SaveQueueCollectionDialog extends StatefulWidget {
  const _SaveQueueCollectionDialog({required this.initialName, required this.title, required this.nameHint, required this.cancelLabel, required this.saveLabel});
  final String initialName, title, nameHint, cancelLabel, saveLabel;
  @override
  State<_SaveQueueCollectionDialog> createState() => _SaveQueueCollectionDialogState();
}

class _SaveQueueCollectionDialogState extends State<_SaveQueueCollectionDialog> {
  late final TextEditingController _ctrl;
  @override
  void initState() { super.initState(); _ctrl = TextEditingController(text: widget.initialName); }
  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('queue_save_collection_dialog'),
    title: Text(widget.title),
    content: TextField(
      key: const Key('queue_save_collection_name_field'),
      controller: _ctrl,
      autofocus: true,
      decoration: InputDecoration(labelText: widget.nameHint, border: const OutlineInputBorder()),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(widget.cancelLabel)),
      FilledButton(
        key: const Key('queue_save_collection_confirm_btn'),
        onPressed: () { final clean = _ctrl.text.trim(); if (clean.isNotEmpty) Navigator.of(context).pop(clean); },
        child: Text(widget.saveLabel),
      ),
    ],
  );
}

/// Presents [PlayerQueueDrawer] inside an adaptive Liquid Glass side/bottom sheet.
Future<void> showPlayerQueueDrawer(
  BuildContext context, {
  required FiraPlaybackQueue Function() getQueue,
  required ValueChanged<int> onJumpToIndex,
  required VoidCallback onToggleShuffle,
  required VoidCallback onCycleLoopMode,
  void Function(int oldIndex, int newIndex)? onMoveItem,
  ValueChanged<int>? onRemoveItem,
  ValueChanged<List<FiraMediaItem>>? onAppendItems,
  Future<void> Function(String name, List<int> itemIds)? onSaveAsCollection,
  Future<void> Function(String m3u8Content)? onExportM3u8,
  FiraCoreService? core,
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
        onRemoveItem: onRemoveItem == null
            ? null
            : (idx) {
                onRemoveItem(idx);
                setSheetState(() {});
              },
        onAppendItems: onAppendItems == null
            ? null
            : (extra) {
                onAppendItems(extra);
                setSheetState(() {});
              },
        onSaveAsCollection: onSaveAsCollection,
        onExportM3u8: onExportM3u8,
        core: core,
        onClose: () => Navigator.of(sheetCtx).pop(),
      ),
    ),
  );
}
