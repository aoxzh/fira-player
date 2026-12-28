// Compact, DPAD-accessible Custom Media Library switcher strip + active-library
// quick actions (Rescan / Edit / Delete) and empty state for `LibraryPage`.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'custom_library_editor_sheet.dart';

/// Compact top switcher strip on `LibraryPage`:
/// `[All / 全部] [Custom Library 1] [Custom Library 2] ... [+ New]`
/// plus inline quick actions (**Rescan / Edit / Delete**) when a custom library
/// is active.
class CustomLibrarySwitcherBar extends StatelessWidget {
  const CustomLibrarySwitcherBar({
    super.key,
    required this.libraries,
    required this.activeLibrary,
    required this.allLabel,
    required this.rescanning,
    required this.onSelectLibrary,
    required this.onCreateLibrary,
    required this.onRescanLibrary,
    required this.onEditLibrary,
    required this.onDeleteLibrary,
  });

  final List<FiraCustomLibrary> libraries;
  final FiraCustomLibrary? activeLibrary;
  final String allLabel;
  final bool rescanning;
  final ValueChanged<int?> onSelectLibrary;
  final VoidCallback onCreateLibrary;
  final ValueChanged<FiraCustomLibrary> onRescanLibrary;
  final ValueChanged<FiraCustomLibrary> onEditLibrary;
  final ValueChanged<FiraCustomLibrary> onDeleteLibrary;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final active = activeLibrary;

    return Row(
      key: const Key('library_custom_switcher_bar'),
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _SwitcherPill(
                  key: const Key('library_switcher_all'),
                  label: allLabel,
                  icon: Icons.video_library_outlined,
                  selected: active == null,
                  accentColor: colors.accent,
                  onTap: () => onSelectLibrary(null),
                ),
                for (final lib in libraries) ...[
                  const SizedBox(width: FiraSpacing.xs + 2),
                  _SwitcherPill(
                    key: Key('library_switcher_lib_${lib.id}'),
                    label: lib.name,
                    count: lib.itemCount,
                    icon: resolveCustomLibraryIcon(lib.icon),
                    selected: active?.id == lib.id,
                    accentColor:
                        parseCustomLibraryHexColor(lib.accentColor) ??
                        colors.accent,
                    onTap: () => onSelectLibrary(lib.id),
                  ),
                ],
                const SizedBox(width: FiraSpacing.xs + 2),
                _SwitcherPill(
                  key: const Key('library_switcher_create_btn'),
                  label: customLibraryLocalized(
                    locale,
                    en: 'New Library',
                    zhHans: '新建媒体库',
                    zhHant: '建立媒體庫',
                    ja: '新規作成',
                  ),
                  icon: Icons.add_rounded,
                  selected: false,
                  accentColor: colors.accent,
                  dashedHint: true,
                  onTap: onCreateLibrary,
                ),
              ],
            ),
          ),
        ),
        if (active != null) ...[
          const SizedBox(width: FiraSpacing.sm),
          IconButton(
            key: const Key('library_active_rescan_btn'),
            tooltip: customLibraryLocalized(
              locale,
              en: 'Rescan This Library',
              zhHans: '重新扫描此媒体库',
              zhHant: '重新掃描此媒體庫',
              ja: 'このライブラリを再スキャン',
            ),
            visualDensity: VisualDensity.compact,
            onPressed: rescanning ? null : () => onRescanLibrary(active),
            icon: rescanning
                ? const SizedBox.square(
                    dimension: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    Icons.sync_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
          ),
          IconButton(
            key: const Key('library_active_edit_btn'),
            tooltip: customLibraryLocalized(
              locale,
              en: 'Edit Library',
              zhHans: '编辑媒体库',
              zhHant: '編輯媒體庫',
              ja: 'ライブラリを編集',
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () => onEditLibrary(active),
            icon: Icon(
              Icons.tune_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ),
          IconButton(
            key: const Key('library_active_delete_btn'),
            tooltip: customLibraryLocalized(
              locale,
              en: 'Delete Library',
              zhHans: '删除媒体库',
              zhHant: '刪除媒體庫',
              ja: 'ライブラリを削除',
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () => onDeleteLibrary(active),
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: colors.danger,
            ),
          ),
        ],
      ],
    );
  }
}

class _SwitcherPill extends StatefulWidget {
  const _SwitcherPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.accentColor,
    required this.onTap,
    this.count,
    this.dashedHint = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;
  final int? count;
  final bool dashedHint;

  @override
  State<_SwitcherPill> createState() => _SwitcherPillState();
}

class _SwitcherPillState extends State<_SwitcherPill> {
  bool _focused = false;

  bool _isActivate(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.gameButtonA;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final selected = widget.selected;
    final accentColor = widget.accentColor;
    final bg = selected
        ? accentColor.withValues(alpha: 0.18)
        : (widget.dashedHint ? Colors.transparent : colors.surfaceVariant);
    final borderColor = _focused
        ? colors.flameGold
        : (selected ? accentColor : colors.hairlineBorder);
    final fg = selected ? accentColor : colors.onSurface;

    return Focus(
      onFocusChange: (hasFocus) {
        if (_focused != hasFocus) setState(() => _focused = hasFocus);
        if (hasFocus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && Scrollable.maybeOf(context) != null) {
              Scrollable.ensureVisible(
                context,
                alignment: 0.5,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : FiraDurations.fast,
              );
            }
          });
        }
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && _isActivate(event.logicalKey)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: FiraDurations.fast,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.xs + 3,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              border: Border.all(
                color: borderColor,
                width: (_focused || selected) ? 1.5 : 0.85,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 15, color: fg),
                const SizedBox(width: FiraSpacing.xs + 2),
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (widget.count != null) ...[
                  const SizedBox(width: FiraSpacing.xs + 1),
                  Text(
                    '${widget.count}',
                    style: textTheme.labelSmall?.copyWith(
                      color: selected
                          ? accentColor.withValues(alpha: 0.86)
                          : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Overflow tools menu for `LibraryPage`, surfacing active-library Rescan/Edit/Delete
/// actions alongside global shuffle, collections, downloads, workbench, health, stats, and scrape.
class LibraryToolsOverflowMenu extends StatelessWidget {
  const LibraryToolsOverflowMenu({
    super.key,
    required this.l10n,
    required this.pendingCount,
    required this.showNsfwVault,
    required this.canShuffle,
    required this.busy,
    required this.shuffling,
    required this.rescanningAll,
    required this.enriching,
    required this.onSelected,
    this.activeCustomLibrary,
    this.rescanningCustom = false,
    this.selectionMode = false,
    this.canBatchSelect = false,
  });

  final AppLocalizations l10n;
  final int pendingCount;
  final bool showNsfwVault;
  final bool canShuffle;
  final bool busy;
  final bool shuffling;
  final bool rescanningAll;
  final bool enriching;
  final ValueChanged<String> onSelected;
  final FiraCustomLibrary? activeCustomLibrary;
  final bool rescanningCustom;
  final bool selectionMode;
  final bool canBatchSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final shuffleLabel = deepLinkLocalized(
      locale,
      en: 'Shuffle Play',
      zhHans: '随机播放',
      zhHant: '隨機播放',
      ja: 'シャッフル再生',
    );
    final rescanAllLabel = deepLinkLocalized(
      locale,
      en: 'Re-scan All Sources',
      zhHans: '重新扫描全部媒体源',
      zhHant: '重新掃描全部媒體來源',
      ja: 'すべてのソースを再スキャン',
    );
    final specs = <(String, IconData, String, bool, bool)>[
      if (activeCustomLibrary != null) ...[
        (
          'rescan_custom',
          Icons.sync_rounded,
          customLibraryLocalized(
            locale,
            en: 'Rescan This Library',
            zhHans: '重新扫描此媒体库',
            zhHant: '重新掃描此媒體庫',
            ja: 'このライブラリを再スキャン',
          ),
          !rescanningCustom,
          false,
        ),
        (
          'edit_custom',
          Icons.edit_outlined,
          customLibraryLocalized(
            locale,
            en: 'Edit Library',
            zhHans: '编辑媒体库',
            zhHant: '編輯媒體庫',
            ja: 'ライブラリを編集',
          ),
          true,
          false,
        ),
        (
          'delete_custom',
          Icons.delete_outline_rounded,
          customLibraryLocalized(
            locale,
            en: 'Delete Library',
            zhHans: '删除媒体库',
            zhHant: '刪除媒體庫',
            ja: 'ライブラリを削除',
          ),
          true,
          true,
        ),
      ],
      ('create_custom', Icons.create_new_folder_outlined, l10n.libraryNewCustomLibrary, true, false),
      (
        'batch_select',
        selectionMode ? Icons.check_box_rounded : Icons.checklist_rounded,
        selectionMode ? l10n.libraryBatchExitSelect : l10n.libraryBatchSelect,
        canBatchSelect || selectionMode,
        false,
      ),
      ('bookmarks_hub', Icons.bookmarks_outlined, l10n.bookmarksHubTitle, true, false),
      ('open_playlist', Icons.playlist_play_rounded, l10n.openLocalPlaylistLabel, true, false),
      ('shuffle_play', Icons.shuffle_rounded, shuffleLabel, canShuffle && !shuffling, false),
      ('rescan_all', Icons.sync_rounded, rescanAllLabel, !rescanningAll, false),
      ('collections', Icons.video_collection_outlined, l10n.collectionsTitle, true, false),
      ('downloads', Icons.download_for_offline_outlined, l10n.offlineTitle, true, false),
      ('workbench', Icons.auto_fix_high_outlined, l10n.workbenchTitle, true, false),
      ('health', Icons.health_and_safety_outlined, l10n.healthTitle, true, false),
      ('stats', Icons.bar_chart_rounded, l10n.statsTitle, true, false),
      if (showNsfwVault)
        ('nsfw_vault', Icons.lock_outline_rounded, l10n.nsfwVaultTitle, true, false),
      ('scrape', Icons.auto_awesome_rounded, l10n.libraryScrapeMetadata, !enriching, false),
      if (pendingCount > 0)
        ('pending', Icons.fact_check_outlined, l10n.libraryPendingCount(pendingCount), true, false),
    ];

    return PopupMenuButton<String>(
      key: const Key('library_tools_overflow_btn'),
      tooltip: l10n.mediaActionMore,
      onSelected: onSelected,
      icon: busy
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.more_horiz_rounded, color: colors.onSurfaceVariant),
      itemBuilder: (_) => [
        for (final s in specs)
          PopupMenuItem<String>(
            key: Key('library_tool_${s.$1}'),
            value: s.$1,
            enabled: s.$4,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(s.$2, size: 18, color: s.$5 ? colors.danger : null),
                const SizedBox(width: FiraSpacing.sm),
                Flexible(
                  child: Text(
                    s.$3,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: s.$5 ? TextStyle(color: colors.danger) : null,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Responsive top header for `LibraryPage` with kind segmented control,
/// pending review badge, and tools overflow menu.
class LibraryTopHeader extends StatelessWidget {
  const LibraryTopHeader({
    super.key,
    required this.title,
    required this.l10n,
    required this.selectedKind,
    required this.pendingCount,
    required this.overflowMenu,
    required this.onSelectKind,
    required this.onOpenPending,
  });

  final String title;
  final AppLocalizations l10n;
  final String? selectedKind;
  final int pendingCount;
  final Widget overflowMenu;
  final ValueChanged<String?> onSelectKind;
  final VoidCallback onOpenPending;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compactHeader = constraints.maxWidth < 600;
        final narrowSegmented = constraints.maxWidth < 960;
        final segmented = SegmentedButton<String?>(
          key: const Key('library_kind_segmented'),
          showSelectedIcon: !narrowSegmented,
          style: narrowSegmented
              ? const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: FiraSpacing.sm),
                  ),
                )
              : null,
          segments: [
            ButtonSegment(value: null, label: Text(l10n.libraryAll)),
            ButtonSegment(value: 'movie', label: Text(l10n.libraryMovies)),
            ButtonSegment(value: 'series', label: Text(l10n.librarySeries)),
            ButtonSegment(value: 'anime', label: Text(l10n.libraryAnime)),
          ],
          selected: {selectedKind},
          onSelectionChanged: (set) => onSelectKind(set.first),
        );

        if (compactHeader) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FiraPageHeader(
                title: title,
                actions: [
                  if (pendingCount > 0)
                    FilledButton.tonal(
                      onPressed: onOpenPending,
                      child: Text('$pendingCount'),
                    ),
                  overflowMenu,
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: segmented,
              ),
            ],
          );
        }

        return FiraPageHeader(
          key: const Key('library_medium_single_row_header'),
          title: title,
          actions: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: narrowSegmented ? 360 : 480,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: segmented,
              ),
            ),
            if (pendingCount > 0)
              FilledButton.tonalIcon(
                onPressed: onOpenPending,
                icon: const Icon(Icons.fact_check_outlined, size: 17),
                label: Text(l10n.libraryPendingCount(pendingCount)),
              ),
            overflowMenu,
          ],
        );
      },
    );
  }
}

/// Empty state displayed when an active custom library currently has 0 items.
class CustomLibraryEmptyState extends StatelessWidget {
  const CustomLibraryEmptyState({
    super.key,
    required this.library,
    required this.rescanning,
    required this.onRescan,
    required this.onEdit,
  });

  final FiraCustomLibrary library;
  final bool rescanning;
  final VoidCallback onRescan;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    return FiraEmptyState(
      key: Key('custom_library_empty_${library.id}'),
      pose: FiraMascotPose.thinking,
      title: customLibraryLocalized(
        locale,
        en: 'No items in "${library.name}" yet',
        zhHans: '「${library.name}」中暂无影片',
        zhHant: '「${library.name}」中暫無影片',
        ja: '「${library.name}」にはまだアイテムがありません',
      ),
      body: customLibraryLocalized(
        locale,
        en: 'Scan bound folders or adjust this library\'s folder bindings.',
        zhHans: '可立即重新扫描绑定的文件夹，或编辑该媒体库的文件夹配置。',
        zhHant: '可立即重新掃描綁定的資料夾，或編輯該媒體庫的資料夾設定。',
        ja: 'バインド済みフォルダを再スキャンするか、フォルダ設定を編集してください。',
      ),
      primaryAction: Wrap(
        spacing: FiraSpacing.sm,
        runSpacing: FiraSpacing.sm,
        alignment: WrapAlignment.center,
        children: [
          FilledButton.icon(
            key: const Key('custom_library_empty_rescan_btn'),
            onPressed: rescanning ? null : onRescan,
            icon: const Icon(Icons.sync_rounded, size: 17),
            label: Text(
              customLibraryLocalized(
                locale,
                en: 'Rescan Library',
                zhHans: '重新扫描此媒体库',
                zhHant: '重新掃描此媒體庫',
                ja: '再スキャン',
              ),
            ),
          ),
          OutlinedButton.icon(
            key: const Key('custom_library_empty_edit_btn'),
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 17),
            label: Text(
              customLibraryLocalized(
                locale,
                en: 'Edit Library',
                zhHans: '编辑媒体库',
                zhHant: '編輯媒體庫',
                ja: 'ライブラリを編集',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
