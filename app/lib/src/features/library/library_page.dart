// 片库海报墙（全部 / 电影 / 剧集与番剧），支持分页无限滚动、排序/筛选持久化、列表视图与 A–Z 索引条。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../shared/widgets/shimmer_skeleton.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../home/tv_spotlight_header.dart';
import '../player/video_player_page.dart';
import '../stats/viewing_stats_page.dart';
import 'backdrop_wall_card.dart';
import 'collections_page.dart';
import 'custom_library_editor_sheet.dart';
import 'custom_library_switcher_bar.dart';
import 'downloads_page.dart';
import 'enrich_review_sheet.dart';
import 'library_facets.dart';
import 'library_facets_sheet.dart';
import 'library_filter_bar.dart';
import 'library_folder_view.dart';
import 'library_health_page.dart';
import 'library_list_and_scrubber.dart';
import 'library_media_content.dart';
import 'library_state.dart';
import 'match_workbench_page.dart';
import 'media_context_menu.dart';
import 'media_detail_page.dart';
import 'nsfw_vault_page.dart';
import 'smart_collection_builder_sheet.dart';

export 'library_facets.dart';
export 'library_media_content.dart' show resolveAdaptiveLibraryGridExtent;
export 'library_state.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({
    super.key,
    required this.onOpenSources,
    @visibleForTesting this.onLaunchPlayerForTest,
    @visibleForTesting this.shuffleRandomForTest,
  });

  final VoidCallback onOpenSources;
  @visibleForTesting
  final void Function(VideoPlayerPage page)? onLaunchPlayerForTest;
  @visibleForTesting
  final math.Random? shuffleRandomForTest;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final ScrollController _scrollController = ScrollController();

  String? _selectedGenre;
  LibraryYearRange _yearRange = LibraryYearRange.all;
  LibraryFacetFilter _facets = const LibraryFacetFilter();
  String? _activeSmartCollectionId;
  final Map<int, Set<LibraryAudioSpec>> _audioSpecsCache =
      <int, Set<LibraryAudioSpec>>{};
  final Set<int> _audioProbeInFlight = <int>{};
  bool _enriching = false;
  bool _rescanningAll = false;
  bool _rescanningCustom = false;
  bool _shuffling = false;
  int? _lastAppliedCustomLibraryId;
  LibraryViewMode? _customLibraryViewModeOverride;
  FiraMediaItem? _focusedTvItem;
  List<FiraMediaItem> _latestVisibleItems = const [];

  // Incremental pagination state (for pages beyond page 0).
  String _activeQuerySignature = '';
  int _activeRefreshTick = -1;
  final List<FiraMediaItem> _extraItems = <FiraMediaItem>[];
  final Set<int> _extraItemIds = <int>{};
  int _nextOffset = kLibraryPageSize;
  bool _loadingMore = false;
  bool _exhausted = false;
  bool _loadMoreFailed = false;
  int _pageRequestGen = 0;

  // Cached layout metrics for A–Z jump scrolling.
  double _lastViewportWidth = 0;
  double _lastGutter = FiraSpacing.pageGutter;
  double _lastHeaderExtent = 0;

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

  FiraLibraryFilter _buildFilter(
    LibraryPreferencesState prefs, {
    required int limit,
    required int offset,
  }) => _facets.toLibraryFilter(
    prefs,
    genre: _selectedGenre,
    yearRange: _yearRange,
    limit: limit,
    offset: offset,
  );

  String _querySignature(LibraryPreferencesState prefs, int? activeCustomId) =>
      _facets.querySignature(
        prefs,
        activeCustomId: activeCustomId,
        genre: _selectedGenre,
        yearRange: _yearRange,
      );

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
    _loadMoreFailed = false;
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
    final activeCustomId = ref.read(activeCustomLibraryIdProvider);
    final page0Filter = _buildFilter(
      prefs,
      limit: kLibraryPageSize,
      offset: 0,
    );
    final page0 = activeCustomId != null
        ? ref
            .read(
              customLibraryItemsProvider(
                CustomLibraryItemsRequest(
                  libraryId: activeCustomId,
                  filter: page0Filter,
                ),
              ),
            )
            .value
        : ref.read(filteredLibraryMediaProvider(page0Filter)).value;
    if (page0 == null || page0.length < kLibraryPageSize) {
      if (mounted) setState(() => _exhausted = true);
      return;
    }

    final gen = _pageRequestGen;
    final offset = _nextOffset;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
    });
    try {
      final nextFilter = _buildFilter(
        prefs,
        limit: kLibraryPageSize,
        offset: offset,
      );
      final nextPage = activeCustomId != null
          ? await ref.read(
              customLibraryItemsProvider(
                CustomLibraryItemsRequest(
                  libraryId: activeCustomId,
                  filter: nextFilter,
                ),
              ).future,
            )
          : await ref.read(filteredLibraryMediaProvider(nextFilter).future);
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
        setState(() {
          _loadingMore = false;
          _loadMoreFailed = true;
        });
      }
    }
  }

  bool _hasActiveFilters(LibraryPreferencesState prefs) =>
      prefs.uhdOnly ||
      prefs.hdrOnly ||
      prefs.hideWatched ||
      prefs.favoritesOnly ||
      _selectedGenre != null ||
      _yearRange != LibraryYearRange.all ||
      !_facets.isEmpty ||
      _activeSmartCollectionId != null;

  void _clearFilters() {
    setState(() {
      _selectedGenre = null;
      _yearRange = LibraryYearRange.all;
      _facets = const LibraryFacetFilter();
      _activeSmartCollectionId = null;
    });
    unawaited(ref.read(libraryPreferencesProvider.notifier).clearQuickFilters());
  }

  void _scheduleAudioSpecProbing(List<FiraMediaItem> candidates) {
    if (_facets.audioSpecs.isEmpty) return;
    final missing = candidates
        .where(
          (m) =>
              m.id > 0 &&
              !_audioSpecsCache.containsKey(m.id) &&
              !_audioProbeInFlight.contains(m.id),
        )
        .take(60)
        .toList(growable: false);
    if (missing.isEmpty) return;
    for (final m in missing) {
      _audioProbeInFlight.add(m.id);
    }
    unawaited(_probeAudioSpecsBatch(missing));
  }

  Future<void> _probeAudioSpecsBatch(List<FiraMediaItem> batch) async {
    final core = ref.read(firaCoreProvider);
    final probed = <int, Set<LibraryAudioSpec>>{};
    for (final item in batch) {
      try {
        final detail = await core.getMediaDetail(item.id);
        probed[item.id] = detail == null
            ? const <LibraryAudioSpec>{}
            : extractAudioSpecsFromStreams(detail.streams);
      } catch (_) {
        probed[item.id] = const <LibraryAudioSpec>{};
      } finally {
        _audioProbeInFlight.remove(item.id);
      }
    }
    if (mounted && probed.isNotEmpty) {
      setState(() => _audioSpecsCache.addAll(probed));
    }
  }

  void _applySmartCollection(
    LibrarySmartCollectionRule rule, {
    bool toggleIfActive = true,
  }) {
    final prefsNotifier = ref.read(libraryPreferencesProvider.notifier);
    if (toggleIfActive && _activeSmartCollectionId == rule.id) {
      _clearFilters();
      return;
    }
    setState(() {
      _activeSmartCollectionId = rule.id;
      _selectedGenre = rule.genre;
      _yearRange = rule.yearRange;
      _facets = rule.facets;
    });
    unawaited(prefsNotifier.setKind(rule.kind));
    unawaited(
      prefsNotifier.setQuickFilters(
        favoritesOnly: rule.favoritesOnly,
        hideWatched: rule.facets.watchStatus == LibraryWatchStatusFilter.unwatched,
        hdrOnly: false,
        uhdOnly: false,
      ),
    );
  }

  Future<void> _openSmartCollectionBuilder({
    required List<FiraGenreCount> genres,
    LibrarySmartCollectionRule? existing,
    bool seedFromCurrent = false,
  }) async {
    final prefs = ref.read(libraryPreferencesProvider);
    final draft = (existing == null && seedFromCurrent)
        ? LibrarySmartCollectionRule.seedDraft(
            prefs: prefs,
            facets: _facets,
            genre: _selectedGenre,
            yearRange: _yearRange,
          )
        : null;
    final result = await showSmartCollectionBuilderSheet(
      context: context,
      genres: genres,
      existingRule: existing,
      initialDraft: draft,
    );
    if (!mounted || result == null) return;
    final notifier = ref.read(librarySmartCollectionsProvider.notifier);
    if (result.deletedId != null) {
      await notifier.deleteRule(result.deletedId!);
      if (_activeSmartCollectionId == result.deletedId) {
        _clearFilters();
      }
      return;
    }
    final saved = result.rule;
    if (saved != null) {
      await notifier.saveRule(saved);
      if (mounted &&
          (existing == null || _activeSmartCollectionId == saved.id)) {
        _applySmartCollection(saved, toggleIfActive: false);
      }
    }
  }

  Future<void> _openDetail(FiraMediaItem item) async {
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.libraryEnrichBatchSummary(stats.autoApplied, stats.pendingReview, stats.noMatch))),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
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
    final targetOffset =
        _lastHeaderExtent +
        computeLibraryAlphabetJumpOffset(
          letter: letter,
          items: items,
          prefs: prefs,
          density: density,
          maxCrossAxisExtent: maxCrossAxisExtent,
          viewportWidth: _lastViewportWidth,
          gutter: _lastGutter,
        );
    final maxExtent = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(targetOffset.clamp(0.0, maxExtent));
  }

  Future<void> _rescanAllSources() async {
    if (_rescanningAll) return;
    setState(() => _rescanningAll = true);
    final l10n = AppLocalizations.of(context);
    var totalAdded = 0;
    var totalUpdated = 0;
    var failed = 0;
    try {
      final core = ref.read(firaCoreProvider);
      final sources = await core.listSources();
      for (final src in sources.where(
        (s) => s.enabled && s.scanMode != 'direct',
      )) {
        if (!mounted) break;
        try {
          final (added, updated) = await core.scanSource(src.id);
          totalAdded += added;
          totalUpdated += updated;
        } catch (_) {
          failed++;
        }
      }
      if (!mounted) return;
      invalidateAllLibraryProviders(ref);
      final msg = failed > 0
          ? l10n.sourcesScanAllWithErrors(totalAdded, totalUpdated, failed)
          : l10n.sourcesScanAllSummary(totalAdded, totalUpdated);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _rescanningAll = false);
    }
  }

  Future<void> _runShufflePlay() async {
    if (_shuffling || _latestVisibleItems.isEmpty) return;
    setState(() => _shuffling = true);
    try {
      await launchShuffledMediaPlayback(
        context,
        ref,
        _latestVisibleItems,
        random: widget.shuffleRandomForTest,
        onLaunchPlayerForTest: widget.onLaunchPlayerForTest,
      );
    } finally {
      if (mounted) setState(() => _shuffling = false);
    }
  }

  void _setTvFocusedItem(FiraMediaItem item) {
    if (_focusedTvItem?.id != item.id) setState(() => _focusedTvItem = item);
  }

  Future<void> _rescanCustomLibrary(FiraCustomLibrary library) async {
    if (_rescanningCustom) return;
    setState(() => _rescanningCustom = true);
    try {
      await runCustomLibraryRescan(context, ref, library);
    } finally {
      if (mounted) setState(() => _rescanningCustom = false);
    }
  }

  Future<void> _openCreateCustomLibrary() async {
    final res = await showCustomLibraryEditorSheet(context);
    if (!mounted || res?.savedLibrary == null) return;
    ref.read(activeCustomLibraryIdProvider.notifier).setActive(res!.savedLibrary!.id);
  }

  Future<void> _openEditCustomLibrary(FiraCustomLibrary library) =>
      showCustomLibraryEditorSheet(context, existing: library);

  Future<void> _deleteCustomLibrary(FiraCustomLibrary library) =>
      confirmAndDeleteCustomLibrary(context, ref, library);

  void _syncActiveCustomLibraryState(FiraCustomLibrary? activeLibrary) {
    final nextId = activeLibrary?.id;
    if (_lastAppliedCustomLibraryId == nextId) return;
    _lastAppliedCustomLibraryId = nextId;
    _selectedGenre = null;
    final defaultView = activeLibrary?.defaultViewMode?.trim();
    _customLibraryViewModeOverride =
        (defaultView != null && defaultView.isNotEmpty)
        ? LibraryViewMode.fromSetting(defaultView)
        : null;
  }

  void _handleToolAction(String value, FiraCustomLibrary? activeCustomLibrary) {
    final nav = Navigator.of(context);
    void push(Widget page) => nav.push(FiraCinemaPageRoute<void>(builder: (_) => page));
    switch (value) {
      case 'create_custom': unawaited(_openCreateCustomLibrary());
      case 'rescan_custom': if (activeCustomLibrary != null) unawaited(_rescanCustomLibrary(activeCustomLibrary));
      case 'edit_custom': if (activeCustomLibrary != null) unawaited(_openEditCustomLibrary(activeCustomLibrary));
      case 'delete_custom': if (activeCustomLibrary != null) unawaited(_deleteCustomLibrary(activeCustomLibrary));
      case 'shuffle_play': unawaited(_runShufflePlay());
      case 'collections': push(const CollectionsPage());
      case 'downloads': push(const DownloadsPage());
      case 'health': push(const LibraryHealthPage());
      case 'workbench': push(const MatchWorkbenchPage());
      case 'stats': push(const ViewingStatsPage());
      case 'nsfw_vault':
        if (!(ref.read(activeFamilyProfileProvider).asData?.value.isKids ?? false)) {
          push(const NsfwVaultPage());
        }
      case 'rescan_all': unawaited(_rescanAllSources());
      case 'scrape': unawaited(_runBatchEnrich());
      case 'pending': showEnrichReviewSheet(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final basePrefs = ref.watch(libraryPreferencesProvider);
    final prefsNotifier = ref.read(libraryPreferencesProvider.notifier);
    final refreshTick = ref.watch(libraryRefreshTickProvider);
    final customLibraries =
        ref.watch(customLibrariesProvider).asData?.value ??
        const <FiraCustomLibrary>[];
    final activeCustomId = ref.watch(activeCustomLibraryIdProvider);
    final activeCustomLibrary = activeCustomId == null
        ? null
        : customLibraries.where((l) => l.id == activeCustomId).firstOrNull;
    _syncActiveCustomLibraryState(activeCustomLibrary);

    final prefs =
        (activeCustomLibrary != null && _customLibraryViewModeOverride != null)
        ? basePrefs.copyWith(viewMode: _customLibraryViewModeOverride)
        : basePrefs;
    final signature = _querySignature(prefs, activeCustomLibrary?.id);
    _resetPaginationIfNeeded(signature, refreshTick);

    final filter = _buildFilter(
      prefs,
      limit: kLibraryPageSize,
      offset: 0,
    );
    final itemsAsync = activeCustomLibrary != null
        ? ref.watch(
            customLibraryItemsProvider(
              CustomLibraryItemsRequest(
                libraryId: activeCustomLibrary.id,
                filter: filter,
              ),
            ),
          )
        : ref.watch(filteredLibraryMediaProvider(filter));
    final genres = activeCustomLibrary != null
        ? (ref
                  .watch(customLibraryGenresProvider(activeCustomLibrary.id))
                  .asData
                  ?.value ??
              const <FiraGenreCount>[])
        : (ref.watch(libraryGenresProvider).asData?.value ??
              const <FiraGenreCount>[]);
    final pendingCount = ref.watch(enrichCandidatesProvider).value?.length ?? 0;
    final activeProfile = ref.watch(activeFamilyProfileProvider).asData?.value;
    final isKidsProfile = activeProfile?.isKids ?? false;
    final nsfwEnabled = !isKidsProfile &&
        (ref.watch(nsfwPluginConfigProvider).asData?.value.enabled ?? false);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final density = ref.watch(libraryGridDensityProvider);
    final adaptiveMaxExtent = resolveAdaptiveLibraryGridExtent(adaptive, density);
    final backdropMaxExtent = resolveAdaptiveBackdropGridExtent(adaptive, density);
    final smartCollections = ref.watch(librarySmartCollectionsProvider);
    final unmatchedIds = _facets.matchStatus == LibraryMatchStatusFilter.all
        ? null
        : ref.watch(libraryUnmatchedItemIdsProvider).asData?.value;
    final hasFilters = _hasActiveFilters(prefs);
    final filterTransitionKey = ValueKey(
      '${signature}_${_facets.signature()}_${density.settingValue}_${prefs.viewMode.settingValue}',
    );
    final bottomClearance = adaptive.shellBottomClearanceFor(context);
    final isTv = context.uiProfile.isTv;
    final loadedPage0 = itemsAsync.asData?.value ?? const <FiraMediaItem>[];
    final combinedForHeader = _extraItems.isEmpty
        ? loadedPage0
        : <FiraMediaItem>[...loadedPage0, ..._extraItems];
    final orderedForHeader = _facets.applyToItems(
      combinedForHeader,
      knownUnmatchedIds: unmatchedIds,
      audioSpecsByItemId: _audioSpecsCache,
    );
    _latestVisibleItems = orderedForHeader;
    final activeTvSpotlightItem = isTv && orderedForHeader.isNotEmpty
        ? (orderedForHeader
                .where((m) => m.id == _focusedTvItem?.id)
                .firstOrNull ??
            _focusedTvItem ??
            orderedForHeader.first)
        : null;

    SliverToBoxAdapter sliverPad(Widget child, {double top = 0, double bottom = FiraSpacing.xs + 2}) =>
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, top, gutter, bottom),
            child: child,
          ),
        );

    final headerSlivers = <Widget>[
      sliverPad(
        LibraryTopHeader(
          title: activeCustomLibrary?.name ?? l10n.navLibrary,
          l10n: l10n,
          selectedKind: prefs.kind,
          pendingCount: pendingCount,
          onSelectKind: (k) => unawaited(prefsNotifier.setKind(k)),
          onOpenPending: () => _handleToolAction('pending', activeCustomLibrary),
          overflowMenu: LibraryToolsOverflowMenu(
            l10n: l10n,
            pendingCount: pendingCount,
            showNsfwVault: nsfwEnabled,
            canShuffle: orderedForHeader.any((m) => m.id > 0),
            busy: _enriching || _rescanningAll || _rescanningCustom || _shuffling,
            shuffling: _shuffling,
            rescanningAll: _rescanningAll,
            enriching: _enriching,
            activeCustomLibrary: activeCustomLibrary,
            rescanningCustom: _rescanningCustom,
            onSelected: (v) => _handleToolAction(v, activeCustomLibrary),
          ),
        ),
        top: isTv && activeTvSpotlightItem != null ? FiraSpacing.sm : FiraSpacing.xl,
        bottom: FiraSpacing.md,
      ),
      if (customLibraries.isNotEmpty || activeCustomLibrary != null)
        sliverPad(
          CustomLibrarySwitcherBar(
            libraries: customLibraries,
            activeLibrary: activeCustomLibrary,
            allLabel: l10n.libraryAll,
            rescanning: _rescanningCustom,
            onSelectLibrary: (id) => ref.read(activeCustomLibraryIdProvider.notifier).setActive(id),
            onCreateLibrary: () => unawaited(_openCreateCustomLibrary()),
            onRescanLibrary: (lib) => unawaited(_rescanCustomLibrary(lib)),
            onEditLibrary: (lib) => unawaited(_openEditCustomLibrary(lib)),
            onDeleteLibrary: (lib) => unawaited(_deleteCustomLibrary(lib)),
          ),
        ),
      sliverPad(
        LibraryFilterBar(
          prefs: prefs,
          genres: genres,
          selectedGenre: _selectedGenre,
          yearRange: _yearRange,
          density: density,
          hasFilters: hasFilters,
          facets: _facets,
          onToggleUhd: (v) {
            setState(() => _activeSmartCollectionId = null);
            unawaited(prefsNotifier.setQuickFilters(uhdOnly: v));
          },
          onToggleHdr: (v) {
            setState(() => _activeSmartCollectionId = null);
            unawaited(prefsNotifier.setQuickFilters(hdrOnly: v));
          },
          onToggleHideWatched: (v) {
            setState(() => _activeSmartCollectionId = null);
            unawaited(prefsNotifier.setQuickFilters(hideWatched: v));
          },
          onToggleFavorites: (v) {
            setState(() => _activeSmartCollectionId = null);
            unawaited(prefsNotifier.setQuickFilters(favoritesOnly: v));
          },
          onSelectGenre: (g) => setState(() {
            _selectedGenre = g;
            _activeSmartCollectionId = null;
          }),
          onSelectYearRange: (y) => setState(() {
            _yearRange = y;
            _activeSmartCollectionId = null;
          }),
          onUpdateFacets: (next) => setState(() {
            _facets = next;
            _activeSmartCollectionId = null;
          }),
          onSaveAsSmartCollection: () => unawaited(
            _openSmartCollectionBuilder(genres: genres, seedFromCurrent: true),
          ),
          onClearFilters: _clearFilters,
          onSelectSortField: (s) => unawaited(prefsNotifier.setSortField(s)),
          onToggleSortDirection: () => unawaited(prefsNotifier.toggleSortDirection()),
          onSelectViewMode: (mode) {
            if (activeCustomLibrary != null) {
              setState(() => _customLibraryViewModeOverride = mode);
            } else {
              unawaited(prefsNotifier.setViewMode(mode));
            }
          },
          onSelectDensity: (next) => ref.read(libraryGridDensityProvider.notifier).set(next),
        ),
      ),
      sliverPad(
        LibrarySmartCollectionsStrip(
          rules: smartCollections,
          activeRuleId: _activeSmartCollectionId,
          onApplyRule: _applySmartCollection,
          onCreateRule: () => unawaited(
            _openSmartCollectionBuilder(genres: genres, seedFromCurrent: hasFilters),
          ),
          onEditRule: (rule) => unawaited(
            _openSmartCollectionBuilder(genres: genres, existing: rule),
          ),
        ),
      ),
      if (!_facets.isEmpty ||
          _selectedGenre != null ||
          _yearRange != LibraryYearRange.all ||
          prefs.hdrOnly)
        sliverPad(
          LibraryActiveFacetChipsStrip(
            facets: _facets,
            selectedGenre: _selectedGenre,
            yearRange: _yearRange,
            hdrOnly: prefs.hdrOnly,
            onUpdateFacets: (next) => setState(() {
              _facets = next;
              _activeSmartCollectionId = null;
            }),
            onClearGenre: () => setState(() {
              _selectedGenre = null;
              _activeSmartCollectionId = null;
            }),
            onClearYear: () => setState(() {
              _yearRange = LibraryYearRange.all;
              _activeSmartCollectionId = null;
            }),
            onClearHdrOnly: () {
              setState(() => _activeSmartCollectionId = null);
              unawaited(prefsNotifier.setQuickFilters(hdrOnly: false));
            },
            onResetAll: _clearFilters,
          ),
        ),
    ];

    Widget wrapWithHeaderSlivers(Widget child, {required Key key, bool hasScrollBody = false}) =>
        CustomScrollView(
          key: key,
          slivers: [...headerSlivers, SliverFillRemaining(hasScrollBody: hasScrollBody, child: child)],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isTv && activeTvSpotlightItem != null)
          TvSpotlightHeader(item: activeTvSpotlightItem),
        Expanded(
          child: itemsAsync.when(
            loading: () => wrapWithHeaderSlivers(
              LibraryLoadingSkeleton(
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
              key: const Key('library_loading_scroll_view'),
              hasScrollBody: true,
            ),
            error: (err, _) => wrapWithHeaderSlivers(
              FiraEmptyState(
                pose: FiraMascotPose.shocked,
                title: l10n.navLibrary,
                body: err.toString(),
              ),
              key: const Key('library_error_scroll_view'),
            ),
            data: (page0) {
              final combined = _extraItems.isEmpty
                  ? page0
                  : <FiraMediaItem>[...page0, ..._extraItems];
              _scheduleAudioSpecProbing(combined);
              final items = _facets.applyToItems(
                combined,
                knownUnmatchedIds: unmatchedIds,
                audioSpecsByItemId: _audioSpecsCache,
              );
              final canLoadMore =
                  !_exhausted && page0.length >= kLibraryPageSize;
              final waitingForAudioProbes =
                  _facets.audioSpecs.isNotEmpty &&
                  combined.any(
                    (m) => m.id > 0 && !_audioSpecsCache.containsKey(m.id),
                  );
              final shouldAutoFetchNextPage =
                  items.isEmpty &&
                  canLoadMore &&
                  !waitingForAudioProbes &&
                  !_loadMoreFailed;
              if (shouldAutoFetchNextPage && !_loadingMore) {
                final gen = _pageRequestGen;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && gen == _pageRequestGen && !_loadingMore && !_exhausted && !_loadMoreFailed) {
                    unawaited(_loadNextPage());
                  }
                });
              }

              Widget content;
              if (prefs.viewMode == LibraryViewMode.folder) {
                content = NestedScrollView(
                  key: ValueKey('lib_folder_${filterTransitionKey}_${items.length}'),
                  headerSliverBuilder: (_, _) => headerSlivers,
                  body: LibraryFolderView(
                    items: items,
                    gutter: gutter,
                    bottomClearance: bottomClearance,
                    density: density,
                    adaptiveMaxExtent: adaptiveMaxExtent,
                    onOpenItem: _openDetail,
                    onSecondaryTapItem: (item, pos) =>
                        handleMediaCardSecondaryTap(
                          context: context,
                          ref: ref,
                          item: item,
                          globalPosition: pos,
                        ),
                    onLongPressItem: (item) => handleMediaCardLongPress(
                      context: context,
                      ref: ref,
                      item: item,
                    ),
                  ),
                );
              } else if (items.isEmpty) {
                if (shouldAutoFetchNextPage || _loadingMore || waitingForAudioProbes) {
                  content = wrapWithHeaderSlivers(
                    Center(
                      key: const Key('library_filter_loading_more'),
                      child: Padding(
                        padding: EdgeInsets.only(bottom: bottomClearance),
                        child: const CircularProgressIndicator(),
                      ),
                    ),
                    key: const ValueKey('lib_loading_more_scroll'),
                  );
                } else if (hasFilters) {
                  content = wrapWithHeaderSlivers(
                    FiraEmptyState(
                      pose: FiraMascotPose.thinking,
                      title: l10n.libraryNoFilteredTitle,
                      body: l10n.libraryNoFilteredBody,
                      primaryAction: FilledButton.icon(
                        key: const Key('library_clear_filters_btn'),
                        onPressed: _clearFilters,
                        icon: const Icon(Icons.filter_alt_off_rounded),
                        label: Text(l10n.libraryClearFilters),
                      ),
                    ),
                    key: ValueKey('lib_empty_filtered_$filterTransitionKey'),
                  );
                } else if (activeCustomLibrary != null) {
                  content = wrapWithHeaderSlivers(
                    CustomLibraryEmptyState(
                      library: activeCustomLibrary,
                      rescanning: _rescanningCustom,
                      onRescan: () =>
                          unawaited(_rescanCustomLibrary(activeCustomLibrary)),
                      onEdit: () =>
                          unawaited(_openEditCustomLibrary(activeCustomLibrary)),
                    ),
                    key: ValueKey('lib_empty_custom_${activeCustomLibrary.id}'),
                  );
                } else {
                  content = wrapWithHeaderSlivers(
                    FiraEmptyState(
                      pose: FiraMascotPose.sad,
                      title: l10n.sourcesEmpty,
                      primaryAction: FilledButton.icon(
                        onPressed: widget.onOpenSources,
                        icon: const Icon(Icons.add_rounded),
                        label: Text(l10n.actionAddSource),
                      ),
                    ),
                    key: ValueKey('lib_empty_$filterTransitionKey'),
                  );
                }
              } else {
                content = LibraryMediaScrollView(
                  key: ValueKey('lib_content_${filterTransitionKey}_${items.length}'),
                  scrollController: _scrollController,
                  headerSlivers: headerSlivers,
                  items: items,
                  prefs: prefs,
                  density: density,
                  gutter: gutter,
                  bottomClearance: bottomClearance,
                  adaptiveMaxExtent: adaptiveMaxExtent,
                  backdropMaxExtent: backdropMaxExtent,
                  canLoadMore: canLoadMore,
                  loadingMore: _loadingMore,
                  onViewportMeasured: (w, g) {
                    _lastViewportWidth = w;
                    _lastGutter = g;
                  },
                  onHeaderExtentMeasured: (e) => _lastHeaderExtent = e,
                  onOpenItem: _openDetail,
                  onFocusedTvItem: _setTvFocusedItem,
                  onSecondaryTapItem: (item, pos) =>
                      handleMediaCardSecondaryTap(
                        context: context,
                        ref: ref,
                        item: item,
                        globalPosition: pos,
                      ),
                  onLongPressItem: (item) => handleMediaCardLongPress(
                    context: context,
                    ref: ref,
                    item: item,
                  ),
                  onLoadMore: () => unawaited(_loadNextPage()),
                  onSelectLetter: (letter) => _jumpToLetter(
                    letter,
                    items,
                    prefs,
                    density,
                    prefs.viewMode == LibraryViewMode.backdrop
                        ? backdropMaxExtent
                        : adaptiveMaxExtent,
                  ),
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
