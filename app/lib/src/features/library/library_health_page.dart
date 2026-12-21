// 媒体库健康检查与重复片源清理页（重复版本 / 缺失海报 / 未匹配元数据 / 失效文件）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

class LibraryHealthPage extends ConsumerStatefulWidget {
  const LibraryHealthPage({super.key});

  @override
  ConsumerState<LibraryHealthPage> createState() => _LibraryHealthPageState();
}

class _LibraryHealthPageState extends ConsumerState<LibraryHealthPage> {
  bool _busy = false;

  String _formatSize(int bytes) {
    if (bytes <= 0) return '—';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    return '${(bytes / mb).toStringAsFixed(0)} MB';
  }

  void _refreshAll() {
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(healthSummaryProvider);
    ref.invalidate(healthDuplicatesProvider);
    ref.invalidate(healthIssuesProvider('missing_poster'));
    ref.invalidate(healthIssuesProvider('unmatched_metadata'));
    ref.invalidate(healthIssuesProvider('missing_file'));
  }

  Future<void> _removeDuplicate(
    FiraDuplicateVideoEntry entry, {
    required bool deleteFromDisk,
  }) async {
    final l10n = AppLocalizations.of(context);
    if (deleteFromDisk) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.healthDeleteConfirmTitle),
          content: Text('${l10n.healthDeleteConfirmBody}\n\n${entry.path}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.connectCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l10n.healthDeleteFile),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(firaCoreProvider)
          .healthRemoveFile(
            fileId: entry.fileId,
            deleteFromDisk: deleteFromDisk,
          );
      _refreshAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pruneMissing() async {
    setState(() => _busy = true);
    try {
      final removed = await ref.read(firaCoreProvider).healthPruneMissing();
      _refreshAll();
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('${AppLocalizations.of(context).healthPruneMissing}: $removed')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enrichItem(int itemId) async {
    setState(() => _busy = true);
    try {
      await ref.read(firaCoreProvider).enrichMediaItem(itemId);
      _refreshAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final summary =
        ref.watch(healthSummaryProvider).asData?.value ??
        const FiraHealthSummary();

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.healthTitle),
          actions: [
            IconButton(
              tooltip: l10n.connectRefresh,
              onPressed: _busy ? null : _refreshAll,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: '${l10n.healthDuplicates} (${summary.duplicateGroupCount})'),
              Tab(
                text:
                    '${l10n.healthMissingPosters} (${summary.missingPosterCount + summary.unmatchedMetadataCount})',
              ),
              Tab(text: '${l10n.healthMissingFiles} (${summary.missingFileCount})'),
            ],
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                FiraSpacing.md,
                FiraSpacing.lg,
                FiraSpacing.sm,
              ),
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  TechBadge(
                    label: '${l10n.healthDuplicates}: ${summary.duplicateGroupCount}',
                    tone: summary.duplicateGroupCount > 0
                        ? TechBadgeTone.gold
                        : TechBadgeTone.neutral,
                  ),
                  TechBadge(
                    label: '${l10n.healthMissingPosters}: ${summary.missingPosterCount}',
                    tone: summary.missingPosterCount > 0
                        ? TechBadgeTone.cyan
                        : TechBadgeTone.neutral,
                  ),
                  TechBadge(
                    label: '${l10n.healthUnmatched}: ${summary.unmatchedMetadataCount}',
                    tone: summary.unmatchedMetadataCount > 0
                        ? TechBadgeTone.cyan
                        : TechBadgeTone.neutral,
                  ),
                  TechBadge(
                    label: '${l10n.healthMissingFiles}: ${summary.missingFileCount}',
                    tone: summary.missingFileCount > 0
                        ? TechBadgeTone.flame
                        : TechBadgeTone.neutral,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.outline),
            Expanded(
              child: TabBarView(
                children: [
                  _buildDuplicatesTab(l10n, colors),
                  _buildMetadataTab(l10n, colors),
                  _buildMissingFilesTab(l10n, colors),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDuplicatesTab(AppLocalizations l10n, FiraColors colors) {
    final dupsAsync = ref.watch(healthDuplicatesProvider);
    return dupsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (groups) {
        if (groups.isEmpty) {
          return Center(
            child: Text(
              l10n.healthAllGood,
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          itemCount: groups.length,
          itemBuilder: (context, index) {
            final group = groups[index];
            return Card(
              margin: const EdgeInsets.only(bottom: FiraSpacing.md),
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.year != null
                          ? '${group.title} (${group.year})'
                          : group.title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    for (final entry in group.entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Wrap(
                          spacing: FiraSpacing.xs,
                          runSpacing: FiraSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (entry.suggestedKeep)
                              TechBadge(
                                label: l10n.healthRecommendedKeep,
                                tone: TechBadgeTone.gold,
                              ),
                            if (entry.resolutionBadge != null)
                              TechBadge(
                                label: entry.resolutionBadge!,
                                tone: TechBadgeTone.cyan,
                              ),
                            if (entry.hdrBadge != null)
                              TechBadge(
                                label: entry.hdrBadge!,
                                tone: TechBadgeTone.flame,
                              ),
                            if (entry.videoCodec != null)
                              TechBadge(
                                label: entry.videoCodec!.toUpperCase(),
                                tone: TechBadgeTone.neutral,
                              ),
                            Text(_formatSize(entry.sizeBytes)),
                          ],
                        ),
                        subtitle: Text(
                          '${entry.sourceName} · ${entry.path}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Wrap(
                          spacing: 0,
                          children: [
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _removeDuplicate(
                                      entry,
                                      deleteFromDisk: false,
                                    ),
                              child: Text(l10n.healthRemoveEntry),
                            ),
                            if (!entry.suggestedKeep)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _removeDuplicate(
                                        entry,
                                        deleteFromDisk: true,
                                      ),
                                child: Text(
                                  l10n.healthDeleteFile,
                                  style: TextStyle(color: colors.danger),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMetadataTab(AppLocalizations l10n, FiraColors colors) {
    final posters =
        ref.watch(healthIssuesProvider('missing_poster')).asData?.value ??
        const <FiraHealthIssueItem>[];
    final unmatched =
        ref.watch(healthIssuesProvider('unmatched_metadata')).asData?.value ??
        const <FiraHealthIssueItem>[];
    final combined = <int, FiraHealthIssueItem>{};
    for (final item in [...posters, ...unmatched]) {
      combined.putIfAbsent(item.itemId, () => item);
    }
    final list = combined.values.toList();
    if (list.isEmpty) {
      return Center(
        child: Text(
          l10n.healthAllGood,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      itemCount: list.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: colors.outline),
      itemBuilder: (context, index) {
        final item = list[index];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            item.year != null ? '${item.title} (${item.year})' : item.title,
          ),
          subtitle: Text(
            item.path.isEmpty ? item.detail : '${item.detail} · ${item.path}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: FilledButton.tonal(
            onPressed: _busy ? null : () => _enrichItem(item.itemId),
            child: Text(l10n.healthEnrichItem),
          ),
        );
      },
    );
  }

  Widget _buildMissingFilesTab(AppLocalizations l10n, FiraColors colors) {
    final missingAsync = ref.watch(healthIssuesProvider('missing_file'));
    return missingAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('$e')),
      data: (items) {
        if (items.isEmpty) {
          return Center(
            child: Text(
              l10n.healthAllGood,
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
            ),
          );
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _pruneMissing,
                  icon: const Icon(Icons.cleaning_services_rounded, size: 18),
                  label: Text(l10n.healthPruneMissing),
                ),
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
                itemCount: items.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: colors.outline),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.broken_image_outlined,
                      color: colors.danger,
                    ),
                    title: Text(item.title),
                    subtitle: Text(
                      item.path.isEmpty ? item.detail : item.path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}