// 片库海报墙（全部 / 电影 / 剧集与番剧），支持分页无限滚动、排序/筛选持久化、列表视图与 A–Z 索引条。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../stats/viewing_stats_page.dart';
import 'collections_page.dart';
import 'downloads_page.dart';
import 'enrich_review_sheet.dart';
import 'library_health_page.dart';
import 'library_list_and_scrubber.dart';
import 'library_state.dart';
import 'media_context_menu.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

export 'library_state.dart';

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
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final stats = await ref.read(firaCoreProvider).enrichMediaItem(item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final msg = stats.autoApplied > 0
          ? (isZh ? '已自动更新海报与元数据' : 'Metadata & artwork updated')
          : stats.pendingReview > 0
          ? (isZh ? '已写入待确认候选队列' : 'Added to pending review queue')
          : (isZh ? '未找到匹配元数据' : 'No metadata match found');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _runBatchEnrich() async {
    if (_enriching) return;
    setState(() => _enriching = true);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final msg = isZh
          ? '刮削完成：自动匹配 ${stats.autoApplied}，待确认 ${stats.pendingReview}，未命中 ${stats.noMatch}'
          : 'Enriched: ${stats.autoApplied} applied, ${stats.pendingReview} pending, ${stats.noMatch} unmatched';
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
                  (density.maxCrossAxisExtent + density.crossAxisSpacing))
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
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
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final density = ref.watch(libraryGridDensityProvider);
    final hasFilters = _hasActiveFilters(prefs);
    final filterTransitionKey = ValueKey(
      '${signature}_${density.settingValue}_${prefs.viewMode.settingValue}',
    );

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
              final segmented = SegmentedButton<String?>(
                key: const Key('library_kind_segmented'),
                showSelectedIcon: !compactHeader,
                style: compactHeader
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
                    label: Text(isZh ? '番剧' : 'Anime'),
                  ),
                ],
                selected: {prefs.kind},
                onSelectionChanged: (set) =>
                    unawaited(prefsNotifier.setKind(set.first)),
              );
              final actionButtons = <Widget>[
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const CollectionsPage(),
                    ),
                  ),
                  icon: const Icon(Icons.video_collection_outlined, size: 18),
                  label: Text(l10n.collectionsTitle),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DownloadsPage(),
                    ),
                  ),
                  icon: const Icon(
                    Icons.download_for_offline_outlined,
                    size: 18,
                  ),
                  label: Text(l10n.offlineTitle),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const LibraryHealthPage(),
                    ),
                  ),
                  icon: const Icon(Icons.health_and_safety_outlined, size: 18),
                  label: Text(l10n.healthTitle),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ViewingStatsPage(),
                    ),
                  ),
                  icon: const Icon(Icons.bar_chart_rounded, size: 18),
                  label: Text(l10n.statsTitle),
                ),
                OutlinedButton.icon(
                  onPressed: _enriching ? null : _runBatchEnrich,
                  icon: _enriching
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: Text(isZh ? '刮削元数据' : 'Scrape Metadata'),
                ),
                if (pendingCount > 0)
                  FilledButton.tonalIcon(
                    onPressed: () => showEnrichReviewSheet(context),
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: Text(
                      isZh ? '待确认 ($pendingCount)' : 'Pending ($pendingCount)',
                    ),
                  ),
              ];

              if (compactHeader) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.navLibrary,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: segmented,
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < actionButtons.length; i++) ...[
                            if (i > 0) const SizedBox(width: FiraSpacing.xs),
                            actionButtons[i],
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              }

              return Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    l10n.navLibrary,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.md),
                  segmented,
                  ...actionButtons,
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
              return Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    key: const Key('library_uhd_chip'),
                    visualDensity: chipDensity,
                    materialTapTargetSize: tapTarget,
                    label: const Text('4K UHD'),
                    selected: prefs.uhdOnly,
                    onSelected: (v) =>
                        unawaited(prefsNotifier.setQuickFilters(uhdOnly: v)),
                  ),
                  FilterChip(
                    key: const Key('library_hdr_chip'),
                    visualDensity: chipDensity,
                    materialTapTargetSize: tapTarget,
                    label: const Text('HDR / DV'),
                    selected: prefs.hdrOnly,
                    onSelected: (v) =>
                        unawaited(prefsNotifier.setQuickFilters(hdrOnly: v)),
                  ),
                  FilterChip(
                    key: const Key('library_hide_watched_chip'),
                    visualDensity: chipDensity,
                    materialTapTargetSize: tapTarget,
                    avatar: Icon(
                      prefs.hideWatched
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_off_outlined,
                      size: 16,
                    ),
                    label: Text(isZh ? '隐藏已看' : 'Hide Watched'),
                    selected: prefs.hideWatched,
                    onSelected: (v) => unawaited(
                      prefsNotifier.setQuickFilters(hideWatched: v),
                    ),
                  ),
                  FilterChip(
                    key: const Key('library_favorites_chip'),
                    visualDensity: chipDensity,
                    materialTapTargetSize: tapTarget,
                    label: Text(isZh ? '仅收藏' : 'Favorites'),
                    selected: prefs.favoritesOnly,
                    onSelected: (v) => unawaited(
                      prefsNotifier.setQuickFilters(favoritesOnly: v),
                    ),
                  ),
                  PopupMenuButton<String>(
                    key: const Key('library_genre_filter_btn'),
                    onSelected: (v) => setState(
                      () => _selectedGenre = v.isEmpty ? null : v,
                    ),
                    itemBuilder: (_) => [
                      PopupMenuItem<String>(
                        value: '',
                        child: Text(isZh ? '全部类型' : 'All Genres'),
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
                        color: _selectedGenre != null ? colors.accent : null,
                      ),
                      label: Text(_selectedGenre ?? (isZh ? '类型' : 'Genre')),
                    ),
                  ),
                  PopupMenuButton<LibraryYearRange>(
                    key: const Key('library_year_filter_btn'),
                    onSelected: (v) => setState(() => _yearRange = v),
                    itemBuilder: (_) => [
                      for (final preset in LibraryYearRange.values)
                        PopupMenuItem<LibraryYearRange>(
                          value: preset,
                          child: Text(preset.label(isZh)),
                        ),
                    ],
                    child: Chip(
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: Icon(
                        Icons.calendar_today_outlined,
                        size: 15,
                        color: _yearRange != LibraryYearRange.all
                            ? colors.accent
                            : null,
                      ),
                      label: Text(
                        _yearRange == LibraryYearRange.all
                            ? (isZh ? '年份' : 'Year')
                            : _yearRange.label(isZh),
                      ),
                    ),
                  ),
                  if (hasFilters)
                    ActionChip(
                      key: const Key('library_inline_clear_filters_chip'),
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: const Icon(Icons.close_rounded, size: 15),
                      label: Text(isZh ? '清除筛选' : 'Clear'),
                      onPressed: _clearFilters,
                    ),
                  PopupMenuButton<LibrarySortField>(
                    key: const Key('library_sort_menu_btn'),
                    onSelected: (s) => unawaited(prefsNotifier.setSortField(s)),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        key: const Key('library_sort_recent'),
                        value: LibrarySortField.recent,
                        child: Text(isZh ? '按最近添加' : 'Recently Added'),
                      ),
                      PopupMenuItem(
                        key: const Key('library_sort_rating'),
                        value: LibrarySortField.rating,
                        child: Text(isZh ? '按评分最高' : 'Highest Rated'),
                      ),
                      PopupMenuItem(
                        key: const Key('library_sort_year'),
                        value: LibrarySortField.year,
                        child: Text(isZh ? '按年份排序' : 'Year'),
                      ),
                      PopupMenuItem(
                        key: const Key('library_sort_title'),
                        value: LibrarySortField.title,
                        child: Text(isZh ? '按标题排序' : 'Title'),
                      ),
                    ],
                    child: Chip(
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: const Icon(Icons.sort_rounded, size: 16),
                      label: Text(switch (prefs.sortField) {
                        LibrarySortField.recent => isZh ? '最近添加' : 'Recent',
                        LibrarySortField.rating => isZh ? '评分' : 'Rating',
                        LibrarySortField.year => isZh ? '年份' : 'Year',
                        LibrarySortField.title => isZh ? '标题' : 'Title',
                      }),
                    ),
                  ),
                  Tooltip(
                    message: prefs.sortAscending
                        ? (isZh ? '升序（点击切换降序）' : 'Ascending (tap for Descending)')
                        : (isZh ? '降序（点击切换升序）' : 'Descending (tap for Ascending)'),
                    child: ActionChip(
                      key: const Key('library_sort_direction_btn'),
                      visualDensity: chipDensity,
                      materialTapTargetSize: tapTarget,
                      avatar: Icon(
                        prefs.sortAscending
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded,
                        size: 15,
                        color: colors.accent,
                      ),
                      label: Text(prefs.sortAscending ? 'ASC' : 'DESC'),
                      onPressed: () =>
                          unawaited(prefsNotifier.toggleSortDirection()),
                    ),
                  ),
                  Tooltip(
                    message: prefs.viewMode == LibraryViewMode.grid
                        ? (isZh ? '切换列表视图' : 'Switch to List View')
                        : (isZh ? '切换海报网格' : 'Switch to Grid View'),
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
                            ? (isZh ? '列表' : 'List')
                            : (isZh ? '网格' : 'Grid'),
                      ),
                      onPressed: () => unawaited(
                        prefsNotifier.setViewMode(
                          prefs.viewMode == LibraryViewMode.grid
                              ? LibraryViewMode.list
                              : LibraryViewMode.grid,
                        ),
                      ),
                    ),
                  ),
                  if (prefs.viewMode == LibraryViewMode.grid)
                    LibraryDensitySwitcher(
                      density: density,
                      compact: compactBar,
                      isZh: isZh,
                      onChanged: (next) =>
                          ref.read(libraryGridDensityProvider.notifier).set(next),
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
                    title: isZh
                        ? '没有符合当前筛选条件的影片'
                        : 'No titles match active filters',
                    body: isZh
                        ? '尝试取消部分类型、年份、分辨率、HDR 或观看状态筛选条件'
                        : 'Try clearing one or more genre, year, resolution, HDR, or watched filters.',
                    primaryAction: FilledButton.icon(
                      key: const Key('library_clear_filters_btn'),
                      onPressed: _clearFilters,
                      icon: const Icon(Icons.filter_alt_off_rounded),
                      label: Text(isZh ? '清除筛选' : 'Clear Filters'),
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
                              canLoadMore ? FiraSpacing.md : FiraSpacing.xxl,
                            ),
                            sliver: SliverFixedExtentList.builder(
                              itemExtent: kLibraryListTileExtent,
                              itemCount: items.length,
                              itemBuilder: (context, idx) {
                                final item = items[idx];
                                return LibraryListTile(
                                  item: item,
                                  isZh: isZh,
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
                              canLoadMore ? FiraSpacing.md : FiraSpacing.xxl,
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithMaxCrossAxisExtent(
                                    maxCrossAxisExtent:
                                        density.maxCrossAxisExtent,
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
                              padding: const EdgeInsets.fromLTRB(
                                FiraSpacing.lg,
                                FiraSpacing.sm,
                                FiraSpacing.lg,
                                FiraSpacing.xxl,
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
                                        label: Text(
                                          isZh ? '加载更多' : 'Load More',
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
                              onSelectLetter: (letter) => _jumpToLetter(
                                letter,
                                items,
                                prefs,
                                density,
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
