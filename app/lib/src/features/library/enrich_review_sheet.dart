// 刮削待人工确认队列自适应弹窗（TMDB / Bangumi 候选比对与一键采纳/忽略）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';

/// 打开刮削待确认候选队列自适应弹窗。
Future<void> showEnrichReviewSheet(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l10n.workbenchFilterPendingReview,
    subtitle: l10n.workbenchSubtitle,
    sideSheetWidth: 440,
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
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final candidatesAsync = ref.watch(enrichCandidatesProvider);

    return candidatesAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(FiraSpacing.xxl),
          child: FiraMascot(pose: FiraMascotPose.flying, size: 88),
        ),
      ),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: FiraEmptyState(
          pose: FiraMascotPose.shocked,
          title: l10n.syncLastError,
          body: err.toString(),
        ),
      ),
      data: (candidates) {
        if (candidates.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: FiraEmptyState(
              pose: FiraMascotPose.cheering,
              title: l10n.workbenchEmpty,
              body: l10n.workbenchSubtitle,
            ),
          );
        }
        return ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.all(FiraSpacing.lg),
          itemCount: candidates.length,
          separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.md),
          itemBuilder: (context, idx) {
            final c = candidates[idx];
            final busy = _busyIds.contains(c.id);
            final pct = (c.confidence * 100).round().clamp(0, 100);
            return FiraSurfaceCard(
              key: Key('enrich_review_card_${c.id}'),
              padding: const EdgeInsets.all(FiraSpacing.md + 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      FiraMetaTag(label: c.provider.toUpperCase()),
                      const SizedBox(width: FiraSpacing.xs + 2),
                      FiraMetaTag(
                        label: '$pct%',
                        tone: pct >= 85
                            ? FiraMetaTagTone.success
                            : FiraMetaTagTone.neutral,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Icon(
                        Icons.movie_outlined,
                        size: 14,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Expanded(
                        child: Text(
                          c.mediaTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Text(
                    c.year != null ? '${c.title} (${c.year})' : c.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (c.originalTitle != null &&
                      c.originalTitle!.isNotEmpty &&
                      c.originalTitle != c.title)
                    Padding(
                      padding: const EdgeInsets.only(top: FiraSpacing.xxs),
                      child: Text(
                        c.originalTitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (c.overview != null && c.overview!.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: FiraSpacing.xs + 2),
                      child: Text(
                        c.overview!.trim(),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                    ),
                  const SizedBox(height: FiraSpacing.md),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      TextButton(
                        onPressed: busy ? null : () => _resolve(c, false),
                        child: Text(l10n.workbenchDismiss),
                      ),
                      FilledButton.icon(
                        onPressed: busy ? null : () => _resolve(c, true),
                        icon: busy
                            ? const SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.check_rounded, size: 17),
                        label: Text(l10n.workbenchAccept),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
