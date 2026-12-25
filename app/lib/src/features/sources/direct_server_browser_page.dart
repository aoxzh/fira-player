// Zero-Index Direct Mode live media server browser (Jellyfin / Emby / Plex).
// Infuse 8-style instant live browsing without local SQLite import:
// - Server Home tab: Continue Watching, Next Up, Recently Added horizontal shelves;
// - Dynamic Library/Section tabs: paginated grid (offset += 60), sort selector, filter pills;
// - Debounced floating Liquid Glass server-side search bar (maxWidth: 680dp on wide screens);
// - Loading skeletons, retryable error banner, and pull-to-refresh.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'direct_item_detail_page.dart';

/// Computes responsive poster grid column count from [FiraAdaptiveInfo].
int directBrowseColumnCount(FiraAdaptiveInfo adaptive, double availableWidth) {
  return switch (adaptive.widthClass) {
    WindowWidthClass.compact => availableWidth < 340 ? 2 : 3,
    WindowWidthClass.medium => availableWidth >= 720 ? 5 : 4,
    WindowWidthClass.expanded => availableWidth >= 1020 ? 6 : 5,
    WindowWidthClass.large => 7,
    WindowWidthClass.extraLarge => 8,
  };
}

class DirectServerBrowserPage extends ConsumerStatefulWidget {
  const DirectServerBrowserPage({super.key, required this.source});

  final FiraSource source;

  @override
  ConsumerState<DirectServerBrowserPage> createState() =>
      _DirectServerBrowserPageState();
}

class _DirectServerBrowserPageState
    extends ConsumerState<DirectServerBrowserPage> {
  static const int _pageSize = 60;
  static const Duration _searchDebounce = Duration(milliseconds: 300);

  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _gridScrollCtrl = ScrollController();
  Timer? _debounceTimer;

  List<FiraDirectLibraryView> _libraries = const [];
  bool _loadingLibraries = true;
  String? _selectedLibraryId; // null => Server Home tab

  FiraDirectHomeSections? _homeSections;
  bool _loadingHome = true;

  List<FiraDirectMediaItem> _items = const [];
  int _totalCount = 0;
  int _nextOffset = 0;
  bool _hasMore = false;
  bool _loadingItems = false;
  bool _loadingMore = false;

  String _searchQuery = '';
  String _sortBy = 'added_desc';
  String _filter = 'all';
  String? _error;
  int _browseRequestSeq = 0;

  bool get _isSearching => _searchQuery.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _gridScrollCtrl.addListener(_onGridScroll);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchCtrl.dispose();
    _gridScrollCtrl
      ..removeListener(_onGridScroll)
      ..dispose();
    super.dispose();
  }

  void _onGridScroll() {
    if (!_gridScrollCtrl.hasClients || _loadingItems || _loadingMore || !_hasMore) {
      return;
    }
    final pos = _gridScrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(_loadMoreItems());
    }
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loadingLibraries = _loadingHome = true;
      _error = null;
    });
    final core = ref.read(firaCoreProvider);
    try {
      final results = await Future.wait<Object>([
        core.directListLibraries(widget.source.id),
        core.directGetHomeSections(widget.source.id, limit: 20),
      ]);
      if (!mounted) return;
      setState(() {
        _libraries = results[0] as List<FiraDirectLibraryView>;
        _homeSections = results[1] as FiraDirectHomeSections;
        _loadingLibraries = _loadingHome = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingLibraries = _loadingHome = false;
        _error = '$e';
      });
    }
  }

  Future<void> _refreshCurrent() async =>
      (_isSearching || _selectedLibraryId != null)
      ? _loadBrowsePage(reset: true)
      : _loadInitial();

  Future<void> _selectTab(String? libraryId) async {
    if (_selectedLibraryId == libraryId && !_isSearching) return;
    setState(() {
      _selectedLibraryId = libraryId;
      _error = null;
    });
    if (libraryId != null || _isSearching) {
      await _loadBrowsePage(reset: true);
    } else if (_homeSections == null) {
      await _loadInitial();
    }
  }

  void _onSearchChanged(String raw) {
    _debounceTimer?.cancel();
    final trimmed = raw.trim();
    if (trimmed == _searchQuery) return;
    _debounceTimer = Timer(_searchDebounce, () {
      if (!mounted) return;
      setState(() {
        _searchQuery = trimmed;
        _error = null;
      });
      if (trimmed.isNotEmpty || _selectedLibraryId != null) {
        unawaited(_loadBrowsePage(reset: true));
      }
    });
  }

  void _clearSearch() {
    _debounceTimer?.cancel();
    _searchCtrl.clear();
    if (_searchQuery.isEmpty) return;
    setState(() {
      _searchQuery = '';
      _error = null;
    });
    if (_selectedLibraryId != null) unawaited(_loadBrowsePage(reset: true));
  }

  Future<void> _changeSort(String sortBy) async {
    if (_sortBy == sortBy) return;
    setState(() => _sortBy = sortBy);
    await _loadBrowsePage(reset: true);
  }

  Future<void> _changeFilter(String filter) async {
    if (_filter == filter) return;
    setState(() => _filter = filter);
    await _loadBrowsePage(reset: true);
  }

  Future<void> _loadBrowsePage({required bool reset}) async {
    final reqSeq = ++_browseRequestSeq;
    final offset = reset ? 0 : _nextOffset;
    setState(() {
      if (reset) {
        _loadingItems = true;
        _items = const [];
        _nextOffset = 0;
        _hasMore = false;
      } else {
        _loadingMore = true;
      }
      _error = null;
    });
    try {
      final page = await ref.read(firaCoreProvider).directBrowseItems(
            widget.source.id,
            libraryId: _isSearching ? null : _selectedLibraryId,
            searchTerm: _isSearching ? _searchQuery : null,
            sortBy: _sortBy,
            filter: _filter,
            limit: _pageSize,
            offset: offset,
          );
      if (!mounted || reqSeq != _browseRequestSeq) return;
      setState(() {
        _items = reset ? page.items : [..._items, ...page.items];
        _totalCount = page.totalCount;
        _nextOffset = offset + _pageSize;
        _hasMore = page.hasMore;
        _loadingItems = _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || reqSeq != _browseRequestSeq) return;
      setState(() {
        _loadingItems = _loadingMore = false;
        _error = '$e';
      });
    }
  }

  Future<void> _loadMoreItems() async {
    if (!_loadingItems && !_loadingMore && _hasMore) await _loadBrowsePage(reset: false);
  }

  void _openItemDetail(FiraDirectMediaItem item) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => DirectItemDetailPage(
              source: widget.source,
              remoteId: item.remoteId,
              initialItem: item,
            ),
          ),
        )
        .then((_) {
          if (mounted && !_isSearching && _selectedLibraryId == null) unawaited(_loadInitial());
        });
  }

  static IconData _libraryIcon(String collectionType) => switch (collectionType) {
    'movies' => Icons.movie_outlined,
    'tvshows' => Icons.tv_rounded,
    'boxsets' => Icons.collections_bookmark_outlined,
    'playlists' => Icons.playlist_play_rounded,
    _ => Icons.video_library_outlined,
  };

  static String _sortLabel(String sortBy, AppLocalizations l10n) => switch (sortBy) {
    'title_asc' => l10n.directSortTitleAsc,
    'title_desc' => l10n.directSortTitleDesc,
    'year_desc' => l10n.librarySortYearMenu,
    'rating_desc' => l10n.librarySortRating,
    _ => l10n.homeRecentlyAdded,
  };

  AppLocalizations get _l10n => AppLocalizations.of(context);

  Widget _buildSearchBar(BuildContext context, double gutter) {
    final colors = context.firaColors;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter, vertical: FiraSpacing.sm),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: FiraGlassSurface(
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showShadow: true,
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: 2),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: colors.cinemaCyan, size: 20),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: TextField(
                    key: const Key('direct_browser_search_field'),
                    controller: _searchCtrl,
                    onChanged: _onSearchChanged,
                    onSubmitted: (value) {
                      _debounceTimer?.cancel();
                      final trimmed = value.trim();
                      setState(() => _searchQuery = trimmed);
                      if (trimmed.isNotEmpty) unawaited(_loadBrowsePage(reset: true));
                    },
                    decoration: InputDecoration(
                      hintText: _l10n.directSearchHint(widget.source.name),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      filled: false,
                    ),
                  ),
                ),
                if (_searchCtrl.text.isNotEmpty || _isSearching)
                  IconButton(
                    key: const Key('direct_browser_search_clear_btn'),
                    tooltip: _l10n.directClearSearch,
                    visualDensity: VisualDensity.compact,
                    onPressed: _clearSearch,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryTabs(BuildContext context, double gutter) {
    final c = context.firaColors.surfaceVariant.withValues(alpha: 0.65);
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        children: [
          _DirectTabPill(
            key: const Key('direct_tab_home'),
            label: _l10n.navHome,
            icon: Icons.home_rounded,
            selected: !_isSearching && _selectedLibraryId == null,
            onTap: () => unawaited(_selectTab(null)),
          ),
          const SizedBox(width: FiraSpacing.sm),
          if (_loadingLibraries && _libraries.isEmpty)
            for (var i = 0; i < 3; i++)
              Container(
                width: 96,
                margin: const EdgeInsets.only(top: 4, bottom: 4, right: FiraSpacing.sm),
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(FiraRadius.pill)),
              )
          else
            for (final lib in _libraries)
              Padding(
                padding: const EdgeInsets.only(right: FiraSpacing.sm),
                child: _DirectTabPill(
                  key: Key('direct_tab_lib_${lib.libraryId}'),
                  label: lib.name,
                  icon: _libraryIcon(lib.collectionType),
                  count: lib.itemCount,
                  selected: !_isSearching && _selectedLibraryId == lib.libraryId,
                  onTap: () => unawaited(_selectTab(lib.libraryId)),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, double gutter) {
    final danger = context.firaColors.danger;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.sm, gutter, 0),
      child: FiraGlassSurface(
        key: const Key('direct_browser_error_banner'),
        tier: FiraGlassTier.panel,
        borderRadius: BorderRadius.circular(FiraRadius.md),
        tintColor: danger.withValues(alpha: 0.12),
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded, color: danger),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(
                _error ?? _l10n.directServerRequestFailed,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: danger),
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            FilledButton.tonal(
              key: const Key('direct_browser_retry_btn'),
              onPressed: () => unawaited(_refreshCurrent()),
              child: Text(_l10n.updaterRetry),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideShelf({
    required Key headerKey,
    required String title,
    required IconData icon,
    required List<FiraDirectMediaItem> items,
    required FiraAdaptiveInfo adaptive,
  }) {
    final gutter = adaptive.horizontalGutter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DirectShelfHeader(key: headerKey, title: title, icon: icon, gutter: gutter),
        SizedBox(
          height: 214,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: gutter),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
            itemBuilder: (_, idx) => _DirectWideCard(
              item: items[idx],
              width: adaptive.isCompact ? 256 : 292,
              onTap: () => _openItemDetail(items[idx]),
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.lg),
      ],
    );
  }

  Widget _buildHomeView(BuildContext context, FiraAdaptiveInfo adaptive) {
    final gutter = adaptive.horizontalGutter;
    final sections = _homeSections;
    if (_loadingHome && sections == null) return _DirectHomeSkeleton(gutter: gutter);

    final hasAny =
        sections != null &&
        (sections.continueWatching.isNotEmpty ||
            sections.nextUp.isNotEmpty ||
            sections.recentlyAdded.isNotEmpty);

    return RefreshIndicator(
      onRefresh: _loadInitial,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: FiraSpacing.md, bottom: FiraSpacing.xxl),
        children: [
          if (!hasAny)
            Padding(
              padding: EdgeInsets.all(gutter),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.bolt_rounded, size: 44, color: context.firaColors.cinemaCyan),
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      _l10n.directConnectedTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      _l10n.directConnectedSubtitle,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.firaColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            if (sections.continueWatching.isNotEmpty)
              _buildWideShelf(
                headerKey: const Key('direct_shelf_continue_watching'),
                title: _l10n.homeContinueWatching,
                icon: Icons.play_circle_outline_rounded,
                items: sections.continueWatching,
                adaptive: adaptive,
              ),
            if (sections.nextUp.isNotEmpty)
              _buildWideShelf(
                headerKey: const Key('direct_shelf_next_up'),
                title: _l10n.homeShelfNextUp,
                icon: Icons.skip_next_rounded,
                items: sections.nextUp,
                adaptive: adaptive,
              ),
            if (sections.recentlyAdded.isNotEmpty) ...[
              _DirectShelfHeader(
                key: const Key('direct_shelf_recently_added'),
                title: _l10n.homeRecentlyAdded,
                icon: Icons.auto_awesome_rounded,
                gutter: gutter,
              ),
              SizedBox(
                height: 248,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  itemCount: sections.recentlyAdded.length,
                  separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
                  itemBuilder: (_, idx) => SizedBox(
                    width: adaptive.isCompact ? 132 : 148,
                    child: _DirectPosterCard(
                      item: sections.recentlyAdded[idx],
                      onTap: () => _openItemDetail(sections.recentlyAdded[idx]),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBrowseToolbar(BuildContext context, double gutter) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final filters = [('all', _l10n.libraryAll), ('unwatched', _l10n.homeShelfUnwatched), ('favorites', _l10n.libraryFavoritesOnly)];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter, vertical: FiraSpacing.sm),
      child: Wrap(
        spacing: FiraSpacing.sm,
        runSpacing: FiraSpacing.xs + 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final (key, label) in filters)
                ChoiceChip(
                  key: Key('direct_filter_$key'),
                  label: Text(label),
                  selected: _filter == key,
                  onSelected: (_) => unawaited(_changeFilter(key)),
                ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_loadingItems)
                Padding(
                  padding: const EdgeInsets.only(right: FiraSpacing.sm),
                  child: Text(
                    _isSearching ? _l10n.directResultsCount(_totalCount) : _l10n.directItemsCount(_totalCount),
                    style: tt.labelMedium?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              PopupMenuButton<String>(
                key: const Key('direct_sort_selector'),
                tooltip: _l10n.directSortBy,
                onSelected: (v) => unawaited(_changeSort(v)),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'added_desc', child: Text(_l10n.homeRecentlyAdded)),
                  PopupMenuItem(value: 'title_asc', child: Text(_l10n.directSortTitleAsc)),
                  PopupMenuItem(value: 'title_desc', child: Text(_l10n.directSortTitleDesc)),
                  PopupMenuItem(value: 'year_desc', child: Text(_l10n.librarySortYearMenu)),
                  PopupMenuItem(value: 'rating_desc', child: Text(_l10n.librarySortRating)),
                ],
                child: FiraGlassSurface(
                  tier: FiraGlassTier.pill,
                  padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: FiraSpacing.xs + 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.sort_rounded, size: 16),
                      const SizedBox(width: 6),
                      Text(_sortLabel(_sortBy, _l10n), style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBrowseGridView(BuildContext context, FiraAdaptiveInfo adaptive) {
    final gutter = adaptive.horizontalGutter;
    return Column(
      children: [
        _buildBrowseToolbar(context, gutter),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cols = directBrowseColumnCount(adaptive, constraints.maxWidth);
              final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: FiraSpacing.md,
                crossAxisSpacing: FiraSpacing.md,
                childAspectRatio: 0.56,
              );
              if (_loadingItems && _items.isEmpty) {
                return GridView.builder(
                  padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xs, gutter, FiraSpacing.xxl),
                  gridDelegate: gridDelegate,
                  itemCount: cols * 2,
                  itemBuilder: (_, _) => const _DirectPosterSkeleton(),
                );
              }
              if (_items.isEmpty) {
                return Center(
                  child: Padding(
                    padding: EdgeInsets.all(gutter),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isSearching ? Icons.search_off_rounded : Icons.video_library_outlined,
                          size: 44,
                          color: context.firaColors.onSurfaceVariant,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Text(
                          _isSearching ? _l10n.directNoMatchingItems(widget.source.name) : _l10n.directNoItemsInView,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ],
                    ),
                  ),
                );
              }
              return RefreshIndicator(
                onRefresh: () => _loadBrowsePage(reset: true),
                child: CustomScrollView(
                  controller: _gridScrollCtrl,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xs, gutter, FiraSpacing.lg),
                      sliver: SliverGrid(
                        delegate: SliverChildBuilderDelegate(
                          (_, idx) => _DirectPosterCard(item: _items[idx], onTap: () => _openItemDetail(_items[idx])),
                          childCount: _items.length,
                        ),
                        gridDelegate: gridDelegate,
                      ),
                    ),
                    if (_hasMore)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: FiraSpacing.xxl),
                          child: Center(
                            child: FilledButton.tonalIcon(
                              key: const Key('direct_load_more_btn'),
                              onPressed: _loadingMore ? null : () => unawaited(_loadMoreItems()),
                              icon: _loadingMore
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.expand_more_rounded),
                              label: Text(_loadingMore ? _l10n.directLoading : _l10n.libraryLoadMore),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Flexible(child: Text(widget.source.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: FiraSpacing.sm),
            TechBadge(label: _l10n.sourcesScanModeDirect, tone: TechBadgeTone.cyan, icon: Icons.bolt_rounded),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('direct_browser_refresh_btn'),
            tooltip: _l10n.castRefresh,
            onPressed: () => unawaited(_refreshCurrent()),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          _buildSearchBar(context, gutter),
          _buildLibraryTabs(context, gutter),
          if (_error != null) _buildErrorBanner(context, gutter),
          Expanded(
            child: (_isSearching || _selectedLibraryId != null)
                ? _buildBrowseGridView(context, adaptive)
                : _buildHomeView(context, adaptive),
          ),
        ],
      ),
    );
  }
}

Widget _directNetImg(String? url, Widget fallback) =>
    url != null && url.isNotEmpty
    ? Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback)
    : fallback;

Widget _directProgressBar(FiraColors colors, double value, double height) =>
    Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: LinearProgressIndicator(
        value: value,
        minHeight: height,
        backgroundColor: colors.scrim,
        valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
      ),
    );

class _DirectTabPill extends StatelessWidget {
  const _DirectTabPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        onTap: onTap,
        child: FiraGlassSurface(
          tier: FiraGlassTier.pill,
          tintColor: selected ? colors.cinemaCyan.withValues(alpha: 0.20) : null,
          padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: FiraSpacing.xs + 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: selected ? colors.cinemaCyan : colors.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                label,
                style: tt.labelLarge?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.onSurface : colors.onSurfaceVariant,
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: tt.labelSmall?.copyWith(
                    color: selected ? colors.cinemaCyan : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DirectShelfHeader extends StatelessWidget {
  const _DirectShelfHeader({super.key, required this.title, required this.icon, required this.gutter});
  final String title;
  final IconData icon;
  final double gutter;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
    child: Row(
      children: [
        Icon(icon, size: 18, color: context.firaColors.cinemaCyan),
        const SizedBox(width: FiraSpacing.xs + 2),
        Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

class _DirectWideCard extends StatelessWidget {
  const _DirectWideCard({required this.item, required this.width, required this.onTap});
  final FiraDirectMediaItem item;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final progress = item.progressFraction;
    final sub = item.seriesName?.isNotEmpty ?? false
        ? [
            item.seriesName!,
            if (item.seasonNo != null && item.episodeNo != null)
              'S${item.seasonNo!.toString().padLeft(2, '0')}E${item.episodeNo!.toString().padLeft(2, '0')}',
          ].join(' · ')
        : (item.subtitle ?? (item.year != null ? '${item.year}' : ''));

    return SizedBox(
      width: width,
      child: InkWell(
        key: Key('direct_item_${item.remoteId}'),
        borderRadius: BorderRadius.circular(FiraRadius.stillCard),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.stillCard),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(color: colors.surfaceVariant),
                      child: _directNetImg(
                        item.backdropUrl ?? item.posterUrl,
                        Center(child: Icon(Icons.movie_outlined, color: colors.onSurfaceVariant)),
                      ),
                    ),
                    if (item.hdrBadge != null || item.resolutionBadge != null)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: TechBadge(
                          label: item.hdrBadge ?? item.resolutionBadge!,
                          tone: item.hdrBadge != null ? TechBadgeTone.gold : TechBadgeTone.cyan,
                        ),
                      ),
                    if (progress > 0.01) _directProgressBar(colors, progress, 4),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
            if (sub.isNotEmpty)
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class _DirectPosterCard extends StatelessWidget {
  const _DirectPosterCard({required this.item, required this.onTap});
  final FiraDirectMediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final badge = item.hdrBadge ?? item.resolutionBadge;

    return InkWell(
      key: Key('direct_item_${item.remoteId}'),
      borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [colors.surfaceVariant, colors.surfaceElevated],
                      ),
                    ),
                    child: _directNetImg(
                      item.posterUrl,
                      Center(child: Icon(Icons.movie_creation_outlined, color: colors.onSurfaceVariant)),
                    ),
                  ),
                  if (item.isWatched)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: FiraPalette.oledBackground.withValues(alpha: 0.78),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.check_rounded, size: 12, color: colors.flameGold),
                      ),
                    ),
                  if (badge != null)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: TechBadge(label: badge, tone: item.hdrBadge != null ? TechBadgeTone.gold : TechBadgeTone.cyan),
                    ),
                  if (item.progressFraction > 0.02 && !item.isWatched)
                    _directProgressBar(colors, item.progressFraction, 3),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
          Text(
            [if (item.year != null) '${item.year}', if ((item.rating ?? 0) > 0) '★ ${item.rating!.toStringAsFixed(1)}'].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.labelSmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _DirectHomeSkeleton extends StatelessWidget {
  const _DirectHomeSkeleton({required this.gutter});
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final c = context.firaColors.surfaceVariant.withValues(alpha: 0.7);
    Widget box(double w, double h, double r) =>
        Container(width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(r)));
    Widget row(int n, double w, double h, double r) => SizedBox(
      height: h,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: n,
        separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
        itemBuilder: (_, _) => box(w, h, r),
      ),
    );
    return ListView(
      padding: EdgeInsets.all(gutter),
      children: [
        Align(alignment: Alignment.centerLeft, child: box(160, 18, FiraRadius.xs)),
        const SizedBox(height: FiraSpacing.sm),
        row(3, 248, 150, FiraRadius.stillCard),
        const SizedBox(height: FiraSpacing.xl),
        Align(alignment: Alignment.centerLeft, child: box(140, 18, FiraRadius.xs)),
        const SizedBox(height: FiraSpacing.sm),
        row(5, 132, 200, FiraRadius.posterGrid),
      ],
    );
  }
}

class _DirectPosterSkeleton extends StatelessWidget {
  const _DirectPosterSkeleton();

  @override
  Widget build(BuildContext context) {
    final c = context.firaColors.surfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(color: c.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(FiraRadius.posterGrid)),
            child: const SizedBox.expand(),
          ),
        ),
        const SizedBox(height: 6),
        Container(height: 12, width: 96, decoration: BoxDecoration(color: c.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(FiraRadius.xs))),
      ],
    );
  }
}
