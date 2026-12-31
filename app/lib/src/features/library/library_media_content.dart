// Sliver grid/list/backdrop-wall content view for LibraryPage with A-Z jump
// scrubber and pagination footer.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../home/tv_spotlight_header.dart';
import '../settings/poster_card_appearance_card.dart';
import 'backdrop_wall_card.dart';
import 'custom_library_switcher_bar.dart';
import 'library_batch_bar.dart';
import 'library_list_and_scrubber.dart';
import 'library_state.dart';
import 'poster_card.dart';

/// 根据窗口分级与用户密度偏好计算片库海报墙自适应 `maxCrossAxisExtent`：
/// - compact（手机）: ~3 列；
/// - medium（折叠屏/小平板）: 4–5 列；
/// - expanded（平板）: 5–6 列；
/// - large+（桌面大屏）: 7–8+ 列。
double resolveAdaptiveLibraryGridExtent(
  FiraAdaptiveInfo adaptive,
  LibraryGridDensity density,
) => switch (adaptive.widthClass) {
  WindowWidthClass.compact => switch (density) {
    LibraryGridDensity.compact => LibraryGridDensity.compact.maxCrossAxisExtent,
    LibraryGridDensity.standard => 152.0,
    LibraryGridDensity.large => LibraryGridDensity.large.maxCrossAxisExtent,
  },
  WindowWidthClass.medium => switch (density) {
    LibraryGridDensity.compact => 136.0,
    LibraryGridDensity.standard => 168.0,
    LibraryGridDensity.large => 224.0,
  },
  WindowWidthClass.expanded => switch (density) {
    LibraryGridDensity.compact => 144.0,
    LibraryGridDensity.standard => 184.0,
    LibraryGridDensity.large => 244.0,
  },
  WindowWidthClass.large ||
  WindowWidthClass.extraLarge => density.maxCrossAxisExtent,
};

/// Computes scroll offset for A-Z scrubber jumps across Grid, 16:9 Backdrop
/// Wall, and List views.
double computeLibraryAlphabetJumpOffset({
  required String letter,
  required List<FiraMediaItem> items,
  required LibraryPreferencesState prefs,
  required LibraryGridDensity density,
  required double maxCrossAxisExtent,
  required double viewportWidth,
  required double gutter,
}) {
  final targetIndex = findAlphabetJumpIndex(
    items,
    letter,
    ascending: prefs.sortAscending,
  );
  if (prefs.viewMode == LibraryViewMode.list) {
    return targetIndex * kLibraryListTileExtent;
  }
  final aspectRatio = prefs.viewMode == LibraryViewMode.backdrop
      ? kLibraryBackdropAspectRatio
      : density.childAspectRatio;
  final usableWidth = (viewportWidth - gutter * 2).clamp(160.0, 10000.0);
  final crossAxisCount =
      ((usableWidth + density.crossAxisSpacing) /
              (maxCrossAxisExtent + density.crossAxisSpacing))
          .ceil()
          .clamp(1, 20);
  final tileWidth =
      (usableWidth - density.crossAxisSpacing * (crossAxisCount - 1)) /
      crossAxisCount;
  final tileHeight = tileWidth / aspectRatio;
  final row = targetIndex ~/ crossAxisCount;
  return row * (tileHeight + density.mainAxisSpacing);
}

class LibraryMediaScrollView extends ConsumerWidget {
  const LibraryMediaScrollView({
    super.key,
    required this.scrollController,
    required this.items,
    required this.prefs,
    required this.density,
    required this.gutter,
    required this.bottomClearance,
    required this.adaptiveMaxExtent,
    required this.backdropMaxExtent,
    required this.canLoadMore,
    required this.loadingMore,
    this.loadMoreFailed = false,
    required this.onViewportMeasured,
    required this.onOpenItem,
    this.onQuickPlayItem,
    required this.onFocusedTvItem,
    required this.onSecondaryTapItem,
    required this.onLongPressItem,
    required this.onLoadMore,
    required this.onSelectLetter,
    this.headerSlivers = const <Widget>[],
    this.onHeaderExtentMeasured,
    this.selectionMode = false,
    this.selectedIds = const <int>{},
    this.onToggleSelectItem,
  });

  final ScrollController scrollController;
  final List<FiraMediaItem> items;
  final LibraryPreferencesState prefs;
  final LibraryGridDensity density;
  final double gutter;
  final double bottomClearance;
  final double adaptiveMaxExtent;
  final double backdropMaxExtent;
  final bool canLoadMore;
  final bool loadingMore;
  final bool loadMoreFailed;
  final void Function(double viewportWidth, double gutter) onViewportMeasured;
  final ValueChanged<FiraMediaItem> onOpenItem;
  final ValueChanged<FiraMediaItem>? onQuickPlayItem;
  final ValueChanged<FiraMediaItem> onFocusedTvItem;
  final void Function(FiraMediaItem item, Offset globalPos) onSecondaryTapItem;
  final ValueChanged<FiraMediaItem> onLongPressItem;
  final VoidCallback onLoadMore;
  final ValueChanged<String> onSelectLetter;
  final List<Widget> headerSlivers;
  final ValueChanged<double>? onHeaderExtentMeasured;
  final bool selectionMode;
  final Set<int> selectedIds;
  final void Function(FiraMediaItem item, {required bool shiftRange})?
  onToggleSelectItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final cardDisplayPrefs = ref.watch(posterCardDisplayPrefsProvider);
    final effectivePosterRatio =
        cardDisplayPrefs.showCardTitles ? density.childAspectRatio : 0.667;
    final showScrubber = prefs.isTitleSorted && items.length >= 2;
    final rightPad = showScrubber ? gutter + 28 : gutter;
    final availableBuckets = showScrubber
        ? {for (final item in items) alphabetBucketForTitle(item.title)}
        : const <String>{};

    return LayoutBuilder(
      builder: (context, constraints) {
        onViewportMeasured(constraints.maxWidth, gutter);

        final mediaSliver = prefs.viewMode == LibraryViewMode.list
            ? SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  rightPad,
                  canLoadMore ? FiraSpacing.md : bottomClearance,
                ),
                sliver: SliverFixedExtentList.builder(
                  itemExtent: kLibraryListTileExtent,
                  itemCount: items.length,
                  itemBuilder: (context, idx) {
                    final item = items[idx];
                    final isSelected = selectedIds.contains(item.id);
                    void toggle({bool shiftRange = false}) =>
                        onToggleSelectItem?.call(item, shiftRange: shiftRange);
                    return TvSpotlightFocusableItem(
                      item: item,
                      cardKeyPrefix: 'tv_library_list_card',
                      borderRadius: FiraRadius.card,
                      onActivate: selectionMode
                          ? () => toggle()
                          : () => onOpenItem(item),
                      onLongPress: () => onLongPressItem(item),
                      onFocused: onFocusedTvItem,
                      child: LibrarySelectableOverlay(
                        selectionActive: selectionMode,
                        selected: isSelected,
                        borderRadius: FiraRadius.card,
                        onToggle: ({required shiftRange}) =>
                            toggle(shiftRange: shiftRange),
                        child: LibraryListTile(
                          item: item,
                          onTap: () => onOpenItem(item),
                          onSecondaryTapUp: (pos) =>
                              onSecondaryTapItem(item, pos),
                          onLongPress: () => onLongPressItem(item),
                        ),
                      ),
                    );
                  },
                ),
              )
            : prefs.viewMode == LibraryViewMode.backdrop
            ? SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  rightPad,
                  canLoadMore ? FiraSpacing.md : bottomClearance,
                ),
                sliver: SliverGrid(
                  key: const Key('library_backdrop_grid'),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: backdropMaxExtent,
                    childAspectRatio: kLibraryBackdropAspectRatio,
                    mainAxisSpacing: density.mainAxisSpacing,
                    crossAxisSpacing: density.crossAxisSpacing,
                  ),
                  delegate: SliverChildBuilderDelegate((context, idx) {
                    final item = items[idx];
                    return LibrarySelectableOverlay(
                      selectionActive: selectionMode,
                      selected: selectedIds.contains(item.id),
                      borderRadius: FiraRadius.card,
                      onToggle: ({required shiftRange}) =>
                          onToggleSelectItem?.call(
                            item,
                            shiftRange: shiftRange,
                          ),
                      child: LibraryBackdropCard(
                        item: item,
                        displayPrefs: cardDisplayPrefs,
                        onTap: () => onOpenItem(item),
                        onFocusChange: (hasFocus) {
                          if (hasFocus) onFocusedTvItem(item);
                        },
                        onSecondaryTapUp: (pos) =>
                            onSecondaryTapItem(item, pos),
                        onLongPress: () => onLongPressItem(item),
                      ),
                    );
                  }, childCount: items.length),
                ),
              )
            : SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  rightPad,
                  canLoadMore ? FiraSpacing.md : bottomClearance,
                ),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: adaptiveMaxExtent,
                    childAspectRatio: effectivePosterRatio,
                    mainAxisSpacing: density.mainAxisSpacing,
                    crossAxisSpacing: density.crossAxisSpacing,
                  ),
                  delegate: SliverChildBuilderDelegate((context, idx) {
                    final item = items[idx];
                    void toggle() => onToggleSelectItem?.call(
                      item,
                      shiftRange: HardwareKeyboard.instance.isShiftPressed,
                    );
                    return TvSpotlightFocusableItem(
                      item: item,
                      cardKeyPrefix: 'tv_library_card',
                      onActivate: selectionMode
                          ? toggle
                          : () => onOpenItem(item),
                      onLongPress: () => onLongPressItem(item),
                      onFocused: onFocusedTvItem,
                      child: PosterCard(
                        item: item,
                        displayPrefs: cardDisplayPrefs,
                        onTap: () => onOpenItem(item),
                        onQuickPlay: onQuickPlayItem == null
                            ? null
                            : () => onQuickPlayItem!(item),
                        onSecondaryTapUp: (pos) =>
                            onSecondaryTapItem(item, pos),
                        onLongPress: () => onLongPressItem(item),
                        selectionMode: selectionMode,
                        isSelected: selectedIds.contains(item.id),
                        onSelectionToggle: onToggleSelectItem == null
                            ? null
                            : toggle,
                      ),
                    );
                  }, childCount: items.length),
                ),
              );

        final scrollView = CustomScrollView(
          key: const Key('library_sliver_scroll_view'),
          controller: scrollController,
          scrollCacheExtent: const ScrollCacheExtent.pixels(640),
          slivers: [
            ...headerSlivers,
            SliverLayoutBuilder(
              builder: (_, sliverConstraints) {
                onHeaderExtentMeasured?.call(
                  sliverConstraints.precedingScrollExtent + FiraSpacing.sm,
                );
                return mediaSliver;
              },
            ),
            if (canLoadMore || loadingMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    FiraSpacing.lg,
                    FiraSpacing.sm,
                    FiraSpacing.lg,
                    bottomClearance,
                  ),
                  child: Center(
                    child: loadingMore
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : OutlinedButton.icon(
                            key: Key(
                              loadMoreFailed
                                  ? 'library_load_more_retry_btn'
                                  : 'library_load_more_btn',
                            ),
                            onPressed: onLoadMore,
                            icon: Icon(
                              loadMoreFailed
                                  ? Icons.refresh_rounded
                                  : Icons.expand_more_rounded,
                            ),
                            label: Text(
                              loadMoreFailed
                                  ? l10n.updaterRetry
                                  : l10n.libraryLoadMore,
                            ),
                          ),
                  ),
                ),
              ),
          ],
        );

        if (!showScrubber) return scrollView;
        return Stack(
          children: [
            scrollView,
            Positioned(
              right: 6,
              top: FiraSpacing.sm,
              bottom: FiraSpacing.lg,
              child: Center(
                child: LibraryAlphabetScrubber(
                  availableBuckets: availableBuckets,
                  onSelectLetter: onSelectLetter,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Shared empty / auto-paging sliver body extracted from `LibraryPage`.
Widget buildLibraryEmptyContentView({
  required AppLocalizations l10n,
  required List<Widget> headerSlivers,
  required Key filterTransitionKey,
  required double bottomClearance,
  required bool showLoadingMore,
  required bool hasFilters,
  required FiraCustomLibrary? activeCustomLibrary,
  required bool rescanningCustom,
  required VoidCallback onClearFilters,
  required VoidCallback onOpenSources,
  required ValueChanged<FiraCustomLibrary> onRescanCustom,
  required ValueChanged<FiraCustomLibrary> onEditCustom,
}) {
  Widget wrap(Widget child, {required Key key}) => CustomScrollView(
    key: key,
    slivers: [...headerSlivers, SliverFillRemaining(hasScrollBody: false, child: child)],
  );
  if (showLoadingMore) {
    return wrap(
      Center(
        key: const Key('library_filter_loading_more'),
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomClearance),
          child: const CircularProgressIndicator(),
        ),
      ),
      key: const ValueKey('lib_loading_more_scroll'),
    );
  }
  if (hasFilters) {
    return wrap(
      FiraEmptyState(
        pose: FiraMascotPose.thinking,
        title: l10n.libraryNoFilteredTitle,
        body: l10n.libraryNoFilteredBody,
        primaryAction: FilledButton.icon(
          key: const Key('library_clear_filters_btn'),
          onPressed: onClearFilters,
          icon: const Icon(Icons.filter_alt_off_rounded),
          label: Text(l10n.libraryClearFilters),
        ),
      ),
      key: ValueKey('lib_empty_filtered_$filterTransitionKey'),
    );
  }
  if (activeCustomLibrary != null) {
    return wrap(
      CustomLibraryEmptyState(
        library: activeCustomLibrary,
        rescanning: rescanningCustom,
        onRescan: () => onRescanCustom(activeCustomLibrary),
        onEdit: () => onEditCustom(activeCustomLibrary),
      ),
      key: ValueKey('lib_empty_custom_${activeCustomLibrary.id}'),
    );
  }
  return wrap(
    FiraEmptyState(
      pose: FiraMascotPose.sad,
      title: l10n.sourcesEmpty,
      primaryAction: FilledButton.icon(
        onPressed: onOpenSources,
        icon: const Icon(Icons.add_rounded),
        label: Text(l10n.actionAddSource),
      ),
    ),
    key: ValueKey('lib_empty_$filterTransitionKey'),
  );
}

/// Rescans all enabled non-direct media sources and refreshes library providers.
Future<void> runLibraryRescanAllSources(
  BuildContext context,
  WidgetRef ref,
) async {
  final l10n = AppLocalizations.of(context);
  var totalAdded = 0;
  var totalUpdated = 0;
  var failed = 0;
  try {
    final core = ref.read(firaCoreProvider);
    final sources = await core.listSources();
    for (final src in sources.where(
      (s) => s.enabled && s.scanMode != 'direct',
    )) {
      if (!context.mounted) break;
      try {
        final (added, updated) = await core.scanSource(src.id);
        totalAdded += added;
        totalUpdated += updated;
      } catch (_) {
        failed++;
      }
    }
    if (!context.mounted) return;
    invalidateAllLibraryProviders(ref);
    final msg = failed > 0
        ? l10n.sourcesScanAllWithErrors(totalAdded, totalUpdated, failed)
        : l10n.sourcesScanAllSummary(totalAdded, totalUpdated);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}
