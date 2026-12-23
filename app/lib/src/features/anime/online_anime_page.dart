// 在线追番主舞台（零本地片源可用）：
// - 首次进入（无规则且未提示过时）弹出第三方社区源免责声明与 opt-in 开关（默认关闭）
// - 顶部多源 Kazumi 规则并发搜索栏 + 规则管理与社区源同步入口
// - 追番收藏与观看记录横向条（点击续播）
// - 搜索结果 2:3 番剧封面卡片（结合 HTML 封面 + Bangumi 评分/简介/日期富化）
// - Bangumi 本周新番每日放送表（含 2:3 封面与评分，一键跨规则搜源并携带 subjectId）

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
  String _lastQuery = '';
  List<KazumiRuleSearchGroup> _groups = const [];
  int _selectedWeekday = DateTime.now().weekday.clamp(1, 7);
  BangumiAiringItem? _selectedBangumiHint;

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

  Future<void> _runSearch(String rawQuery, {BangumiAiringItem? hint}) async {
    final q = rawQuery.trim();
    if (q.isEmpty) {
      setState(() {
        _lastQuery = '';
        _groups = const [];
        _selectedBangumiHint = null;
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
      _selectedBangumiHint = hint;
    });
    try {
      final groups = await ref
          .read(kazumiEngineProvider)
          .searchAllEnabled(enabled, q);
      if (mounted) setState(() => _groups = groups);
    } finally {
      if (mounted) setState(() => _searching = false);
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
    final hint = _selectedBangumiHint;
    final resolvedSubjectId =
        bangumiSubjectId ??
        (hint != null &&
                hint.id > 0 &&
                (item.title.toLowerCase().contains(hint.title.toLowerCase()) ||
                    hint.title.toLowerCase().contains(item.title.toLowerCase()))
            ? hint.id
            : null);
    final resolvedCover =
        initialCoverUrl ?? item.coverUrl ?? hint?.coverUrl;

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
    final community = ref.watch(communitySourcesProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    _maybeScheduleFirstRunConsent(community, rules, isAppStore);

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
                                    _searchCtrl.clear();
                                    setState(() {
                                      _lastQuery = '';
                                      _groups = const [];
                                      _selectedBangumiHint = null;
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

        // 追番收藏与观看记录横向条
        if (history.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                FiraSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.animeFavoritesTitle,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  SizedBox(
                    height: 92,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: history.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: FiraSpacing.sm),
                      itemBuilder: (_, idx) {
                        final rec = history[idx];
                        final rule = rules
                            .where((r) => r.name == rec.ruleName)
                            .firstOrNull;
                        return SizedBox(
                          width: 248,
                          child: Card(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(
                                FiraRadius.lg,
                              ),
                              onTap: rule == null
                                  ? null
                                  : () => _openDetail(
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
                              child: Padding(
                                padding: const EdgeInsets.all(FiraSpacing.sm),
                                child: Row(
                                  children: [
                                    AnimeSmallPosterThumb(
                                      url: rec.coverUrl,
                                      width: 48,
                                      height: 72,
                                    ),
                                    const SizedBox(width: FiraSpacing.sm),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Row(
                                            children: [
                                              if (rec.isFavorite)
                                                Icon(
                                                  Icons.bookmark_rounded,
                                                  size: 14,
                                                  color: colors.flameGold,
                                                ),
                                              if (rec.isFavorite)
                                                const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  rec.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: textTheme.bodyMedium
                                                      ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(
                                            height: FiraSpacing.xs,
                                          ),
                                          Text(
                                            [
                                              rec.ruleName,
                                              if (rec.lastEpisodeName
                                                  .isNotEmpty)
                                                rec.lastEpisodeName,
                                            ].join(' · '),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),

        // 多源搜索结果（2:3 海报 + Bangumi 评分/简介富化卡片）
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

        // Bangumi 本周新番每日放送表
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.lg,
              gutter,
              FiraSpacing.xxxl,
            ),
            child: BangumiScheduleSection(
              calendarAsync: calendarAsync,
              selectedWeekday: _selectedWeekday,
              onSelectWeekday: (d) => setState(() => _selectedWeekday = d),
              onTapAnime: (item) => unawaited(_runSearch(item.title, hint: item)),
            ),
          ),
        ),
      ],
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
        if (totalHits == 0 && groups.every((g) => g.error == null))
          Text(
            l10n.animeNoSearchResults,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          )
        else
          for (final g in groups) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        TechBadge(label: g.rule.name, tone: TechBadgeTone.flame),
                        const SizedBox(width: FiraSpacing.sm),
                        if (g.error != null)
                          Expanded(
                            child: Text(
                              g.error!,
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
                      const SizedBox(height: FiraSpacing.md),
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
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
      ],
    );
  }
}
