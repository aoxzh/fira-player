// 多语言极速检索页（拼音全拼/首字母、简繁互通、日文假名/罗马字），
// 支持历史搜索持久化、分组结果（电影 / 剧集与番剧 / 片单 / 演职员）与右键快捷菜单。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/collections_page.dart';
import '../library/media_context_menu.dart';
import '../library/media_detail_page.dart';
import '../library/media_detail_sections.dart';
import '../library/person_detail_page.dart';
import '../library/poster_card.dart';

/// SQLite setting key storing recent search queries (max 10).
const String searchRecentQueriesSettingKey = 'search.recent_queries';
const int kMaxRecentSearchQueries = 10;

/// Decodes a JSON list of recent search queries safely.
List<String> decodeRecentSearchQueries(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final entry in decoded) {
      final q = entry?.toString().trim() ?? '';
      if (q.isNotEmpty && seen.add(q.toLowerCase())) {
        out.add(q);
        if (out.length >= kMaxRecentSearchQueries) break;
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Prepends [query] into [existing], deduplicating case-insensitively and capping at 10.
List<String> recordRecentSearchQuery(List<String> existing, String query) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return existing;
  final needle = trimmed.toLowerCase();
  return <String>[
    trimmed,
    for (final q in existing)
      if (q.toLowerCase() != needle) q,
  ].take(kMaxRecentSearchQueries).toList(growable: false);
}

enum _SearchKindFilter { all, movie, series, uhdHdr }

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialResults,
    this.initialCollections,
    this.initialPeople,
  });

  final String? initialQuery;
  final List<FiraMediaItem>? initialResults;
  final List<FiraCollectionSummary>? initialCollections;
  final List<FiraPersonDetail>? initialPeople;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  List<FiraMediaItem> _results = const [];
  List<FiraCollectionSummary> _matchedCollections = const [];
  List<FiraPersonDetail> _matchedPeople = const [];
  List<String> _recentQueries = const [];
  _SearchKindFilter _filter = _SearchKindFilter.all;
  bool _searching = false;
  bool _focused = false;
  int _searchGen = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery ?? '');
    if (widget.initialResults != null) {
      _results = widget.initialResults!;
    }
    if (widget.initialCollections != null) {
      _matchedCollections = widget.initialCollections!;
    }
    if (widget.initialPeople != null) {
      _matchedPeople = widget.initialPeople!;
    }
    _focusNode.addListener(_onFocusChanged);
    unawaited(_loadRecentQueries());
  }

  Future<void> _loadRecentQueries() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(searchRecentQueriesSettingKey);
      if (!mounted) return;
      final decoded = decodeRecentSearchQueries(saved);
      if (decoded.isNotEmpty) {
        setState(() => _recentQueries = decoded);
      }
    } catch (_) {}
  }

  Future<void> _saveRecentQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final next = recordRecentSearchQuery(_recentQueries, trimmed);
    if (mounted) setState(() => _recentQueries = next);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(searchRecentQueriesSettingKey, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> _removeRecentQuery(String query) async {
    final next = _recentQueries
        .where((q) => q.toLowerCase() != query.toLowerCase())
        .toList(growable: false);
    if (mounted) setState(() => _recentQueries = next);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(searchRecentQueriesSettingKey, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> _clearRecentQueries() async {
    if (mounted) setState(() => _recentQueries = const []);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(searchRecentQueriesSettingKey, '[]');
    } catch (_) {}
  }

  void _onFocusChanged() {
    if (!mounted || _focused == _focusNode.hasFocus) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      _searchGen++;
      setState(() {
        _results = const [];
        _matchedCollections = const [];
        _matchedPeople = const [];
        _filter = _SearchKindFilter.all;
        _searching = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    _debounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_runSearch(q));
    });
  }

  void _onSubmitted(String value) {
    final q = value.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    unawaited(_saveRecentQuery(q));
    setState(() {
      _searching = true;
      _error = null;
    });
    unawaited(_runSearch(q));
  }

  void _applyRecentQuery(String query) {
    _controller
      ..text = query
      ..selection = TextSelection.collapsed(offset: query.length);
    _onSubmitted(query);
  }

  Future<void> _runSearch(String q) async {
    final gen = ++_searchGen;
    final core = ref.read(firaCoreProvider);
    final needle = q.toLowerCase();
    try {
      final hits = await core.searchMedia(q);

      // Match local collections by name/description.
      var matchedCols = const <FiraCollectionSummary>[];
      try {
        final allCols =
            ref.read(collectionsProvider).asData?.value ??
            await core.listCollections();
        matchedCols = allCols
            .where(
              (c) =>
                  c.name.toLowerCase().contains(needle) ||
                  c.description.toLowerCase().contains(needle),
            )
            .toList(growable: false);
      } catch (_) {}

      // Match people via existing bridge APIs.
      var matchedPeople = const <FiraPersonDetail>[];
      try {
        final personId = await core.findPersonByName(q);
        if (personId != null && personId > 0) {
          final detail = await core.getPersonDetail(personId);
          if (detail != null) {
            matchedPeople = [detail];
          }
        }
      } catch (_) {}

      if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
      setState(() {
        _results = hits;
        _matchedCollections = matchedCols;
        _matchedPeople = matchedPeople;
        _searching = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _results = const [];
        _matchedCollections = const [];
        _matchedPeople = const [];
        _searching = false;
        _error = '$e';
      });
    }
  }

  List<FiraMediaItem> get _movieResults => _results
      .where(
        (m) => m.kind != 'series' && m.kind != 'anime' && m.kind != 'episode',
      )
      .toList(growable: false);

  List<FiraMediaItem> get _seriesResults => _results
      .where(
        (m) => m.kind == 'series' || m.kind == 'anime' || m.kind == 'episode',
      )
      .toList(growable: false);

  List<FiraMediaItem> get _filteredResults {
    return switch (_filter) {
      _SearchKindFilter.all => _results,
      _SearchKindFilter.movie => _movieResults,
      _SearchKindFilter.series => _seriesResults,
      _SearchKindFilter.uhdHdr =>
        _results
            .where((m) => m.resolutionBadge == '4K' || m.hdrBadge != null)
            .toList(growable: false),
    };
  }

  Future<void> _openDetail(FiraMediaItem item) async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => MediaDetailPage(initialItem: item),
      ),
    );
  }

  Future<void> _openPerson(FiraPersonDetail person) async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    final parsedRoles = person.roles.map(parsePersonRole).toSet().toList();
    final data = PersonDetailData(
      name: person.name,
      originalName: person.originalName,
      avatarPath: person.profileImagePath,
      roles: parsedRoles.isEmpty ? const [PersonRole.actor] : parsedRoles,
      biography: person.biography,
      credits: [
        for (final c in person.credits)
          PersonCreditEntry.fromMediaItem(
            c.item,
            role: parsePersonRole(c.role),
            character: c.characterName,
          ),
      ],
    );
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => PersonDetailPage(
          person: data,
          onCreditTap: (credit) {
            final match = person.credits
                .where((c) => c.item.id == credit.itemId)
                .map((c) => c.item)
                .firstOrNull;
            if (match != null) {
              Navigator.of(context).push(
                FiraCinemaPageRoute<void>(
                  builder: (_) => MediaDetailPage(initialItem: match),
                ),
              );
            }
          },
        ),
      ),
    );
  }

  Future<void> _openCollection() async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(builder: (_) => const CollectionsPage()),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _buildPosterSliverGrid(
    List<FiraMediaItem> items,
    double gutter,
  ) => SliverPadding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
    sliver: SliverGrid(
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 196,
        childAspectRatio: 0.58,
        mainAxisSpacing: FiraSpacing.lg,
        crossAxisSpacing: FiraSpacing.md,
      ),
      delegate: SliverChildBuilderDelegate((context, idx) {
        final item = items[idx];
        return FiraEntrance(
          staggerIndex: idx,
          offset: const Offset(0, 12),
          child: FiraPressScale(
            pressedScale: 0.97,
            hoverScale: 1.0,
            borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
            child: PosterCard(
              item: item,
              onTap: () => _openDetail(item),
              onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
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
            ),
          ),
        );
      }, childCount: items.length),
    ),
  );

  Widget _buildGroupedResults(
    BuildContext context, {
    required bool zh,
    required double gutter,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final movies = _movieResults;
    final series = _seriesResults;

    return CustomScrollView(
      key: ValueKey(
        'search_grouped_${movies.length}_${series.length}_${_matchedCollections.length}_${_matchedPeople.length}',
      ),
      slivers: [
        if (movies.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.sm,
              gutter,
              FiraSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: FiraSectionHeader(
                key: const Key('search_section_movies'),
                title: zh ? '电影' : 'Movies',
                count: movies.length,
              ),
            ),
          ),
          _buildPosterSliverGrid(movies, gutter),
        ],
        if (series.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.sm,
              gutter,
              FiraSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: FiraSectionHeader(
                key: const Key('search_section_series'),
                title: zh ? '剧集与番剧' : 'Series & Anime',
                count: series.length,
              ),
            ),
          ),
          _buildPosterSliverGrid(series, gutter),
        ],
        if (_matchedCollections.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.sm,
              gutter,
              FiraSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: FiraSectionHeader(
                key: const Key('search_section_collections'),
                title: zh ? '片单' : 'Collections',
                count: _matchedCollections.length,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  for (final col in _matchedCollections)
                    ActionChip(
                      key: Key('search_collection_${col.id}'),
                      avatar: Icon(
                        col.isSmart
                            ? Icons.auto_awesome_rounded
                            : Icons.video_collection_outlined,
                        size: 16,
                        color: colors.accent,
                      ),
                      label: Text('${col.name} (${col.itemCount})'),
                      onPressed: _openCollection,
                    ),
                ],
              ),
            ),
          ),
        ],
        if (_matchedPeople.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.sm,
              gutter,
              FiraSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: FiraSectionHeader(
                key: const Key('search_section_people'),
                title: zh ? '演职员' : 'Cast & Crew',
                count: _matchedPeople.length,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xxl),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  for (final person in _matchedPeople)
                    InkWell(
                      key: Key('search_person_${person.id}'),
                      onTap: () => _openPerson(person),
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(
                          FiraSpacing.xs + 2,
                          FiraSpacing.xs + 2,
                          FiraSpacing.md,
                          FiraSpacing.xs + 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceElevated,
                          borderRadius: BorderRadius.circular(FiraRadius.pill),
                          border: Border.all(color: colors.outline),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _SearchPersonAvatar(person: person),
                            const SizedBox(width: FiraSpacing.sm),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  person.name,
                                  style: textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (person.credits.isNotEmpty)
                                  Text(
                                    zh
                                        ? '${person.credits.length} 部作品'
                                        : '${person.credits.length} titles',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildEmptyWithRecents(
    BuildContext context, {
    required AppLocalizations l10n,
    required bool zh,
    required double gutter,
  }) {
    if (_recentQueries.isEmpty) {
      return FiraEmptyState(
        key: const ValueKey('search_empty_prompt'),
        pose: FiraMascotPose.thinking,
        title: l10n.navSearch,
        body: l10n.searchEmptyPrompt,
      );
    }
    return SingleChildScrollView(
      key: const ValueKey('search_recent_container'),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.md,
        gutter,
        FiraSpacing.xxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                zh ? '最近搜索' : 'Recent Searches',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                key: const Key('search_clear_recent_btn'),
                onPressed: () => unawaited(_clearRecentQueries()),
                icon: const Icon(Icons.delete_sweep_outlined, size: 17),
                label: Text(zh ? '清空' : 'Clear'),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (var i = 0; i < _recentQueries.length; i++)
                InputChip(
                  key: Key('search_recent_chip_$i'),
                  avatar: const Icon(Icons.history_rounded, size: 16),
                  label: Text(_recentQueries[i]),
                  onPressed: () => _applyRecentQuery(_recentQueries[i]),
                  onDeleted: () =>
                      unawaited(_removeRecentQuery(_recentQueries[i])),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xl),
          FiraEmptyState(
            pose: FiraMascotPose.thinking,
            title: l10n.navSearch,
            body: l10n.searchEmptyPrompt,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);

    // Automatically re-run active search whenever a NAS/local scan completes.
    ref.listen<int>(libraryRefreshTickProvider, (prev, next) {
      if (prev != next) {
        final q = _controller.text.trim();
        if (q.isNotEmpty) unawaited(_runSearch(q));
      }
    });

    final query = _controller.text.trim();
    final filtered = _filteredResults;
    final hasAnyHits =
        _results.isNotEmpty ||
        _matchedCollections.isNotEmpty ||
        _matchedPeople.isNotEmpty;
    final hasResults = hasAnyHits && !_searching && _error == null;

    final Widget body;
    if (_searching) {
      body = const Center(
        key: ValueKey('search_loading'),
        child: FiraEntrance(
          offset: Offset(0, 8),
          child: FiraMascot(pose: FiraMascotPose.flying, size: 108),
        ),
      );
    } else if (query.isEmpty && !hasAnyHits) {
      body = _buildEmptyWithRecents(
        context,
        l10n: l10n,
        zh: zh,
        gutter: gutter,
      );
    } else if (_error != null) {
      body = FiraEmptyState(
        key: const ValueKey('search_error'),
        pose: FiraMascotPose.shocked,
        title: l10n.navSearch,
        body: _error,
      );
    } else if (_filter == _SearchKindFilter.all && hasAnyHits) {
      body = _buildGroupedResults(context, zh: zh, gutter: gutter);
    } else if (filtered.isEmpty) {
      body = FiraEmptyState(
        key: ValueKey('search_no_results_${_filter.name}'),
        pose: FiraMascotPose.thinking,
        title: l10n.searchNoResults,
      );
    } else {
      body = GridView.builder(
        key: ValueKey('search_grid_${_filter.name}_${filtered.length}'),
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
        itemCount: filtered.length,
        itemBuilder: (context, idx) {
          final item = filtered[idx];
          return FiraEntrance(
            staggerIndex: idx,
            offset: const Offset(0, 12),
            child: FiraPressScale(
              pressedScale: 0.97,
              hoverScale: 1.0,
              borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
              child: PosterCard(
                item: item,
                onTap: () => _openDetail(item),
                onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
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
              ),
            ),
          );
        },
      );
    }

    final totalCount =
        _results.length + _matchedCollections.length + _matchedPeople.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.sm,
          ),
          child: AnimatedContainer(
            duration: dur,
            curve: FiraCurves.standard,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FiraRadius.md),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: colors.accent.withValues(alpha: 0.16),
                        blurRadius: 18,
                        spreadRadius: -4,
                      ),
                    ]
                  : const [],
            ),
            child: TextField(
              key: const Key('search_input_field'),
              controller: _controller,
              focusNode: _focusNode,
              textInputAction: TextInputAction.search,
              onChanged: _onQueryChanged,
              onSubmitted: _onSubmitted,
              decoration: InputDecoration(
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: _focused ? colors.accent : colors.onSurfaceVariant,
                ),
                hintText: l10n.searchHint,
                suffixIcon: AnimatedSwitcher(
                  duration: dur,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(scale: anim, child: child),
                  ),
                  child: _controller.text.isEmpty
                      ? const SizedBox.shrink(key: ValueKey('clear_empty'))
                      : IconButton(
                          key: const Key('search_clear_btn'),
                          onPressed: () {
                            _controller.clear();
                            _onQueryChanged('');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
          ),
        ),
        FiraAnimatedSwitch(
          alignment: Alignment.centerLeft,
          duration: FiraDurations.fast,
          slideOffset: const Offset(0, -0.08),
          child: hasResults
              ? Padding(
                  key: const ValueKey('search_chips_bar'),
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    FiraSpacing.xs,
                    gutter,
                    FiraSpacing.sm,
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _SearchFilterChip(
                          key: const Key('search_chip_all'),
                          label: zh
                              ? '全部 ($totalCount)'
                              : 'All ($totalCount)',
                          selected: _filter == _SearchKindFilter.all,
                          onTap: () =>
                              setState(() => _filter = _SearchKindFilter.all),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        _SearchFilterChip(
                          key: const Key('search_chip_movie'),
                          label: zh ? '电影' : 'Movies',
                          selected: _filter == _SearchKindFilter.movie,
                          onTap: () =>
                              setState(() => _filter = _SearchKindFilter.movie),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        _SearchFilterChip(
                          key: const Key('search_chip_series'),
                          label: zh ? '剧集' : 'Series',
                          selected: _filter == _SearchKindFilter.series,
                          onTap: () => setState(
                            () => _filter = _SearchKindFilter.series,
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        _SearchFilterChip(
                          key: const Key('search_chip_uhd'),
                          label: '4K / HDR',
                          selected: _filter == _SearchKindFilter.uhdHdr,
                          onTap: () => setState(
                            () => _filter = _SearchKindFilter.uhdHdr,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(key: ValueKey('search_chips_hidden')),
        ),
        Expanded(
          child: FiraAnimatedSwitch(
            alignment: Alignment.topCenter,
            duration: FiraDurations.normal,
            slideOffset: const Offset(0, 0.02),
            child: body,
          ),
        ),
      ],
    );
  }
}

class _SearchPersonAvatar extends StatelessWidget {
  const _SearchPersonAvatar({required this.person});

  final FiraPersonDetail person;

  String _initials(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return (trimmed.length >= 2 ? trimmed.substring(0, 2) : trimmed)
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final path = person.profileImagePath?.trim() ?? '';
    Widget fallback() => CircleAvatar(
      radius: 16,
      backgroundColor: colors.accentSoft,
      child: Text(
        _initials(person.name),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: colors.flameGold,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          path,
          width: 32,
          height: 32,
          fit: BoxFit.cover,
          cacheWidth: 96,
          errorBuilder: (_, _, _) => fallback(),
        ),
      );
    }
    if (path.isNotEmpty) {
      return ClipOval(
        child: Image.file(
          File(path),
          width: 32,
          height: 32,
          fit: BoxFit.cover,
          cacheWidth: 96,
          errorBuilder: (_, _, _) => fallback(),
        ),
      );
    }
    return fallback();
  }
}

class _SearchFilterChip extends StatelessWidget {
  const _SearchFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    return FiraPressScale(
      onTap: onTap,
      pressedScale: 0.95,
      hoverScale: 1.03,
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: AnimatedContainer(
        duration: dur,
        curve: FiraCurves.expressive,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          border: Border.all(
            color: selected
                ? colors.accent.withValues(alpha: 0.6)
                : colors.hairlineBorder,
            width: selected ? 1.0 : 0.75,
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected ? colors.accent : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
