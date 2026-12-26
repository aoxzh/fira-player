// Extracted episode card and cast tile widgets for `DirectItemDetailPage`.
// Uses static `FiraSurfaceCard` surfaces (zero BackdropFilter on scrollable cards).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

Widget directDetailNetImg(
  String? url,
  Widget fallback, {
  int cacheWidth = 480,
}) => url != null && url.isNotEmpty
    ? Image.network(
        url,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => fallback,
      )
    : fallback;

class DirectEpisodeCard extends StatelessWidget {
  const DirectEpisodeCard({
    super.key,
    required this.episode,
    required this.episodeCode,
    required this.runtimeLabel,
    required this.onTap,
    required this.onPlay,
  });

  final FiraDirectMediaItem episode;
  final String episodeCode;
  final String runtimeLabel;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final progress = episode.progressFraction;
    return FiraSurfaceCard(
      key: Key('direct_episode_card_${episode.remoteId}'),
      margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
      padding: const EdgeInsets.all(FiraSpacing.sm),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(FiraRadius.control),
          onTap: onTap,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.sm),
                child: SizedBox(
                  width: 136,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surfaceVariant,
                          ),
                          child: directDetailNetImg(
                            episode.backdropUrl ?? episode.posterUrl,
                            Center(
                              child: Icon(
                                Icons.tv_rounded,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            cacheWidth: 320,
                          ),
                        ),
                        if (episode.isWatched)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: FiraPalette.oledBackground.withValues(
                                  alpha: 0.78,
                                ),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.check_rounded,
                                size: 12,
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        if (progress > 0.02 && !episode.isWatched)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor: colors.scrim,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                colors.accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (episodeCode.isNotEmpty) ...[
                          FiraMetaTag(label: episodeCode),
                          const SizedBox(width: FiraSpacing.xs + 2),
                        ],
                        if (runtimeLabel.isNotEmpty)
                          Text(
                            runtimeLabel,
                            style: tt.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      episode.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (episode.overview?.trim().isNotEmpty ?? false)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          episode.overview!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                key: Key('direct_episode_play_${episode.remoteId}'),
                tooltip: AppLocalizations.of(context).directPlayEpisodeTooltip,
                onPressed: onPlay,
                icon: const Icon(Icons.play_circle_filled_rounded, size: 30),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DirectPersonTile extends StatelessWidget {
  const DirectPersonTile({super.key, required this.person});

  final FiraDirectPerson person;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final initials = person.name.trim().isNotEmpty
        ? person.name.trim().substring(0, 1).toUpperCase()
        : '?';
    return SizedBox(
      width: 78,
      child: Column(
        children: [
          ClipOval(
            child: SizedBox(
              width: 58,
              height: 58,
              child: directDetailNetImg(
                person.imageUrl,
                DecoratedBox(
                  decoration: BoxDecoration(color: colors.surfaceVariant),
                  child: Center(
                    child: Text(
                      initials,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                cacheWidth: 160,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            person.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: tt.labelSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          if (person.role?.trim().isNotEmpty ?? false)
            Text(
              person.role!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: tt.labelSmall?.copyWith(
                fontSize: 10,
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
