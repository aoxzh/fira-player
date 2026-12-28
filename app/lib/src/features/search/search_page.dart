// 多语言极速检索页（拼音全拼/首字母、简繁互通、日文假名/罗马字），
// 支持历史搜索持久化、分组结果（电影 / 剧集与番剧 / 片单 / 演职员）与右键快捷菜单。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/collections_page.dart';
import '../library/media_context_menu.dart';
import '../library/media_detail_page.dart';
import '../library/media_detail_sections.dart';
import '../library/person_detail_page.dart';
import '../library/poster_card.dart';
import '../sources/direct_item_detail_page.dart';
import '../sources/direct_server_browser_page.dart';
import 'pinyin_suggestion_bar.dart';
import 'search_profile_helper.dart';
import 'search_tv_and_remote_widgets.dart';

export 'search_profile_helper.dart'
    show
        decodeRecentSearchQueries,
        kMaxRecentSearchQueries,
        kSearchBarMaxWidth,
        recordRecentSearchQuery,
        resolveRecentSearchQueriesSettingKey,
        resolveSearchGridMaxExtent,
        searchRecentQueriesSettingKey;
export 'search_tv_and_remote_widgets.dart'
    show kTvSearchKeyboardKeys, SearchRemoteServerGroup;

enum _SearchKindFilter { all, movie, series, people, uhdHdr, remote }

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialResults,
    this.initialCollections,
    this.initialPeople,
    this.initialRemoteGroups,
  });

  final String? initialQuery;
  final List<FiraMediaItem>? initialResults;
  final List<FiraCollectionSummary>? initialCollections;
  final List<FiraPersonDetail>? initialPeople;
  final List<SearchRemoteServerGroup>? initialRemoteGroups;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  static const int _remoteSearchLimit = 24;
  static const Duration _remoteSearchTimeout = Duration(seconds: 6);

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  List<FiraMediaItem> _results = const [];
  List<FiraCollectionSummary> _matchedCollections = const [];
  List<FiraPersonDetail> _matchedPeople = const [];
  List<SearchRemoteServerGroup> _remoteGroups = const [];
  List<String> _recentQueries = const [];
  _SearchKindFilter _filter = _SearchKindFilter.all;
  bool _searching = false;
  bool _searchingRemote = false;
  bool _hasDirectSources = false;
  bool _useSystemIme = false;
  bool _focused = false;
  int _searchGen = 0;
  int _recentLoadGen = 0;
  String? _recentQueriesKey;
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
    if (widget.initialRemoteGroups != null) {
      _remoteGroups = widget.initialRemoteGroups!;
      _hasDirectSources = _remoteGroups.isNotEmpty;
    }
    _focusNode.addListener(_onFocusChanged);
    unawaited(_loadRecentQueries());
  }

  Future<String> _resolveRecentKey([FiraUserProfile? override]) async {
    if (override != null) return resolveRecentSearchQueriesSettingKey(override);
    FiraUserProfile? profile = ref.read(activeFamilyProfileProvider).asData?.value;
    if (profile == null) {
      try {
        profile = await ref.read(firaCoreProvider).getActiveProfile();
      } catch (_) {}
    }
    return resolveRecentSearchQueriesSettingKey(profile);
  }

  Future<void> _loadRecentQueries({FiraUserProfile? profileOverride}) async {
    final loadGen = ++_recentLoadGen;
    try {
      final key = await _resolveRecentKey(profileOverride);
      _recentQueriesKey = key;
      final saved = await ref.read(firaCoreProvider).getSetting(key);
      if (!mounted || loadGen != _recentLoadGen) return;
      setState(() => _recentQueries = decodeRecentSearchQueries(saved));
    } catch (_) {}
  }

  Future<void> _persistRecentQueries(List<String> next) async {
    if (mounted) setState(() => _recentQueries = next);
    try {
      final key = await _resolveRecentKey();
      _recentQueriesKey = key;
      await ref.read(firaCoreProvider).setSetting(key, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> _saveRecentQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    await _persistRecentQueries(
      recordRecentSearchQuery(_recentQueries, trimmed),
    );
  }

  Future<void> _removeRecentQuery(String query) => _persistRecentQueries(
    _recentQueries
        .where((q) => q.toLowerCase() != query.toLowerCase())
        .toList(growable: false),
  );

  Future<void> _clearRecentQueries() => _persistRecentQueries(const []);

  void _onFocusChanged() {
    if (!mounted || _focused == _focusNode.hasFocus) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  void _resetResultsState({bool searching = false}) {
    _results = const [];
    _matchedCollections = const [];
    _matchedPeople = const [];
    _remoteGroups = const [];
    _searching = searching;
    _searchingRemote = false;
  }

  void _beginSearching() {
    setState(() {
      _searching = true;
      _searchingRemote = false;
      _remoteGroups = const [];
      _error = null;
    });
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _searchGen++;
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _resetResultsState();
        _filter = _SearchKindFilter.all;
        _error = null;
      });
      return;
    }
    _beginSearching();
    _debounce = Timer(const Duration(milliseconds: 120), () => unawaited(_runSearch(q)));
  }

  void _onSubmitted(String value) {
    final q = value.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    unawaited(_saveRecentQuery(q));
    _beginSearching();
    unawaited(_runSearch(q));
  }

  void _applyRecentQuery(String query) {
    _controller
      ..text = query
      ..selection = TextSelection.collapsed(offset: query.length);
    _onSubmitted(query);
  }

  void _appendTvKey(String key) {
    final next = '${_controller.text}$key';
    _controller
      ..text = next
      ..selection = TextSelection.collapsed(offset: next.length);
    _onQueryChanged(next);
  }

  void _backspaceTvKey() {
    final current = _controller.text;
    if (current.isEmpty) return;
    final next = current.substring(0, current.length - 1);
    _controller
      ..text = next
      ..selection = TextSelection.collapsed(offset: next.length);
    _onQueryChanged(next);
  }

  void _clearTvKey() {
    if (_controller.text.isEmpty) return;
    _controller.clear();
    _onQueryChanged('');
  }

  void _toggleTvSystemIme(bool useSystemIme) {
    setState(() => _useSystemIme = useSystemIme);
    if (useSystemIme) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    } else {
      _focusNode.unfocus();
    }
  }

  Future<void> _runSearch(String q) async {
    final gen = ++_searchGen;
    final core = ref.read(firaCoreProvider);
    final needle = q.toLowerCase();

    FiraUserProfile? activeProfile;
    try {
      activeProfile =
          ref.read(activeFamilyProfileProvider).asData?.value ??
          await core.getActiveProfile();
    } catch (_) {}
    final scope = classifySearchProfileScope(activeProfile);
    final isProfileScoped = scope.isProfileScoped;
    final hasContentRatingRestriction = scope.hasContentRatingRestriction;

    // Fire federated direct-mode remote server search concurrently for
    // unrestricted profiles so local SQLite results remain instant and Kids/
    // rating-restricted profiles never see unfiltered remote results.
    if (!hasContentRatingRestriction) {
      unawaited(_runRemoteSearch(q, gen));
    }

    try {
      final hits = isProfileScoped && activeProfile != null
          ? await core.listMediaForProfile(
              profileId: activeProfile.id,
              query: q,
              limit: 50,
            )
          : await core.searchMedia(q);

      // Match local collections by name/description (omitted under content-rating
      // restrictions so restricted profiles cannot bypass via collection cards).
      var matchedCols = const <FiraCollectionSummary>[];
      if (!hasContentRatingRestriction) {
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
      }

      // Match people via existing bridge APIs (omitted under content-rating
      // restrictions so restricted profiles cannot jump into restricted credits).
      var matchedPeople = const <FiraPersonDetail>[];
      if (!hasContentRatingRestriction) {
        try {
          final personId = await core.findPersonByName(q);
          if (personId != null && personId > 0) {
            final detail = await core.getPersonDetail(personId);
            if (detail != null) {
              matchedPeople = [detail];
            }
          }
        } catch (_) {}
      }

      if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
      setState(() {
        _results = hits;
        _matchedCollections = matchedCols;
        _matchedPeople = matchedPeople;
        if (hasContentRatingRestriction) {
          _remoteGroups = const [];
          _searchingRemote = false;
          _hasDirectSources = false;
        }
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

  Future<void> _runRemoteSearch(String q, int gen) async {
    final core = ref.read(firaCoreProvider);
    List<FiraSource> allSources;
    try {
      allSources =
          ref.read(sourcesProvider).asData?.value ?? await core.listSources();
    } catch (_) {
      if (!mounted || gen != _searchGen) return;
      if (_searchingRemote || _remoteGroups.isNotEmpty) {
        setState(() {
          _searchingRemote = false;
          _remoteGroups = const [];
        });
      }
      return;
    }
    final directSources = allSources
        .where((s) => s.enabled && s.scanMode == 'direct')
        .toList(growable: false);
    if (directSources.isEmpty) {
      if (!mounted || gen != _searchGen) return;
      if (_searchingRemote || _remoteGroups.isNotEmpty || _hasDirectSources) {
        setState(() {
          _hasDirectSources = false;
          _searchingRemote = false;
          _remoteGroups = const [];
        });
      }
      return;
    }

    if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
    setState(() {
      _hasDirectSources = true;
      _searchingRemote = true;
      _remoteGroups = const [];
    });

    final groups = await Future.wait<SearchRemoteServerGroup>(
      directSources.map((src) async {
        try {
          final page = await core
              .directBrowseItems(
                src.id,
                searchTerm: q,
                limit: _remoteSearchLimit,
                offset: 0,
              )
              .timeout(_remoteSearchTimeout);
          return SearchRemoteServerGroup(
            source: src,
            items: page.items,
            totalCount: page.totalCount > 0
                ? page.totalCount
                : page.items.length,
          );
        } catch (e) {
          return SearchRemoteServerGroup(source: src, error: '$e');
        }
      }),
    );

    if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
    setState(() {
      _remoteGroups = groups;
      _searchingRemote = false;
    });
  }

  int get _remoteHitCount =>
      _remoteGroups.fold<int>(0, (sum, g) => sum + g.items.length);

  bool get _hasRemoteActivity =>
      _searchingRemote ||
      _remoteGroups.any((g) => g.items.isNotEmpty || g.error != null);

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
      _SearchKindFilter.people || _SearchKindFilter.remote => const [],
      _SearchKindFilter.uhdHdr =>
        _results
            .where((m) => m.resolutionBadge == '4K' || m.hdrBadge != null)
            .toList(growable: false),
    };
  }

  Widget _buildPeopleWrap() => SearchPeopleWrap(
    people: _matchedPeople,
    onOpenPerson: _openPerson,
  );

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

  Future<void> _openRemoteItem(FiraSource source, FiraDirectMediaItem item) async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => DirectItemDetailPage(
          source: source,
          remoteId: item.remoteId,
          initialItem: item,
        ),
      ),
    );
  }

  Future<void> _openRemoteServer(FiraSource source) => Navigator.of(context).push(
    FiraCinemaPageRoute<void>(builder: (_) => DirectServerBrowserPage(source: source)),
  );

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _buildSearchPosterTile(BuildContext context, FiraMediaItem item, int idx) {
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
          onLongPress: () =>
              handleMediaCardLongPress(context: context, ref: ref, item: item),
        ),
      ),
    );
  }

  Widget _buildPosterSliverGrid(
    List<FiraMediaItem> items,
    double gutter,
    double maxCrossAxisExtent,
  ) => SliverPadding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
    sliver: SliverGrid(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxCrossAxisExtent,
        childAspectRatio: 0.58,
        mainAxisSpacing: FiraSpacing.lg,
        crossAxisSpacing: FiraSpacing.md,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, idx) => _buildSearchPosterTile(context, items[idx], idx),
        childCount: items.length,
      ),
    ),
  );

  List<Widget> _buildRemoteSectionSlivers(
    BuildContext context, {
    required Locale locale,
    required double gutter,
    required double maxCrossAxisExtent,
  }) => buildSearchRemoteSectionSlivers(
    context,
    locale: locale,
    gutter: gutter,
    maxCrossAxisExtent: maxCrossAxisExtent,
    searchingRemote: _searchingRemote,
    remoteHitCount: _remoteHitCount,
    remoteGroups: _remoteGroups,
    onOpenRemoteItem: _openRemoteItem,
    onOpenRemoteServer: _openRemoteServer,
  );

  Widget _buildGroupedResults(
    BuildContext context, {
    required AppLocalizations l10n,
    required Locale locale,
    required double gutter,
    required double maxCrossAxisExtent,
    required double bottomClearance,
  }) {
    final colors = context.firaColors;
    final movies = _movieResults;
    final series = _seriesResults;

    SliverPadding headerSliver(Key key, String title, int count) =>
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.sm, gutter, FiraSpacing.sm),
          sliver: SliverToBoxAdapter(
            child: FiraSectionHeader(key: key, title: title, count: count),
          ),
        );

    return CustomScrollView(
      key: ValueKey(
        'search_grouped_${movies.length}_${series.length}_${_matchedCollections.length}_${_matchedPeople.length}_${_remoteHitCount}_$_searchingRemote',
      ),
      slivers: [
        if (movies.isNotEmpty) ...[
          headerSliver(const Key('search_section_movies'), l10n.libraryMovies, movies.length),
          _buildPosterSliverGrid(movies, gutter, maxCrossAxisExtent),
        ],
        if (series.isNotEmpty) ...[
          headerSliver(const Key('search_section_series'), l10n.librarySeries, series.length),
          _buildPosterSliverGrid(series, gutter, maxCrossAxisExtent),
        ],
        if (_matchedCollections.isNotEmpty) ...[
          headerSliver(
            const Key('search_section_collections'),
            l10n.searchCollectionsSection,
            _matchedCollections.length,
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
                        color: colors.onSurfaceVariant,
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
          headerSliver(
            const Key('search_section_people'),
            l10n.personTitle,
            _matchedPeople.length,
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
            sliver: SliverToBoxAdapter(child: _buildPeopleWrap()),
          ),
        ],
        if (_hasRemoteActivity)
          ..._buildRemoteSectionSlivers(
            context,
            locale: locale,
            gutter: gutter,
            maxCrossAxisExtent: maxCrossAxisExtent,
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomClearance)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final isTv = context.uiProfile.isTv;
    final locale = Localizations.localeOf(context);
    final gutter = adaptive.horizontalGutter;
    final maxGridExtent = resolveSearchGridMaxExtent(adaptive);
    final bottomClearance = adaptive.shellBottomClearanceFor(context);

    // Automatically re-run active search whenever a NAS/local scan completes.
    ref.listen<int>(libraryRefreshTickProvider, (prev, next) {
      if (prev != next) {
        final q = _controller.text.trim();
        if (q.isNotEmpty) unawaited(_runSearch(q));
      }
    });

    // Reload profile-scoped search results & recent queries when switching profiles.
    ref.listen<AsyncValue<FiraUserProfile>>(activeFamilyProfileProvider, (
      prev,
      next,
    ) {
      final nextProfile = next.asData?.value;
      if (nextProfile != null) {
        final nextKey = resolveRecentSearchQueriesSettingKey(nextProfile);
        if (_recentQueriesKey != nextKey) {
          setState(() => _recentQueries = const []);
          unawaited(_loadRecentQueries(profileOverride: nextProfile));
        }
      }
      final prevId = prev?.asData?.value.id;
      final nextId = nextProfile?.id;
      if (prevId != null && nextId != null && prevId != nextId) {
        final q = _controller.text.trim();
        if (q.isNotEmpty) {
          setState(() => _resetResultsState(searching: true));
          unawaited(_runSearch(q));
        } else if (_results.isNotEmpty) {
          setState(_resetResultsState);
        }
      }
    });

    final query = _controller.text.trim();
    final filtered = _filteredResults;
    final remoteHits = _remoteHitCount;
    final hasAnyHits =
        _results.isNotEmpty ||
        _matchedCollections.isNotEmpty ||
        _matchedPeople.isNotEmpty ||
        remoteHits > 0;
    final showRemoteChip =
        _hasDirectSources || _remoteGroups.isNotEmpty || _searchingRemote;
    final hasResults =
        (hasAnyHits || (_searchingRemote && query.isNotEmpty)) &&
        !_searching &&
        _error == null;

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
      body = SearchEmptyWithRecents(
        recentQueries: _recentQueries,
        gutter: gutter,
        bottomClearance: bottomClearance,
        onApplyQuery: _applyRecentQuery,
        onRemoveQuery: (q) => unawaited(_removeRecentQuery(q)),
        onClearAll: () => unawaited(_clearRecentQueries()),
      );
    } else if (_error != null) {
      body = FiraEmptyState(
        key: const ValueKey('search_error'),
        pose: FiraMascotPose.shocked,
        title: l10n.navSearch,
        body: _error,
      );
    } else if (_filter == _SearchKindFilter.all &&
        (hasAnyHits || _hasRemoteActivity)) {
      body = _buildGroupedResults(
        context,
        l10n: l10n,
        locale: locale,
        gutter: gutter,
        maxCrossAxisExtent: maxGridExtent,
        bottomClearance: bottomClearance,
      );
    } else if (_filter == _SearchKindFilter.people) {
      body = _matchedPeople.isEmpty
          ? FiraEmptyState(
              key: const ValueKey('search_no_results_people'),
              pose: FiraMascotPose.thinking,
              title: l10n.searchNoResults,
            )
          : SingleChildScrollView(
              key: ValueKey('search_people_only_${_matchedPeople.length}'),
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                bottomClearance,
              ),
              child: _buildPeopleWrap(),
            );
    } else if (_filter == _SearchKindFilter.remote) {
      body = !_hasRemoteActivity
          ? FiraEmptyState(
              key: const ValueKey('search_no_results_remote'),
              pose: FiraMascotPose.thinking,
              title: l10n.searchNoResults,
            )
          : CustomScrollView(
              key: ValueKey(
                'search_remote_only_${remoteHits}_$_searchingRemote',
              ),
              slivers: [
                ..._buildRemoteSectionSlivers(
                  context,
                  locale: locale,
                  gutter: gutter,
                  maxCrossAxisExtent: maxGridExtent,
                ),
                SliverToBoxAdapter(child: SizedBox(height: bottomClearance)),
              ],
            );
    } else if (filtered.isEmpty) {
      body = FiraEmptyState(
        key: ValueKey('search_no_results_${_filter.name}'),
        pose: FiraMascotPose.thinking,
        title: l10n.searchNoResults,
      );
    } else {
      body = GridView.builder(
        key: ValueKey('search_grid_${_filter.name}_${filtered.length}'),
        padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.sm, gutter, bottomClearance),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: maxGridExtent,
          childAspectRatio: 0.58,
          mainAxisSpacing: FiraSpacing.lg,
          crossAxisSpacing: FiraSpacing.md,
        ),
        itemCount: filtered.length,
        itemBuilder: (context, idx) =>
            _buildSearchPosterTile(context, filtered[idx], idx),
      );
    }

    final totalCount =
        _results.length +
        _matchedCollections.length +
        _matchedPeople.length +
        remoteHits;
    final activeFilteredCount = switch (_filter) {
      _SearchKindFilter.all => totalCount,
      _SearchKindFilter.people => _matchedPeople.length,
      _SearchKindFilter.remote => remoteHits,
      _ => filtered.length,
    };
    final resultSummaryLabel = formatSearchResultSummaryLabel(
      languageCode: locale.languageCode,
      scriptCode: locale.scriptCode,
      countryCode: locale.countryCode,
      isAllFilter: _filter == _SearchKindFilter.all,
      totalCount: totalCount,
      activeFilteredCount: activeFilteredCount,
    );
    final remoteChipLabel = searchLocalizedText(
      locale,
      en: 'Remote Servers',
      zhHans: '远程服务器',
      zhHant: '遠端伺服器',
      ja: 'リモートサーバー',
    );
    final constrainSearchBar = !adaptive.isCompact;
    final showTvDpadKeyboard = isTv && !_useSystemIme;

    final resultsPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchGlassInputBar(
          controller: _controller,
          focusNode: _focusNode,
          focused: _focused,
          constrainWidth: constrainSearchBar,
          maxWidth: kSearchBarMaxWidth,
          gutter: gutter,
          isTv: isTv,
          useSystemIme: _useSystemIme,
          onQueryChanged: _onQueryChanged,
          onSubmitted: _onSubmitted,
          onClear: () {
            _controller.clear();
            _onQueryChanged('');
          },
          onSwitchToDpadKeyboard: () => _toggleTvSystemIme(false),
        ),
        PinyinSuggestionBar(
          suggestions: query.isEmpty
              ? const []
              : buildLocalPinyinSuggestions(
                  query: query,
                  libraryResults:
                      (_filter == _SearchKindFilter.people ||
                          _filter == _SearchKindFilter.remote)
                      ? _results
                      : filtered,
                  recentHistory: _recentQueries,
                  visibleLibraryIds:
                      (_filter == _SearchKindFilter.people ||
                          _filter == _SearchKindFilter.remote)
                      ? const <int>{}
                      : filtered.map((e) => e.id).toSet(),
                ),
          onSelectSuggestion: (item) => _applyRecentQuery(item.query),
        ),
        FiraAnimatedSwitch(
          alignment: constrainSearchBar
              ? Alignment.center
              : Alignment.centerLeft,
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
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (idx, spec) in [
                                ('search_chip_all', l10n.searchAllCount(totalCount), _SearchKindFilter.all),
                                ('search_chip_movie', _movieResults.isEmpty ? l10n.libraryMovies : '${l10n.libraryMovies} (${_movieResults.length})', _SearchKindFilter.movie),
                                ('search_chip_series', _seriesResults.isEmpty ? l10n.personFilterSeries : '${l10n.personFilterSeries} (${_seriesResults.length})', _SearchKindFilter.series),
                                ('search_chip_people', _matchedPeople.isEmpty ? l10n.personTitle : '${l10n.personTitle} (${_matchedPeople.length})', _SearchKindFilter.people),
                                ('search_chip_uhd', '4K / HDR', _SearchKindFilter.uhdHdr),
                                if (showRemoteChip)
                                  (
                                    'search_chip_remote',
                                    remoteHits > 0
                                        ? '$remoteChipLabel ($remoteHits)'
                                        : remoteChipLabel,
                                    _SearchKindFilter.remote,
                                  ),
                              ].indexed) ...[
                                if (idx > 0) const SizedBox(width: FiraSpacing.sm),
                                SearchFilterChip(
                                  key: Key(spec.$1),
                                  label: spec.$2,
                                  selected: _filter == spec.$3,
                                  onTap: () => setState(() => _filter = spec.$3),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.md),
                      Text(
                        resultSummaryLabel,
                        key: const Key('search_result_summary'),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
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

    if (!showTvDpadKeyboard) return resultsPane;

    return Row(
      key: const Key('search_tv_split_layout'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FocusTraversalGroup(
          child: TvDpadSearchKeyboard(
            locale: locale,
            onKeyTap: _appendTvKey,
            onBackspace: _backspaceTvKey,
            onSpace: () => _appendTvKey(' '),
            onClear: _clearTvKey,
            onSwitchToSystemIme: () => _toggleTvSystemIme(true),
          ),
        ),
        VerticalDivider(width: 1, thickness: 0.75, color: colors.hairlineBorder),
        Expanded(child: FocusTraversalGroup(child: resultsPane)),
      ],
    );
  }
}
