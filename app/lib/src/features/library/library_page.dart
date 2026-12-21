// 片库海报墙（全部 / 电影 / 剧集与番剧）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'collections_page.dart';
import 'downloads_page.dart';
import 'enrich_review_sheet.dart';
import '../stats/viewing_stats_page.dart';
import 'library_health_page.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, required this.onOpenSources});

  final VoidCallback onOpenSources;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  String? _selectedKind;
  bool _enriching = false;

  Future<void> _openDetail(FiraMediaItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaDetailPage(
          initialItem: item,
          onEnrichTap: () => _enrichSingle(item),
        ),
      ),
    );
  }

  Future<void> _enrichSingle(FiraMediaItem item) async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final stats = await ref.read(firaCoreProvider).enrichMediaItem(item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final msg = stats.autoApplied > 0
          ? (isZh ? '已自动更新海报与元数据' : 'Metadata & artwork updated')
          : stats.pendingReview > 0
          ? (isZh ? '已写入待确认候选队列' : 'Added to pending review queue')
          : (isZh ? '未找到匹配元数据' : 'No metadata match found');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _runBatchEnrich() async {
    if (_enriching) return;
    setState(() => _enriching = true);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final msg = isZh
          ? '刮削完成：自动匹配 ${stats.autoApplied}，待确认 ${stats.pendingReview}，未命中 ${stats.noMatch}'
          : 'Enriched: ${stats.autoApplied} applied, ${stats.pendingReview} pending, ${stats.noMatch} unmatched';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _enriching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final itemsAsync = ref.watch(libraryMediaProvider(_selectedKind));
    final pendingCount =
        ref.watch(enrichCandidatesProvider).value?.length ?? 0;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.md,
          ),
          child: Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.navLibrary,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: FiraSpacing.md),
              SegmentedButton<String?>(
                segments: [
                  ButtonSegment(value: null, label: Text(l10n.libraryAll)),
                  ButtonSegment(value: 'movie', label: Text(l10n.libraryMovies)),
                  ButtonSegment(
                    value: 'series',
                    label: Text(l10n.librarySeries),
                  ),
                ],
                selected: {_selectedKind},
                onSelectionChanged: (set) =>
                    setState(() => _selectedKind = set.first),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CollectionsPage(),
                  ),
                ),
                icon: const Icon(Icons.video_collection_outlined, size: 18),
                label: Text(l10n.collectionsTitle),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const DownloadsPage(),
                  ),
                ),
                icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                label: Text(l10n.offlineTitle),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LibraryHealthPage(),
                  ),
                ),
                icon: const Icon(Icons.health_and_safety_outlined, size: 18),
                label: Text(l10n.healthTitle),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ViewingStatsPage(),
                  ),
                ),
                icon: const Icon(Icons.bar_chart_rounded, size: 18),
                label: Text(l10n.statsTitle),
              ),
              OutlinedButton.icon(
                onPressed: _enriching ? null : _runBatchEnrich,
                icon: _enriching
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(isZh ? '刮削元数据' : 'Scrape Metadata'),
              ),
              if (pendingCount > 0)
                FilledButton.tonalIcon(
                  onPressed: () => showEnrichReviewSheet(context),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text(
                    isZh
                        ? '待确认 ($pendingCount)'
                        : 'Pending ($pendingCount)',
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: itemsAsync.when(
            loading: () => const Center(
              child: FiraMascot(pose: FiraMascotPose.flying, size: 112),
            ),
            error: (err, _) => FiraEmptyState(
              pose: FiraMascotPose.shocked,
              title: l10n.navLibrary,
              body: err.toString(),
            ),
            data: (items) {
              if (items.isEmpty) {
                return FiraEmptyState(
                  pose: FiraMascotPose.sad,
                  title: l10n.sourcesEmpty,
                  primaryAction: FilledButton.icon(
                    onPressed: widget.onOpenSources,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(l10n.actionAddSource),
                  ),
                );
              }
              return GridView.builder(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  gutter,
                  FiraSpacing.xxl,
                ),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 196,
                  childAspectRatio: 0.58,
                  mainAxisSpacing: FiraSpacing.lg,
                  crossAxisSpacing: FiraSpacing.md,
                ),
                itemCount: items.length,
                itemBuilder: (context, idx) => PosterCard(
                  item: items[idx],
                  onTap: () => _openDetail(items[idx]),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
