// Direct port of Predidit/Kazumi's `SourceSheet` & `_SourceSheetView`
// (`lib/pages/info/source_sheet.dart` + `source_sheet_view.dart`), styled with
// Fira Cinema Dark design tokens (`tokens.dart`).
//
// Features:
// - Real-time streaming per-source results (hits appear immediately without
//   waiting for slow/dead sites to time out).
// - Hits-first ordering: sources WITH matches always appear at the top (auto-
//   expanding the first hit source in the sheet / rendering crisp poster grids
//   inline).
// - Collapsed empty/403/error sources: eliminates vertical error badge spam
//   while still offering per-source Retry, Custom Keyword, and Open in Browser.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_preview_card.dart';
import 'kazumi_rule_service.dart';
import 'online_anime_cards.dart';

/// Opens Kazumi's streaming multi-source picker sheet for an anime title
/// (e.g. when tapping any anime card in Schedule or Trending).
Future<void> showKazumiSourceSheet(
  BuildContext context, {
  required String keyword,
  int? bangumiSubjectId,
  String? coverUrl,
  required void Function(
    KazumiRuleModel rule,
    KazumiSearchItem item,
    List<(KazumiRuleModel, KazumiSearchItem)> alternatives,
  )
  onSelectResult,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.84,
      child: _KazumiSourceSheetContent(
        keyword: keyword,
        bangumiSubjectId: bangumiSubjectId,
        coverUrl: coverUrl,
        onSelectResult: onSelectResult,
      ),
    ),
  );
}

enum _SourceStatus { pending, success, noResult, error }

class _SourceEntry {
  _SourceEntry({
    required this.rule,
    required this.keyword,
    this.status = _SourceStatus.pending,
    this.error,
  });

  final KazumiRuleModel rule;
  String keyword;
  _SourceStatus status;
  List<KazumiSearchItem> items = const [];
  String? error;

  bool get hasResults => status == _SourceStatus.success && items.isNotEmpty;
  bool get isSearching => status == _SourceStatus.pending;
}

class _KazumiSourceSheetContent extends ConsumerStatefulWidget {
  const _KazumiSourceSheetContent({
    required this.keyword,
    this.bangumiSubjectId,
    this.coverUrl,
    required this.onSelectResult,
  });

  final String keyword;
  final int? bangumiSubjectId;
  final String? coverUrl;
  final void Function(
    KazumiRuleModel rule,
    KazumiSearchItem item,
    List<(KazumiRuleModel, KazumiSearchItem)> alternatives,
  )
  onSelectResult;

  @override
  ConsumerState<_KazumiSourceSheetContent> createState() =>
      _KazumiSourceSheetContentState();
}

class _KazumiSourceSheetContentState
    extends ConsumerState<_KazumiSourceSheetContent> {
  final Map<String, _SourceEntry> _entries = {};
  final Set<String> _expandedNames = {};
  final Set<String> _showAllNames = {};
  StreamSubscription<KazumiRuleSearchGroup>? _streamSub;
  int _searchGen = 0;
  bool _autoExpandedFirst = false;
  bool _showUnavailableSources = false;

  @override
  void initState() {
    super.initState();
    _startSearchAll(fromInit: true);
  }

  @override
  void dispose() {
    unawaited(_streamSub?.cancel());
    super.dispose();
  }

  void _startSearchAll({bool fromInit = false}) {
    final gen = ++_searchGen;
    unawaited(_streamSub?.cancel());
    _streamSub = null;
    final enabled = ref
        .read(kazumiRulesProvider)
        .where((r) => r.enabled)
        .toList(growable: false);
    void resetEntries() {
      _entries.clear();
      _expandedNames.clear();
      _showAllNames.clear();
      _autoExpandedFirst = false;
      for (final rule in enabled) {
        _entries[rule.name] = _SourceEntry(rule: rule, keyword: widget.keyword);
      }
    }
    if (fromInit) {
      resetEntries();
    } else if (mounted) {
      setState(resetEntries);
    }
    if (enabled.isEmpty) return;

    final engine = ref.read(kazumiEngineProvider);
    _streamSub = engine
        .searchAllEnabledStream(enabled, widget.keyword)
        .listen((group) {
          if (!mounted || gen != _searchGen) return;
          setState(() {
            final entry = _entries[group.rule.name];
            if (entry == null) return;
            entry.items = group.items;
            entry.error = group.error;
            if (group.error != null) {
              entry.status = _SourceStatus.error;
            } else if (group.items.isEmpty) {
              entry.status = _SourceStatus.noResult;
            } else {
              entry.status = _SourceStatus.success;
              if (!_autoExpandedFirst) {
                _autoExpandedFirst = true;
                _expandedNames.add(entry.rule.name);
              }
            }
          });
        });
  }

  Future<void> _retrySingle(String ruleName, {String? newKeyword}) async {
    final entry = _entries[ruleName];
    if (entry == null) return;
    final kw = (newKeyword ?? entry.keyword).trim();
    if (kw.isEmpty) return;
    final gen = _searchGen;
    setState(() {
      entry.keyword = kw;
      entry.status = _SourceStatus.pending;
      entry.error = null;
      entry.items = const [];
    });
    try {
      final items = await ref
          .read(kazumiEngineProvider)
          .search(entry.rule, kw)
          .timeout(const Duration(seconds: 15));
      if (!mounted || gen != _searchGen) return;
      setState(() {
        entry.items = items;
        entry.status = items.isEmpty
            ? _SourceStatus.noResult
            : _SourceStatus.success;
        if (items.isNotEmpty) _expandedNames.add(ruleName);
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        entry.error = '$e';
        entry.status = _SourceStatus.error;
      });
    }
  }

  Future<void> _promptCustomKeyword(String ruleName) async {
    final entry = _entries[ruleName];
    if (entry == null) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final next = await showDialog<String>(
      context: context,
      builder: (_) => _SourceKeywordDialog(
        title: zh ? '修改「$ruleName」检索词' : 'Edit Keyword for $ruleName',
        initialValue: entry.keyword,
        cancelLabel: zh ? '取消' : 'Cancel',
        confirmLabel: zh ? '重新检索' : 'Search',
      ),
    );
    if (next != null && next.isNotEmpty && mounted) {
      await _retrySingle(ruleName, newKeyword: next);
    }
  }

  Future<void> _openInBrowser(_SourceEntry entry) async {
    final target = entry.rule.isApiSearch
        ? entry.rule.baseURL
        : entry.rule.searchURL.replaceAll(
            '@keyword',
            Uri.encodeComponent(entry.keyword),
          );
    try {
      await openExternalUrl(target);
    } catch (_) {}
  }

  void _pickItem(_SourceEntry source, KazumiSearchItem item) {
    final alts = <(KazumiRuleModel, KazumiSearchItem)>[
      for (final e in _entries.values)
        for (final cand in e.items)
          if (cand.title.toLowerCase() == item.title.toLowerCase() ||
              e.rule.name != source.rule.name && e.items.isNotEmpty && cand == e.items.first)
            (e.rule, cand),
    ];
    Navigator.of(context).pop();
    widget.onSelectResult(source.rule, item, alts);
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final all = _entries.values.toList(growable: false);
    final hitSources = all.where((e) => e.hasResults).toList(growable: false);
    final pendingSources =
        all.where((e) => e.isSearching).toList(growable: false);
    final inactiveSources = all
        .where((e) => !e.hasResults && !e.isSearching)
        .toList(growable: false);
    final totalHits = hitSources.fold<int>(0, (s, e) => s + e.items.length);
    final completedCount = all.length - pendingSources.length;

    return Material(
      key: const Key('kazumi_source_sheet'),
      color: colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(FiraRadius.xl),
        ),
        side: BorderSide(color: colors.outline.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                FiraSpacing.md,
                FiraSpacing.md,
                FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  if (widget.coverUrl != null && widget.coverUrl!.isNotEmpty) ...[
                    AnimeSmallPosterThumb(
                      url: widget.coverUrl,
                      width: 40,
                      height: 58,
                    ),
                    const SizedBox(width: FiraSpacing.md),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.keyword,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          pendingSources.isNotEmpty
                              ? (zh
                                    ? '检索中 $completedCount/${all.length} · 已找到 $totalHits 个结果'
                                    : 'Searching $completedCount/${all.length} · $totalHits hits')
                              : (zh
                                    ? '${hitSources.length}/${all.length} 个来源命中 · 共 $totalHits 个结果'
                                    : '${hitSources.length}/${all.length} sources matched · $totalHits hits'),
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: zh ? '全部重试' : 'Retry All',
                    onPressed: _startSearchAll,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (pendingSources.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.sm,
                  FiraSpacing.lg,
                  FiraSpacing.xl,
                ),
                children: [
                  if (hitSources.isEmpty && pendingSources.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: FiraSpacing.xl,
                      ),
                      child: Center(
                        child: Column(
                          children: [
                            Icon(
                              Icons.search_off_rounded,
                              size: 40,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(height: FiraSpacing.sm),
                            Text(
                              zh
                                  ? '当前所有规则均未匹配到结果，可尝试缩短或修改关键词'
                                  : 'No enabled sources matched. Try shortening the keyword.',
                              textAlign: TextAlign.center,
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // 1. Sources WITH hits (Kazumi split-list accordion, first auto-expanded)
                  for (final entry in hitSources)
                    _buildHitSourceCard(entry, zh, colors, textTheme),

                  // 2. Currently searching indicator strip
                  if (pendingSources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: FiraSpacing.xs),
                      child: Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: FiraSpacing.xs,
                        children: [
                          for (final p in pendingSources)
                            Chip(
                              avatar: const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                ),
                              ),
                              label: Text(
                                p.rule.name,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ),

                  // 3. Collapsed empty / 403 / error sources (NEVER clutters hits!)
                  if (inactiveSources.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.md),
                    _CollapsedUnavailableSourcesBar(
                      entries: inactiveSources,
                      expanded: _showUnavailableSources,
                      onToggle: () => setState(
                        () => _showUnavailableSources = !_showUnavailableSources,
                      ),
                      onRetry: (name) => unawaited(_retrySingle(name)),
                      onEditKeyword: (name) =>
                          unawaited(_promptCustomKeyword(name)),
                      onOpenBrowser: (e) => unawaited(_openInBrowser(e)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHitSourceCard(
    _SourceEntry entry,
    bool zh,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    final expanded = _expandedNames.contains(entry.rule.name);
    final showAll = _showAllNames.contains(entry.rule.name);
    final visibleCount = showAll
        ? entry.items.length
        : entry.items.length.clamp(0, 3);

    return Container(
      margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: colors.outline.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() {
              if (expanded) {
                _expandedNames.remove(entry.rule.name);
              } else {
                _expandedNames.add(entry.rule.name);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.md,
                FiraSpacing.sm,
                FiraSpacing.xs,
                FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  TechBadge(label: entry.rule.name, tone: TechBadgeTone.cyan),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      zh
                          ? '${entry.items.length} 个结果'
                          : '${entry.items.length} results',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_horiz_rounded, size: 18),
                    onSelected: (v) {
                      if (v == 'kw') unawaited(_promptCustomKeyword(entry.rule.name));
                      if (v == 'retry') unawaited(_retrySingle(entry.rule.name));
                      if (v == 'web') unawaited(_openInBrowser(entry));
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'kw',
                        child: Text(zh ? '修改此来源检索词' : 'Edit keyword'),
                      ),
                      PopupMenuItem(
                        value: 'retry',
                        child: Text(zh ? '重新检索' : 'Retry'),
                      ),
                      PopupMenuItem(
                        value: 'web',
                        child: Text(zh ? '在浏览器中打开' : 'Open in browser'),
                      ),
                    ],
                  ),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: colors.outline.withValues(alpha: 0.35)),
            for (var i = 0; i < visibleCount; i++) ...[
              if (i > 0)
                Divider(height: 1, color: colors.outline.withValues(alpha: 0.2)),
              ListTile(
                dense: true,
                title: Text(
                  entry.items[i].title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                trailing: Icon(
                  Icons.play_arrow_rounded,
                  color: colors.accent,
                ),
                onTap: () => _pickItem(entry, entry.items[i]),
              ),
            ],
            if (entry.items.length > 3)
              InkWell(
                onTap: () => setState(() {
                  if (showAll) {
                    _showAllNames.remove(entry.rule.name);
                  } else {
                    _showAllNames.add(entry.rule.name);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.sm),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        showAll
                            ? (zh ? '收起' : 'Show less')
                            : (zh
                                  ? '展开全部 ${entry.items.length} 个结果'
                                  : 'Show all ${entry.items.length} results'),
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Icon(
                        showAll
                            ? Icons.unfold_less_rounded
                            : Icons.expand_more_rounded,
                        size: 16,
                        color: colors.accent,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _CollapsedUnavailableSourcesBar extends StatelessWidget {
  const _CollapsedUnavailableSourcesBar({
    required this.entries,
    required this.expanded,
    required this.onToggle,
    required this.onRetry,
    required this.onEditKeyword,
    required this.onOpenBrowser,
  });

  final List<_SourceEntry> entries;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<String> onRetry;
  final ValueChanged<String> onEditKeyword;
  final ValueChanged<_SourceEntry> onOpenBrowser;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final errCount = entries.where((e) => e.error != null).length;
    final emptyCount = entries.length - errCount;

    return Container(
      key: const Key('kazumi_collapsed_unavailable_sources'),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: colors.outline.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.filter_list_off_rounded,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      zh
                          ? '已折叠 ${entries.length} 个无命中来源（$emptyCount 个无结果${errCount > 0 ? ' · $errCount 个需验证/失败' : ''}）'
                          : '${entries.length} unmatched sources collapsed ($emptyCount empty${errCount > 0 ? ' · $errCount failed' : ''})',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: colors.outline.withValues(alpha: 0.3)),
            for (final e in entries)
              ListTile(
                dense: true,
                title: Text(
                  e.rule.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  e.error != null
                      ? formatKazumiFailureLabel(
                          classifyKazumiFailure(e.error),
                          isZh: zh,
                        )
                      : (zh ? '无匹配结果' : 'No results'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: e.error != null
                        ? colors.danger
                        : colors.onSurfaceVariant,
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: zh ? '修改检索词' : 'Edit keyword',
                      onPressed: () => onEditKeyword(e.rule.name),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: zh ? '重试' : 'Retry',
                      onPressed: () => onRetry(e.rule.name),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: zh ? '浏览器打开' : 'Open browser',
                      onPressed: () => onOpenBrowser(e),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Clean inline Kazumi-style streaming multi-source search results panel used
/// directly on `OnlineAnimePage` (hits-first poster grid + filter chips +
/// collapsed zero-result/403 disclosure, completely eliminating stacked error walls).
class KazumiLiveSearchPanel extends StatefulWidget {
  const KazumiLiveSearchPanel({
    super.key,
    required this.query,
    required this.totalSources,
    required this.completedSources,
    required this.groups,
    required this.onItemTap,
    required this.onRetryRule,
    required this.onEditRuleKeyword,
  });

  final String query;
  final int totalSources;
  final int completedSources;
  final List<KazumiRuleSearchGroup> groups;
  final void Function(
    KazumiRuleModel rule,
    KazumiSearchItem item,
    BangumiSubjectDetail? bangumi,
  )
  onItemTap;
  final ValueChanged<KazumiRuleModel> onRetryRule;
  final ValueChanged<KazumiRuleModel> onEditRuleKeyword;

  @override
  State<KazumiLiveSearchPanel> createState() => _KazumiLiveSearchPanelState();
}

class _KazumiLiveSearchPanelState extends State<KazumiLiveSearchPanel> {
  String? _selectedSourceFilter;
  bool _showUnavailable = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final hitGroups = widget.groups
        .where((g) => g.items.isNotEmpty)
        .toList(growable: false);
    final emptyOrErrorGroups = widget.groups
        .where((g) => g.items.isEmpty)
        .toList(growable: false);
    final totalHits = hitGroups.fold<int>(0, (acc, g) => acc + g.items.length);
    final stillLoading = widget.completedSources < widget.totalSources;

    if (_selectedSourceFilter != null &&
        !hitGroups.any((g) => g.rule.name == _selectedSourceFilter)) {
      _selectedSourceFilter = null;
    }

    final visibleHitGroups = _selectedSourceFilter == null
        ? hitGroups
        : hitGroups
              .where((g) => g.rule.name == _selectedSourceFilter)
              .toList(growable: false);

    return Column(
      key: const Key('kazumi_live_search_panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top summary row + live progress pill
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
                label: zh
                    ? '检索中 ${widget.completedSources}/${widget.totalSources}'
                    : 'Searching ${widget.completedSources}/${widget.totalSources}',
                tone: TechBadgeTone.gold,
              )
            else if (hitGroups.isNotEmpty)
              TechBadge(
                label: zh
                    ? '${hitGroups.length}/${widget.totalSources} 源命中'
                    : '${hitGroups.length}/${widget.totalSources} sources',
                tone: TechBadgeTone.cyan,
              ),
          ],
        ),

        // Source filter chips (ONLY shown for sources that actually have hits!)
        if (hitGroups.length > 1) ...[
          const SizedBox(height: FiraSpacing.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text(zh ? '全部命中 ($totalHits)' : 'All Hits ($totalHits)'),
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

        // 1. Hits rendered immediately at the top — zero clutter above results!
        if (visibleHitGroups.isEmpty && !stillLoading)
          Padding(
            padding: const EdgeInsets.only(bottom: FiraSpacing.md),
            child: Text(
              l10n.cmdPaletteEmpty,
              style: textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final g in visibleHitGroups) ...[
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
                        key: Key('anime_latency_badge_${g.rule.name}'),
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
                      for (final item in g.items)
                        AnimeSearchPosterCard(
                          rule: g.rule,
                          item: item,
                          onTap: (bgm) => widget.onItemTap(g.rule, item, bgm),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],

        // 2. Empty / 403 / timeout sources neatly collapsed into ONE footer bar!
        if (emptyOrErrorGroups.isNotEmpty)
          _CollapsedUnavailableSourcesBar(
            entries: [
              for (final g in emptyOrErrorGroups)
                _SourceEntry(
                  rule: g.rule,
                  keyword: widget.query,
                  status: g.error != null
                      ? _SourceStatus.error
                      : _SourceStatus.noResult,
                  error: g.error,
                ),
            ],
            expanded: _showUnavailable,
            onToggle: () =>
                setState(() => _showUnavailable = !_showUnavailable),
            onRetry: (name) {
              final hit = emptyOrErrorGroups
                  .where((g) => g.rule.name == name)
                  .firstOrNull;
              if (hit != null) widget.onRetryRule(hit.rule);
            },
            onEditKeyword: (name) {
              final hit = emptyOrErrorGroups
                  .where((g) => g.rule.name == name)
                  .firstOrNull;
              if (hit != null) widget.onEditRuleKeyword(hit.rule);
            },
            onOpenBrowser: (entry) {
              final target = entry.rule.isApiSearch
                  ? entry.rule.baseURL
                  : entry.rule.searchURL.replaceAll(
                      '@keyword',
                      Uri.encodeComponent(entry.keyword),
                    );
              unawaited(openExternalUrl(target));
            },
          ),
      ],
    );
  }
}

class _SourceKeywordDialog extends StatefulWidget {
  const _SourceKeywordDialog({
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
  State<_SourceKeywordDialog> createState() => _SourceKeywordDialogState();
}

class _SourceKeywordDialogState extends State<_SourceKeywordDialog> {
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
