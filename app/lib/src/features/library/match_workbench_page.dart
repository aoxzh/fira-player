// TMM + fnOS Video Match Workbench Page.
// Displays unmatched, pending-review, and missing-poster items with raw NAS
// file paths, smart-parsed title/season/episode guesses, 1-click candidate
// acceptance, live Fix Match picker, batch auto-scrape, and Kodi/TMM `.nfo`
// bundle export — built strictly with Obsidian Cinema UI Kit primitives.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../rust/frb_generated.dart';
import '../../theme/theme.dart';
import 'fix_match_dialog.dart';
import 'media_detail_hero.dart';

/// Query key for [matchWorkbenchItemsProvider].
typedef MatchWorkbenchQuery = ({int? sourceId, String filter});

final matchWorkbenchItemsProvider =
    FutureProvider.family<List<FiraMatchWorkbenchItem>, MatchWorkbenchQuery>((
      ref,
      query,
    ) async {
      ref.watch(libraryRefreshTickProvider);
      final core = ref.read(firaCoreProvider);
      if (core is FiraLibraryBridgeHooks) {
        final hooked = (core as FiraLibraryBridgeHooks)
            .onListUnmatchedOrLowConfidenceItems(
              sourceId: query.sourceId,
              filter: query.filter,
              limit: 200,
              offset: 0,
            );
        if (hooked != null) return hooked;
      }
      if (core.nativeAvailable && RustLib.instance.initialized) {
        return core.listUnmatchedOrLowConfidenceItems(
          sourceId: query.sourceId,
          filter: query.filter,
          limit: 200,
          offset: 0,
        );
      }
      return const [];
    });

/// TMM + fnOS Smart Recognition & Match Workbench screen.
class MatchWorkbenchPage extends ConsumerStatefulWidget {
  const MatchWorkbenchPage({
    super.key,
    this.initialSourceId,
    this.initialFilter = 'all',
  });

  final int? initialSourceId;
  final String initialFilter;

  @override
  ConsumerState<MatchWorkbenchPage> createState() => _MatchWorkbenchPageState();
}

class _MatchWorkbenchPageState extends ConsumerState<MatchWorkbenchPage> {
  int? _selectedSourceId;
  late String _selectedFilter;
  bool _writeNfo = false;
  bool _scraping = false;
  bool _exportingBatchNfo = false;
  int? _busyItemId;

  @override
  void initState() {
    super.initState();
    _selectedSourceId = widget.initialSourceId;
    _selectedFilter = widget.initialFilter;
  }

  MatchWorkbenchQuery get _query =>
      (sourceId: _selectedSourceId, filter: _selectedFilter);

  void _refresh() {
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(matchWorkbenchItemsProvider(_query));
    ref.invalidate(enrichCandidatesProvider);
    ref.invalidate(healthSummaryProvider);
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _runBatchAutoScrape(AppLocalizations l10n) async {
    if (_scraping || _exportingBatchNfo) return;
    setState(() => _scraping = true);
    try {
      final report = await ref
          .read(firaCoreProvider)
          .batchAutoScrapeUnmatched(
            sourceId: _selectedSourceId,
            writeNfo: _writeNfo,
            limit: 200,
          );
      _refresh();
      final nfoPart = report.nfoWritten > 0
          ? l10n.workbenchSmartScrapeNfoSuffix(report.nfoWritten)
          : '';
      _showMessage(
        '${l10n.workbenchSmartScrapeSummary(report.processed, report.autoApplied, report.pendingReview, report.noMatch)}$nfoPart',
      );
    } catch (e) {
      _showMessage('$e');
    } finally {
      if (mounted) setState(() => _scraping = false);
    }
  }

  Future<void> _runBatchWriteNfo(AppLocalizations l10n) async {
    if (_scraping || _exportingBatchNfo) return;
    setState(() => _exportingBatchNfo = true);
    try {
      final report = await ref
          .read(firaCoreProvider)
          .batchWriteNfo(
            sourceId: _selectedSourceId,
            overwrite: false,
            includeEpisodes: true,
            includeArtwork: true,
          );
      _showMessage(
        l10n.workbenchBatchNfoSummary(
          report.written,
          report.skipped,
          report.episodesWritten,
          report.artworkWritten,
        ),
      );
    } catch (e) {
      _showMessage('$e');
    } finally {
      if (mounted) setState(() => _exportingBatchNfo = false);
    }
  }

  Future<void> _acceptTopCandidate(
    FiraMatchWorkbenchItem item,
    AppLocalizations l10n,
  ) async {
    final top = item.topCandidate;
    if (top == null || _busyItemId != null) return;
    setState(() => _busyItemId = item.itemId);
    final core = ref.read(firaCoreProvider);
    try {
      FiraApplyEnrichResult? applied;
      if (core is FiraLibraryBridgeHooks) {
        final hooked = (core as FiraLibraryBridgeHooks).onApplyEnrichCandidate(
          item.itemId,
          provider: top.provider,
          externalId: top.providerId,
          targetKind: top.mediaKind,
          applyToSeries: true,
          writeNfo: _writeNfo,
        );
        if (hooked != null) {
          applied = await hooked;
        }
      } else if (core.nativeAvailable && RustLib.instance.initialized) {
        applied = await core.applyEnrichCandidate(
          item.itemId,
          provider: top.provider,
          externalId: top.providerId,
          targetKind: top.mediaKind,
          applyToSeries: true,
          writeNfo: _writeNfo,
        );
      }
      if (applied == null) {
        await core.resolveEnrichCandidate(top.id, accept: true);
      }
      _refresh();
      _showMessage(l10n.workbenchMatchApplied(applied?.title ?? top.title));
    } catch (e) {
      _showMessage('$e');
    } finally {
      if (mounted) setState(() => _busyItemId = null);
    }
  }

  Future<void> _dismissTopCandidate(FiraMatchWorkbenchItem item) async {
    final top = item.topCandidate;
    if (top == null || _busyItemId != null) return;
    setState(() => _busyItemId = item.itemId);
    try {
      await ref
          .read(firaCoreProvider)
          .resolveEnrichCandidate(top.id, accept: false);
      _refresh();
    } catch (e) {
      _showMessage('$e');
    } finally {
      if (mounted) setState(() => _busyItemId = null);
    }
  }

  Future<void> _openPickMatch(
    FiraMatchWorkbenchItem item,
    AppLocalizations l10n,
  ) async {
    final syntheticItem = FiraMediaItem(
      id: item.itemId,
      uid: 'workbench-${item.itemId}',
      kind: item.mediaKind,
      title: item.title,
      originalTitle: item.originalTitle,
      year: item.year,
      durationMs: 0,
      posterPath: item.posterPath,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );
    final query = item.parsedTitleGuess.trim().isNotEmpty
        ? item.parsedTitleGuess.trim()
        : item.title;
    final result = await showFixMatchDialog(
      context,
      item: syntheticItem,
      initialQuery: query,
      initialYear: item.parsedYearGuess ?? item.year,
      initialKind: item.mediaKind,
      rawFilePath: item.filePath,
      initialWriteNfo: _writeNfo,
      autoSearchOnOpen: true,
    );
    if (result != null && mounted) {
      _refresh();
      _showMessage(l10n.workbenchMatchUpdated(result.title));
    }
  }

  Future<void> _exportItemNfo(
    FiraMatchWorkbenchItem item,
    AppLocalizations l10n,
  ) async {
    if (_busyItemId != null) return;
    setState(() => _busyItemId = item.itemId);
    try {
      final report = await ref
          .read(firaCoreProvider)
          .writeNfoBundleForItem(
            item.itemId,
            overwrite: true,
            includeEpisodes: true,
            includeArtwork: true,
          );
      _showMessage(l10n.workbenchExportedNfo(report.mainNfoPath));
    } catch (e) {
      _showMessage('$e');
    } finally {
      if (mounted) setState(() => _busyItemId = null);
    }
  }

  String _formatParsedGuess(FiraMatchWorkbenchItem item) {
    final base = item.parsedTitleGuess.trim().isNotEmpty
        ? item.parsedTitleGuess.trim()
        : item.title;
    final buf = StringBuffer(base);
    if (item.parsedSeason != null || item.parsedEpisode != null) {
      final s = (item.parsedSeason ?? 1).toString().padLeft(2, '0');
      final e = item.parsedEpisode != null
          ? 'E${item.parsedEpisode!.toString().padLeft(2, '0')}'
          : '';
      buf.write(' · S$s$e');
    }
    if (item.parsedYearGuess != null) {
      buf.write(' (${item.parsedYearGuess})');
    }
    return buf.toString();
  }

  (String, FiraMetaTagTone) _statusBadge(
    String status,
    AppLocalizations l10n,
  ) => switch (status) {
    'unmatched' => (l10n.workbenchFilterUnmatched, FiraMetaTagTone.danger),
    'pending_review' => (
      l10n.workbenchFilterPendingReview,
      FiraMetaTagTone.accent,
    ),
    'missing_poster' => (
      l10n.workbenchFilterMissingPoster,
      FiraMetaTagTone.neutral,
    ),
    _ => (l10n.workbenchStatusMatched, FiraMetaTagTone.success),
  };

  String _filterLabel(String filter, AppLocalizations l10n) => switch (filter) {
    'unmatched' => l10n.workbenchFilterUnmatched,
    'pending_review' => l10n.workbenchFilterPendingReview,
    'missing_poster' => l10n.workbenchFilterMissingPoster,
    _ => l10n.workbenchFilterAll,
  };

  String _kindLabel(String kind, AppLocalizations l10n) => switch (kind) {
    'series' => l10n.librarySeries,
    'anime' => l10n.libraryAnime,
    _ => l10n.libraryMovies,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final sources =
        ref.watch(sourcesProvider).asData?.value ?? const <FiraSource>[];
    final itemsAsync = ref.watch(matchWorkbenchItemsProvider(_query));
    final items = itemsAsync.asData?.value ?? const <FiraMatchWorkbenchItem>[];
    final canPop = Navigator.of(context).canPop();
    final hasSelectedSource =
        _selectedSourceId != null &&
        sources.any((s) => s.id == _selectedSourceId);
    final dropdownValue = hasSelectedSource ? _selectedSourceId : null;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FiraPageHeader(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.md,
              ),
              leading: canPop
                  ? IconButton(
                      tooltip: l10n.connectClose,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  : null,
              title: l10n.workbenchTitle,
              subtitle: l10n.workbenchSubtitle,
              actions: [
                IconButton(
                  key: const Key('workbench_refresh_btn'),
                  tooltip: l10n.connectRefresh,
                  onPressed: (_scraping || _exportingBatchNfo)
                      ? null
                      : _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: FiraSurfaceCard(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 160,
                            maxWidth: 260,
                          ),
                          child: DropdownButtonFormField<int?>(
                            key: const Key('workbench_source_dropdown'),
                            initialValue: dropdownValue,
                            isDense: true,
                            decoration: InputDecoration(
                              labelText: l10n.workbenchSourceLabel,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: FiraSpacing.md,
                                vertical: FiraSpacing.sm,
                              ),
                            ),
                            items: [
                              DropdownMenuItem<int?>(
                                value: null,
                                child: Text(
                                  l10n.workbenchAllSources,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              for (final src in sources)
                                DropdownMenuItem<int?>(
                                  value: src.id,
                                  child: Text(
                                    src.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (val) =>
                                setState(() => _selectedSourceId = val),
                          ),
                        ),
                        for (final f in const [
                          'unmatched',
                          'pending_review',
                          'missing_poster',
                          'all',
                        ])
                          ChoiceChip(
                            key: Key('workbench_filter_$f'),
                            label: Text(_filterLabel(f, l10n)),
                            selected: _selectedFilter == f,
                            onSelected: (_) =>
                                setState(() => _selectedFilter = f),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          key: const Key('workbench_auto_scrape_btn'),
                          onPressed: (_scraping || _exportingBatchNfo)
                              ? null
                              : () => _runBatchAutoScrape(l10n),
                          icon: _scraping
                              ? const SizedBox.square(
                                  dimension: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.auto_awesome_rounded, size: 18),
                          label: Text(l10n.workbenchSmartAutoScrape),
                        ),
                        OutlinedButton.icon(
                          key: const Key('workbench_batch_nfo_btn'),
                          onPressed: (_scraping || _exportingBatchNfo)
                              ? null
                              : () => _runBatchWriteNfo(l10n),
                          icon: _exportingBatchNfo
                              ? const SizedBox.square(
                                  dimension: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.description_outlined,
                                  size: 18,
                                ),
                          label: Text(l10n.workbenchBatchExportNfo),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Switch(
                              key: const Key('workbench_write_nfo_switch'),
                              value: _writeNfo,
                              onChanged: (v) => setState(() => _writeNfo = v),
                            ),
                            Text(
                              l10n.workbenchWriteNfoToggle,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              child: FiraSectionHeader(
                title: _filterLabel(_selectedFilter, l10n),
                count: items.length,
              ),
            ),
            Expanded(
              child: itemsAsync.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (err, _) => Center(
                  child: Padding(
                    padding: EdgeInsets.all(gutter),
                    child: Text(
                      '$err',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colors.danger,
                      ),
                    ),
                  ),
                ),
                data: (rows) {
                  if (rows.isEmpty) {
                    return Center(
                      key: const Key('workbench_empty_state'),
                      child: Padding(
                        padding: EdgeInsets.all(gutter),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.verified_outlined,
                              size: 40,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(height: FiraSpacing.sm),
                            Text(
                              l10n.workbenchEmpty,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      FiraSpacing.xs,
                      gutter,
                      FiraSpacing.xxl,
                    ),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: FiraSpacing.md),
                    itemBuilder: (context, index) => _buildWorkbenchCard(
                      context,
                      rows[index],
                      l10n,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWorkbenchCard(
    BuildContext context,
    FiraMatchWorkbenchItem item,
    AppLocalizations l10n,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final (statusLabel, statusTone) = _statusBadge(item.status, l10n);
    final parsePct = (item.parseConfidence * 100).round().clamp(0, 100);
    final itemBusy = _busyItemId == item.itemId;
    final top = item.topCandidate;

    return FiraSurfaceCard(
      key: Key('workbench_item_${item.itemId}'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.tag),
                child: SizedBox(
                  width: 52,
                  height: 78,
                  child: item.posterPath != null &&
                          item.posterPath!.trim().isNotEmpty
                      ? MediaDetailArtwork(
                          path: item.posterPath,
                          seed: item.title,
                          isBackdrop: false,
                        )
                      : Container(
                          color: colors.surfaceVariant,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.movie_outlined,
                            size: 22,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FiraMetaTag(label: statusLabel, tone: statusTone),
                        FiraMetaTag(label: _kindLabel(item.mediaKind, l10n)),
                        if (item.sourceName != null &&
                            item.sourceName!.trim().isNotEmpty)
                          FiraMetaTag(label: item.sourceName!.trim()),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      item.year != null
                          ? '${item.title} (${item.year})'
                          : item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (item.filePath != null &&
                        item.filePath!.trim().isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xxs),
                      Text(
                        item.filePath!.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(
                          Icons.auto_fix_high_outlined,
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        Text(
                          _formatParsedGuess(item),
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface,
                          ),
                        ),
                        if (item.parsedSecondaryTitle != null &&
                            item.parsedSecondaryTitle!.trim().isNotEmpty)
                          Text(
                            '· ${item.parsedSecondaryTitle!.trim()}',
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        if (parsePct > 0) FiraMetaTag(label: '$parsePct%'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (top != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: BorderRadius.circular(FiraRadius.control),
                border: Border.all(color: colors.hairlineBorder),
              ),
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FiraMetaTag(label: top.provider.toUpperCase()),
                      const SizedBox(width: FiraSpacing.xs),
                      FiraMetaTag(
                        label: '${(top.confidence * 100).round()}%',
                        tone: top.confidence >= 0.85
                            ? FiraMetaTagTone.success
                            : FiraMetaTagTone.neutral,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Flexible(
                        child: Text(
                          top.year != null
                              ? '${top.title} (${top.year})'
                              : top.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    children: [
                      FilledButton.tonalIcon(
                        key: Key('workbench_accept_${item.itemId}'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: itemBusy
                            ? null
                            : () => _acceptTopCandidate(item, l10n),
                        icon: itemBusy
                            ? const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 16),
                        label: Text(l10n.workbenchAccept),
                      ),
                      IconButton(
                        key: Key('workbench_dismiss_${item.itemId}'),
                        visualDensity: VisualDensity.compact,
                        tooltip: l10n.workbenchDismiss,
                        onPressed: itemBusy
                            ? null
                            : () => _dismissTopCandidate(item),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.end,
            children: [
              TextButton.icon(
                key: Key('workbench_export_nfo_${item.itemId}'),
                onPressed: itemBusy ? null : () => _exportItemNfo(item, l10n),
                icon: const Icon(Icons.description_outlined, size: 16),
                label: Text(l10n.workbenchExportNfo),
              ),
              OutlinedButton.icon(
                key: Key('workbench_pick_match_${item.itemId}'),
                onPressed: itemBusy ? null : () => _openPickMatch(item, l10n),
                icon: const Icon(Icons.search_rounded, size: 16),
                label: Text(l10n.workbenchPickMatch),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
