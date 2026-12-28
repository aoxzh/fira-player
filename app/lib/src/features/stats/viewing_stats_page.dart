// 观影统计与历史时间线页（F3：分档案统计、12 周热力图、月度趋势、类型/年代/编码/HDR 分布与可检索观影历史）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_detail_page.dart';
import 'viewing_stats_charts.dart';
import 'viewing_stats_models.dart';
import 'watch_history_timeline.dart';

export 'viewing_stats_charts.dart';
export 'viewing_stats_models.dart';
export 'watch_history_timeline.dart';

class ViewingStatsPage extends ConsumerWidget {
  const ViewingStatsPage({
    super.key,
    this.initialStats,
    this.initialDetailedStats,
  });

  /// 可选预注入基础统计数据（兼容单测与离线快照渲染）。
  final FiraViewingStats? initialStats;

  /// 可选预注入深度统计数据（热力图、月度趋势、分布与观影历史）。
  final FiraDetailedViewingStats? initialDetailedStats;

  String _fmtDuration(int ms) => formatStatsDurationShort(ms);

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
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final bottomPad = MediaQuery.paddingOf(context).bottom + FiraSpacing.xxxl;

    final AsyncValue<FiraDetailedViewingStats> detailedAsync =
        initialDetailedStats != null
        ? AsyncValue.data(initialDetailedStats!)
        : (initialStats != null
              ? AsyncValue.data(
                  FiraDetailedViewingStats.fromLegacySummary(initialStats!),
                )
              : ref.watch(detailedViewingStatsProvider));

    final profileName = detailedAsync.asData?.value.profileName;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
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
                  FiraSpacing.xs,
                ),
                actions: [
                  if (profileName != null && profileName.isNotEmpty)
                    FiraMetaTag(label: profileName),
                  if (initialStats == null && initialDetailedStats == null)
                    IconButton(
                      key: const Key('viewing_stats_refresh_btn'),
                      tooltip: l10n.connectRefresh,
                      onPressed: () {
                        ref.invalidate(detailedViewingStatsProvider);
                        ref.invalidate(viewingStatsProvider);
                      },
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: colors.hairlineBorder,
                  tabs: [
                    Tab(
                      key: const Key('stats_tab_overview'),
                      text: statsL10n(
                        locale,
                        en: 'Analytics',
                        zhHans: '观影分析',
                        zhHant: '觀影分析',
                        ja: '分析',
                      ),
                    ),
                    Tab(
                      key: const Key('stats_tab_history'),
                      text: statsL10n(
                        locale,
                        en: 'Watch History',
                        zhHans: '观影历史',
                        zhHant: '觀影歷史',
                        ja: '視聴履歴',
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: FiraAnimatedSwitch(
                  alignment: Alignment.topCenter,
                  child: detailedAsync.when(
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
                    data: (detailed) => TabBarView(
                      key: const ValueKey('stats_loaded'),
                      children: [
                        _buildOverviewTab(
                          context,
                          l10n,
                          locale,
                          colors,
                          gutter,
                          bottomPad,
                          detailed,
                        ),
                        WatchHistoryTimelineView(
                          entries: detailed.watchHistory,
                          profileId: detailed.profileId,
                          gutter: gutter,
                          bottomPad: bottomPad,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOverviewTab(
    BuildContext context,
    AppLocalizations l10n,
    Locale locale,
    FiraColors colors,
    double gutter,
    double bottomPad,
    FiraDetailedViewingStats detailed,
  ) {
    final stats = detailed.summary;
    final tiles = [
      (
        Icons.schedule_rounded,
        l10n.statsWatchTime,
        _fmtDuration(stats.totalWatchMs),
      ),
      (Icons.movie_rounded, l10n.statsMovies, '${stats.totalMovies}'),
      (Icons.tv_rounded, l10n.statsSeries, '${stats.totalSeries}'),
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
      (Icons.favorite_rounded, l10n.statsFavorites, '${stats.favoriteCount}'),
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
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.md,
        gutter,
        bottomPad,
      ),
      children: [
        // Animated library progress breakdown card
        FiraEntrance(
          staggerIndex: 0,
          offset: const Offset(0, 10),
          child: _CinemaProgressOverviewCard(
            title: statsL10n(
              locale,
              en: 'Cinema Library Overview',
              zhHans: '影院片库规格分布',
              zhHant: '影院片庫規格分布',
              ja: 'シネマライブラリ概要',
            ),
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
                label: statsL10n(
                  locale,
                  en: '4K UHD Share',
                  zhHans: '4K 超清占比',
                  zhHant: '4K 超清佔比',
                  ja: '4K UHD 比率',
                ),
                valueText: '${(uhdRatio * 100).round()}%',
                fraction: uhdRatio,
                color: colors.accent,
              ),
              _StatProgressMetric(
                label: statsL10n(
                  locale,
                  en: 'HDR / Dolby Vision',
                  zhHans: 'HDR 杜比视界占比',
                  zhHant: 'HDR 杜比視界佔比',
                  ja: 'HDR / Dolby Vision 比率',
                ),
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
            final cols = maxW >= 720 ? 4 : (maxW >= 500 ? 3 : 2);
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

        if (detailed.dailyActivity.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.md),
          WatchActivityHeatmapCard(
            dailyActivity: detailed.dailyActivity,
            currentStreakDays: detailed.currentStreakDays,
            longestStreakDays: detailed.longestStreakDays,
          ),
        ],

        if (detailed.monthlyWatchMs.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.md),
          MonthlyWatchTimeBarChartCard(buckets: detailed.monthlyWatchMs),
        ],

        if (detailed.topGenres.isNotEmpty ||
            detailed.codecs.isNotEmpty ||
            detailed.hdrFormats.isNotEmpty ||
            detailed.decades.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final cards = <Widget>[
                if (detailed.topGenres.isNotEmpty)
                  CinemaBreakdownBarsCard(
                    key: const Key('stats_top_genres_card'),
                    title: statsL10n(
                      locale,
                      en: 'Top Genres',
                      zhHans: '热门类型分布',
                      zhHant: '熱門類型分布',
                      ja: '人気ジャンル',
                    ),
                    buckets: detailed.topGenres,
                  ),
                if (detailed.codecs.isNotEmpty)
                  CinemaBreakdownBarsCard(
                    key: const Key('stats_codecs_card'),
                    title: statsL10n(
                      locale,
                      en: 'Video Codecs',
                      zhHans: '视频编码分布',
                      zhHant: '影片編碼分布',
                      ja: 'ビデオコーデック',
                    ),
                    buckets: detailed.codecs,
                  ),
                if (detailed.hdrFormats.isNotEmpty)
                  CinemaBreakdownBarsCard(
                    key: const Key('stats_hdr_formats_card'),
                    title: statsL10n(
                      locale,
                      en: 'Dynamic Range (HDR)',
                      zhHans: '动态范围规格',
                      zhHant: '動態範圍規格',
                      ja: 'ダイナミックレンジ (HDR)',
                    ),
                    buckets: detailed.hdrFormats,
                  ),
                if (detailed.decades.isNotEmpty)
                  CinemaBreakdownBarsCard(
                    key: const Key('stats_decades_card'),
                    title: statsL10n(
                      locale,
                      en: 'Release Decades',
                      zhHans: '影片年代分布',
                      zhHant: '影片年代分布',
                      ja: '年代別分布',
                    ),
                    buckets: detailed.decades,
                  ),
              ];
              final twoCol = constraints.maxWidth >= 680;
              if (!twoCol) {
                return Column(
                  children: [
                    for (var i = 0; i < cards.length; i++) ...[
                      if (i > 0) const SizedBox(height: FiraSpacing.md),
                      cards[i],
                    ],
                  ],
                );
              }
              const gap = FiraSpacing.md;
              final cardW = (constraints.maxWidth - gap) / 2;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final c in cards) SizedBox(width: cardW, child: c),
                ],
              );
            },
          ),
        ],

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
                      builder: (_) =>
                          MediaDetailPage(initialItem: stats.recentWatched[i]),
                    ),
                  ),
                ),
              ),
            ),
      ],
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
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(FiraRadius.card),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.xs,
          ),
          leading: Icon(
            item.isWatched
                ? Icons.check_circle_rounded
                : Icons.play_circle_outline_rounded,
            color: item.isWatched ? colors.success : colors.accent,
          ),
          title: Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: meta.isNotEmpty
              ? Text(
                  meta.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              : null,
          trailing: item.isWatched ? FiraMetaTag(label: watchedLabel) : null,
          onTap: onTap,
        ),
      ),
    );
  }
}
