// Responsive filter, sort, view-mode & grid-density toolbar for `LibraryPage`.
//
// - Desktop (>= 900dp): single crisp row (scrollable filters on left, hairline
//   divider, pinned Sort / Direction / View / Density cluster on right).
// - Compact & Medium (< 900dp): 2 sleek compact rows (horizontally scrollable
//   filter chips on row 1; Sort / Direction / View / Density always immediately
//   reachable on row 2 without horizontal scrolling, even on 360dp phones).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'library_list_and_scrubber.dart';
import 'library_state.dart';

class LibraryFilterBar extends StatelessWidget {
  const LibraryFilterBar({
    super.key,
    required this.prefs,
    required this.genres,
    required this.selectedGenre,
    required this.yearRange,
    required this.density,
    required this.hasFilters,
    required this.onToggleUhd,
    required this.onToggleHdr,
    required this.onToggleHideWatched,
    required this.onToggleFavorites,
    required this.onSelectGenre,
    required this.onSelectYearRange,
    required this.onClearFilters,
    required this.onSelectSortField,
    required this.onToggleSortDirection,
    required this.onToggleViewMode,
    required this.onSelectDensity,
  });

  final LibraryPreferencesState prefs;
  final List<FiraGenreCount> genres;
  final String? selectedGenre;
  final LibraryYearRange yearRange;
  final LibraryGridDensity density;
  final bool hasFilters;
  final ValueChanged<bool> onToggleUhd;
  final ValueChanged<bool> onToggleHdr;
  final ValueChanged<bool> onToggleHideWatched;
  final ValueChanged<bool> onToggleFavorites;
  final ValueChanged<String?> onSelectGenre;
  final ValueChanged<LibraryYearRange> onSelectYearRange;
  final VoidCallback onClearFilters;
  final ValueChanged<LibrarySortField> onSelectSortField;
  final VoidCallback onToggleSortDirection;
  final VoidCallback onToggleViewMode;
  final ValueChanged<LibraryGridDensity> onSelectDensity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        const chipDensity = VisualDensity.compact;
        const tapTarget = MaterialTapTargetSize.shrinkWrap;

        Widget qChip(
          String keyName,
          String label,
          bool selected,
          ValueChanged<bool> onSelected, {
          Widget? avatar,
        }) => FilterChip(
          key: Key(keyName),
          visualDensity: chipDensity,
          materialTapTargetSize: tapTarget,
          avatar: avatar,
          label: Text(label),
          selected: selected,
          onSelected: onSelected,
        );

        final filterControls = <Widget>[
          qChip('library_uhd_chip', '4K UHD', prefs.uhdOnly, onToggleUhd),
          qChip('library_hdr_chip', 'HDR / DV', prefs.hdrOnly, onToggleHdr),
          qChip(
            'library_hide_watched_chip',
            l10n.libraryHideWatched,
            prefs.hideWatched,
            onToggleHideWatched,
            avatar: Icon(
              prefs.hideWatched
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_off_outlined,
              size: 16,
            ),
          ),
          qChip(
            'library_favorites_chip',
            l10n.libraryFavoritesOnly,
            prefs.favoritesOnly,
            onToggleFavorites,
          ),
          PopupMenuButton<String>(
            key: const Key('library_genre_filter_btn'),
            onSelected: (v) => onSelectGenre(v.isEmpty ? null : v),
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: '',
                child: Text(l10n.libraryAllGenres),
              ),
              for (final g in genres)
                PopupMenuItem<String>(
                  value: g.name,
                  child: Text('${g.name} (${g.itemCount})'),
                ),
            ],
            child: Chip(
              visualDensity: chipDensity,
              materialTapTargetSize: tapTarget,
              avatar: Icon(
                Icons.category_outlined,
                size: 16,
                color: selectedGenre != null ? colors.accent : null,
              ),
              label: Text(selectedGenre ?? l10n.libraryGenre),
            ),
          ),
          PopupMenuButton<LibraryYearRange>(
            key: const Key('library_year_filter_btn'),
            onSelected: onSelectYearRange,
            itemBuilder: (_) => [
              for (final p in LibraryYearRange.values)
                PopupMenuItem<LibraryYearRange>(
                  value: p,
                  child: Text(p.localizedLabel(l10n)),
                ),
            ],
            child: Chip(
              visualDensity: chipDensity,
              materialTapTargetSize: tapTarget,
              avatar: Icon(
                Icons.calendar_today_outlined,
                size: 15,
                color: yearRange != LibraryYearRange.all ? colors.accent : null,
              ),
              label: Text(
                yearRange == LibraryYearRange.all
                    ? l10n.libraryYear
                    : yearRange.localizedLabel(l10n),
              ),
            ),
          ),
          if (hasFilters)
            ActionChip(
              key: const Key('library_inline_clear_filters_chip'),
              visualDensity: chipDensity,
              materialTapTargetSize: tapTarget,
              avatar: const Icon(Icons.close_rounded, size: 15),
              label: Text(l10n.commonClear),
              onPressed: onClearFilters,
            ),
        ];

        final viewControls = <Widget>[
          PopupMenuButton<LibrarySortField>(
            key: const Key('library_sort_menu_btn'),
            onSelected: onSelectSortField,
            itemBuilder: (_) => [
              for (final s in [
                (
                  'library_sort_recent',
                  LibrarySortField.recent,
                  l10n.librarySortRecentMenu,
                ),
                (
                  'library_sort_rating',
                  LibrarySortField.rating,
                  l10n.librarySortRatingMenu,
                ),
                (
                  'library_sort_year',
                  LibrarySortField.year,
                  l10n.librarySortYearMenu,
                ),
                (
                  'library_sort_title',
                  LibrarySortField.title,
                  l10n.librarySortTitleMenu,
                ),
              ])
                PopupMenuItem(key: Key(s.$1), value: s.$2, child: Text(s.$3)),
            ],
            child: Chip(
              visualDensity: chipDensity,
              materialTapTargetSize: tapTarget,
              avatar: const Icon(Icons.sort_rounded, size: 16),
              label: Text(switch (prefs.sortField) {
                LibrarySortField.recent => l10n.librarySortRecent,
                LibrarySortField.rating => l10n.librarySortRating,
                LibrarySortField.year => l10n.libraryYear,
                LibrarySortField.title => l10n.librarySortTitle,
              }),
            ),
          ),
          Tooltip(
            message: prefs.sortAscending
                ? l10n.librarySortAscTooltip
                : l10n.librarySortDescTooltip,
            child: ActionChip(
              key: const Key('library_sort_direction_btn'),
              visualDensity: chipDensity,
              materialTapTargetSize: tapTarget,
              avatar: Icon(
                prefs.sortAscending
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
              label: Text(
                prefs.sortAscending ? 'ASC' : 'DESC',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              onPressed: onToggleSortDirection,
            ),
          ),
          Tooltip(
            message: prefs.viewMode == LibraryViewMode.grid
                ? l10n.librarySwitchToListTooltip
                : l10n.librarySwitchToGridTooltip,
            child: ActionChip(
              key: const Key('library_view_mode_toggle'),
              visualDensity: chipDensity,
              materialTapTargetSize: tapTarget,
              avatar: Icon(
                prefs.viewMode == LibraryViewMode.grid
                    ? Icons.view_list_rounded
                    : Icons.grid_view_rounded,
                size: 16,
              ),
              label: Text(
                prefs.viewMode == LibraryViewMode.grid
                    ? l10n.libraryViewList
                    : l10n.libraryViewGrid,
              ),
              onPressed: onToggleViewMode,
            ),
          ),
          if (prefs.viewMode == LibraryViewMode.grid)
            LibraryDensitySwitcher(
              density: density,
              compact: true,
              onChanged: onSelectDensity,
            ),
        ];

        final filterStrip = SingleChildScrollView(
          key: const Key('library_filter_horizontal_strip'),
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < filterControls.length; i++) ...[
                if (i > 0) const SizedBox(width: FiraSpacing.xs),
                filterControls[i],
              ],
            ],
          ),
        );

        if (constraints.maxWidth < 600) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              filterStrip,
              const SizedBox(height: FiraSpacing.xs + 2),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: viewControls,
              ),
            ],
          );
        }

        if (constraints.maxWidth < 900) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: filterControls,
              ),
              const SizedBox(height: FiraSpacing.xs + 2),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: viewControls,
              ),
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: filterStrip),
            Container(
              width: 1,
              height: 20,
              margin: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm),
              color: colors.hairlineBorder,
            ),
            for (var i = 0; i < viewControls.length; i++) ...[
              if (i > 0) const SizedBox(width: FiraSpacing.xs),
              viewControls[i],
            ],
          ],
        );
      },
    );
  }
}
