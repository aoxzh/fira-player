// 在线追番主舞台（直接移植 Predidit/Kazumi 流式多源检索与换源弹窗体验 + Fira 极简影院风）：
// - 顶部干净搜索栏 + 实时流式多源结果（命中源优先置顶展示，0结果/403源统一折叠至底部抽屉）
// - 点击每日放送 / 热门排行番剧直接弹出 Kazumi 风格流式换源抽屉（KazumiSourceSheet）
// - 4 标签发现舞台：每日放送 / 热门排行 / 我的追番 / 观看历史

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'anime_cf_verify_dialog.dart';
import 'bangumi_anime_enricher.dart';
import 'community_sources_consent.dart';
import 'kazumi_rule_service.dart';
import 'kazumi_rules_sheet.dart';
import 'kazumi_source_sheet.dart';
import 'online_anime_cards.dart';
import 'online_anime_detail_page.dart';

enum _AnimeDiscoveryTab { schedule, trending, watchlist, history }

String _animeLocalizedText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}

class OnlineAnimePage extends ConsumerStatefulWidget {
  const OnlineAnimePage({super.key, this.autoPromptCommunitySources});

  /// Optional test override controlling first-run community consent auto-prompt.
  final bool? autoPromptCommunitySources;

  @override
  ConsumerState<OnlineAnimePage> createState() => _OnlineAnimePageState();
}

class _OnlineAnimePageState extends ConsumerState<OnlineAnimePage> {
  final TextEditingController _searchCtrl = TextEditingController();
  StreamSubscription<KazumiRuleSearchGroup>? _searchSub;
  bool _searching = false;
  bool _promptScheduled = false;
  bool _staleResyncTriggered = false;
  int _searchGeneration = 0;
  int _totalSearchSources = 0;
  String _lastQuery = '';
  final Map<String, KazumiRuleSearchGroup> _groupsByName = {};
  int _selectedWeekday = DateTime.now().weekday.clamp(1, 7);
  _AnimeDiscoveryTab _activeTab = _AnimeDiscoveryTab.schedule;
  String? _selectedTrendingTag;
  KazumiWatchStatus? _selectedWatchStatus;
  int? _hintSubjectId;
  String? _hintTitle;
  String? _hintCoverUrl;

  List<KazumiRuleSearchGroup> get _groups =>
      _groupsByName.values.toList(growable: false);

  @override
  void dispose() {
    unawaited(_searchSub?.cancel());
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
    if (!hasStale) return;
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
    final prevSub = _searchSub;
    _searchSub = null;
    if (prevSub != null) unawaited(prevSub.cancel());

    final q = rawQuery.trim();
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _lastQuery = '';
        _totalSearchSources = 0;
        _groupsByName.clear();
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
      _totalSearchSources = enabled.length;
      _groupsByName.clear();
      _hintSubjectId = subjectId;
      _hintTitle = subjectId != null ? q : null;
      _hintCoverUrl = coverUrl;
    });

    final engine = ref.read(kazumiEngineProvider);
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
          .read(kazumiEngineProvider)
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

  Future<void> _openBuiltInBrowserForRule(
    KazumiRuleModel rule,
    String url, {
    required AnimeBrowserDialogMode mode,
  }) async {
    final launcher = ref.read(animeCfVerifyLauncherProvider);
    final result = await launcher(
      context,
      url: url,
      sourceName: rule.name,
      mode: mode,
    );
    if (!mounted || result == null || !result.verified) return;
    await KazumiDioClient.instance.saveVerifiedSession(
      url: result.finalUrl,
      secondaryUrl: rule.baseURL,
      cookieHeader: result.cookieHeader,
      userAgent: result.userAgent,
    );
    if (mounted) {
      await _retrySingleRule(rule);
    }
  }

  Future<void> _editRuleKeyword(KazumiRuleModel rule) async {
    final locale = Localizations.localeOf(context);
    final l10n = AppLocalizations.of(context);
    final next = await showDialog<String>(
      context: context,
      builder: (_) => _OnlineAnimeKeywordDialog(
        title: _animeLocalizedText(
          locale,
          en: 'Edit Keyword for ${rule.name}',
          zhHans: '修改「${rule.name}」检索词',
          zhHant: '修改「${rule.name}」檢索詞',
          ja: '「${rule.name}」の検索語を編集',
        ),
        initialValue: _lastQuery,
        cancelLabel: l10n.serverCancel,
        confirmLabel: l10n.navSearch,
      ),
    );
    if (next != null && next.isNotEmpty && mounted) {
      await _retrySingleRule(rule, overrideKeyword: next);
    }
  }

  /// Opens Kazumi's streaming SourceSheet modal when tapping a Bangumi card.
  Future<void> _openSourceSheetForBangumi({
    required String title,
    int? subjectId,
    String? coverUrl,
  }) async {
    final enabled = ref
        .read(kazumiRulesProvider)
        .where((r) => r.enabled)
        .toList(growable: false);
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
    await showKazumiSourceSheet(
      context,
      keyword: title,
      bangumiSubjectId: subjectId,
      coverUrl: coverUrl,
      onSelectResult: (rule, item, alts) {
        _openDetail(
          rule,
          item,
          alternativesOverride: alts,
          bangumiSubjectId: subjectId,
          initialCoverUrl: item.coverUrl ?? coverUrl,
        );
      },
    );
  }

  void _openDetail(
    KazumiRuleModel rule,
    KazumiSearchItem item, {
    List<(KazumiRuleModel, KazumiSearchItem)>? alternativesOverride,
    int initialRoad = 0,
    int? bangumiSubjectId,
    String? initialCoverUrl,
  }) {
    final alts =
        alternativesOverride ??
        <(KazumiRuleModel, KazumiSearchItem)>[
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

    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final bottomClearance = adaptive.shellBottomClearanceFor(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final overflowTooltip = _animeLocalizedText(
      locale,
      en: 'More options',
      zhHans: '更多操作',
      zhHant: '更多操作',
      ja: 'その他',
    );
    final shortRulesLabel = _animeLocalizedText(
      locale,
      en: 'Rules ($enabledCount)',
      zhHans: '规则 ($enabledCount)',
      zhHant: '規則 ($enabledCount)',
      ja: 'ルール ($enabledCount)',
    );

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
                // Unified single-row FiraPageHeader (max 2 actions on all breakpoints)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compactHeader = constraints.maxWidth < 600;
                    final rulesBtn = OutlinedButton.icon(
                      key: const Key('anime_manage_rules_btn'),
                      style: compactHeader
                          ? OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            )
                          : null,
                      onPressed: () => showKazumiRulesSheet(context),
                      icon: const Icon(Icons.rule_folder_rounded, size: 17),
                      label: Text(
                        compactHeader
                            ? shortRulesLabel
                            : '${l10n.animeManageRules} ($enabledCount)',
                      ),
                    );
                    final overflowBtn = PopupMenuButton<String>(
                      key: const Key('anime_header_overflow_btn'),
                      tooltip: overflowTooltip,
                      icon: const Icon(Icons.more_horiz_rounded),
                      onSelected: (action) {
                        switch (action) {
                          case 'sync_community':
                            unawaited(
                              showCommunitySourcesConsentDialog(
                                context,
                                ref,
                                domain: CommunitySourceDomain.anime,
                              ),
                            );
                          case 'manage_rules':
                            unawaited(showKazumiRulesSheet(context));
                        }
                      },
                      itemBuilder: (_) => [
                        if (!isAppStore)
                          PopupMenuItem<String>(
                            key: const Key('anime_overflow_sync_community'),
                            value: 'sync_community',
                            enabled: !community.syncing,
                            child: Row(
                              children: [
                                const Icon(Icons.public_rounded, size: 18),
                                const SizedBox(width: FiraSpacing.sm),
                                Flexible(
                                  child: Text(
                                    l10n.communitySourcesSyncNow,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        PopupMenuItem<String>(
                          value: 'manage_rules',
                          child: Row(
                            children: [
                              const Icon(Icons.rule_folder_rounded, size: 18),
                              const SizedBox(width: FiraSpacing.sm),
                              Flexible(
                                child: Text(
                                  '${l10n.animeManageRules} ($enabledCount)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                    return FiraPageHeader(
                      title: l10n.animeHubTitle,
                      subtitle: l10n.animeHubSubtitle,
                      actions: [rulesBtn, overflowBtn],
                    );
                  },
                ),
                const SizedBox(height: FiraSpacing.md),
                // Single clean search field (submit & clear integrated inside TextField)
                TextField(
                  key: const Key('anime_search_input'),
                  controller: _searchCtrl,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (q) => unawaited(_runSearch(q)),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: 12,
                    ),
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: l10n.animeSearchHint,
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const Key('anime_search_clear_btn'),
                                tooltip: l10n.commonClear,
                                onPressed: () {
                                  _searchGeneration++;
                                  unawaited(_searchSub?.cancel());
                                  _searchSub = null;
                                  _searchCtrl.clear();
                                  setState(() {
                                    _searching = false;
                                    _lastQuery = '';
                                    _totalSearchSources = 0;
                                    _groupsByName.clear();
                                    _hintSubjectId = null;
                                    _hintTitle = null;
                                    _hintCoverUrl = null;
                                  });
                                },
                                icon: const Icon(Icons.close_rounded, size: 18),
                              ),
                              IconButton(
                                key: const Key('anime_search_submit_btn'),
                                tooltip: l10n.navSearch,
                                onPressed: () =>
                                    unawaited(_runSearch(_searchCtrl.text)),
                                icon: Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 18,
                                  color: colors.accent,
                                ),
                              ),
                            ],
                          )
                        : null,
                  ),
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

        // Kazumi 移植流式多源搜索结果面板（命中源优先置顶展示，0结果/403源统一折叠至底部）
        if (_lastQuery.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                FiraSpacing.lg,
              ),
              child: KazumiLiveSearchPanel(
                query: _lastQuery,
                totalSources: _totalSearchSources,
                completedSources: _groupsByName.length,
                groups: _groups,
                onItemTap: (rule, item, bangumi) => _openDetail(
                  rule,
                  item,
                  bangumiSubjectId: bangumi?.id,
                  initialCoverUrl: item.coverUrl ?? bangumi?.coverUrl,
                ),
                onRetryRule: (rule) => unawaited(_retrySingleRule(rule)),
                onEditRuleKeyword: (rule) => unawaited(_editRuleKeyword(rule)),
                onVerifyRuleCloudflare: (rule, url) => unawaited(
                  _openBuiltInBrowserForRule(
                    rule,
                    url,
                    mode: AnimeBrowserDialogMode.cloudflareVerify,
                  ),
                ),
                onCheckRuleInBrowser: (rule, url) => unawaited(
                  _openBuiltInBrowserForRule(
                    rule,
                    url,
                    mode: AnimeBrowserDialogMode.inspectSite,
                  ),
                ),
                onSwitchOrManageSources: () =>
                    unawaited(showKazumiRulesSheet(context)),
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

        // 2026 无边界 4 标签发现栏：每日放送 / 热门排行 / 我的追番 / 观看历史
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
              bottomClearance,
            ),
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : FiraDurations.fast,
              switchInCurve: Curves.easeOutCubic,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.topLeft,
                children: [
                  ...previousChildren,
                  ?currentChild,
                ],
              ),
              child: KeyedSubtree(
                key: ValueKey('anime_tab_${_activeTab.name}'),
                child: switch (_activeTab) {
                  _AnimeDiscoveryTab.schedule => BangumiScheduleSection(
                    calendarAsync: calendarAsync,
                    selectedWeekday: _selectedWeekday,
                    onSelectWeekday: (d) =>
                        setState(() => _selectedWeekday = d),
                    onTapAnime: (item) => unawaited(
                      _openSourceSheetForBangumi(
                        title: item.title,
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
                      _openSourceSheetForBangumi(
                        title: subject.title,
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
                    onFallbackSearch: (rec) => unawaited(
                      _openSourceSheetForBangumi(
                        title: rec.title,
                        coverUrl: rec.coverUrl,
                      ),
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
                    onFallbackSearch: (rec) => unawaited(
                      _openSourceSheetForBangumi(
                        title: rec.title,
                        coverUrl: rec.coverUrl,
                      ),
                    ),
                  ),
                },
              ),
            ),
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
    final locale = Localizations.localeOf(context);
    final historyLabel = _animeLocalizedText(
      locale,
      en: 'History',
      zhHans: '观看历史',
      zhHant: '觀看歷史',
      ja: '履歴',
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactIcons = constraints.maxWidth < 860;
        final segmented = SegmentedButton<_AnimeDiscoveryTab>(
          key: const Key('anime_discovery_segmented'),
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.symmetric(
              horizontal: compactIcons ? 8 : 14,
              vertical: 8,
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          segments: [
            ButtonSegment<_AnimeDiscoveryTab>(
              value: _AnimeDiscoveryTab.schedule,
              icon: compactIcons
                  ? null
                  : const Icon(Icons.calendar_month_rounded, size: 17),
              label: Text(
                l10n.animeTabSchedule,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ButtonSegment<_AnimeDiscoveryTab>(
              value: _AnimeDiscoveryTab.trending,
              icon: compactIcons
                  ? null
                  : const Icon(Icons.local_fire_department_rounded, size: 17),
              label: Text(
                l10n.animeTabTrending,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ButtonSegment<_AnimeDiscoveryTab>(
              value: _AnimeDiscoveryTab.watchlist,
              icon: compactIcons
                  ? null
                  : const Icon(Icons.bookmark_border_rounded, size: 17),
              label: Text(
                watchlistCount > 0
                    ? '${l10n.animeTabWatchlist} ($watchlistCount)'
                    : l10n.animeTabWatchlist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ButtonSegment<_AnimeDiscoveryTab>(
              value: _AnimeDiscoveryTab.history,
              icon: compactIcons
                  ? null
                  : const Icon(Icons.history_rounded, size: 17),
              label: Text(
                historyLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          selected: {active},
          onSelectionChanged: (sel) {
            if (sel.isNotEmpty) onSelect(sel.first);
          },
        );
        if (constraints.maxWidth < 520) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: segmented,
          );
        }
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth),
          child: segmented,
        );
      },
    );
  }
}

class _OnlineAnimeKeywordDialog extends StatefulWidget {
  const _OnlineAnimeKeywordDialog({
    required this.title,
    required this.initialValue,
    required this.cancelLabel,
    required this.confirmLabel,
  });

  final String title;
  final String initialValue;
  final String cancelLabel;
  final String confirmLabel;

  @override
  State<_OnlineAnimeKeywordDialog> createState() =>
      _OnlineAnimeKeywordDialogState();
}

class _OnlineAnimeKeywordDialogState extends State<_OnlineAnimeKeywordDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
