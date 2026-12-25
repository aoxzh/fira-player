// Compact filter, sort, view-mode (Grid / List / Folder) & grid-density bar
// strictly aligned with `design/UI_DESIGN_SPEC.md` Section 5.2:
// - Max 3 quick filter chips inline + 1 `Filters` sheet button (HDR/Genre/Year)
// - Standard themed controls for Sort / Direction / ViewMode / Density.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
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
    required this.onSelectViewMode,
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
  final ValueChanged<LibraryViewMode> onSelectViewMode;
  final ValueChanged<LibraryGridDensity> onSelectDensity;

  static String _t(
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

  int get _sheetFilterCount =>
      (prefs.hdrOnly ? 1 : 0) +
      (selectedGenre != null ? 1 : 0) +
      (yearRange != LibraryYearRange.all ? 1 : 0);

  Future<void> _openFiltersSheet(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    var localHdr = prefs.hdrOnly;
    var localGenre = selectedGenre;
    var localYear = yearRange;

    await showFiraAdaptiveSheet<void>(
      context: context,
      title: _t(
        locale,
        en: 'Filters',
        zhHans: '筛选条件',
        zhHant: '篩選條件',
        ja: 'フィルター',
      ),
      maxDialogWidth: 480,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SingleChildScrollView(
          key: const Key('library_filters_sheet'),
          padding: const EdgeInsets.only(bottom: FiraSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              FiraSectionHeader(
                title: _t(
                  locale,
                  en: 'Dynamic Range',
                  zhHans: '画质规格',
                  zhHant: '畫質規格',
                  ja: 'ダイナミックレンジ',
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  FilterChip(
                    key: const Key('library_hdr_chip'),
                    label: const Text('HDR / DV'),
                    selected: localHdr,
                    onSelected: (v) {
                      setSheetState(() => localHdr = v);
                      onToggleHdr(v);
                    },
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.md),
              FiraSectionHeader(title: l10n.libraryGenre),
              const SizedBox(height: FiraSpacing.xs),
              Wrap(
                key: const Key('library_genre_filter_btn'),
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  ChoiceChip(
                    label: Text(l10n.libraryAllGenres),
                    selected: localGenre == null,
                    onSelected: (_) {
                      setSheetState(() => localGenre = null);
                      onSelectGenre(null);
                    },
                  ),
                  for (final g in genres)
                    ChoiceChip(
                      label: Text('${g.name} (${g.itemCount})'),
                      selected: localGenre == g.name,
                      onSelected: (_) {
                        setSheetState(() => localGenre = g.name);
                        onSelectGenre(g.name);
                      },
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.md),
              FiraSectionHeader(title: l10n.libraryYear),
              const SizedBox(height: FiraSpacing.xs),
              Wrap(
                key: const Key('library_year_filter_btn'),
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final y in LibraryYearRange.values)
                    ChoiceChip(
                      label: Text(y.localizedLabel(l10n)),
                      selected: localYear == y,
                      onSelected: (_) {
                        setSheetState(() => localYear = y);
                        onSelectYearRange(y);
                      },
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('library_sheet_clear_filters_btn'),
                    onPressed: () {
                      setSheetState(() {
                        localHdr = false;
                        localGenre = null;
                        localYear = LibraryYearRange.all;
                      });
                      onClearFilters();
                    },
                    child: Text(l10n.commonClear),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(
                      _t(
                        locale,
                        en: 'Done',
                        zhHans: '完成',
                        zhHant: '完成',
                        ja: '完了',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    return LayoutBuilder(
      builder: (context, constraints) {
        const chipDensity = VisualDensity.compact;
        const tapTarget = MaterialTapTargetSize.shrinkWrap;
        final sheetCount = _sheetFilterCount;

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

        // Strictly max 3 quick filter chips + 1 Filters sheet button.
        final filtersLabel = _t(
          locale,
          en: 'Filters',
          zhHans: '筛选',
          zhHant: '篩選',
          ja: 'フィルター',
        );
        final filterControls = <Widget>[
          qChip('library_uhd_chip', '4K UHD', prefs.uhdOnly, onToggleUhd),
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
          ActionChip(
            key: const Key('library_filters_sheet_btn'),
            visualDensity: chipDensity,
            materialTapTargetSize: tapTarget,
            avatar: Icon(
              Icons.tune_rounded,
              size: 16,
              color: sheetCount > 0 ? colors.accent : null,
            ),
            label: Text(
              sheetCount > 0 ? '$filtersLabel · $sheetCount' : filtersLabel,
              style: sheetCount > 0
                  ? TextStyle(
                      color: colors.accent,
                      fontWeight: FontWeight.w600,
                    )
                  : null,
            ),
            onPressed: () => _openFiltersSheet(context),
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

        final folderLabel = _t(
          locale,
          en: 'Folders',
          zhHans: '文件夹',
          zhHant: '資料夾',
          ja: 'フォルダー',
        );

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
          SegmentedButton<LibraryViewMode>(
            key: const Key('library_view_mode_segmented'),
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: FiraSpacing.xs + 2),
              ),
            ),
            segments: [
              ButtonSegment<LibraryViewMode>(
                value: LibraryViewMode.grid,
                tooltip: l10n.libraryViewGrid,
                icon: const Icon(
                  Icons.grid_view_rounded,
                  key: Key('library_view_mode_grid'),
                  size: 16,
                ),
              ),
              ButtonSegment<LibraryViewMode>(
                value: LibraryViewMode.list,
                tooltip: l10n.libraryViewList,
                icon: const Icon(
                  Icons.view_list_rounded,
                  key: Key('library_view_mode_list'),
                  size: 16,
                ),
              ),
              ButtonSegment<LibraryViewMode>(
                value: LibraryViewMode.folder,
                tooltip: folderLabel,
                icon: const Icon(
                  Icons.folder_outlined,
                  key: Key('library_view_mode_folder'),
                  size: 16,
                ),
              ),
            ],
            selected: {prefs.viewMode},
            onSelectionChanged: (set) => onSelectViewMode(set.first),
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

        if (constraints.maxWidth < 860) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              filterStrip,
              const SizedBox(height: FiraSpacing.xs + 2),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < viewControls.length; i++) ...[
                      if (i > 0) const SizedBox(width: FiraSpacing.xs),
                      viewControls[i],
                    ],
                  ],
                ),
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
