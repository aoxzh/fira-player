// 观影统计页：累计观影时长、电影/剧集规模、4K/HDR 占比与最近观看记录。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_detail_page.dart';

class ViewingStatsPage extends ConsumerWidget {
  const ViewingStatsPage({super.key, this.initialStats});

  /// 可选预注入统计数据（便于单测与离线快照渲染）。
  final FiraViewingStats? initialStats;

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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final bottomPad = MediaQuery.paddingOf(context).bottom + FiraSpacing.xxxl;

    final statsAsync = initialStats != null
        ? AsyncValue.data(initialStats!)
        : ref.watch(viewingStatsProvider);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              leading: canPop
                  ? IconButton(
                      key: const Key('viewing_stats_back_btn'),
                      tooltip: l10n.playerBack,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  : null,
              title: l10n.statsTitle,
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              actions: [
                if (initialStats == null)
                  IconButton(
                    key: const Key('viewing_stats_refresh_btn'),
                    tooltip: l10n.connectRefresh,
                    onPressed: () => ref.invalidate(viewingStatsProvider),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
              ],
            ),
            Expanded(
              child: FiraAnimatedSwitch(
                alignment: Alignment.topCenter,
                child: statsAsync.when(
          loading: () => const Center(
            key: ValueKey('stats_loading'),
            child: FiraMascot(pose: FiraMascotPose.flying, size: 108),
          ),
          error: (e, _) => FiraEmptyState(
            key: const ValueKey('stats_error'),
            pose: FiraMascotPose.shocked,
            title: l10n.statsTitle,
            body: '$e',
          ),
          data: (stats) {
            final tiles = [
              (
                Icons.schedule_rounded,
                l10n.statsWatchTime,
                _fmtDuration(stats.totalWatchMs),
              ),
              (
                Icons.movie_rounded,
                l10n.statsMovies,
                '${stats.totalMovies}',
              ),
              (
                Icons.tv_rounded,
                l10n.statsSeries,
                '${stats.totalSeries}',
              ),
              (
                Icons.video_library_rounded,
                l10n.statsEpisodes,
                '${stats.totalEpisodes}',
              ),
              (
                Icons.check_circle_outline_rounded,
                l10n.statsWatched,
                '${stats.watchedCount}',
              ),
              (
                Icons.favorite_rounded,
                l10n.statsFavorites,
                '${stats.favoriteCount}',
              ),
              (
                Icons.hd_rounded,
                l10n.stats4kHdr,
                '${stats.uhd4kCount} / ${stats.hdrCount}',
              ),
              (
                Icons.storage_rounded,
                l10n.statsLibrarySize,
                _fmtSize(stats.totalLibraryBytes),
              ),
            ];

            final totalItems =
                stats.totalMovies + stats.totalEpisodes + stats.totalSeries;
            final watchedDenom = stats.totalMovies + stats.totalEpisodes;
            final watchedRatio = watchedDenom > 0
                ? (stats.watchedCount / watchedDenom).clamp(0.0, 1.0)
                : (totalItems > 0
                      ? (stats.watchedCount / totalItems).clamp(0.0, 1.0)
                      : 0.0);
            final uhdRatio = totalItems > 0
                ? (stats.uhd4kCount / totalItems).clamp(0.0, 1.0)
                : 0.0;
            final hdrRatio = totalItems > 0
                ? (stats.hdrCount / totalItems).clamp(0.0, 1.0)
                : 0.0;

            return ListView(
              key: const ValueKey('stats_loaded'),
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                bottomPad,
              ),
              children: [
                // Animated library progress breakdown card
                FiraEntrance(
                  staggerIndex: 0,
                  offset: const Offset(0, 10),
                  child: _CinemaProgressOverviewCard(
                    title: zh ? '影院片库规格分布' : 'Cinema Library Overview',
                    rows: [
                      _StatProgressMetric(
                        label: l10n.statsWatched,
                        valueText: watchedDenom > 0
                            ? '${stats.watchedCount} / $watchedDenom'
                            : '${stats.watchedCount}',
                        fraction: watchedRatio,
                        color: colors.accent,
                      ),
                      _StatProgressMetric(
                        label: zh ? '4K 超清占比' : '4K UHD Share',
                        valueText: '${(uhdRatio * 100).round()}%',
                        fraction: uhdRatio,
                        color: colors.accent,
                      ),
                      _StatProgressMetric(
                        label: zh ? 'HDR 杜比视界占比' : 'HDR / Dolby Vision',
                        valueText: '${(hdrRatio * 100).round()}%',
                        fraction: hdrRatio,
                        color: colors.accent,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),

                // Responsive animated stat metric tiles
                LayoutBuilder(
                  builder: (context, constraints) {
                    final maxW = constraints.maxWidth;
                    final cols = maxW >= 720
                        ? 4
                        : (maxW >= 500 ? 3 : 2);
                    const gap = FiraSpacing.sm + 2;
                    final tileW = ((maxW - gap * (cols - 1)) / cols).clamp(
                      120.0,
                      360.0,
                    );
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (int i = 0; i < tiles.length; i++)
                          SizedBox(
                            width: tileW,
                            child: FiraEntrance(
                              staggerIndex: i + 1,
                              offset: const Offset(0, 12),
                              child: _CinemaStatTile(
                                icon: tiles[i].$1,
                                label: tiles[i].$2,
                                value: tiles[i].$3,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),

                const SizedBox(height: FiraSpacing.lg),
                FiraSectionHeader(
                  title: l10n.statsRecentWatched,
                  count: stats.recentWatched.length,
                ),
                const SizedBox(height: FiraSpacing.sm + 2),
                if (stats.recentWatched.isEmpty)
                  FiraEmptyState(
                    pose: FiraMascotPose.sleeping,
                    mascotSize: 112,
                    title: l10n.statsRecentWatched,
                    body: l10n.statsEmpty,
                  )
                else
                  for (int i = 0; i < stats.recentWatched.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      child: FiraEntrance(
                        staggerIndex: i,
                        offset: const Offset(0, 10),
                        child: _RecentWatchedRow(
                          item: stats.recentWatched[i],
                          watchedLabel: l10n.statsWatched,
                          onTap: () => Navigator.of(context).push(
                            FiraCinemaPageRoute<void>(
                              builder: (_) => MediaDetailPage(
                                initialItem: stats.recentWatched[i],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatProgressMetric {
  const _StatProgressMetric({
    required this.label,
    required this.valueText,
    required this.fraction,
    required this.color,
  });

  final String label;
  final String valueText;
  final double fraction;
  final Color color;
}

class _CinemaProgressOverviewCard extends StatelessWidget {
  const _CinemaProgressOverviewCard({
    required this.title,
    required this.rows,
  });

  final String title;
  final List<_StatProgressMetric> rows;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.cinema);

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md + 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = constraints.maxWidth >= 560;
          Widget buildBar(_StatProgressMetric metric) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        metric.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.xs),
                    Text(
                      metric.valueText,
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs + 2),
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: metric.fraction),
                  duration: dur,
                  curve: FiraCurves.cinema,
                  builder: (context, animatedValue, _) {
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      child: SizedBox(
                        height: 6,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(color: colors.surfaceVariant),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: animatedValue.clamp(0.0, 1.0),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: metric.color,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.pill,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FiraSectionHeader(title: title),
              const SizedBox(height: FiraSpacing.sm + 4),
              if (horizontal)
                Row(
                  children: [
                    for (int i = 0; i < rows.length; i++) ...[
                      if (i > 0) const SizedBox(width: FiraSpacing.lg),
                      Expanded(child: buildBar(rows[i])),
                    ],
                  ],
                )
              else
                Column(
                  children: [
                    for (int i = 0; i < rows.length; i++) ...[
                      if (i > 0) const SizedBox(height: FiraSpacing.sm + 2),
                      buildBar(rows[i]),
                    ],
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CinemaStatTile extends StatelessWidget {
  const _CinemaStatTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: colors.onSurfaceVariant, size: 17),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Text(
                  label,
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
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentWatchedRow extends StatelessWidget {
  const _RecentWatchedRow({
    required this.item,
    required this.watchedLabel,
    required this.onTap,
  });

  final FiraMediaItem item;
  final String watchedLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final meta = <String>[
      if (item.year != null) '${item.year}',
      if (item.resolutionBadge != null) item.resolutionBadge!,
      if (item.hdrBadge != null) item.hdrBadge!,
    ];

    return FiraSurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm + 4,
      ),
      child: Row(
        children: [
          Icon(
            item.isWatched
                ? Icons.check_circle_rounded
                : Icons.play_circle_outline_rounded,
            color: item.isWatched ? colors.success : colors.onSurfaceVariant,
            size: 20,
          ),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    meta.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (!item.isWatched && item.progressFraction > 0) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    child: LinearProgressIndicator(
                      value: item.progressFraction,
                      minHeight: 3,
                      backgroundColor: colors.surfaceVariant,
                      valueColor: AlwaysStoppedAnimation(colors.accent),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (item.isWatched) ...[
            const SizedBox(width: FiraSpacing.sm),
            FiraMetaTag(
              label: watchedLabel,
              tone: FiraMetaTagTone.success,
            ),
          ] else ...[
            const SizedBox(width: FiraSpacing.xs),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}
