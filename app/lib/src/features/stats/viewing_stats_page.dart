// 观影统计页：累计观影时长、电影/剧集规模、4K/HDR 占比与最近观看记录。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../library/media_detail_page.dart';

class ViewingStatsPage extends ConsumerWidget {
  const ViewingStatsPage({super.key});

  String _fmtDuration(int ms) {
    final totalMinutes = (ms / 60000).floor();
    final hours = totalMinutes ~/ 60;
    final mins = totalMinutes % 60;
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '0 GB';
    const tb = 1024 * 1024 * 1024 * 1024;
    const gb = 1024 * 1024 * 1024;
    if (bytes >= tb) return '${(bytes / tb).toStringAsFixed(2)} TB';
    return '${(bytes / gb).toStringAsFixed(1)} GB';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final statsAsync = ref.watch(viewingStatsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.statsTitle)),
      body: statsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (stats) {
          final tiles = [
            (
              Icons.schedule_rounded,
              l10n.statsWatchTime,
              _fmtDuration(stats.totalWatchMs),
              colors.flameGold,
            ),
            (
              Icons.movie_rounded,
              l10n.statsMovies,
              '${stats.totalMovies}',
              colors.cinemaCyan,
            ),
            (
              Icons.tv_rounded,
              l10n.statsSeries,
              '${stats.totalSeries}',
              colors.cinemaCyan,
            ),
            (
              Icons.video_library_rounded,
              l10n.statsEpisodes,
              '${stats.totalEpisodes}',
              colors.onSurfaceVariant,
            ),
            (
              Icons.check_circle_outline_rounded,
              l10n.statsWatched,
              '${stats.watchedCount}',
              colors.flameGold,
            ),
            (
              Icons.favorite_rounded,
              l10n.statsFavorites,
              '${stats.favoriteCount}',
              colors.danger,
            ),
            (
              Icons.hd_rounded,
              l10n.stats4kHdr,
              '${stats.uhd4kCount} / ${stats.hdrCount}',
              colors.cinemaCyan,
            ),
            (
              Icons.storage_rounded,
              l10n.statsLibrarySize,
              _fmtSize(stats.totalLibraryBytes),
              colors.onSurfaceVariant,
            ),
          ];

          return ListView(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            children: [
              Wrap(
                spacing: FiraSpacing.md,
                runSpacing: FiraSpacing.md,
                children: [
                  for (final t in tiles)
                    SizedBox(
                      width: 190,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(FiraSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(t.$1, color: t.$4, size: 20),
                              const SizedBox(height: FiraSpacing.xs),
                              Text(
                                t.$3,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                t.$2,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.xl),
              Text(
                l10n.statsRecentWatched,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: FiraSpacing.sm),
              if (stats.recentWatched.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
                  child: Text(
                    l10n.statsEmpty,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (final item in stats.recentWatched)
                  Card(
                    margin: const EdgeInsets.only(bottom: FiraSpacing.xs),
                    child: ListTile(
                      leading: Icon(
                        item.isWatched
                            ? Icons.check_circle_rounded
                            : Icons.play_circle_outline_rounded,
                        color: item.isWatched
                            ? colors.flameGold
                            : colors.cinemaCyan,
                      ),
                      title: Text(item.title),
                      subtitle: Text(
                        [
                          if (item.year != null) '${item.year}',
                          if (item.resolutionBadge != null)
                            item.resolutionBadge!,
                          if (item.hdrBadge != null) item.hdrBadge!,
                        ].join(' · '),
                      ),
                      trailing: item.isWatched
                          ? TechBadge(
                              label: l10n.statsWatched,
                              tone: TechBadgeTone.gold,
                            )
                          : null,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => MediaDetailPage(initialItem: item),
                        ),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}