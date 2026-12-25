// 片库海报墙（全部 / 电影 / 剧集与番剧），支持分页无限滚动、排序/筛选持久化、列表视图与 A–Z 索引条。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../stats/viewing_stats_page.dart';
import 'collections_page.dart';
import 'downloads_page.dart';
import 'enrich_review_sheet.dart';
import 'library_health_page.dart';
import 'library_list_and_scrubber.dart';
import 'library_state.dart';
import 'match_workbench_page.dart';
import 'media_context_menu.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

export 'library_state.dart';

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

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, required this.onOpenSources});

  final VoidCallback onOpenSources;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final ScrollController _scrollController = ScrollController();

  String? _selectedGenre;
  LibraryYearRange _yearRange = LibraryYearRange.all;
  bool _enriching = false;

  // Incremental pagination state (for pages beyond page 0).
  String _activeQuerySignature = '';
  int _activeRefreshTick = -1;
  final List<FiraMediaItem> _extraItems = <FiraMediaItem>[];
  final Set<int> _extraItemIds = <int>{};
  int _nextOffset = kLibraryPageSize;
  bool _loadingMore = false;
  bool _exhausted = false;
  int _pageRequestGen = 0;

  // Cached layout metrics for A–Z jump scrolling.
  double _lastViewportWidth = 0;
  double _lastGutter = FiraSpacing.pageGutter;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  String _querySignature(LibraryPreferencesState prefs) =>
      '${prefs.kind ?? 'all'}|${_selectedGenre ?? ''}|${_yearRange.name}|'
      '${prefs.uhdOnly}|${prefs.hdrOnly}|${prefs.hideWatched}|'
      '${prefs.favoritesOnly}|${prefs.sortBy}';

  void _resetPaginationIfNeeded(String signature, int refreshTick) {
    if (_activeQuerySignature == signature &&
        _activeRefreshTick == refreshTick) {
      return;
    }
    _activeQuerySignature = signature;
    _activeRefreshTick = refreshTick;
    _extraItems.clear();
    _extraItemIds.clear();
    _nextOffset = kLibraryPageSize;
    _loadingMore = false;
    _exhausted = false;
    _pageRequestGen++;
    if (_scrollController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      });
    }
  }

  void _onScroll() {
    if (_loadingMore || _exhausted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent <= 0) return;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(_loadNextPage());
    }
  }

  Future<void> _loadNextPage() async {
    if (_loadingMore || _exhausted) return;
    final prefs = ref.read(libraryPreferencesProvider);
    final page0Filter = prefs.toFilter(
      genre: _selectedGenre,
      yearRange: _yearRange,
      limit: kLibraryPageSize,
      offset: 0,
    );
    final page0 = ref.read(filteredLibraryMediaProvider(page0Filter)).value;
    if (page0 == null || page0.length < kLibraryPageSize) {
      if (mounted) setState(() => _exhausted = true);
      return;
    }

    final gen = _pageRequestGen;
    final offset = _nextOffset;
    setState(() => _loadingMore = true);
    try {
      final nextFilter = prefs.toFilter(
        genre: _selectedGenre,
        yearRange: _yearRange,
        limit: kLibraryPageSize,
        offset: offset,
      );
      final nextPage = await ref.read(
        filteredLibraryMediaProvider(nextFilter).future,
      );
      if (!mounted || gen != _pageRequestGen) return;

      final existingIds = <int>{
        for (final m in page0) m.id,
        ..._extraItemIds,
      };
      final fresh = <FiraMediaItem>[];
      for (final m in nextPage) {
        if (existingIds.add(m.id)) {
          fresh.add(m);
          _extraItemIds.add(m.id);
        }
      }

      setState(() {
        _extraItems.addAll(fresh);
        _nextOffset = offset + kLibraryPageSize;
        _loadingMore = false;
        if (nextPage.length < kLibraryPageSize || fresh.isEmpty) {
          _exhausted = true;
        }
      });
    } catch (_) {
      if (mounted && gen == _pageRequestGen) {
        setState(() => _loadingMore = false);
      }
    }
  }

  bool _hasActiveFilters(LibraryPreferencesState prefs) =>
      prefs.uhdOnly ||
      prefs.hdrOnly ||
      prefs.hideWatched ||
      prefs.favoritesOnly ||
      _selectedGenre != null ||
      _yearRange != LibraryYearRange.all;

  void _clearFilters() {
    setState(() {
      _selectedGenre = null;
      _yearRange = LibraryYearRange.all;
    });
    unawaited(ref.read(libraryPreferencesProvider.notifier).clearQuickFilters());
  }

  Future<void> _openDetail(FiraMediaItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaDetailPage(
          initialItem: item,
          onEnrichTap: () => _enrichSingle(item),
        ),
      ),
    );
  }

  Future<void> _enrichSingle(FiraMediaItem item) async {
    final l10n = AppLocalizations.of(context);
    try {
      final stats = await ref.read(firaCoreProvider).enrichMediaItem(item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final msg = stats.autoApplied > 0
          ? l10n.mediaMetadataUpdated
          : stats.pendingReview > 0
          ? l10n.mediaAddedToPendingReview
          : l10n.mediaNoMatchingMetadata;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _runBatchEnrich() async {
    if (_enriching) return;
    setState(() => _enriching = true);
    final l10n = AppLocalizations.of(context);
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final msg = l10n.libraryEnrichBatchSummary(
        stats.autoApplied,
        stats.pendingReview,
        stats.noMatch,
      );
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _enriching = false);
    }
  }

  void _jumpToLetter(
    String letter,
    List<FiraMediaItem> items,
    LibraryPreferencesState prefs,
    LibraryGridDensity density,
    double maxCrossAxisExtent,
  ) {
    if (!_scrollController.hasClients || items.isEmpty) return;
    final targetIndex = findAlphabetJumpIndex(
      items,
      letter,
      ascending: prefs.sortAscending,
    );
    double targetOffset;
    if (prefs.viewMode == LibraryViewMode.list) {
      targetOffset = targetIndex * kLibraryListTileExtent;
    } else {
      final usableWidth = (_lastViewportWidth - _lastGutter * 2).clamp(
        160.0,
        10000.0,
      );
      final crossAxisCount =
          ((usableWidth + density.crossAxisSpacing) /
                  (maxCrossAxisExtent + density.crossAxisSpacing))
              .ceil()
              .clamp(1, 20);
      final tileWidth =
          (usableWidth - density.crossAxisSpacing * (crossAxisCount - 1)) /
          crossAxisCount;
      final tileHeight = tileWidth / density.childAspectRatio;
      final row = targetIndex ~/ crossAxisCount;
      targetOffset = row * (tileHeight + density.mainAxisSpacing);
    }
    final maxExtent = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(targetOffset.clamp(0.0, maxExtent));
  }

  void _handleToolAction(String value) {
    switch (value) {
      case 'collections':
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const CollectionsPage()),
        );
      case 'downloads':
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const DownloadsPage()),
        );
      case 'health':
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const LibraryHealthPage()),
        );
      case 'workbench':
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const MatchWorkbenchPage()),
        );
      case 'stats':
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ViewingStatsPage()),
        );
      case 'scrape':
        unawaited(_runBatchEnrich());
      case 'pending':
        showEnrichReviewSheet(context);
    }
  }

  Widget _buildToolsOverflowMenu(
    BuildContext context,
    AppLocalizations l10n,
    FiraColors colors,
    int pendingCount, {
    required bool compactLabel,
  }) {
    final workbenchLabel = Localizations.localeOf(context).languageCode.startsWith('zh')
        ? '影片识别工作台'
        : 'Match Workbench';
    final specs = <(String, IconData, String, bool)>[
      ('collections', Icons.video_collection_outlined, l10n.collectionsTitle, true),
      ('downloads', Icons.download_for_offline_outlined, l10n.offlineTitle, true),
      ('health', Icons.health_and_safety_outlined, l10n.healthTitle, true),
      ('workbench', Icons.auto_fix_high_outlined, workbenchLabel, true),
      ('stats', Icons.bar_chart_rounded, l10n.statsTitle, true),
      ('scrape', Icons.auto_awesome_rounded, l10n.libraryScrapeMetadata, !_enriching),
      if (pendingCount > 0)
        ('pending', Icons.fact_check_outlined, l10n.libraryPendingCount(pendingCount), true),
    ];

    return PopupMenuButton<String>(
      key: const Key('library_tools_overflow_btn'),
      tooltip: l10n.mediaActionMore,
      onSelected: _handleToolAction,
      itemBuilder: (_) => [
        for (final s in specs)
          PopupMenuItem<String>(
            key: Key('library_tool_${s.$1}'),
            value: s.$1,
            enabled: s.$4,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(s.$2, size: 18),
                const SizedBox(width: FiraSpacing.sm),
                Flexible(
                  child: Text(s.$3, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compactLabel ? FiraSpacing.sm + 2 : FiraSpacing.md,
          vertical: FiraSpacing.xs + 3,
        ),
        decoration: BoxDecoration(
          color: colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.control),
          border: Border.all(color: colors.hairlineBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_enriching)
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.widgets_outlined, size: 17, color: colors.onSurfaceVariant),
            if (!compactLabel) ...[
              const SizedBox(width: FiraSpacing.xs + 2),
              Text(
                l10n.mediaActionMore,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
            if (pendingCount > 0) ...[
              const SizedBox(width: FiraSpacing.xs),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: colors.accent,
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                ),
                child: Text(
                  '$pendingCount',
                  style: TextStyle(
                    color: colors.onAccent,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
            const SizedBox(width: 2),
            Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: colors.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final prefs = ref.watch(libraryPreferencesProvider);
    final prefsNotifier = ref.read(libraryPreferencesProvider.notifier);
    final refreshTick = ref.watch(libraryRefreshTickProvider);
    final signature = _querySignature(prefs);
    _resetPaginationIfNeeded(signature, refreshTick);

    final filter = prefs.toFilter(
      genre: _selectedGenre,
      yearRange: _yearRange,
      limit: kLibraryPageSize,
      offset: 0,
    );
    final itemsAsync = ref.watch(filteredLibraryMediaProvider(filter));
    final genres =
        ref.watch(libraryGenresProvider).asData?.value ??
        const <FiraGenreCount>[];
    final pendingCount =
        ref.watch(enrichCandidatesProvider).value?.length ?? 0;
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final density = ref.watch(libraryGridDensityProvider);
    final adaptiveMaxExtent = resolveAdaptiveLibraryGridExtent(
      adaptive,
      density,
    );
    final hasFilters = _hasActiveFilters(prefs);
    final filterTransitionKey = ValueKey(
      '${signature}_${density.settingValue}_${prefs.viewMode.settingValue}',
    );
    final bottomClearance = (adaptive.isCompact
            ? FiraSizes.floatingNavHeight +
                FiraSizes.floatingNavMargin * 2 +
                FiraSpacing.lg
            : FiraSpacing.xxl) +
        MediaQuery.paddingOf(context).bottom;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.md,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compactHeader = constraints.maxWidth < 600;
              final collapseSecondaryTools = constraints.maxWidth < 960;
              final segmented = SegmentedButton<String?>(
                key: const Key('library_kind_segmented'),
                showSelectedIcon: !collapseSecondaryTools,
                style: collapseSecondaryTools
                    ? ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: FiraSpacing.sm),
                        ),
                      )
                    : null,
                segments: [
                  ButtonSegment(value: null, label: Text(l10n.libraryAll)),
                  ButtonSegment(value: 'movie', label: Text(l10n.libraryMovies)),
                  ButtonSegment(
                    value: 'series',
                    label: Text(l10n.librarySeries),
                  ),
                  ButtonSegment(
                    value: 'anime',
                    label: Text(l10n.libraryAnime),
                  ),
                ],
                selected: {prefs.kind},
                onSelectionChanged: (set) =>
                    unawaited(prefsNotifier.setKind(set.first)),
              );

              if (compactHeader) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FiraPageHeader(
                      title: l10n.navLibrary,
                      actions: [
                        _buildToolsOverflowMenu(context, l10n, colors, pendingCount, compactLabel: true),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    SingleChildScrollView(scrollDirection: Axis.horizontal, child: segmented),
                  ],
                );
              }

              if (collapseSecondaryTools) {
                return Row(
                  key: const Key('library_medium_single_row_header'),
                  children: [
                    Text(
                      l10n.navLibrary,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.md),
                    Flexible(child: segmented),
                    const SizedBox(width: FiraSpacing.sm),
                    _buildToolsOverflowMenu(
                      context,
                      l10n,
                      colors,
                      pendingCount,
                      compactLabel: constraints.maxWidth < 740,
                    ),
                  ],
                );
              }

              final workbenchLabel = Localizations.localeOf(context).languageCode.startsWith('zh')
                  ? '影片识别工作台'
                  : 'Match Workbench';
              final wideTools = <(String, IconData, String)>[
                ('collections', Icons.video_collection_outlined, l10n.collectionsTitle),
                ('downloads', Icons.download_for_offline_outlined, l10n.offlineTitle),
                ('health', Icons.health_and_safety_outlined, l10n.healthTitle),
                ('workbench', Icons.auto_fix_high_outlined, workbenchLabel),
                ('stats', Icons.bar_chart_rounded, l10n.statsTitle),
              ];

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FiraPageHeader(title: l10n.navLibrary, actions: [segmented]),
                  const SizedBox(height: FiraSpacing.xs),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final t in wideTools)
                        TextButton.icon(
                          key: Key('library_wide_tool_${t.$1}'),
                          onPressed: () => _handleToolAction(t.$1),
                          icon: Icon(t.$2, size: 17),
                          label: Text(t.$3),
                        ),
                      TextButton.icon(
                        onPressed: _enriching ? null : _runBatchEnrich,
                        icon: _enriching
                            ? const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: Text(l10n.libraryScrapeMetadata),
                      ),
                      if (pendingCount > 0)
                        FilledButton.tonalIcon(
                          onPressed: () => _handleToolAction('pending'),
                          icon: const Icon(Icons.fact_check_outlined, size: 17),
                          label: Text(l10n.libraryPendingCount(pendingCount)),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compactBar = constraints.maxWidth < 600;
              final chipDensity = compactBar
                  ? VisualDensity.compact
                  : VisualDensity.standard;
              final tapTarget = compactBar
                  ? MaterialTapTargetSize.shrinkWrap
                  : null;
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
              return Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  qChip(
                    'library_uhd_chip',
                    '4K UHD',
                    prefs.uhdOnly,
                    (v) => unawaited(prefsNotifier.setQuickFilters(uhdOnly: v)),
                  ),
                  qChip(
                    'library_hdr_chip',
                    'HDR / DV',
                    prefs.hdrOnly,
                    (v) => unawaited(prefsNotifier.setQuickFilters(hdrOnly: v)),
                  ),
                  qChip(
                    'library_hide_watched_chip',
                    l10n.libraryHideWatched,
                    prefs.hideWatched,
                    (v) => unawaited(
                      prefsNotifier.setQuickFilters(hideWatched: v),
                    ),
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
                    (v) => unawaited(
                      prefsNotifier.setQuickFilters(favoritesOnly: v),
                    ),
                  ),
                  PopupMenuButton<String>(
                    key: const Key('library_genre_filter_btn'),
                    onSelected: (v) => setState(() => _selectedGenre = v.isEmpty ? null : v),
                    itemBuilder: (_) => [
                      PopupMenuItem<String>(value: '', child: Text(l10n.libraryAllGenres)),
                      for (final g in genres)
                        PopupMenuItem<String>(value: g.name, child: Text('${g.name} (${g.itemCount})')),
                    ],
                    child: Chip(
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: Icon(Icons.category_outlined, size: 16, color: _selectedGenre != null ? colors.accent : null),
                      label: Text(_selectedGenre ?? l10n.libraryGenre),
                    ),
                  ),
                  PopupMenuButton<LibraryYearRange>(
                    key: const Key('library_year_filter_btn'),
                    onSelected: (v) => setState(() => _yearRange = v),
                    itemBuilder: (_) => [
                      for (final p in LibraryYearRange.values)
                        PopupMenuItem<LibraryYearRange>(value: p, child: Text(p.localizedLabel(l10n))),
                    ],
                    child: Chip(
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: Icon(Icons.calendar_today_outlined, size: 15, color: _yearRange != LibraryYearRange.all ? colors.accent : null),
                      label: Text(_yearRange == LibraryYearRange.all ? l10n.libraryYear : _yearRange.localizedLabel(l10n)),
                    ),
                  ),
                  if (hasFilters)
                    ActionChip(
                      key: const Key('library_inline_clear_filters_chip'),
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: const Icon(Icons.close_rounded, size: 15),
                      label: Text(l10n.commonClear),
                      onPressed: _clearFilters,
                    ),
                  PopupMenuButton<LibrarySortField>(
                    key: const Key('library_sort_menu_btn'),
                    onSelected: (s) => unawaited(prefsNotifier.setSortField(s)),
                    itemBuilder: (_) => [
                      for (final s in [
                        ('library_sort_recent', LibrarySortField.recent, l10n.librarySortRecentMenu),
                        ('library_sort_rating', LibrarySortField.rating, l10n.librarySortRatingMenu),
                        ('library_sort_year', LibrarySortField.year, l10n.librarySortYearMenu),
                        ('library_sort_title', LibrarySortField.title, l10n.librarySortTitleMenu),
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
                    message: prefs.sortAscending ? l10n.librarySortAscTooltip : l10n.librarySortDescTooltip,
                    child: ActionChip(
                      key: const Key('library_sort_direction_btn'),
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: Icon(
                        prefs.sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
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
                      onPressed: () => unawaited(prefsNotifier.toggleSortDirection()),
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
                        prefs.viewMode == LibraryViewMode.grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                        size: 16,
                      ),
                      label: Text(
                        prefs.viewMode == LibraryViewMode.grid ? l10n.libraryViewList : l10n.libraryViewGrid,
                      ),
                      onPressed: () => unawaited(
                        prefsNotifier.setViewMode(
                          prefs.viewMode == LibraryViewMode.grid ? LibraryViewMode.list : LibraryViewMode.grid,
                        ),
                      ),
                    ),
                  ),
                  if (prefs.viewMode == LibraryViewMode.grid)
                    LibraryDensitySwitcher(
                      density: density,
                      compact: compactBar,
                      onChanged: (next) => ref.read(libraryGridDensityProvider.notifier).set(next),
                    ),
                ],
              );
            },
          ),
        ),
        Expanded(
          child: itemsAsync.when(
            loading: () => const Center(
              child: FiraMascot(pose: FiraMascotPose.flying, size: 112),
            ),
            error: (err, _) => FiraEmptyState(
              pose: FiraMascotPose.shocked,
              title: l10n.navLibrary,
              body: err.toString(),
            ),
            data: (page0) {
              final combined = _extraItems.isEmpty
                  ? page0
                  : <FiraMediaItem>[...page0, ..._extraItems];
              final items = LibrarySortField.requiresClientReverse(prefs.sortBy)
                  ? combined.reversed.toList(growable: false)
                  : combined;
              final canLoadMore =
                  !_exhausted && page0.length >= kLibraryPageSize;

              Widget content;
              if (items.isEmpty) {
                if (hasFilters) {
                  content = FiraEmptyState(
                    key: ValueKey('lib_empty_filtered_$filterTransitionKey'),
                    pose: FiraMascotPose.thinking,
                    title: l10n.libraryNoFilteredTitle,
                    body: l10n.libraryNoFilteredBody,
                    primaryAction: FilledButton.icon(
                      key: const Key('library_clear_filters_btn'),
                      onPressed: _clearFilters,
                      icon: const Icon(Icons.filter_alt_off_rounded),
                      label: Text(l10n.libraryClearFilters),
                    ),
                  );
                } else {
                  content = FiraEmptyState(
                    key: ValueKey('lib_empty_$filterTransitionKey'),
                    pose: FiraMascotPose.sad,
                    title: l10n.sourcesEmpty,
                    primaryAction: FilledButton.icon(
                      onPressed: widget.onOpenSources,
                      icon: const Icon(Icons.add_rounded),
                      label: Text(l10n.actionAddSource),
                    ),
                  );
                }
              } else {
                final showScrubber = prefs.isTitleSorted && items.length >= 2;
                final rightPad = showScrubber ? gutter + 28 : gutter;
                final availableBuckets = showScrubber
                    ? {
                        for (final item in items)
                          alphabetBucketForTitle(item.title),
                      }
                    : const <String>{};

                content = LayoutBuilder(
                  key: ValueKey('lib_content_${filterTransitionKey}_${items.length}'),
                  builder: (context, constraints) {
                    _lastViewportWidth = constraints.maxWidth;
                    _lastGutter = gutter;

                    final scrollView = CustomScrollView(
                      controller: _scrollController,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                      slivers: [
                        if (prefs.viewMode == LibraryViewMode.list)
                          SliverPadding(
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
                                return LibraryListTile(
                                  item: item,
                                  onTap: () => _openDetail(item),
                                  onSecondaryTapUp: (pos) =>
                                      handleMediaCardSecondaryTap(
                                        context: context,
                                        ref: ref,
                                        item: item,
                                        globalPosition: pos,
                                      ),
                                  onLongPress: () => handleMediaCardLongPress(
                                    context: context,
                                    ref: ref,
                                    item: item,
                                  ),
                                );
                              },
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              gutter,
                              FiraSpacing.sm,
                              rightPad,
                              canLoadMore ? FiraSpacing.md : bottomClearance,
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithMaxCrossAxisExtent(
                                    maxCrossAxisExtent: adaptiveMaxExtent,
                                    childAspectRatio: density.childAspectRatio,
                                    mainAxisSpacing: density.mainAxisSpacing,
                                    crossAxisSpacing: density.crossAxisSpacing,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, idx) {
                                  final item = items[idx];
                                  return PosterCard(
                                    item: item,
                                    onTap: () => _openDetail(item),
                                    onSecondaryTapUp: (pos) =>
                                        handleMediaCardSecondaryTap(
                                          context: context,
                                          ref: ref,
                                          item: item,
                                          globalPosition: pos,
                                        ),
                                    onLongPress: () => handleMediaCardLongPress(
                                      context: context,
                                      ref: ref,
                                      item: item,
                                    ),
                                  );
                                },
                                childCount: items.length,
                              ),
                            ),
                          ),
                        if (canLoadMore || _loadingMore)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                FiraSpacing.lg,
                                FiraSpacing.sm,
                                FiraSpacing.lg,
                                bottomClearance,
                              ),
                              child: Center(
                                child: _loadingMore
                                    ? const SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                        ),
                                      )
                                    : OutlinedButton.icon(
                                        key: const Key('library_load_more_btn'),
                                        onPressed: () =>
                                            unawaited(_loadNextPage()),
                                        icon: const Icon(
                                          Icons.expand_more_rounded,
                                        ),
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
                              onSelectLetter: (letter) => _jumpToLetter(
                                letter,
                                items,
                                prefs,
                                density,
                                adaptiveMaxExtent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              }
              return AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : FiraDurations.fast,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) =>
                    FadeTransition(opacity: anim, child: child),
                child: content,
              );
            },
          ),
        ),
      ],
    );
  }
}
