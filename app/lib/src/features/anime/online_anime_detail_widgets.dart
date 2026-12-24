// Visual helper widgets extracted from `online_anime_detail_page.dart` to keep
// every feature file concise (<= 850 lines) and modular.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_service.dart';

class AnimeDetailPosterCover extends StatelessWidget {
  const AnimeDetailPosterCover({super.key, required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final hasUrl = url != null && url!.trim().isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.md),
      child: Container(
        width: 108,
        height: 162,
        color: colors.surfaceVariant,
        child: hasUrl
            ? Image.network(
                url!,
                width: 108,
                height: 162,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
                cacheWidth: 320,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    color: colors.onSurfaceVariant,
                    size: 32,
                  ),
                ),
              )
            : Center(
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.onSurfaceVariant,
                  size: 32,
                ),
              ),
      ),
    );
  }
}

class AnimeEnrichedEpisodeTile extends StatelessWidget {
  const AnimeEnrichedEpisodeTile({
    super.key,
    required this.episode,
    required this.meta,
    required this.isLastWatched,
    required this.disabled,
    required this.onTap,
  });

  final KazumiEpisode episode;
  final BangumiEpisodeMeta? meta;
  final bool isLastWatched;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final headline = meta != null ? meta!.formattedHeadline() : episode.name;
    final metadataLine = [
      if (meta?.airDate != null && meta!.airDate!.isNotEmpty) meta!.airDate!,
      if (meta?.duration != null && meta!.duration!.isNotEmpty)
        meta!.duration!,
    ].join(' · ');

    return RepaintBoundary(
      child: Material(
        color: isLastWatched
            ? colors.accentSoft
            : colors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: disabled ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TechBadge(
                      label: episode.name,
                      tone: isLastWatched
                          ? TechBadgeTone.flame
                          : TechBadgeTone.neutral,
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: isLastWatched
                              ? colors.accent
                              : Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (metadataLine.isNotEmpty) ...[
                      const SizedBox(width: FiraSpacing.sm),
                      Text(
                        metadataLine,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(width: FiraSpacing.xs),
                    Icon(
                      Icons.play_circle_outline_rounded,
                      size: 20,
                      color: isLastWatched
                          ? colors.accent
                          : colors.onSurfaceVariant,
                    ),
                  ],
                ),
                if (meta?.summary != null && meta!.summary!.isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    meta!.summary!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
