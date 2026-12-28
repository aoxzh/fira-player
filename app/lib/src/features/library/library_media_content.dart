// Sliver grid/list/backdrop-wall content view for LibraryPage with A-Z jump
// scrubber and pagination footer.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../home/tv_spotlight_header.dart';
import 'backdrop_wall_card.dart';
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

class LibraryMediaScrollView extends StatelessWidget {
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
    required this.onViewportMeasured,
    required this.onOpenItem,
    required this.onFocusedTvItem,
    required this.onSecondaryTapItem,
    required this.onLongPressItem,
    required this.onLoadMore,
    required this.onSelectLetter,
    this.headerSlivers = const <Widget>[],
    this.onHeaderExtentMeasured,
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
  final void Function(double viewportWidth, double gutter) onViewportMeasured;
  final ValueChanged<FiraMediaItem> onOpenItem;
  final ValueChanged<FiraMediaItem> onFocusedTvItem;
  final void Function(FiraMediaItem item, Offset globalPos) onSecondaryTapItem;
  final ValueChanged<FiraMediaItem> onLongPressItem;
  final VoidCallback onLoadMore;
  final ValueChanged<String> onSelectLetter;
  final List<Widget> headerSlivers;
  final ValueChanged<double>? onHeaderExtentMeasured;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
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
                    return TvSpotlightFocusableItem(
                      item: item,
                      cardKeyPrefix: 'tv_library_list_card',
                      borderRadius: FiraRadius.card,
                      onActivate: () => onOpenItem(item),
                      onLongPress: () => onLongPressItem(item),
                      onFocused: onFocusedTvItem,
                      child: LibraryListTile(
                        item: item,
                        onTap: () => onOpenItem(item),
                        onSecondaryTapUp: (pos) =>
                            onSecondaryTapItem(item, pos),
                        onLongPress: () => onLongPressItem(item),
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
                    return LibraryBackdropCard(
                      item: item,
                      onTap: () => onOpenItem(item),
                      onFocusChange: (hasFocus) {
                        if (hasFocus) onFocusedTvItem(item);
                      },
                      onSecondaryTapUp: (pos) => onSecondaryTapItem(item, pos),
                      onLongPress: () => onLongPressItem(item),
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
                    childAspectRatio: density.childAspectRatio,
                    mainAxisSpacing: density.mainAxisSpacing,
                    crossAxisSpacing: density.crossAxisSpacing,
                  ),
                  delegate: SliverChildBuilderDelegate((context, idx) {
                    final item = items[idx];
                    return TvSpotlightFocusableItem(
                      item: item,
                      cardKeyPrefix: 'tv_library_card',
                      onActivate: () => onOpenItem(item),
                      onLongPress: () => onLongPressItem(item),
                      onFocused: onFocusedTvItem,
                      child: PosterCard(
                        item: item,
                        onTap: () => onOpenItem(item),
                        onSecondaryTapUp: (pos) =>
                            onSecondaryTapItem(item, pos),
                        onLongPress: () => onLongPressItem(item),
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
                            key: const Key('library_load_more_btn'),
                            onPressed: onLoadMore,
                            icon: const Icon(Icons.expand_more_rounded),
                            label: Text(l10n.libraryLoadMore),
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
