// Shared Kazumi multi-source live search results & collapsed unavailable source
// widgets (extracted from `kazumi_source_sheet.dart` so every feature file stays
// concise and well under the 1000-line architecture guard).
//
// Features:
// - Hits-first poster grid + per-source filter chips
// - Actionable Cloudflare verification prompt (interactive built-in browser)
// - Clear upstream site/source error attribution ("非 Fira Player 问题")
// - Collapsed unavailable sources bar with Verify / Check in Browser / Retry

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_preview_card.dart';
import 'kazumi_rule_service.dart';
import 'online_anime_cards.dart';

/// Shared state snapshot for a single source row inside the collapsed bar.
class KazumiUnavailableSourceEntry {
  const KazumiUnavailableSourceEntry({
    required this.rule,
    required this.keyword,
    this.error,
  });

  final KazumiRuleModel rule;
  final String keyword;
  final String? error;

  String resolveInspectUrl() => rule.isApiSearch
      ? rule.baseURL
      : rule.searchURL.replaceAll('@keyword', Uri.encodeComponent(keyword));

  AnimeSourceDiagnostic? get diagnostic => error != null
      ? AnimeSourceDiagnostic.diagnose(
          error,
          sourceName: rule.name,
          targetUrl: resolveInspectUrl(),
        )
      : null;

  bool get isCloudflare => diagnostic?.isCloudflare ?? false;
}

/// Collapsed footer bar showing empty / CF-blocked / failed anime sources with
/// honest upstream attribution and 1-tap Verify / Check in Browser / Retry.
class KazumiCollapsedUnavailableSourcesBar extends StatelessWidget {
  const KazumiCollapsedUnavailableSourcesBar({
    super.key,
    required this.entries,
    required this.expanded,
    required this.onToggle,
    required this.onRetry,
    required this.onEditKeyword,
    required this.onOpenBuiltInBrowser,
    this.onVerifyCloudflare,
  });

  final List<KazumiUnavailableSourceEntry> entries;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<String> onRetry;
  final ValueChanged<String> onEditKeyword;
  final ValueChanged<KazumiUnavailableSourceEntry> onOpenBuiltInBrowser;
  final ValueChanged<KazumiUnavailableSourceEntry>? onVerifyCloudflare;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final cfCount = entries.where((e) => e.isCloudflare).length;
    final errCount = entries.where((e) => e.error != null).length;
    final emptyCount = entries.length - errCount;

    final statusSummary = zh
        ? '已折叠 ${entries.length} 个无命中来源（$emptyCount 个无结果${cfCount > 0 ? ' · $cfCount 个需人机验证' : ''}${errCount - cfCount > 0 ? ' · ${errCount - cfCount} 个源站故障' : ''}）'
        : '${entries.length} unmatched sources collapsed ($emptyCount empty${cfCount > 0 ? ' · $cfCount verification needed' : ''}${errCount - cfCount > 0 ? ' · ${errCount - cfCount} source down' : ''})';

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
                    cfCount > 0
                        ? Icons.verified_user_outlined
                        : Icons.filter_list_off_rounded,
                    size: 16,
                    color: cfCount > 0 ? colors.warning : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      statusSummary,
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
            for (final e in entries) _buildRow(context, e, zh, colors, textTheme),
          ],
        ],
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    KazumiUnavailableSourceEntry e,
    bool zh,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    final diag = e.diagnostic;
    final isCf = diag?.isCloudflare ?? false;
    return ListTile(
      dense: true,
      title: Text(
        e.rule.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        diag != null
            ? diag.compactRowLabel(locale: Localizations.localeOf(context))
            : FiraLocaleText.of(
                context,
                en: 'No results',
                zhHans: '无匹配结果',
                zhHant: '無符合結果',
                ja: '一致する結果なし',
              ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: textTheme.labelSmall?.copyWith(
          color: diag == null
              ? colors.onSurfaceVariant
              : (isCf ? colors.warning : colors.danger),
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isCf && onVerifyCloudflare != null)
            TextButton.icon(
              key: Key('anime_row_verify_${e.rule.name}'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => onVerifyCloudflare!(e),
              icon: const Icon(Icons.verified_user_outlined, size: 15),
              label: Text(zh ? '去验证' : 'Verify'),
            ),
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
            tooltip: zh ? '在内置浏览器打开检查' : 'Check in built-in browser',
            onPressed: () => onOpenBuiltInBrowser(e),
            icon: const Icon(Icons.public_rounded, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// Clean inline Kazumi-style streaming multi-source search results panel used
/// directly on `OnlineAnimePage` (hits-first poster grid + filter chips +
/// Cloudflare verification / upstream error attribution + collapsed footer).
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
    this.onVerifyRuleCloudflare,
    this.onCheckRuleInBrowser,
    this.onSwitchOrManageSources,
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
  final void Function(KazumiRuleModel rule, String url)? onVerifyRuleCloudflare;
  final void Function(KazumiRuleModel rule, String url)? onCheckRuleInBrowser;
  final VoidCallback? onSwitchOrManageSources;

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
    final unavailableEntries = [
      for (final g in emptyOrErrorGroups)
        KazumiUnavailableSourceEntry(
          rule: g.rule,
          keyword: widget.query,
          error: g.error,
        ),
    ];
    final cfEntries = unavailableEntries
        .where((e) => e.isCloudflare)
        .toList(growable: false);
    final faultEntries = unavailableEntries
        .where((e) => e.error != null && !e.isCloudflare)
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

        // 1. Hits rendered immediately at the top — OR actionable error attribution when 0 hits
        if (visibleHitGroups.isEmpty && !stillLoading) ...[
          if (cfEntries.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.md),
              child: AnimeSourceErrorCard(
                compact: true,
                diagnostic: cfEntries.first.diagnostic!,
                onVerifyInBuiltInBrowser: widget.onVerifyRuleCloudflare != null
                    ? () => widget.onVerifyRuleCloudflare!(
                        cfEntries.first.rule,
                        cfEntries.first.resolveInspectUrl(),
                      )
                    : null,
                onSwitchSource: widget.onSwitchOrManageSources,
                onRetry: () => widget.onRetryRule(cfEntries.first.rule),
              ),
            )
          else if (faultEntries.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.md),
              child: AnimeSourceErrorCard(
                compact: true,
                diagnostic: faultEntries.first.diagnostic!,
                onSwitchSource: widget.onSwitchOrManageSources,
                onCheckInBuiltInBrowser: widget.onCheckRuleInBrowser != null
                    ? () => widget.onCheckRuleInBrowser!(
                        faultEntries.first.rule,
                        faultEntries.first.resolveInspectUrl(),
                      )
                    : null,
                onRetry: () => widget.onRetryRule(faultEntries.first.rule),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.md),
              child: Text(
                l10n.cmdPaletteEmpty,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ] else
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

        // 2. Empty / CF / upstream-error sources neatly collapsed into ONE footer bar!
        if (unavailableEntries.isNotEmpty)
          KazumiCollapsedUnavailableSourcesBar(
            entries: unavailableEntries,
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
            onOpenBuiltInBrowser: (entry) {
              final url = entry.resolveInspectUrl();
              if (widget.onCheckRuleInBrowser != null) {
                widget.onCheckRuleInBrowser!(entry.rule, url);
              } else if (widget.onVerifyRuleCloudflare != null) {
                widget.onVerifyRuleCloudflare!(entry.rule, url);
              }
            },
            onVerifyCloudflare: widget.onVerifyRuleCloudflare != null
                ? (entry) => widget.onVerifyRuleCloudflare!(
                    entry.rule,
                    entry.resolveInspectUrl(),
                  )
                : null,
          ),
      ],
    );
  }
}

/// Simple keyword edit dialog shared by `KazumiSourceSheet`.
class KazumiSourceKeywordDialog extends StatefulWidget {
  const KazumiSourceKeywordDialog({
    super.key,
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
  State<KazumiSourceKeywordDialog> createState() =>
      _KazumiSourceKeywordDialogState();
}

class _KazumiSourceKeywordDialogState extends State<KazumiSourceKeywordDialog> {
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
