// Kazumi-style Online NSFW hub panel hosted inside the unlocked NSFW space.
//
// Features:
// - Search bar + streaming multi-source live search results (hits-first ordering,
//   source filter chips, collapsed empty/blocked sources with retry/edit/browser)
// - Manage Rules sheet launcher (user-supplied Kazumi-compatible JSON/Base64/URL rules)
// - Isolated Favorites watchlist & Online Watch History tabs (never leaks into
//   Anime tab or standard library)
// - Discreet thumbnail blur toggle respected across all online result/watchlist/history cards

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../anime/kazumi_rule_preview_card.dart';
import 'nsfw_online_detail_page.dart';
import 'nsfw_online_store.dart';
import 'nsfw_rules_sheet.dart';
import 'nsfw_search_history_bar.dart';
import 'nsfw_vault_widgets.dart';

enum _NsfwOnlineSubTab { favorites, history }

class NsfwOnlinePanel extends ConsumerStatefulWidget {
  const NsfwOnlinePanel({
    super.key,
    required this.blurThumbnails,
    required this.gutter,
    this.bottomPadding = FiraSpacing.xxl,
  });

  final bool blurThumbnails;
  final double gutter;
  final double bottomPadding;

  @override
  ConsumerState<NsfwOnlinePanel> createState() => _NsfwOnlinePanelState();
}

class _NsfwOnlinePanelState extends ConsumerState<NsfwOnlinePanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  StreamSubscription<KazumiRuleSearchGroup>? _searchSub;

  bool _searching = false;
  int _searchGeneration = 0;
  int _totalSearchSources = 0;
  String _lastQuery = '';
  String? _selectedSourceFilter;
  bool _showUnavailable = false;
  final Map<String, KazumiRuleSearchGroup> _groupsByName = {};

  _NsfwOnlineSubTab _subTab = _NsfwOnlineSubTab.favorites;

  List<KazumiRuleSearchGroup> get _groups =>
      _groupsByName.values.toList(growable: false);

  @override
  void dispose() {
    unawaited(_searchSub?.cancel());
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String rawQuery) async {
    final gen = ++_searchGeneration;
    final prevSub = _searchSub;
    _searchSub = null;
    if (prevSub != null) unawaited(prevSub.cancel());

    final q = rawQuery.trim();
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _lastQuery = '';
        _totalSearchSources = 0;
        _selectedSourceFilter = null;
        _groupsByName.clear();
      });
      return;
    }

    final rules = ref.read(nsfwOnlineRulesProvider);
    final enabled = rules.where((r) => r.enabled).toList(growable: false);
    if (enabled.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).nsfwOnlineEmptyRulesTitle,
            ),
          ),
        );
        unawaited(showNsfwRulesSheet(context));
      }
      return;
    }

    _searchCtrl.text = q;
    unawaited(
      ref.read(nsfwOnlineSearchHistoryProvider.notifier).recordQuery(q),
    );
    setState(() {
      _searching = true;
      _lastQuery = q;
      _totalSearchSources = enabled.length;
      _selectedSourceFilter = null;
      _showUnavailable = false;
      _groupsByName.clear();
    });

    final engine = ref.read(nsfwOnlineEngineProvider);
    _searchSub = engine
        .searchAllEnabledStream(enabled, q)
        .listen(
          (group) {
            if (!mounted || gen != _searchGeneration) return;
            setState(() {
              _groupsByName[group.rule.name] = group;
            });
          },
          onDone: () {
            if (mounted && gen == _searchGeneration) {
              setState(() => _searching = false);
            }
          },
          onError: (_) {
            if (mounted && gen == _searchGeneration) {
              setState(() => _searching = false);
            }
          },
        );
  }

  Future<void> _retrySingleRule(
    KazumiRuleModel rule, {
    String? overrideKeyword,
  }) async {
    final kw = (overrideKeyword ?? _lastQuery).trim();
    if (kw.isEmpty) return;
    final gen = _searchGeneration;
    final sw = Stopwatch()..start();
    try {
      final items = await ref
          .read(nsfwOnlineEngineProvider)
          .search(rule, kw)
          .timeout(const Duration(seconds: 15));
      sw.stop();
      if (!mounted || gen != _searchGeneration) return;
      setState(() {
        _groupsByName[rule.name] = KazumiRuleSearchGroup(
          rule: rule,
          items: items,
          latencyMs: sw.elapsedMilliseconds,
        );
      });
    } catch (e) {
      sw.stop();
      if (!mounted || gen != _searchGeneration) return;
      setState(() {
        _groupsByName[rule.name] = KazumiRuleSearchGroup(
          rule: rule,
          error: '$e',
          latencyMs: sw.elapsedMilliseconds,
        );
      });
    }
  }

  Future<void> _editRuleKeyword(KazumiRuleModel rule) async {
    final l10n = AppLocalizations.of(context);
    final ctrl = TextEditingController(text: _lastQuery);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${l10n.nsfwOnlineEditKeyword} · ${rule.name}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.serverCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(l10n.onlineSubSearchBtn),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next != null && next.isNotEmpty && mounted) {
      await _retrySingleRule(rule, overrideKeyword: next);
    }
  }

  void _openDetail(
    KazumiRuleModel rule,
    KazumiSearchItem item, {
    int initialRoad = 0,
  }) {
    final alts = <(KazumiRuleModel, KazumiSearchItem)>[
      for (final g in _groups)
        for (final cand in g.items)
          if (cand.title.toLowerCase() == item.title.toLowerCase())
            (g.rule, cand),
    ];
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NsfwOnlineDetailPage(
          rule: rule,
          item: item,
          alternatives: alts,
          initialRoadIndex: initialRoad,
          initialBlurThumbnails: widget.blurThumbnails,
        ),
      ),
    );
  }

  void _openFromWatchRecord(KazumiWatchRecord rec) {
    final rules = ref.read(nsfwOnlineRulesProvider);
    final matchedRule =
        rules.where((r) => r.name == rec.ruleName).firstOrNull;
    if (matchedRule == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context).nsfwOnlineEmptyRulesTitle),
        ),
      );
      return;
    }
    _openDetail(
      matchedRule,
      KazumiSearchItem(
        ruleName: rec.ruleName,
        title: rec.title,
        detailUrl: rec.detailUrl,
        coverUrl: rec.coverUrl,
      ),
      initialRoad: rec.lastRoadIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rules = ref.watch(nsfwOnlineRulesProvider);
    final enabledCount = rules.where((r) => r.enabled).length;
    final history = ref.watch(nsfwOnlineHistoryProvider);
    final searchHistory = ref.watch(nsfwOnlineSearchHistoryProvider);

    return Column(
      key: const Key('nsfw_online_panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Search bar + Manage Rules CTA (responsive for compact <= 560dp screens)
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            0,
            widget.gutter,
            FiraSpacing.sm,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final searchField = TextField(
                key: const Key('nsfw_online_search_input'),
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                onChanged: (_) => setState(() {}),
                onSubmitted: (q) => unawaited(_runSearch(q)),
                decoration: InputDecoration(
                  hintText: l10n.nsfwOnlineSearchHint,
                  prefixIcon: const Icon(Icons.search_rounded, size: 19),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          key: const Key('nsfw_online_search_clear_btn'),
                          tooltip: l10n.commonClear,
                          onPressed: () {
                            _searchCtrl.clear();
                            unawaited(_runSearch(''));
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      : null,
                  isDense: true,
                ),
              );
              final searchBtn = FilledButton(
                key: const Key('nsfw_online_search_btn'),
                onPressed: () => unawaited(_runSearch(_searchCtrl.text)),
                child: Text(l10n.onlineSubSearchBtn),
              );
              final manageRulesBtn = FilledButton.tonalIcon(
                key: const Key('nsfw_online_manage_rules_btn'),
                onPressed: () => unawaited(showNsfwRulesSheet(context)),
                icon: const Icon(Icons.rule_folder_rounded, size: 18),
                label: Text('${l10n.nsfwOnlineManageRules} ($enabledCount)'),
              );

              if (constraints.maxWidth < 560) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: searchField),
                        const SizedBox(width: FiraSpacing.sm),
                        searchBtn,
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: manageRulesBtn,
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: FiraSpacing.sm),
                  searchBtn,
                  const SizedBox(width: FiraSpacing.xs),
                  manageRulesBtn,
                ],
              );
            },
          ),
        ),

        NsfwSearchHistoryBar(
          keywords: searchHistory,
          gutter: widget.gutter,
          onSelect: (kw) => unawaited(_runSearch(kw)),
          onRemove: (kw) => unawaited(
            ref.read(nsfwOnlineSearchHistoryProvider.notifier).removeQuery(kw),
          ),
          onClearAll: () => unawaited(
            ref.read(nsfwOnlineSearchHistoryProvider.notifier).clearAll(),
          ),
        ),

        Expanded(
          child: _lastQuery.isNotEmpty
              ? _buildSearchResultsArea(context, l10n)
              : _buildPersonalHubArea(context, l10n, rules, history),
        ),
      ],
    );
  }

  Widget _buildSearchResultsArea(BuildContext context, AppLocalizations l10n) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final groups = _groups;
    final hitGroups = groups
        .where((g) => g.items.isNotEmpty)
        .toList(growable: false);
    final emptyOrErrorGroups = groups
        .where((g) => g.items.isEmpty)
        .toList(growable: false);
    final totalHits = hitGroups.fold<int>(0, (sum, g) => sum + g.items.length);
    final stillLoading = _searching && groups.length < _totalSearchSources;

    final visibleHits = _selectedSourceFilter == null
        ? hitGroups
        : hitGroups
              .where((g) => g.rule.name == _selectedSourceFilter)
              .toList(growable: false);

    return ListView(
      key: const Key('nsfw_online_search_results'),
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        FiraSpacing.xs,
        widget.gutter,
        widget.bottomPadding,
      ),
      children: [
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${l10n.animeSearchResults} ($totalHits)',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (stillLoading)
              TechBadge(
                label: l10n.nsfwOnlineSearchingSources(
                  groups.length,
                  _totalSearchSources,
                ),
                tone: TechBadgeTone.gold,
              )
            else
              TechBadge(
                label: l10n.nsfwOnlineSourcesMatched(
                  hitGroups.length,
                  _totalSearchSources,
                ),
                tone: TechBadgeTone.cyan,
              ),
          ],
        ),
        if (stillLoading) ...[
          const SizedBox(height: FiraSpacing.xs),
          const LinearProgressIndicator(minHeight: 2),
        ],
        if (hitGroups.length > 1) ...[
          const SizedBox(height: FiraSpacing.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text('${l10n.workbenchFilterAll} ($totalHits)'),
                  selected: _selectedSourceFilter == null,
                  onSelected: (_) =>
                      setState(() => _selectedSourceFilter = null),
                ),
                for (final g in hitGroups) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  ChoiceChip(
                    label: Text('${g.rule.name} (${g.items.length})'),
                    selected: _selectedSourceFilter == g.rule.name,
                    onSelected: (_) =>
                        setState(() => _selectedSourceFilter = g.rule.name),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
        if (visibleHits.isEmpty && !stillLoading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: FiraSpacing.lg),
            child: Text(
              l10n.cmdPaletteEmpty,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final g in visibleHits) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TechBadge(label: g.rule.name, tone: TechBadgeTone.cyan),
                      KazumiLatencyHitPill(
                        key: Key('nsfw_latency_badge_${g.rule.name}'),
                        latencyMs: g.latencyMs,
                        hitCount: g.items.length,
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Wrap(
                    spacing: FiraSpacing.md,
                    runSpacing: FiraSpacing.md,
                    children: [
                      for (var i = 0; i < g.items.length; i++)
                        _NsfwOnlineResultCard(
                          key: Key('nsfw_online_result_${g.rule.name}_$i'),
                          rule: g.rule,
                          item: g.items[i],
                          blurThumbnails: widget.blurThumbnails,
                          onTap: () => _openDetail(g.rule, g.items[i]),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],

        if (emptyOrErrorGroups.isNotEmpty)
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: () =>
                      setState(() => _showUnavailable = !_showUnavailable),
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.xs,
                      vertical: FiraSpacing.xs,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Expanded(
                          child: Text(
                            l10n.nsfwOnlineUnavailableSources(
                              emptyOrErrorGroups.length,
                            ),
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Icon(
                          _showUnavailable
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 18,
                          color: colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showUnavailable) ...[
                  const Divider(height: FiraSpacing.sm),
                  for (final g in emptyOrErrorGroups)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: FiraSpacing.xs,
                      ),
                      child: Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            g.rule.name,
                            style: textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          KazumiLatencyHitPill(
                            key: Key('nsfw_latency_badge_${g.rule.name}'),
                            latencyMs: g.latencyMs,
                            hitCount: g.items.length,
                            hasError: g.error != null,
                          ),
                          if (g.error != null)
                            FiraMetaTag(
                              label: formatKazumiFailureLabel(
                                classifyKazumiFailure(g.error),
                                isZh: Localizations.localeOf(
                                  context,
                                ).languageCode.startsWith('zh'),
                              ),
                              tone: FiraMetaTagTone.danger,
                            ),
                          TextButton(
                            onPressed: () => unawaited(_retrySingleRule(g.rule)),
                            child: Text(l10n.nsfwOnlineRetrySource),
                          ),
                          TextButton(
                            onPressed: () =>
                                unawaited(_editRuleKeyword(g.rule)),
                            child: Text(l10n.nsfwOnlineEditKeyword),
                          ),
                          TextButton(
                            onPressed: () {
                              final target = g.rule.isApiSearch
                                  ? g.rule.baseURL
                                  : g.rule.searchURL.replaceAll(
                                      '@keyword',
                                      Uri.encodeComponent(_lastQuery),
                                    );
                              unawaited(openExternalUrl(target));
                            },
                            child: Text(l10n.nsfwOnlineOpenBrowser),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildPersonalHubArea(
    BuildContext context,
    AppLocalizations l10n,
    List<KazumiRuleModel> rules,
    List<KazumiWatchRecord> history,
  ) {
    final favorites = history
        .where((r) => r.isFavorite)
        .toList(growable: false);
    final watched = history
        .where((r) => r.lastEpisodeName.isNotEmpty)
        .toList(growable: false);

    if (rules.isEmpty && history.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            widget.gutter,
            widget.gutter,
            widget.bottomPadding,
          ),
          child: FiraEmptyState(
            key: const Key('nsfw_online_empty_rules_view'),
            pose: FiraMascotPose.thinking,
            title: l10n.nsfwOnlineEmptyRulesTitle,
            body: l10n.nsfwOnlineEmptyRulesBody,
            primaryAction: FilledButton.icon(
              key: const Key('nsfw_online_import_rules_cta'),
              onPressed: () => unawaited(showNsfwRulesSheet(context)),
              icon: const Icon(Icons.rule_folder_rounded, size: 18),
              label: Text(l10n.nsfwOnlineManageRules),
            ),
          ),
        ),
      );
    }

    final activeList = _subTab == _NsfwOnlineSubTab.favorites
        ? favorites
        : watched;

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
          child: Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  ChoiceChip(
                    key: const Key('nsfw_online_subtab_favorites'),
                    label: Text(
                      '${l10n.nsfwOnlineTabFavorites} (${favorites.length})',
                    ),
                    selected: _subTab == _NsfwOnlineSubTab.favorites,
                    onSelected: (_) =>
                        setState(() => _subTab = _NsfwOnlineSubTab.favorites),
                  ),
                  ChoiceChip(
                    key: const Key('nsfw_online_subtab_history'),
                    label: Text(
                      '${l10n.nsfwOnlineTabHistory} (${watched.length})',
                    ),
                    selected: _subTab == _NsfwOnlineSubTab.history,
                    onSelected: (_) =>
                        setState(() => _subTab = _NsfwOnlineSubTab.history),
                  ),
                ],
              ),
              if (_subTab == _NsfwOnlineSubTab.history && watched.isNotEmpty)
                TextButton.icon(
                  key: const Key('nsfw_online_clear_history_btn'),
                  onPressed: () async {
                    await ref
                        .read(nsfwOnlineHistoryProvider.notifier)
                        .clearHistory();
                    await ref
                        .read(nsfwOnlineSearchHistoryProvider.notifier)
                        .clearAll();
                    if (!context.mounted) return;
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(content: Text(l10n.nsfwOnlineHistoryCleared)),
                    );
                  },
                  icon: const Icon(Icons.delete_sweep_outlined, size: 17),
                  label: Text(l10n.nsfwOnlineClearHistory),
                ),
            ],
          ),
        ),
        Expanded(
          child: activeList.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      widget.gutter,
                      widget.gutter,
                      widget.gutter,
                      widget.bottomPadding,
                    ),
                    child: FiraEmptyState(
                      pose: FiraMascotPose.sleeping,
                      title: _subTab == _NsfwOnlineSubTab.favorites
                          ? l10n.nsfwOnlineEmptyFavoritesTitle
                          : l10n.nsfwOnlineEmptyHistoryTitle,
                      body: _subTab == _NsfwOnlineSubTab.favorites
                          ? l10n.nsfwOnlineEmptyFavoritesBody
                          : l10n.nsfwOnlineEmptyHistoryBody,
                    ),
                  ),
                )
              : ListView.separated(
                  key: Key(
                    _subTab == _NsfwOnlineSubTab.favorites
                        ? 'nsfw_online_favorites_list'
                        : 'nsfw_online_history_list',
                  ),
                  padding: EdgeInsets.fromLTRB(
                    widget.gutter,
                    FiraSpacing.xs,
                    widget.gutter,
                    widget.bottomPadding,
                  ),
                  itemCount: activeList.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: FiraSpacing.sm),
                  itemBuilder: (context, idx) {
                    final rec = activeList[idx];
                    return _NsfwWatchRecordTile(
                      key: Key('nsfw_online_record_$idx'),
                      record: rec,
                      blurThumbnails: widget.blurThumbnails,
                      onTap: () => _openFromWatchRecord(rec),
                      onToggleFavorite: () => ref
                          .read(nsfwOnlineHistoryProvider.notifier)
                          .toggleFavorite(
                            ruleName: rec.ruleName,
                            title: rec.title,
                            detailUrl: rec.detailUrl,
                            coverUrl: rec.coverUrl,
                          ),
                      onRemove: () => ref
                          .read(nsfwOnlineHistoryProvider.notifier)
                          .removeRecord(rec.key),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _NsfwOnlineResultCard extends StatelessWidget {
  const _NsfwOnlineResultCard({
    super.key,
    required this.rule,
    required this.item,
    required this.blurThumbnails,
    required this.onTap,
  });

  final KazumiRuleModel rule;
  final KazumiSearchItem item;
  final bool blurThumbnails;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      width: 280,
      child: FiraSurfaceCard(
        padding: const EdgeInsets.all(FiraSpacing.sm),
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NsfwDiscreetPosterThumb(
              url: item.coverUrl,
              width: 72,
              height: 104,
              blurThumbnail: blurThumbnails,
              blurLayerKey: Key(
                'nsfw_online_card_blur_${rule.name}_${item.detailUrl.hashCode}',
              ),
              fallbackLabel: item.title,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  FiraMetaTag(label: rule.name),
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    item.detailUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NsfwWatchRecordTile extends StatelessWidget {
  const _NsfwWatchRecordTile({
    super.key,
    required this.record,
    required this.blurThumbnails,
    required this.onTap,
    required this.onToggleFavorite,
    required this.onRemove,
  });

  final KazumiWatchRecord record;
  final bool blurThumbnails;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.sm),
      onTap: onTap,
      child: Row(
        children: [
          NsfwDiscreetPosterThumb(
            url: record.coverUrl,
            width: 56,
            height: 80,
            blurThumbnail: blurThumbnails,
            fallbackLabel: record.title,
          ),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xxs,
                  children: [
                    FiraMetaTag(label: record.ruleName),
                    if (record.lastEpisodeName.isNotEmpty)
                      FiraMetaTag(
                        label: record.lastEpisodeName,
                        tone: FiraMetaTagTone.success,
                      ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onToggleFavorite,
            icon: Icon(
              record.isFavorite
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              color: record.isFavorite
                  ? colors.accent
                  : colors.onSurfaceVariant,
              size: 20,
            ),
          ),
          IconButton(
            onPressed: onRemove,
            icon: Icon(
              Icons.close_rounded,
              color: colors.onSurfaceVariant,
              size: 18,
            ),
          ),
        ],
      ),
    );
  }
}
