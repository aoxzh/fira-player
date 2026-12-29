// Extracted header slivers builder for [LibraryPage] so `library_page.dart`
// stays comfortably below the 1,000-line architecture guard ceiling.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/widgets/shimmer_skeleton.dart';
import '../../theme/theme.dart';
import 'custom_library_switcher_bar.dart';
import 'library_facets.dart';
import 'library_facets_sheet.dart';
import 'library_filter_bar.dart';
import 'library_folder_view.dart';
import 'library_list_and_scrubber.dart';
import 'library_media_content.dart';
import 'library_state.dart';
import 'smart_collection_builder_sheet.dart';

/// Builds the top sliver header stack (title bar, custom library bar,
/// filter bar, smart collections strip, and active facet chips) for [LibraryPage].
List<Widget> buildLibraryHeaderSlivers({
  required AppLocalizations l10n,
  required double gutter,
  required bool hasTvSpotlight,
  required LibraryPreferencesState prefs,
  required List<FiraGenreCount> genres,
  required String? selectedGenre,
  required LibraryYearRange yearRange,
  required LibraryGridDensity density,
  required bool hasFilters,
  required LibraryFacetFilter facets,
  required List<LibrarySmartCollectionRule> smartCollections,
  required String? activeSmartCollectionId,
  required List<FiraCustomLibrary> customLibraries,
  required FiraCustomLibrary? activeCustomLibrary,
  required int pendingCount,
  required bool showNsfwVault,
  required bool canShuffle,
  required bool canBatchSelect,
  required bool selectionMode,
  required bool busy,
  required bool shuffling,
  required bool rescanningAll,
  required bool enriching,
  required bool rescanningCustom,
  required ValueChanged<String?> onSelectKind,
  required VoidCallback onOpenPending,
  required ValueChanged<String> onToolAction,
  required ValueChanged<int?> onSelectCustomLibrary,
  required VoidCallback onCreateCustomLibrary,
  required ValueChanged<FiraCustomLibrary> onRescanCustomLibrary,
  required ValueChanged<FiraCustomLibrary> onEditCustomLibrary,
  required ValueChanged<FiraCustomLibrary> onDeleteCustomLibrary,
  required ValueChanged<bool> onToggleUhd,
  required ValueChanged<bool> onToggleHdr,
  required ValueChanged<bool> onToggleHideWatched,
  required ValueChanged<bool> onToggleFavorites,
  required ValueChanged<String?> onSelectGenre,
  required ValueChanged<LibraryYearRange> onSelectYearRange,
  required ValueChanged<LibraryFacetFilter> onUpdateFacets,
  required VoidCallback onSaveAsSmartCollection,
  required VoidCallback onClearFilters,
  required ValueChanged<LibrarySortField> onSelectSortField,
  required VoidCallback onToggleSortDirection,
  required ValueChanged<LibraryViewMode> onSelectViewMode,
  required ValueChanged<LibraryGridDensity> onSelectDensity,
  required ValueChanged<LibrarySmartCollectionRule> onApplySmartCollection,
  required VoidCallback onCreateSmartCollection,
  required ValueChanged<LibrarySmartCollectionRule> onEditSmartCollection,
  required VoidCallback onClearHdrOnly,
}) {
  SliverToBoxAdapter sliverPad(
    Widget child, {
    double top = 0,
    double bottom = FiraSpacing.xs + 2,
  }) => SliverToBoxAdapter(
    child: Padding(
      padding: EdgeInsets.fromLTRB(gutter, top, gutter, bottom),
      child: child,
    ),
  );

  return <Widget>[
    sliverPad(
      LibraryTopHeader(
        title: activeCustomLibrary?.name ?? l10n.navLibrary,
        l10n: l10n,
        selectedKind: prefs.kind,
        pendingCount: pendingCount,
        onSelectKind: onSelectKind,
        onOpenPending: onOpenPending,
        overflowMenu: LibraryToolsOverflowMenu(
          l10n: l10n,
          pendingCount: pendingCount,
          showNsfwVault: showNsfwVault,
          canShuffle: canShuffle,
          canBatchSelect: canBatchSelect,
          selectionMode: selectionMode,
          busy: busy,
          shuffling: shuffling,
          rescanningAll: rescanningAll,
          enriching: enriching,
          activeCustomLibrary: activeCustomLibrary,
          rescanningCustom: rescanningCustom,
          onSelected: onToolAction,
        ),
      ),
      top: hasTvSpotlight ? FiraSpacing.sm : FiraSpacing.xl,
      bottom: FiraSpacing.md,
    ),
    if (customLibraries.isNotEmpty || activeCustomLibrary != null)
      sliverPad(
        CustomLibrarySwitcherBar(
          libraries: customLibraries,
          activeLibrary: activeCustomLibrary,
          allLabel: l10n.libraryAll,
          rescanning: rescanningCustom,
          onSelectLibrary: onSelectCustomLibrary,
          onCreateLibrary: onCreateCustomLibrary,
          onRescanLibrary: onRescanCustomLibrary,
          onEditLibrary: onEditCustomLibrary,
          onDeleteLibrary: onDeleteCustomLibrary,
        ),
      ),
    sliverPad(
      LibraryFilterBar(
        prefs: prefs,
        genres: genres,
        selectedGenre: selectedGenre,
        yearRange: yearRange,
        density: density,
        hasFilters: hasFilters,
        facets: facets,
        onToggleUhd: onToggleUhd,
        onToggleHdr: onToggleHdr,
        onToggleHideWatched: onToggleHideWatched,
        onToggleFavorites: onToggleFavorites,
        onSelectGenre: onSelectGenre,
        onSelectYearRange: onSelectYearRange,
        onUpdateFacets: onUpdateFacets,
        onSaveAsSmartCollection: onSaveAsSmartCollection,
        onClearFilters: onClearFilters,
        onSelectSortField: onSelectSortField,
        onToggleSortDirection: onToggleSortDirection,
        onSelectViewMode: onSelectViewMode,
        onSelectDensity: onSelectDensity,
      ),
    ),
    sliverPad(
      LibrarySmartCollectionsStrip(
        rules: smartCollections,
        activeRuleId: activeSmartCollectionId,
        onApplyRule: onApplySmartCollection,
        onCreateRule: onCreateSmartCollection,
        onEditRule: onEditSmartCollection,
      ),
    ),
    if (!facets.isEmpty ||
        selectedGenre != null ||
        yearRange != LibraryYearRange.all ||
        prefs.hdrOnly)
      sliverPad(
        LibraryActiveFacetChipsStrip(
          facets: facets,
          selectedGenre: selectedGenre,
          yearRange: yearRange,
          hdrOnly: prefs.hdrOnly,
          onUpdateFacets: onUpdateFacets,
          onClearGenre: () => onSelectGenre(null),
          onClearYear: () => onSelectYearRange(LibraryYearRange.all),
          onClearHdrOnly: onClearHdrOnly,
          onResetAll: onClearFilters,
        ),
      ),
  ];
}

/// Builds the shimmering loading skeleton view matching the active [LibraryViewMode].
Widget buildLibraryLoadingView({
  required List<Widget> headerSlivers,
  required LibraryPreferencesState prefs,
  required LibraryGridDensity density,
  required double gutter,
  required double bottomClearance,
  required double adaptiveMaxExtent,
  required double backdropMaxExtent,
}) {
  return CustomScrollView(
    key: const Key('library_loading_scroll_view'),
    slivers: [
      ...headerSlivers,
      SliverFillRemaining(
        hasScrollBody: true,
        child: LibraryLoadingSkeleton(
          layout: switch (prefs.viewMode) {
            LibraryViewMode.backdrop => LibrarySkeletonLayout.backdropWall,
            LibraryViewMode.list => LibrarySkeletonLayout.list,
            LibraryViewMode.grid ||
            LibraryViewMode.folder => LibrarySkeletonLayout.posterGrid,
          },
          gutter: gutter,
          bottomClearance: bottomClearance,
          maxCrossAxisExtent: prefs.viewMode == LibraryViewMode.backdrop
              ? backdropMaxExtent
              : adaptiveMaxExtent,
          childAspectRatio: density.childAspectRatio,
          mainAxisSpacing: density.mainAxisSpacing,
          crossAxisSpacing: density.crossAxisSpacing,
          listItemExtent: kLibraryListTileExtent,
        ),
      ),
    ],
  );
}

/// Builds the main loaded library body (Folder view, Empty view, or Poster/List/Backdrop scroll view).
Widget buildLibraryLoadedContentView({
  required AppLocalizations l10n,
  required ScrollController scrollController,
  required List<Widget> headerSlivers,
  required Key filterTransitionKey,
  required List<FiraMediaItem> items,
  required LibraryPreferencesState prefs,
  required LibraryGridDensity density,
  required double gutter,
  required double bottomClearance,
  required double adaptiveMaxExtent,
  required double backdropMaxExtent,
  required bool canLoadMore,
  required bool loadingMore,
  required bool loadMoreFailed,
  required bool showLoadingMoreOnEmpty,
  required bool hasFilters,
  required FiraCustomLibrary? activeCustomLibrary,
  required bool rescanningCustom,
  required bool selectionMode,
  required Set<int> selectedIds,
  required void Function(FiraMediaItem item, {required bool shiftRange})
  onToggleSelectItem,
  required void Function(double width, double gutter) onViewportMeasured,
  required ValueChanged<double> onHeaderExtentMeasured,
  required ValueChanged<FiraMediaItem> onOpenItem,
  required ValueChanged<FiraMediaItem> onFocusedTvItem,
  required void Function(FiraMediaItem item, Offset globalPos)
  onSecondaryTapItem,
  required ValueChanged<FiraMediaItem> onLongPressItem,
  required VoidCallback onClearFilters,
  required VoidCallback onOpenSources,
  required ValueChanged<FiraCustomLibrary> onRescanCustom,
  required ValueChanged<FiraCustomLibrary> onEditCustom,
  required VoidCallback onLoadMore,
  required ValueChanged<String> onSelectLetter,
}) {
  if (prefs.viewMode == LibraryViewMode.folder) {
    return NestedScrollView(
      key: ValueKey('lib_folder_$filterTransitionKey'),
      headerSliverBuilder: (_, _) => headerSlivers,
      body: LibraryFolderView(
        items: items,
        gutter: gutter,
        bottomClearance: bottomClearance,
        density: density,
        adaptiveMaxExtent: adaptiveMaxExtent,
        onOpenItem: onOpenItem,
        onSecondaryTapItem: onSecondaryTapItem,
        onLongPressItem: onLongPressItem,
      ),
    );
  }
  if (items.isEmpty) {
    return buildLibraryEmptyContentView(
      l10n: l10n,
      headerSlivers: headerSlivers,
      filterTransitionKey: filterTransitionKey,
      bottomClearance: bottomClearance,
      showLoadingMore: showLoadingMoreOnEmpty,
      hasFilters: hasFilters,
      activeCustomLibrary: activeCustomLibrary,
      rescanningCustom: rescanningCustom,
      onClearFilters: onClearFilters,
      onOpenSources: onOpenSources,
      onRescanCustom: onRescanCustom,
      onEditCustom: onEditCustom,
    );
  }
  return LibraryMediaScrollView(
    key: const ValueKey('lib_content'),
    scrollController: scrollController,
    headerSlivers: headerSlivers,
    items: items,
    prefs: prefs,
    density: density,
    gutter: gutter,
    bottomClearance: bottomClearance,
    adaptiveMaxExtent: adaptiveMaxExtent,
    backdropMaxExtent: backdropMaxExtent,
    canLoadMore: canLoadMore,
    loadingMore: loadingMore,
    loadMoreFailed: loadMoreFailed,
    selectionMode: selectionMode,
    selectedIds: selectedIds,
    onToggleSelectItem: onToggleSelectItem,
    onViewportMeasured: onViewportMeasured,
    onHeaderExtentMeasured: onHeaderExtentMeasured,
    onOpenItem: onOpenItem,
    onFocusedTvItem: onFocusedTvItem,
    onSecondaryTapItem: onSecondaryTapItem,
    onLongPressItem: onLongPressItem,
    onLoadMore: onLoadMore,
    onSelectLetter: onSelectLetter,
  );
}
