// 在线追番主舞台（零本地片源可用）：
// - 顶部多源 Kazumi 规则并发搜索栏 + 规则管理入口
// - 追番收藏与观看记录横向条（点击续播）
// - Bangumi 本周新番每日放送表（点选任意新番一键跨规则搜源）
// - 空规则合规引导（不内置任何第三方侵权站点，支持导入 JSON / URL / 公共领域示例）

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import 'kazumi_rule_service.dart';
import 'kazumi_rules_sheet.dart';
import 'online_anime_detail_page.dart';

class OnlineAnimePage extends ConsumerStatefulWidget {
  const OnlineAnimePage({super.key});

  @override
  ConsumerState<OnlineAnimePage> createState() => _OnlineAnimePageState();
}

class _OnlineAnimePageState extends ConsumerState<OnlineAnimePage> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _searching = false;
  String _lastQuery = '';
  List<KazumiRuleSearchGroup> _groups = const [];
  int _selectedWeekday = DateTime.now().weekday.clamp(1, 7);

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty) {
      setState(() {
        _lastQuery = '';
        _groups = const [];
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
  }) {
    final alts = <(KazumiRuleModel, KazumiSearchItem)>[
      for (final g in _groups)
        for (final candidate in g.items)
          if (candidate.title.toLowerCase() == item.title.toLowerCase())
            (g.rule, candidate),
    ];
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnlineAnimeDetailPage(
          rule: rule,
          item: item,
          alternatives: alts,
          initialRoadIndex: initialRoad,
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
                Row(
                  children: [
                    Expanded(
                      child: Column(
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
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton.tonalIcon(
                      onPressed: () => showKazumiRulesSheet(context),
                      icon: const Icon(Icons.rule_folder_rounded, size: 18),
                      label: Text('${l10n.animeManageRules} ($enabledCount)'),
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
                        onSubmitted: _runSearch,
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
                if (_searching)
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
                          width: 240,
                          child: Card(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(FiraRadius.lg),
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
                                    ),
                              child: Padding(
                                padding: const EdgeInsets.all(FiraSpacing.md),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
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
                                            overflow: TextOverflow.ellipsis,
                                            style: textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: FiraSpacing.xs),
                                    Text(
                                      [
                                        rec.ruleName,
                                        if (rec.lastEpisodeName.isNotEmpty)
                                          rec.lastEpisodeName,
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colors.onSurfaceVariant,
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

        // 多源搜索结果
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
                onItemTap: (rule, item) => _openDetail(rule, item),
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
                secondaryAction: OutlinedButton.icon(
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
            child: _BangumiScheduleSection(
              calendarAsync: calendarAsync,
              selectedWeekday: _selectedWeekday,
              onSelectWeekday: (d) => setState(() => _selectedWeekday = d),
              onTapAnime: (title) => unawaited(_runSearch(title)),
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
  final void Function(KazumiRuleModel rule, KazumiSearchItem item) onItemTap;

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
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),
        if (totalHits == 0 && groups.every((g) => g.error == null))
          Text(
            l10n.animeNoSearchResults,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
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
                      const SizedBox(height: FiraSpacing.sm),
                      Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.sm,
                        children: [
                          for (final item in g.items)
                            ActionChip(
                              avatar: const Icon(
                                Icons.play_circle_outline_rounded,
                                size: 18,
                              ),
                              label: Text(item.title),
                              onPressed: () => onItemTap(g.rule, item),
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

class _BangumiScheduleSection extends StatelessWidget {
  const _BangumiScheduleSection({
    required this.calendarAsync,
    required this.selectedWeekday,
    required this.onSelectWeekday,
    required this.onTapAnime,
  });

  final AsyncValue<List<BangumiAiringItem>> calendarAsync;
  final int selectedWeekday;
  final ValueChanged<int> onSelectWeekday;
  final ValueChanged<String> onTapAnime;

  static const _dayLabelsZh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  static const _dayLabelsEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final items = (calendarAsync.asData?.value ?? const <BangumiAiringItem>[])
        .where((e) => e.weekday == selectedWeekday)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.calendar_month_rounded, color: colors.flameGold, size: 20),
            const SizedBox(width: FiraSpacing.sm),
            Text(
              l10n.animeScheduleTitle,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var d = 1; d <= 7; d++) ...[
                if (d > 1) const SizedBox(width: FiraSpacing.xs),
                ChoiceChip(
                  label: Text(zh ? _dayLabelsZh[d - 1] : _dayLabelsEn[d - 1]),
                  selected: selectedWeekday == d,
                  onSelected: (_) => onSelectWeekday(d),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        if (calendarAsync.isLoading)
          const LinearProgressIndicator()
        else if (items.isEmpty)
          Text(
            zh ? '离线模式或暂无今日放送数据' : 'Schedule unavailable offline',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          )
        else
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (final item in items)
                SizedBox(
                  width: 220,
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(FiraRadius.lg),
                      onTap: () => onTapAnime(item.title),
                      child: Padding(
                        padding: const EdgeInsets.all(FiraSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            if (item.score != null && item.score! > 0) ...[
                              const SizedBox(height: FiraSpacing.xs),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.star_rounded,
                                    size: 14,
                                    color: colors.flameGold,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    item.score!.toStringAsFixed(1),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: colors.flameGold,
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
