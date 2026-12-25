// 片库海报墙（全部 / 电影 / 剧集与番剧）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'collections_page.dart';
import 'downloads_page.dart';
import 'enrich_review_sheet.dart';
import '../stats/viewing_stats_page.dart';
import 'library_health_page.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, required this.onOpenSources});

  final VoidCallback onOpenSources;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

enum _LibrarySort { recent, rating, year, title }

enum _LibraryYearRange {
  all,
  y2026,
  y2025,
  y2024,
  decade2020s,
  decade2010s,
  decade2000s,
  classic,
}

extension _LibraryYearRangeExt on _LibraryYearRange {
  int? get minYear => switch (this) {
    _LibraryYearRange.all => null,
    _LibraryYearRange.y2026 => 2026,
    _LibraryYearRange.y2025 => 2025,
    _LibraryYearRange.y2024 => 2024,
    _LibraryYearRange.decade2020s => 2020,
    _LibraryYearRange.decade2010s => 2010,
    _LibraryYearRange.decade2000s => 2000,
    _LibraryYearRange.classic => null,
  };

  int? get maxYear => switch (this) {
    _LibraryYearRange.all => null,
    _LibraryYearRange.y2026 => 2026,
    _LibraryYearRange.y2025 => 2025,
    _LibraryYearRange.y2024 => 2024,
    _LibraryYearRange.decade2020s => 2029,
    _LibraryYearRange.decade2010s => 2019,
    _LibraryYearRange.decade2000s => 2009,
    _LibraryYearRange.classic => 1999,
  };

  String label(bool isZh) => switch (this) {
    _LibraryYearRange.all => isZh ? '全部年份' : 'All Years',
    _LibraryYearRange.y2026 => '2026',
    _LibraryYearRange.y2025 => '2025',
    _LibraryYearRange.y2024 => '2024',
    _LibraryYearRange.decade2020s => '2020s',
    _LibraryYearRange.decade2010s => '2010s',
    _LibraryYearRange.decade2000s => '2000s',
    _LibraryYearRange.classic => isZh ? '1999 及以前' : 'Classic (≤1999)',
  };
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  String? _selectedKind;
  String? _selectedGenre;
  _LibraryYearRange _yearRange = _LibraryYearRange.all;
  bool _only4k = false;
  bool _onlyHdr = false;
  bool _onlyUnwatched = false;
  bool _onlyFavorites = false;
  _LibrarySort _sort = _LibrarySort.recent;
  bool _enriching = false;

  bool get _hasActiveFilters =>
      _only4k ||
      _onlyHdr ||
      _onlyUnwatched ||
      _onlyFavorites ||
      _selectedGenre != null ||
      _yearRange != _LibraryYearRange.all;

  void _clearFilters() {
    setState(() {
      _selectedGenre = null;
      _yearRange = _LibraryYearRange.all;
      _only4k = false;
      _onlyHdr = false;
      _onlyUnwatched = false;
      _onlyFavorites = false;
    });
  }

  FiraLibraryFilter _buildFilter() => FiraLibraryFilter(
    kind: _selectedKind ?? 'all',
    genre: _selectedGenre,
    yearMin: _yearRange.minYear,
    yearMax: _yearRange.maxYear,
    hdrOnly: _onlyHdr,
    minResolutionHeight: _only4k ? 2160 : null,
    watchedState: _onlyUnwatched ? 'unwatched' : 'all',
    favoritesOnly: _onlyFavorites,
    sortBy: switch (_sort) {
      _LibrarySort.recent => 'added_desc',
      _LibrarySort.rating => 'rating_desc',
      _LibrarySort.year => 'year_desc',
      _LibrarySort.title => 'title_asc',
    },
  );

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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final filter = _buildFilter();
    final itemsAsync = ref.watch(filteredLibraryMediaProvider(filter));
    final genres =
        ref.watch(libraryGenresProvider).asData?.value ??
        const <FiraGenreCount>[];
    final pendingCount =
        ref.watch(enrichCandidatesProvider).value?.length ?? 0;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final filterTransitionKey = ValueKey(
      '${_selectedKind ?? 'all'}_${_selectedGenre ?? ''}_${_yearRange.name}_$_only4k'
      '_$_onlyHdr'
      '_$_onlyUnwatched'
      '_$_onlyFavorites'
      '_${_sort.name}',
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
                selected: {_selectedKind},
                onSelectionChanged: (set) =>
                    setState(() => _selectedKind = set.first),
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
          child: Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: const Text('4K UHD'),
                selected: _only4k,
                onSelected: (v) => setState(() => _only4k = v),
              ),
              FilterChip(
                label: const Text('HDR / DV'),
                selected: _onlyHdr,
                onSelected: (v) => setState(() => _onlyHdr = v),
              ),
              FilterChip(
                label: Text(isZh ? '未观看' : 'Unwatched'),
                selected: _onlyUnwatched,
                onSelected: (v) => setState(() => _onlyUnwatched = v),
              ),
              FilterChip(
                label: Text(isZh ? '仅收藏' : 'Favorites'),
                selected: _onlyFavorites,
                onSelected: (v) => setState(() => _onlyFavorites = v),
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
                  avatar: Icon(
                    Icons.category_outlined,
                    size: 16,
                    color: _selectedGenre != null ? colors.accent : null,
                  ),
                  label: Text(
                    _selectedGenre ?? (isZh ? '类型' : 'Genre'),
                  ),
                ),
              ),
              PopupMenuButton<_LibraryYearRange>(
                key: const Key('library_year_filter_btn'),
                onSelected: (v) => setState(() => _yearRange = v),
                itemBuilder: (_) => [
                  for (final preset in _LibraryYearRange.values)
                    PopupMenuItem<_LibraryYearRange>(
                      value: preset,
                      child: Text(preset.label(isZh)),
                    ),
                ],
                child: Chip(
                  avatar: Icon(
                    Icons.calendar_today_outlined,
                    size: 15,
                    color: _yearRange != _LibraryYearRange.all
                        ? colors.accent
                        : null,
                  ),
                  label: Text(
                    _yearRange == _LibraryYearRange.all
                        ? (isZh ? '年份' : 'Year')
                        : _yearRange.label(isZh),
                  ),
                ),
              ),
              if (_hasActiveFilters)
                ActionChip(
                  key: const Key('library_inline_clear_filters_chip'),
                  avatar: const Icon(Icons.close_rounded, size: 15),
                  label: Text(isZh ? '清除筛选' : 'Clear'),
                  onPressed: _clearFilters,
                ),
              const SizedBox(width: FiraSpacing.sm),
              PopupMenuButton<_LibrarySort>(
                onSelected: (s) => setState(() => _sort = s),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: _LibrarySort.recent,
                    child: Text(isZh ? '按最近添加' : 'Recently Added'),
                  ),
                  PopupMenuItem(
                    value: _LibrarySort.rating,
                    child: Text(isZh ? '按评分最高' : 'Highest Rated'),
                  ),
                  PopupMenuItem(
                    value: _LibrarySort.year,
                    child: Text(isZh ? '按年份最新' : 'Newest Year'),
                  ),
                  PopupMenuItem(
                    value: _LibrarySort.title,
                    child: Text(isZh ? '按标题排序' : 'Title A-Z'),
                  ),
                ],
                child: Chip(
                  avatar: const Icon(Icons.sort_rounded, size: 16),
                  label: Text(switch (_sort) {
                    _LibrarySort.recent => isZh ? '最近添加' : 'Recent',
                    _LibrarySort.rating => isZh ? '评分' : 'Rating',
                    _LibrarySort.year => isZh ? '年份' : 'Year',
                    _LibrarySort.title => isZh ? '标题' : 'Title',
                  }),
                ),
              ),
            ],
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
            data: (items) {
              Widget content;
              if (items.isEmpty) {
                if (_hasActiveFilters) {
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
                content = GridView.builder(
                  key: ValueKey('lib_grid_${filterTransitionKey}_${items.length}'),
                  scrollCacheExtent: const ScrollCacheExtent.pixels(640),
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    FiraSpacing.sm,
                    gutter,
                    FiraSpacing.xxl,
                  ),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 196,
                    childAspectRatio: 0.58,
                    mainAxisSpacing: FiraSpacing.lg,
                    crossAxisSpacing: FiraSpacing.md,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, idx) => PosterCard(
                    item: items[idx],
                    onTap: () => _openDetail(items[idx]),
                  ),
                );
              }
              return AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : FiraDurations.fast,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: child,
                ),
                child: content,
              );
            },
          ),
        ),
      ],
    );
  }
}
