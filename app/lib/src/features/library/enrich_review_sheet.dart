// 刮削待人工确认队列弹窗（TMDB / Bangumi 候选比对与一键采纳/忽略）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';

/// 打开刮削待确认候选队列弹窗。
Future<void> showEnrichReviewSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _EnrichReviewSheetBody(),
  );
}

class _EnrichReviewSheetBody extends ConsumerStatefulWidget {
  const _EnrichReviewSheetBody();

  @override
  ConsumerState<_EnrichReviewSheetBody> createState() =>
      _EnrichReviewSheetBodyState();
}

class _EnrichReviewSheetBodyState
    extends ConsumerState<_EnrichReviewSheetBody> {
  final Set<int> _busyIds = <int>{};

  Future<void> _resolve(FiraEnrichCandidate candidate, bool accept) async {
    setState(() => _busyIds.add(candidate.id));
    try {
      await ref
          .read(firaCoreProvider)
          .resolveEnrichCandidate(candidate.id, accept: accept);
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(candidate.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final candidatesAsync = ref.watch(enrichCandidatesProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (context, scrollController) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                0,
                FiraSpacing.lg,
                FiraSpacing.md,
              ),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: colors.flameGold),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      isZh ? '待人工确认元数据' : 'Pending Metadata Matches',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: candidatesAsync.when(
                loading: () => const Center(
                  child: FiraMascot(pose: FiraMascotPose.flying, size: 96),
                ),
                error: (err, _) => FiraEmptyState(
                  pose: FiraMascotPose.shocked,
                  title: isZh ? '加载失败' : 'Failed to load',
                  body: err.toString(),
                ),
                data: (candidates) {
                  if (candidates.isEmpty) {
                    return FiraEmptyState(
                      pose: FiraMascotPose.cheering,
                      title: isZh ? '暂无待确认条目' : 'All caught up!',
                      body: isZh
                          ? '高置信度刮削结果已自动匹配，若片库仍有缺失可点击「刮削元数据」。'
                          : 'High-confidence matches are applied automatically.',
                    );
                  }
                  return ListView.separated(
                    controller: scrollController,
                    padding: const EdgeInsets.all(FiraSpacing.lg),
                    itemCount: candidates.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: FiraSpacing.md),
                    itemBuilder: (context, idx) {
                      final c = candidates[idx];
                      final busy = _busyIds.contains(c.id);
                      final pct = (c.confidence * 100).round();
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(FiraSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  TechBadge(
                                    label: c.provider.toUpperCase(),
                                    tone: c.provider == 'bangumi'
                                        ? TechBadgeTone.flame
                                        : TechBadgeTone.cyan,
                                  ),
                                  const SizedBox(width: FiraSpacing.xs),
                                  TechBadge(
                                    label: '$pct%',
                                    tone: TechBadgeTone.gold,
                                  ),
                                  const SizedBox(width: FiraSpacing.sm),
                                  Expanded(
                                    child: Text(
                                      '${isZh ? '本地' : 'Local'}: ${c.mediaTitle}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: FiraSpacing.sm),
                              Text(
                                c.year != null
                                    ? '${c.title} (${c.year})'
                                    : c.title,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              if (c.originalTitle != null &&
                                  c.originalTitle!.isNotEmpty &&
                                  c.originalTitle != c.title)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    c.originalTitle!,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              if (c.overview != null &&
                                  c.overview!.trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: FiraSpacing.xs,
                                  ),
                                  child: Text(
                                    c.overview!.trim(),
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                              const SizedBox(height: FiraSpacing.md),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: busy
                                        ? null
                                        : () => _resolve(c, false),
                                    child: Text(isZh ? '忽略' : 'Dismiss'),
                                  ),
                                  const SizedBox(width: FiraSpacing.sm),
                                  FilledButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () => _resolve(c, true),
                                    icon: busy
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.check_rounded,
                                            size: 18,
                                          ),
                                    label: Text(isZh ? '采纳匹配' : 'Accept'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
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
