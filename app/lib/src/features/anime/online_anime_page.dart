// 在线追番主舞台（2026 极简影院风，零本地片源可用）：
// - 首次进入（无规则且未提示过时）弹出第三方社区源免责声明与 opt-in 开关（默认关闭）
// - 顶部多源 Kazumi 规则并发搜索栏 + 规则管理与社区源同步入口
// - 无重边框 3 标签发现舞台：每日放送 (Airing Schedule) / 热门排行 (Trending + 标签筛选) / 我的追番 (Watchlist + 状态筛选)
// - 搜索结果 2:3 番剧封面卡片（结合 HTML 封面 + Bangumi 评分/简介/日期富化）

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import 'bangumi_anime_enricher.dart';
import 'community_sources_consent.dart';
import 'kazumi_rule_service.dart';
import 'kazumi_rules_sheet.dart';
import 'online_anime_cards.dart';
import 'online_anime_detail_page.dart';

enum _AnimeDiscoveryTab { schedule, trending, watchlist, history }

class OnlineAnimePage extends ConsumerStatefulWidget {
  const OnlineAnimePage({super.key, this.autoPromptCommunitySources});

  /// Optional test override controlling first-run community consent auto-prompt.
  final bool? autoPromptCommunitySources;

  @override
  ConsumerState<OnlineAnimePage> createState() => _OnlineAnimePageState();
}

class _OnlineAnimePageState extends ConsumerState<OnlineAnimePage> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _searching = false;
  bool _promptScheduled = false;
  bool _staleResyncTriggered = false;
  int _searchGeneration = 0;
  String _lastQuery = '';
  List<KazumiRuleSearchGroup> _groups = const [];
  int _selectedWeekday = DateTime.now().weekday.clamp(1, 7);
  _AnimeDiscoveryTab _activeTab = _AnimeDiscoveryTab.schedule;
  String? _selectedTrendingTag;
  KazumiWatchStatus? _selectedWatchStatus;
  int? _hintSubjectId;
  String? _hintTitle;
  String? _hintCoverUrl;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _maybeScheduleFirstRunConsent(
    CommunitySourcesState community,
    List<KazumiRuleModel> rules,
    bool isAppStore,
  ) {
    if (_promptScheduled || isAppStore) return;
    final allowAuto =
        widget.autoPromptCommunitySources ??
        !ref.read(kazumiStoreProvider).memoryOnly;
    if (!allowAuto) return;
    if (!community.hydrated ||
        community.hasPromptedFor(CommunitySourceDomain.anime) ||
        rules.isNotEmpty) {
      return;
    }
    _promptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        showCommunitySourcesConsentDialog(
          context,
          ref,
          domain: CommunitySourceDomain.anime,
        ),
      );
    });
  }

  void _maybeAutoRefreshStaleRules(
    CommunitySourcesState community,
    List<KazumiRuleModel> rules,
    bool isAppStore,
  ) {
    if (_staleResyncTriggered || isAppStore || community.syncing) return;
    if (!community.hydrated || !community.enabled) return;
    if (ref.read(kazumiStoreProvider).memoryOnly) return;
    final hasStale = rules.any((r) => r.isStaleLegacyRule);
    final missingV10Api =
        rules.isNotEmpty && !rules.any((r) => r.isApiSearch || r.isApiChapter);
    if (!hasStale && !missingV10Api) return;
    _staleResyncTriggered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref
            .read(communitySourcesProvider.notifier)
            .syncCommunityKazumiRules()
            .catchError((_) => 0),
      );
    });
  }

  Future<void> _runSearch(
    String rawQuery, {
    int? subjectId,
    String? coverUrl,
  }) async {
    final gen = ++_searchGeneration;
    final q = rawQuery.trim();
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _lastQuery = '';
        _groups = const [];
        _hintSubjectId = null;
        _hintTitle = null;
        _hintCoverUrl = null;
      });
      return;
    }
    final rules = ref.read(kazumiRulesProvider);
    final enabled = rules.where((r) => r.enabled).toList(growable: false);
    if (enabled.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).animeEmptyRulesTitle),
          ),
        );
        unawaited(showKazumiRulesSheet(context));
      }
      return;
    }

    _searchCtrl.text = q;
    setState(() {
      _searching = true;
      _lastQuery = q;
      _hintSubjectId = subjectId;
      _hintTitle = subjectId != null ? q : null;
      _hintCoverUrl = coverUrl;
    });
    try {
      final groups = await ref
          .read(kazumiEngineProvider)
          .searchAllEnabled(enabled, q);
      if (mounted && gen == _searchGeneration) {
        setState(() => _groups = groups);
      }
    } finally {
      if (mounted && gen == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  void _openDetail(
    KazumiRuleModel rule,
    KazumiSearchItem item, {
    int initialRoad = 0,
    int? bangumiSubjectId,
    String? initialCoverUrl,
  }) {
    final alts = <(KazumiRuleModel, KazumiSearchItem)>[
      for (final g in _groups)
        for (final candidate in g.items)
          if (candidate.title.toLowerCase() == item.title.toLowerCase())
            (g.rule, candidate),
    ];
    final hintTitle = _hintTitle;
    final hintMatches =
        hintTitle != null &&
        _hintSubjectId != null &&
        _hintSubjectId! > 0 &&
        (item.title.toLowerCase().contains(hintTitle.toLowerCase()) ||
            hintTitle.toLowerCase().contains(item.title.toLowerCase()));
    final resolvedSubjectId =
        bangumiSubjectId ?? (hintMatches ? _hintSubjectId : null);
    final resolvedCover =
        initialCoverUrl ??
        item.coverUrl ??
        (hintMatches ? _hintCoverUrl : null);

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnlineAnimeDetailPage(
          rule: rule,
          item: item,
          alternatives: alts,
          initialRoadIndex: initialRoad,
          bangumiSubjectId: resolvedSubjectId,
          initialCoverUrl: resolvedCover,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final rules = ref.watch(kazumiRulesProvider);
    final enabledCount = rules.where((r) => r.enabled).length;
    final history = ref.watch(kazumiHistoryProvider);
    final calendarAsync = ref.watch(bangumiCalendarProvider);
    final trendingAsync = _activeTab == _AnimeDiscoveryTab.trending
        ? ref.watch(bangumiTrendingProvider(_selectedTrendingTag))
        : const AsyncValue<List<BangumiSubjectDetail>>.data([]);
    final community = ref.watch(communitySourcesProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    _maybeScheduleFirstRunConsent(community, rules, isAppStore);
    _maybeAutoRefreshStaleRules(community, rules, isAppStore);

    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xl,
              gutter,
              FiraSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: FiraSpacing.md,
                  runSpacing: FiraSpacing.sm,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.animeHubTitle,
                          style: textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: FiraSpacing.xxs),
                        Text(
                          l10n.animeHubSubtitle,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        if (!isAppStore)
                          OutlinedButton.icon(
                            onPressed: community.syncing
                                ? null
                                : () => showCommunitySourcesConsentDialog(
                                    context,
                                    ref,
                                    domain: CommunitySourceDomain.anime,
                                  ),
                            icon: const Icon(Icons.public_rounded, size: 18),
                            label: Text(l10n.communitySourcesSyncNow),
                          ),
                        FilledButton.tonalIcon(
                          onPressed: () => showKazumiRulesSheet(context),
                          icon: const Icon(Icons.rule_folder_rounded, size: 18),
                          label: Text(
                            '${l10n.animeManageRules} ($enabledCount)',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (q) => _runSearch(q),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText: l10n.animeSearchHint,
                          suffixIcon: _searchCtrl.text.isNotEmpty
                              ? IconButton(
                                  onPressed: () {
                                    _searchGeneration++;
                                    _searchCtrl.clear();
                                    setState(() {
                                      _searching = false;
                                      _lastQuery = '';
                                      _groups = const [];
                                      _hintSubjectId = null;
                                      _hintTitle = null;
                                      _hintCoverUrl = null;
                                    });
                                  },
                                  icon: const Icon(Icons.clear_rounded),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton(
                      onPressed: _searching
                          ? null
                          : () => _runSearch(_searchCtrl.text),
                      child: Text(l10n.navSearch),
                    ),
                  ],
                ),
                if (_searching || community.syncing)
                  const Padding(
                    padding: EdgeInsets.only(top: FiraSpacing.sm),
                    child: LinearProgressIndicator(),
                  ),
              ],
            ),
          ),
        ),

        // 多源搜索结果（无重边框 2:3 海报 + Bangumi 评分/简介富化卡片）
        if (_lastQuery.isNotEmpty && !_searching)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                FiraSpacing.lg,
              ),
              child: _SearchGroupsSection(
                groups: _groups,
                onItemTap: (rule, item, bangumi) => _openDetail(
                  rule,
                  item,
                  bangumiSubjectId: bangumi?.id,
                  initialCoverUrl: item.coverUrl ?? bangumi?.coverUrl,
                ),
              ),
            ),
          ),

        // 空规则合规引导卡片
        if (rules.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: FiraEmptyState(
                pose: FiraMascotPose.happy,
                title: l10n.animeEmptyRulesTitle,
                body: l10n.animeEmptyRulesBody,
                mascotSize: 124,
                primaryAction: FilledButton.icon(
                  onPressed: () => showKazumiRulesSheet(context),
                  icon: const Icon(Icons.add_circle_outline_rounded),
                  label: Text(l10n.animeImportRulesCta),
                ),
                secondaryAction: !isAppStore
                    ? OutlinedButton.icon(
                        onPressed: () => showCommunitySourcesConsentDialog(
                          context,
                          ref,
                          domain: CommunitySourceDomain.anime,
                        ),
                        icon: const Icon(Icons.public_rounded),
                        label: Text(l10n.communitySourcesSyncNow),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => ref
                            .read(kazumiRulesProvider.notifier)
                            .addPublicDomainSample(),
                        icon: const Icon(Icons.public_rounded),
                        label: Text(l10n.animeTryPublicDomain),
                      ),
              ),
            ),
          ),

        // 2026 无边界 3 标签发现栏：每日放送 / 热门排行 / 我的追番
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.lg,
              gutter,
              FiraSpacing.md,
            ),
            child: _DiscoveryTabBar(
              active: _activeTab,
              watchlistCount: history.length,
              onSelect: (tab) => setState(() => _activeTab = tab),
            ),
          ),
        ),

        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.xs,
              gutter,
              FiraSpacing.xxxl,
            ),
            child: switch (_activeTab) {
              _AnimeDiscoveryTab.schedule => BangumiScheduleSection(
                calendarAsync: calendarAsync,
                selectedWeekday: _selectedWeekday,
                onSelectWeekday: (d) => setState(() => _selectedWeekday = d),
                onTapAnime: (item) => unawaited(
                  _runSearch(
                    item.title,
                    subjectId: item.id,
                    coverUrl: item.coverUrl,
                  ),
                ),
              ),
              _AnimeDiscoveryTab.trending => BangumiTrendingSection(
                trendingAsync: trendingAsync,
                selectedTag: _selectedTrendingTag,
                onSelectTag: (tag) =>
                    setState(() => _selectedTrendingTag = tag),
                onTapSubject: (subject) => unawaited(
                  _runSearch(
                    subject.title,
                    subjectId: subject.id,
                    coverUrl: subject.coverUrl,
                  ),
                ),
              ),
              _AnimeDiscoveryTab.watchlist => AnimeWatchlistSection(
                records: history,
                rules: rules,
                selectedStatus: _selectedWatchStatus,
                onSelectStatus: (st) =>
                    setState(() => _selectedWatchStatus = st),
                onChangeStatus: (rec, next) => unawaited(
                  ref
                      .read(kazumiHistoryProvider.notifier)
                      .setWatchStatus(
                        ruleName: rec.ruleName,
                        title: rec.title,
                        detailUrl: rec.detailUrl,
                        status: next,
                        coverUrl: rec.coverUrl,
                      ),
                ),
                onOpenRecord: (rule, rec) => _openDetail(
                  rule,
                  KazumiSearchItem(
                    ruleName: rec.ruleName,
                    title: rec.title,
                    detailUrl: rec.detailUrl,
                    coverUrl: rec.coverUrl,
                  ),
                  initialRoad: rec.lastRoadIndex,
                  initialCoverUrl: rec.coverUrl,
                ),
              ),
              _AnimeDiscoveryTab.history => AnimeHistorySection(
                records: history,
                rules: rules,
                onOpenRecord: (rule, rec) => _openDetail(
                  rule,
                  KazumiSearchItem(
                    ruleName: rec.ruleName,
                    title: rec.title,
                    detailUrl: rec.detailUrl,
                    coverUrl: rec.coverUrl,
                  ),
                  initialRoad: rec.lastRoadIndex,
                  initialCoverUrl: rec.coverUrl,
                ),
              ),
            },
          ),
        ),
      ],
    );
  }
}

class _DiscoveryTabBar extends StatelessWidget {
  const _DiscoveryTabBar({
    required this.active,
    required this.watchlistCount,
    required this.onSelect,
  });

  final _AnimeDiscoveryTab active;
  final int watchlistCount;
  final ValueChanged<_AnimeDiscoveryTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;

    final tabs = [
      (_AnimeDiscoveryTab.schedule, Icons.calendar_month_rounded, l10n.animeTabSchedule),
      (_AnimeDiscoveryTab.trending, Icons.local_fire_department_rounded, l10n.animeTabTrending),
      (
        _AnimeDiscoveryTab.watchlist,
        Icons.bookmark_border_rounded,
        watchlistCount > 0
            ? '${l10n.animeTabWatchlist} ($watchlistCount)'
            : l10n.animeTabWatchlist,
      ),
      (
        _AnimeDiscoveryTab.history,
        Icons.history_rounded,
        zh ? '观看历史' : 'History',
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: colors.outline.withValues(alpha: 0.4)),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (tab, icon, label) in tabs)
              InkWell(
                onTap: () => onSelect(tab),
                borderRadius: BorderRadius.circular(FiraRadius.sm),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(
                    FiraSpacing.sm,
                    FiraSpacing.sm,
                    FiraSpacing.md,
                    FiraSpacing.sm + 2,
                  ),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: active == tab ? colors.accent : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        icon,
                        size: 18,
                        color: active == tab
                            ? Theme.of(context).colorScheme.onSurface
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Text(
                        label,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: active == tab
                              ? Theme.of(context).colorScheme.onSurface
                              : colors.onSurfaceVariant,
                          fontWeight: active == tab
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SearchGroupsSection extends StatelessWidget {
  const _SearchGroupsSection({
    required this.groups,
    required this.onItemTap,
  });

  final List<KazumiRuleSearchGroup> groups;
  final void Function(
    KazumiRuleModel rule,
    KazumiSearchItem item,
    BangumiSubjectDetail? bangumi,
  )
  onItemTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final totalHits = groups.fold<int>(0, (acc, g) => acc + g.items.length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${l10n.animeSearchResults} ($totalHits)',
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: FiraSpacing.sm),
        if (groups.isEmpty)
          Text(
            l10n.cmdPaletteEmpty,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          )
        else
          for (final g in groups) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      TechBadge(
                        label: g.rule.name,
                        tone: g.error == null
                            ? TechBadgeTone.cyan
                            : TechBadgeTone.neutral,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      if (g.error != null)
                        Expanded(
                          child: Text(
                            formatKazumiFailureLabel(
                              classifyKazumiFailure(g.error),
                              isZh: Localizations.localeOf(
                                context,
                              ).languageCode.startsWith('zh'),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: colors.danger),
                          ),
                        )
                      else
                        Text(
                          '${g.items.length}',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                    ],
                  ),
                  if (g.items.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Wrap(
                      spacing: FiraSpacing.md,
                      runSpacing: FiraSpacing.md,
                      children: [
                        for (final item in g.items)
                          AnimeSearchPosterCard(
                            rule: g.rule,
                            item: item,
                            onTap: (bgm) => onItemTap(g.rule, item, bgm),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
      ],
    );
  }
}
