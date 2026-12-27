// Direct port of Predidit/Kazumi's `SourceSheet` & `_SourceSheetView`
// (`lib/pages/info/source_sheet.dart` + `source_sheet_view.dart`), styled with
// Fira Cinema Dark design tokens (`tokens.dart`).
//
// Features:
// - Real-time streaming per-source results (hits appear immediately without
//   waiting for slow/dead sites to time out).
// - Hits-first ordering: sources WITH matches always appear at the top.
// - Built-in browser verification for Cloudflare challenges (user-completed)
//   and clear upstream site/source error attribution ("非 Fira Player 问题").

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'anime_cf_verify_dialog.dart';
import 'kazumi_rule_service.dart';
import 'kazumi_search_results_widgets.dart';
import 'online_anime_cards.dart';

export 'kazumi_search_results_widgets.dart'
    show
        KazumiCollapsedUnavailableSourcesBar,
        KazumiLiveSearchPanel,
        KazumiUnavailableSourceEntry;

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
  });

  final KazumiRuleModel rule;
  String keyword;
  _SourceStatus status = _SourceStatus.pending;
  List<KazumiSearchItem> items = const [];
  String? error;

  bool get hasResults => status == _SourceStatus.success && items.isNotEmpty;
  bool get isSearching => status == _SourceStatus.pending;

  String resolveInspectUrl() => rule.isApiSearch
      ? rule.baseURL
      : rule.searchURL.replaceAll('@keyword', Uri.encodeComponent(keyword));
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
      builder: (_) => KazumiSourceKeywordDialog(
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

  Future<void> _openBuiltInBrowserForEntry(
    _SourceEntry entry, {
    required AnimeBrowserDialogMode mode,
  }) async {
    final target = entry.resolveInspectUrl();
    final launcher = ref.read(animeCfVerifyLauncherProvider);
    final res = await launcher(
      context,
      url: target,
      sourceName: entry.rule.name,
      mode: mode,
    );
    if (!mounted || res == null || !res.verified) return;
    await KazumiDioClient.instance.saveVerifiedSession(
      url: res.finalUrl,
      secondaryUrl: entry.rule.baseURL,
      cookieHeader: res.cookieHeader,
      userAgent: res.userAgent,
    );
    if (mounted) {
      await _retrySingle(entry.rule.name);
    }
  }

  void _pickItem(_SourceEntry source, KazumiSearchItem item) {
    final alts = <(KazumiRuleModel, KazumiSearchItem)>[
      for (final e in _entries.values)
        for (final cand in e.items)
          if (cand.title.toLowerCase() == item.title.toLowerCase() ||
              e.rule.name != source.rule.name &&
                  e.items.isNotEmpty &&
                  cand == e.items.first)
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
    final pendingSources = all
        .where((e) => e.isSearching)
        .toList(growable: false);
    final inactiveSources = all
        .where((e) => !e.hasResults && !e.isSearching)
        .toList(growable: false);
    final unavailableEntries = [
      for (final e in inactiveSources)
        KazumiUnavailableSourceEntry(
          rule: e.rule,
          keyword: e.keyword,
          error: e.error,
        ),
    ];
    final cfUnavailable = unavailableEntries
        .where((e) => e.isCloudflare)
        .toList(growable: false);
    final faultUnavailable = unavailableEntries
        .where((e) => e.error != null && !e.isCloudflare)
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
                  if (widget.coverUrl != null &&
                      widget.coverUrl!.isNotEmpty) ...[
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
                  if (hitSources.isEmpty && pendingSources.isEmpty) ...[
                    if (cfUnavailable.isNotEmpty)
                      AnimeSourceErrorCard(
                        compact: true,
                        diagnostic: cfUnavailable.first.diagnostic!,
                        onVerifyInBuiltInBrowser: () {
                          final entry = _entries[cfUnavailable.first.rule.name];
                          if (entry != null) {
                            unawaited(
                              _openBuiltInBrowserForEntry(
                                entry,
                                mode: AnimeBrowserDialogMode.cloudflareVerify,
                              ),
                            );
                          }
                        },
                        onRetry: _startSearchAll,
                      )
                    else if (faultUnavailable.isNotEmpty)
                      AnimeSourceErrorCard(
                        compact: true,
                        diagnostic: faultUnavailable.first.diagnostic!,
                        onCheckInBuiltInBrowser: () {
                          final entry =
                              _entries[faultUnavailable.first.rule.name];
                          if (entry != null) {
                            unawaited(
                              _openBuiltInBrowserForEntry(
                                entry,
                                mode: AnimeBrowserDialogMode.inspectSite,
                              ),
                            );
                          }
                        },
                        onRetry: _startSearchAll,
                      )
                    else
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
                  ],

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

                  // 3. Collapsed empty / CF / error sources
                  if (unavailableEntries.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.md),
                    KazumiCollapsedUnavailableSourcesBar(
                      entries: unavailableEntries,
                      expanded: _showUnavailableSources,
                      onToggle: () => setState(
                        () => _showUnavailableSources = !_showUnavailableSources,
                      ),
                      onRetry: (name) => unawaited(_retrySingle(name)),
                      onEditKeyword: (name) =>
                          unawaited(_promptCustomKeyword(name)),
                      onOpenBuiltInBrowser: (e) {
                        final entry = _entries[e.rule.name];
                        if (entry != null) {
                          unawaited(
                            _openBuiltInBrowserForEntry(
                              entry,
                              mode: e.isCloudflare
                                  ? AnimeBrowserDialogMode.cloudflareVerify
                                  : AnimeBrowserDialogMode.inspectSite,
                            ),
                          );
                        }
                      },
                      onVerifyCloudflare: (e) {
                        final entry = _entries[e.rule.name];
                        if (entry != null) {
                          unawaited(
                            _openBuiltInBrowserForEntry(
                              entry,
                              mode: AnimeBrowserDialogMode.cloudflareVerify,
                            ),
                          );
                        }
                      },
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
                      if (v == 'kw') {
                        unawaited(_promptCustomKeyword(entry.rule.name));
                      }
                      if (v == 'retry') {
                        unawaited(_retrySingle(entry.rule.name));
                      }
                      if (v == 'web') {
                        unawaited(
                          _openBuiltInBrowserForEntry(
                            entry,
                            mode: AnimeBrowserDialogMode.inspectSite,
                          ),
                        );
                      }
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
                        child: Text(
                          zh ? '在内置浏览器打开检查' : 'Check in built-in browser',
                        ),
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
