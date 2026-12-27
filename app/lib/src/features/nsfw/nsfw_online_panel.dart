// Peach-Mitao 4-Surface Online NSFW Hub (`NsfwOnlinePanel`).
//
// Surfaces:
// 1. **Discover / Latest**: Source switcher pills + category chips + paginated
//    responsive video grid (respecting `blurThumbnails`) + Load More + onboarding CTA.
// 2. **Search**: Concurrent multi-source search + release-code detection badge +
//    latency/hit pills + isolated search history chips + per-source classified error & retry.
// 3. **Actors & Tags** (`NsfwOnlineEntitiesView`): Interactive performer/tag chip cloud.
// 4. **Library** (`NsfwOnlineLibraryView`): Favorites · Wanted (manual code) · History.
//
// Obeys design/UI_DESIGN_SPEC.md: zero raw hex colors, SegmentedButton for mode
// switches, <= 2 badges per card, compact floating-nav bottom clearance.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'nsfw_cf_challenge_sheet.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_detail_page.dart';
import 'nsfw_online_library_views.dart';
import 'nsfw_online_store.dart';
import 'nsfw_online_widgets.dart';
import 'nsfw_search_history_bar.dart';
import 'nsfw_sources_sheet.dart';
import 'nsfw_surfsave_tab.dart';
import 'nsfw_ux_l10n.dart';

export 'nsfw_online_library_views.dart' show NsfwLibrarySection;

enum NsfwOnlineSubTab { discover, search, entities, library, surfSave }

typedef NsfwCfChallengeOpener = Future<NsfwCfVerificationResult?> Function(
  BuildContext context, {
  required String url,
  String? sourceName,
  bool allowLan,
});

class NsfwOnlinePanel extends ConsumerStatefulWidget {
  const NsfwOnlinePanel({
    super.key,
    required this.blurThumbnails,
    required this.gutter,
    this.bottomPadding = FiraSpacing.xxxl,
    this.openCfChallengeOverride,
  });

  final bool blurThumbnails;
  final double gutter;
  final double bottomPadding;
  final NsfwCfChallengeOpener? openCfChallengeOverride;

  @override
  ConsumerState<NsfwOnlinePanel> createState() => _NsfwOnlinePanelState();
}

class _NsfwOnlinePanelState extends ConsumerState<NsfwOnlinePanel> {
  final TextEditingController _searchCtrl = TextEditingController();

  NsfwOnlineSubTab _subTab = NsfwOnlineSubTab.discover;
  String? _activeSourceId;

  // Discover state
  String? _selectedCategoryId;
  NsfwIwaraSort _iwaraSort = NsfwIwaraSort.date;
  List<NsfwCategory> _categories = const [];
  List<NsfwVideoSummary> _discoverItems = const [];
  int _discoverPage = 1;
  bool _discoverHasMore = false;
  bool _discoverLoading = false;
  NsfwSourceFailure? _discoverFailure;
  int _discoverGeneration = 0;
  final Set<String> _autoOpenedCfKeys = <String>{};

  // Search state
  String _searchQuery = '';
  bool _searching = false;
  List<NsfwSourceSearchOutcome> _searchOutcomes = const [];
  int _searchGeneration = 0;

  // Entities state (from active source /api/index)
  NsfwEntityIndex _remoteEntities = const NsfwEntityIndex();
  bool _loadingEntities = false;
  String? _loadedEntitiesSourceId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncActiveSourceAndLoad();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  NsfwSourceConfig? _resolveActiveSource(List<NsfwSourceConfig> sources) {
    final enabled = sources.where((s) => s.enabled).toList(growable: false);
    if (enabled.isEmpty) return null;
    if (_activeSourceId != null) {
      final hit = enabled.where((s) => s.id == _activeSourceId).firstOrNull;
      if (hit != null) return hit;
    }
    return enabled.first;
  }

  void _syncActiveSourceAndLoad() {
    final sources = ref.read(nsfwOnlineSourcesProvider);
    final active = _resolveActiveSource(sources);
    if (active == null) return;
    if (_activeSourceId != active.id) {
      setState(() => _activeSourceId = active.id);
    }
    if (_discoverItems.isEmpty && !_discoverLoading && _discoverFailure == null) {
      unawaited(_loadDiscover(active, reset: true));
    }
  }

  void _selectSource(String sourceId) {
    final sources = ref.read(nsfwOnlineSourcesProvider);
    final target = sources.where((s) => s.id == sourceId).firstOrNull;
    if (target == null) return;
    setState(() {
      _activeSourceId = target.id;
      _selectedCategoryId = null;
      _iwaraSort = NsfwIwaraSort.date;
      _categories = const [];
      _discoverItems = const [];
      _discoverPage = 1;
      _discoverHasMore = false;
      _discoverFailure = null;
      _loadedEntitiesSourceId = null;
      _remoteEntities = const NsfwEntityIndex();
    });
    if (_subTab == NsfwOnlineSubTab.discover) {
      unawaited(_loadDiscover(target, reset: true));
    } else if (_subTab == NsfwOnlineSubTab.entities) {
      unawaited(_loadEntities(target));
    }
  }

  Future<void> _loadDiscover(
    NsfwSourceConfig source, {
    required bool reset,
  }) async {
    final gen = ++_discoverGeneration;
    final nextPage = reset ? 1 : _discoverPage + 1;
    setState(() {
      _discoverLoading = true;
      if (reset) {
        _discoverFailure = null;
        _discoverItems = const [];
      }
    });
    try {
      final engine = ref.read(nsfwSourceEngineProvider);
      final secret = ref.read(nsfwOnlineSecretsProvider)[source.id];
      List<NsfwCategory> cats = _categories;
      if (reset && _categories.isEmpty) {
        try {
          cats = await engine.fetchCategories(source, secret: secret);
        } catch (_) {}
      }
      final res = source.adapterType == NsfwSourceAdapterType.iwaraApi
          ? await engine.iwaraAdapter.fetchBrowsePage(
              source,
              categoryId: _selectedCategoryId,
              page: nextPage,
              sort: _iwaraSort,
              secret: secret,
            )
          : await engine.fetchBrowsePage(
              source,
              categoryId: _selectedCategoryId,
              page: nextPage,
              secret: secret,
            );
      if (!mounted || gen != _discoverGeneration) return;
      setState(() {
        _categories = cats.isNotEmpty ? cats : res.categories;
        _discoverItems = reset ? res.items : [..._discoverItems, ...res.items];
        _discoverPage = res.page;
        _discoverHasMore = res.hasMore;
        _discoverFailure = null;
        _discoverLoading = false;
      });
      unawaited(
        ref
            .read(nsfwOnlineSourcesProvider.notifier)
            .recordHealth(source.id, ok: true),
      );
    } on NsfwSourceFailure catch (f) {
      if (!mounted || gen != _discoverGeneration) return;
      setState(() {
        _discoverFailure = f;
        _discoverLoading = false;
      });
      unawaited(
        ref
            .read(nsfwOnlineSourcesProvider.notifier)
            .recordHealth(source.id, ok: false, errorMessage: f.message),
      );
      if (f.isCloudflareChallenge) {
        final cfKey = 'discover:${source.id}:${f.challengeUrl ?? source.baseUrl}';
        if (_autoOpenedCfKeys.add(cfKey)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            unawaited(
              _openBrowserVerificationForSource(
                source,
                challengeUrl: f.challengeUrl,
                onVerifiedRetry: () => _loadDiscover(source, reset: true),
              ),
            );
          });
        }
      }
    } catch (e) {
      if (!mounted || gen != _discoverGeneration) return;
      setState(() {
        _discoverFailure = NsfwHttpClient.classifyException(e);
        _discoverLoading = false;
      });
    }
  }

  Future<void> _loadEntities(NsfwSourceConfig source) async {
    if (_loadingEntities || _loadedEntitiesSourceId == source.id) return;
    setState(() => _loadingEntities = true);
    try {
      final secret = ref.read(nsfwOnlineSecretsProvider)[source.id];
      final idx = await ref
          .read(nsfwSourceEngineProvider)
          .fetchEntityIndex(source, secret: secret);
      if (!mounted) return;
      setState(() {
        _remoteEntities = idx;
        _loadedEntitiesSourceId = source.id;
        _loadingEntities = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadedEntitiesSourceId = source.id;
          _loadingEntities = false;
        });
      }
    }
  }

  Future<void> _runSearch([String? overrideQuery]) async {
    final q = (overrideQuery ?? _searchCtrl.text).trim();
    if (overrideQuery != null) {
      _searchCtrl.text = q;
      _searchCtrl.selection = TextSelection.collapsed(offset: q.length);
    }
    if (q.isEmpty) return;

    final enabledSources = ref
        .read(nsfwOnlineSourcesProvider)
        .where((s) => s.enabled)
        .toList(growable: false);
    if (enabledSources.isEmpty) {
      await _openSourcesSheet();
      return;
    }

    final gen = ++_searchGeneration;
    setState(() {
      _subTab = NsfwOnlineSubTab.search;
      _searchQuery = q;
      _searching = true;
      _searchOutcomes = const [];
    });

    unawaited(
      ref.read(nsfwOnlineSearchHistoryProvider.notifier).recordQuery(q),
    );

    final outcomes = await ref
        .read(nsfwSourceEngineProvider)
        .searchAll(
          enabledSources,
          query: q,
          secrets: ref.read(nsfwOnlineSecretsProvider),
        );
    if (!mounted || gen != _searchGeneration) return;
    setState(() {
      _searchOutcomes = outcomes;
      _searching = false;
    });
  }

  Future<void> _retrySearchSource(NsfwSourceConfig source) async {
    if (_searchQuery.trim().isEmpty) return;
    final secret = ref.read(nsfwOnlineSecretsProvider)[source.id];
    final outcome = await ref
        .read(nsfwSourceEngineProvider)
        .searchOne(source, query: _searchQuery, secret: secret);
    if (!mounted) return;
    setState(() {
      _searchOutcomes = [
        for (final o in _searchOutcomes)
          o.source.id == source.id ? outcome : o,
      ];
    });
  }

  Future<void> _openBrowserVerificationForSource(
    NsfwSourceConfig source, {
    String? challengeUrl,
    required Future<void> Function() onVerifiedRetry,
  }) async {
    final targetUrl =
        (challengeUrl != null && challengeUrl.trim().isNotEmpty)
        ? challengeUrl.trim()
        : source.baseUrl;
    final res = widget.openCfChallengeOverride != null
        ? await widget.openCfChallengeOverride!(
            context,
            url: targetUrl,
            sourceName: source.name,
            allowLan: source.allowLan,
          )
        : await showNsfwCfChallengeSheet(
            context,
            url: targetUrl,
            sourceName: source.name,
            allowLan: source.allowLan,
          );
    if (!mounted || res == null || !res.completed) return;
    final jar = ref.read(nsfwOriginCookieJarProvider);
    res.applyToCookieJar(jar);
    // Also mirror cookie/UA to the source's baseUrl origin when same-host or verified target.
    if (res.cookie != null && res.cookie!.trim().isNotEmpty) {
      if (SurfSaveOriginCookieJar.originKeyForUrl(res.originUrl) ==
          SurfSaveOriginCookieJar.originKeyForUrl(source.baseUrl)) {
        jar.mergeCookieForUrl(source.baseUrl, res.cookie!.trim());
        jar.setUserAgentForUrl(source.baseUrl, res.userAgent);
      }
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(NsfwUxL10n.of(context).cfVerifiedSyncedSnack)),
    );
    await onVerifiedRetry();
  }

  void _switchToNextSourceOrManage(NsfwSourceConfig current) {
    final enabled = ref
        .read(nsfwOnlineSourcesProvider)
        .where((s) => s.enabled)
        .toList(growable: false);
    if (enabled.length > 1) {
      final idx = enabled.indexWhere((s) => s.id == current.id);
      final next = enabled[(idx + 1) % enabled.length];
      _selectSource(next.id);
    } else {
      unawaited(_openSourcesSheet());
    }
  }

  Future<void> _openSourcesSheet() async {
    await showNsfwSourcesSheet(context);
    if (!mounted) return;
    final sources = ref.read(nsfwOnlineSourcesProvider);
    final active = _resolveActiveSource(sources);
    if (active != null && active.id != _activeSourceId) {
      _selectSource(active.id);
    } else if (active != null && _discoverItems.isEmpty && !_discoverLoading) {
      unawaited(_loadDiscover(active, reset: true));
    }
  }

  Future<void> _openDetail(NsfwVideoSummary summary) async {
    final sources = ref.read(nsfwOnlineSourcesProvider);
    final source = sources
        .where((s) => s.id == summary.sourceId)
        .firstOrNull;
    if (source == null) {
      unawaited(_runSearch(summary.code ?? summary.title));
      return;
    }
    final result = await Navigator.of(context).push<NsfwDetailEntityTap>(
      MaterialPageRoute<NsfwDetailEntityTap>(
        builder: (_) => NsfwOnlineDetailPage(
          source: source,
          summary: summary,
          initialBlurThumbnails: widget.blurThumbnails,
        ),
      ),
    );
    if (result != null && mounted && result.query.trim().isNotEmpty) {
      unawaited(_runSearch(result.query));
    }
  }

  int _resolveGridColumns(FiraAdaptiveInfo adaptive) =>
      switch (adaptive.widthClass) {
        WindowWidthClass.compact => 2,
        WindowWidthClass.medium => 3,
        WindowWidthClass.expanded => 4,
        WindowWidthClass.large => 5,
        WindowWidthClass.extraLarge => 6,
      };

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(nsfwOnlineSourcesProvider);
    final activeSource = _resolveActiveSource(sources);
    final nl = NsfwL10n.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);

    ref.listen<List<NsfwSourceConfig>>(nsfwOnlineSourcesProvider, (prev, next) {
      final resolved = _resolveActiveSource(next);
      if (resolved != null && resolved.id != _activeSourceId) {
        setState(() => _activeSourceId = resolved.id);
        if (_subTab == NsfwOnlineSubTab.discover) {
          unawaited(_loadDiscover(resolved, reset: true));
        }
      }
    });

    final segmented = SegmentedButton<NsfwOnlineSubTab>(
      key: const Key('nsfw_online_subtabs'),
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: adaptive.isCompact ? const Size(0, 36) : null,
        padding: adaptive.isCompact
            ? const EdgeInsets.symmetric(horizontal: 2)
            : null,
      ),
      segments: [
        ButtonSegment(
          value: NsfwOnlineSubTab.discover,
          icon: adaptive.isCompact
              ? null
              : const Icon(Icons.explore_outlined, size: 16),
          label: Text(
            nl.tabDiscover,
            key: const Key('nsfw_online_subtab_discover'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ButtonSegment(
          value: NsfwOnlineSubTab.search,
          icon: adaptive.isCompact
              ? null
              : const Icon(Icons.search_rounded, size: 16),
          label: Text(
            nl.tabSearch,
            key: const Key('nsfw_online_subtab_search'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ButtonSegment(
          value: NsfwOnlineSubTab.entities,
          icon: adaptive.isCompact
              ? null
              : const Icon(Icons.people_outline_rounded, size: 16),
          label: Text(
            nl.tabActorsTags,
            key: const Key('nsfw_online_subtab_entities'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ButtonSegment(
          value: NsfwOnlineSubTab.library,
          icon: adaptive.isCompact
              ? null
              : const Icon(Icons.bookmarks_outlined, size: 16),
          label: Text(
            nl.tabLibrary,
            key: const Key('nsfw_online_subtab_library'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ButtonSegment(
          value: NsfwOnlineSubTab.surfSave,
          icon: adaptive.isCompact
              ? null
              : const Icon(Icons.language_rounded, size: 16),
          label: Text(
            nl.tabSurfSave,
            key: const Key('nsfw_online_subtab_surfsave'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
      selected: {_subTab},
      onSelectionChanged: (next) {
        final picked = next.first;
        setState(() => _subTab = picked);
        if (picked == NsfwOnlineSubTab.discover &&
            activeSource != null &&
            _discoverItems.isEmpty &&
            !_discoverLoading) {
          unawaited(_loadDiscover(activeSource, reset: true));
        } else if (picked == NsfwOnlineSubTab.entities &&
            activeSource != null) {
          unawaited(_loadEntities(activeSource));
        }
      },
    );

    return Column(
      key: const Key('nsfw_online_panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_subTab != NsfwOnlineSubTab.surfSave)
          NsfwSourcePillBar(
            sources: sources,
            activeSourceId: activeSource?.id,
            onSelectSource: _selectSource,
            onManageSources: () => unawaited(_openSourcesSheet()),
            gutter: widget.gutter,
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            _subTab == NsfwOnlineSubTab.surfSave ? FiraSpacing.sm : 0,
            widget.gutter,
            FiraSpacing.sm,
          ),
          child: adaptive.isCompact
              ? segmented
              : Align(alignment: Alignment.centerLeft, child: segmented),
        ),
        Expanded(
          child: switch (_subTab) {
            NsfwOnlineSubTab.discover => _buildDiscoverSurface(
              context,
              adaptive,
              activeSource,
            ),
            NsfwOnlineSubTab.search => _buildSearchSurface(context, adaptive),
            NsfwOnlineSubTab.entities => NsfwOnlineEntitiesView(
              remoteEntities: _remoteEntities,
              discoverItems: _discoverItems,
              loading: _loadingEntities,
              gutter: widget.gutter,
              bottomPadding: widget.bottomPadding,
              onSearchEntity: (q) => unawaited(_runSearch(q)),
            ),
            NsfwOnlineSubTab.library => NsfwOnlineLibraryView(
              blurThumbnails: widget.blurThumbnails,
              gutter: widget.gutter,
              bottomPadding: widget.bottomPadding,
              onOpenDetail: (s) => unawaited(_openDetail(s)),
              onSearchQuery: (q) => unawaited(_runSearch(q)),
            ),
            NsfwOnlineSubTab.surfSave => NsfwSurfSaveTab(
              gutter: widget.gutter,
              bottomPadding: widget.bottomPadding,
            ),
          },
        ),
      ],
    );
  }

  Widget _buildDiscoverSurface(
    BuildContext context,
    FiraAdaptiveInfo adaptive,
    NsfwSourceConfig? activeSource,
  ) {
    final nl = NsfwL10n.of(context);
    if (activeSource == null) {
      return FiraEmptyState(
        key: const Key('nsfw_online_empty_sources_view'),
        pose: FiraMascotPose.thinking,
        title: nl.noSourcesTitle,
        body: nl.noSourcesBody,
        primaryAction: FilledButton.icon(
          key: const Key('nsfw_online_onboarding_add_btn'),
          onPressed: () => unawaited(_openSourcesSheet()),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(nl.addSource),
        ),
      );
    }

    final columns = _resolveGridColumns(adaptive);
    final library = ref.watch(nsfwOnlineLibraryProvider);
    final progressByKey = {for (final e in library) e.key: e.progressRatio};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (activeSource.adapterType == NsfwSourceAdapterType.iwaraApi)
          Padding(
            padding: EdgeInsets.fromLTRB(
              widget.gutter,
              0,
              widget.gutter,
              FiraSpacing.sm,
            ),
            child: SingleChildScrollView(
              key: const Key('nsfw_iwara_sort_bar'),
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < NsfwIwaraSort.values.length; i++) ...[
                    if (i > 0) const SizedBox(width: FiraSpacing.xs),
                    ChoiceChip(
                      key: Key(
                        'nsfw_iwara_sort_${NsfwIwaraSort.values[i].wireValue}',
                      ),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(nl.iwaraSortLabel(NsfwIwaraSort.values[i])),
                      selected: _iwaraSort == NsfwIwaraSort.values[i],
                      onSelected: (_) {
                        final picked = NsfwIwaraSort.values[i];
                        if (_iwaraSort == picked) return;
                        setState(() => _iwaraSort = picked);
                        unawaited(_loadDiscover(activeSource, reset: true));
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (_categories.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(
              widget.gutter,
              0,
              widget.gutter,
              FiraSpacing.sm,
            ),
            child: SingleChildScrollView(
              key: const Key('nsfw_discover_categories_bar'),
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    key: const Key('nsfw_cat_chip_all'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(nl.allCategories),
                    selected: _selectedCategoryId == null,
                    onSelected: (_) {
                      if (_selectedCategoryId == null) return;
                      setState(() => _selectedCategoryId = null);
                      unawaited(_loadDiscover(activeSource, reset: true));
                    },
                  ),
                  for (final cat in _categories) ...[
                    const SizedBox(width: FiraSpacing.xs),
                    ChoiceChip(
                      key: Key('nsfw_cat_chip_${cat.id}'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        cat.count != null
                            ? '${cat.name} (${cat.count})'
                            : cat.name,
                      ),
                      selected: _selectedCategoryId == cat.id,
                      onSelected: (_) {
                        setState(() => _selectedCategoryId = cat.id);
                        unawaited(_loadDiscover(activeSource, reset: true));
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        Expanded(
          child: _discoverLoading && _discoverItems.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _discoverFailure != null && _discoverItems.isEmpty
              ? Padding(
                  padding: EdgeInsets.all(widget.gutter),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: NsfwFailureBanner(
                      failure: _discoverFailure!,
                      sourceName: activeSource.name,
                      onOpenBrowser: () => unawaited(
                        _openBrowserVerificationForSource(
                          activeSource,
                          challengeUrl: _discoverFailure!.challengeUrl,
                          onVerifiedRetry: () =>
                              _loadDiscover(activeSource, reset: true),
                        ),
                      ),
                      onSwitchSource: () =>
                          _switchToNextSourceOrManage(activeSource),
                      onRetry: () =>
                          unawaited(_loadDiscover(activeSource, reset: true)),
                    ),
                  ),
                )
              : CustomScrollView(
                  key: const Key('nsfw_discover_grid'),
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        widget.gutter,
                        FiraSpacing.xs,
                        widget.gutter,
                        _discoverHasMore
                            ? FiraSpacing.md
                            : widget.bottomPadding,
                      ),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          childAspectRatio: 0.94,
                          mainAxisSpacing: FiraSpacing.md,
                          crossAxisSpacing: FiraSpacing.md,
                        ),
                        delegate: SliverChildBuilderDelegate((context, idx) {
                          final item = _discoverItems[idx];
                          return NsfwOnlineVideoCard(
                            key: Key('nsfw_discover_card_${item.itemId}'),
                            item: item,
                            blurThumbnails: widget.blurThumbnails,
                            blurLayerKey: Key(
                              'nsfw_discover_blur_${item.itemId}',
                            ),
                            progressRatio: progressByKey[item.key] ?? 0,
                            onTap: () => unawaited(_openDetail(item)),
                          );
                        }, childCount: _discoverItems.length),
                      ),
                    ),
                    if (_discoverHasMore)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            widget.gutter,
                            0,
                            widget.gutter,
                            widget.bottomPadding,
                          ),
                          child: Center(
                            child: OutlinedButton.icon(
                              key: const Key('nsfw_discover_load_more_btn'),
                              onPressed: _discoverLoading
                                  ? null
                                  : () => unawaited(
                                      _loadDiscover(activeSource, reset: false),
                                    ),
                              icon: _discoverLoading
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.expand_more_rounded,
                                      size: 18,
                                    ),
                              label: Text(nl.loadMore),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSearchSurface(BuildContext context, FiraAdaptiveInfo adaptive) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final historyKeywords = ref.watch(nsfwOnlineSearchHistoryProvider);
    final detectedCode = NsfwReleaseCodeDetector.detect(_searchCtrl.text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            0,
            widget.gutter,
            FiraSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('nsfw_online_search_input'),
                  controller: _searchCtrl,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => unawaited(_runSearch()),
                  decoration: InputDecoration(
                    hintText: nl.searchHint,
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_searchCtrl.text.isNotEmpty)
                          IconButton(
                            key: const Key('nsfw_online_search_clear_btn'),
                            tooltip: nl.clear,
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {
                                _searchQuery = '';
                                _searchOutcomes = const [];
                              });
                            },
                            icon: const Icon(Icons.close_rounded, size: 17),
                          ),
                        IconButton(
                          key: const Key('nsfw_online_search_btn'),
                          tooltip: nl.tabSearch,
                          onPressed: _searching
                              ? null
                              : () => unawaited(_runSearch()),
                          icon: Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                            color: colors.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (detectedCode != null) ...[
                const SizedBox(width: FiraSpacing.sm),
                FiraMetaTag(
                  key: const Key('nsfw_search_code_badge'),
                  label: '${nl.releaseCodeDetected}: $detectedCode',
                  tone: FiraMetaTagTone.neutral,
                ),
              ],
            ],
          ),
        ),
        if (historyKeywords.isNotEmpty)
          NsfwSearchHistoryBar(
            keywords: historyKeywords,
            gutter: widget.gutter,
            onSelect: (kw) => unawaited(_runSearch(kw)),
            onRemove: (kw) => ref
                .read(nsfwOnlineSearchHistoryProvider.notifier)
                .removeQuery(kw),
            onClearAll: () =>
                ref.read(nsfwOnlineSearchHistoryProvider.notifier).clearAll(),
          ),
        Expanded(
          child: _searching
              ? const Center(child: CircularProgressIndicator())
              : _searchOutcomes.isEmpty
              ? Center(
                  child: Padding(
                    padding: EdgeInsets.all(widget.gutter),
                    child: Text(
                      nl.searchEmptyPrompt,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView(
                  key: const Key('nsfw_online_search_results'),
                  padding: EdgeInsets.fromLTRB(
                    widget.gutter,
                    FiraSpacing.xs,
                    widget.gutter,
                    widget.bottomPadding,
                  ),
                  children: [
                    for (final outcome in _searchOutcomes) ...[
                      _buildSearchOutcomeGroup(context, adaptive, outcome),
                      const SizedBox(height: FiraSpacing.md),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSearchOutcomeGroup(
    BuildContext context,
    FiraAdaptiveInfo adaptive,
    NsfwSourceSearchOutcome outcome,
  ) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final columns = _resolveGridColumns(adaptive);

    if (outcome.failure != null) {
      return NsfwFailureBanner(
        key: Key('nsfw_search_error_${outcome.source.id}'),
        failure: outcome.failure!,
        sourceName: outcome.source.name,
        onOpenBrowser: () => unawaited(
          _openBrowserVerificationForSource(
            outcome.source,
            challengeUrl: outcome.failure!.challengeUrl,
            onVerifiedRetry: () => _retrySearchSource(outcome.source),
          ),
        ),
        onSwitchSource: () => unawaited(_openSourcesSheet()),
        onRetry: () => unawaited(_retrySearchSource(outcome.source)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                outcome.source.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            FiraMetaTag(
              key: Key('nsfw_latency_badge_${outcome.source.id}'),
              label: '${outcome.latencyMs}ms · ${outcome.items.length}',
              tone: outcome.items.isNotEmpty
                  ? FiraMetaTagTone.success
                  : FiraMetaTagTone.neutral,
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),
        if (outcome.items.isEmpty)
          Text(
            nl.noResultsTitle,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              childAspectRatio: 0.94,
              mainAxisSpacing: FiraSpacing.md,
              crossAxisSpacing: FiraSpacing.md,
            ),
            itemCount: outcome.items.length,
            itemBuilder: (_, idx) {
              final item = outcome.items[idx];
              return NsfwOnlineVideoCard(
                key: Key('nsfw_online_result_${outcome.source.id}_$idx'),
                item: item,
                blurThumbnails: widget.blurThumbnails,
                blurLayerKey: Key(
                  'nsfw_online_card_blur_${outcome.source.id}_${item.itemId}',
                ),
                onTap: () => unawaited(_openDetail(item)),
              );
            },
          ),
      ],
    );
  }
}
