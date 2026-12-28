// F3: Lightweight CustomPainter Obsidian Cinema Charts for ViewingStatsPage.
// Zero external chart packages; strictly `context.firaColors` tokens.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import 'viewing_stats_models.dart';

String statsL10n(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

String formatStatsDurationShort(int ms) {
  final totalMin = (ms / 60000).floor();
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}

/// 12-week Watch Activity Heatmap Card (`CustomPainter` grid + streak badges).
class WatchActivityHeatmapCard extends StatelessWidget {
  const WatchActivityHeatmapCard({
    super.key,
    required this.dailyActivity,
    required this.currentStreakDays,
    required this.longestStreakDays,
  });

  final List<FiraDailyWatchActivity> dailyActivity;
  final int currentStreakDays;
  final int longestStreakDays;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final activeDays = dailyActivity.where((d) => d.itemsCount > 0).length;

    return FiraSurfaceCard(
      key: const Key('stats_activity_heatmap_card'),
      padding: const EdgeInsets.all(FiraSpacing.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FiraSectionHeader(
                title: statsL10n(
                  locale,
                  en: '12-Week Watch Activity',
                  zhHans: '近 12 周观影热力图',
                  zhHant: '近 12 週觀影熱力圖',
                  ja: '過去12週間の視聴アクティビティ',
                ),
              ),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  FiraMetaTag(
                    label: statsL10n(
                      locale,
                      en: 'Streak: ${currentStreakDays}d',
                      zhHans: '连续 $currentStreakDays 天',
                      zhHant: '連續 $currentStreakDays 天',
                      ja: '連続 $currentStreakDays 日',
                    ),
                    tone: currentStreakDays > 0
                        ? FiraMetaTagTone.accent
                        : FiraMetaTagTone.neutral,
                  ),
                  FiraMetaTag(
                    label: statsL10n(
                      locale,
                      en: 'Best: ${longestStreakDays}d',
                      zhHans: '最长 $longestStreakDays 天',
                      zhHant: '最長 $longestStreakDays 天',
                      ja: '最長 $longestStreakDays 日',
                    ),
                  ),
                  FiraMetaTag(
                    label: statsL10n(
                      locale,
                      en: '$activeDays active days',
                      zhHans: '活跃 $activeDays 天',
                      zhHant: '活躍 $activeDays 天',
                      ja: '視聴 $activeDays 日',
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          if (dailyActivity.isEmpty)
            Text(
              statsL10n(
                locale,
                en: 'Start watching to light up your cinema heatmap.',
                zhHans: '开始观影即可点亮你的 12 周观影热力图。',
                zhHant: '開始觀影即可點亮你的 12 週觀影熱力圖。',
                ja: '再生すると視聴ヒートマップが記録されます。',
              ),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = math.max(1, (dailyActivity.length / 7).ceil());
                const rows = 7;
                const gap = 3.0;
                final maxCell = ((constraints.maxWidth - gap * (cols - 1)) /
                        cols)
                    .clamp(8.0, 20.0);
                final gridW = cols * maxCell + (cols - 1) * gap;
                final gridH = rows * maxCell + (rows - 1) * gap;
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: CustomPaint(
                    key: const Key('stats_heatmap_canvas'),
                    size: Size(gridW, gridH),
                    painter: _HeatmapPainter(
                      days: dailyActivity,
                      cellSize: maxCell,
                      gap: gap,
                      emptyColor: colors.surfaceVariant,
                      accentColor: colors.accent,
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: FiraSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                statsL10n(
                  locale,
                  en: 'Less',
                  zhHans: '少',
                  zhHant: '少',
                  ja: '少',
                ),
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              for (final alpha in const [0.0, 0.28, 0.52, 0.78, 1.0]) ...[
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: alpha == 0.0
                        ? colors.surfaceVariant
                        : colors.accent.withValues(alpha: alpha),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
              ],
              const SizedBox(width: FiraSpacing.xs),
              Text(
                statsL10n(
                  locale,
                  en: 'More',
                  zhHans: '多',
                  zhHant: '多',
                  ja: '多',
                ),
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  const _HeatmapPainter({
    required this.days,
    required this.cellSize,
    required this.gap,
    required this.emptyColor,
    required this.accentColor,
  });

  final List<FiraDailyWatchActivity> days;
  final double cellSize;
  final double gap;
  final Color emptyColor;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final maxMs = days.fold<int>(0, (m, d) => math.max(m, d.watchMs));
    final paint = Paint()..style = PaintingStyle.fill;
    final radius = Radius.circular((cellSize * 0.24).clamp(2.0, 4.0));

    for (var i = 0; i < days.length; i++) {
      final col = i ~/ 7;
      final row = i % 7;
      final d = days[i];
      if (d.itemsCount == 0 && d.watchMs == 0) {
        paint.color = emptyColor;
      } else {
        final ratio = maxMs > 0 ? (d.watchMs / maxMs).clamp(0.0, 1.0) : 0.5;
        final level = ratio >= 0.75
            ? 1.0
            : (ratio >= 0.45 ? 0.78 : (ratio >= 0.15 ? 0.52 : 0.28));
        paint.color = accentColor.withValues(alpha: level);
      }
      final left = col * (cellSize + gap);
      final top = row * (cellSize + gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, cellSize, cellSize),
          radius,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HeatmapPainter oldDelegate) =>
      oldDelegate.days != days ||
      oldDelegate.cellSize != cellSize ||
      oldDelegate.emptyColor != emptyColor ||
      oldDelegate.accentColor != accentColor;
}

/// 6-month Monthly Watch-Time vertical bar chart (`CustomPainter`).
class MonthlyWatchTimeBarChartCard extends StatelessWidget {
  const MonthlyWatchTimeBarChartCard({
    super.key,
    required this.buckets,
  });

  final List<StatsMonthlyWatchBucket> buckets;

  @override
  Widget build(BuildContext context) {
    if (buckets.isEmpty) return const SizedBox.shrink();
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final maxMs = buckets.fold<int>(0, (m, b) => math.max(m, b.watchMs));

    return FiraSurfaceCard(
      key: const Key('stats_monthly_bar_card'),
      padding: const EdgeInsets.all(FiraSpacing.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FiraSectionHeader(
            title: statsL10n(
              locale,
              en: 'Monthly Watch Time',
              zhHans: '月度观影时长趋势',
              zhHant: '月度觀影時長趨勢',
              ja: '月別視聴時間トレンド',
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          SizedBox(
            height: 120,
            child: CustomPaint(
              key: const Key('stats_monthly_bar_canvas'),
              size: const Size(double.infinity, 120),
              painter: _MonthlyBarPainter(
                buckets: buckets,
                maxMs: maxMs,
                barColor: colors.accent,
                trackColor: colors.surfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.xs + 2),
          Row(
            children: [
              for (final b in buckets)
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        b.month.length >= 7 ? b.month.substring(5) : b.month,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        b.watchMs > 0
                            ? formatStatsDurationShort(b.watchMs)
                            : '0m',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MonthlyBarPainter extends CustomPainter {
  const _MonthlyBarPainter({
    required this.buckets,
    required this.maxMs,
    required this.barColor,
    required this.trackColor,
  });

  final List<StatsMonthlyWatchBucket> buckets;
  final int maxMs;
  final Color barColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty) return;
    final slotW = size.width / buckets.length;
    final barW = (slotW * 0.46).clamp(12.0, 36.0);
    final trackPaint = Paint()..color = trackColor;
    final barPaint = Paint()..color = barColor;
    const radius = Radius.circular(6);

    for (var i = 0; i < buckets.length; i++) {
      final cx = slotW * i + (slotW - barW) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(cx, 0, barW, size.height), radius),
        trackPaint,
      );
      final frac = maxMs > 0
          ? (buckets[i].watchMs / maxMs).clamp(0.0, 1.0)
          : 0.0;
      if (frac > 0) {
        final h = math.max(6.0, size.height * frac);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(cx, size.height - h, barW, h),
            radius,
          ),
          barPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MonthlyBarPainter oldDelegate) =>
      oldDelegate.buckets != buckets ||
      oldDelegate.maxMs != maxMs ||
      oldDelegate.barColor != barColor ||
      oldDelegate.trackColor != trackColor;
}

/// Horizontal ranked bar card for Top Genres / Decades / Video Codecs / HDR specs.
class CinemaBreakdownBarsCard extends StatelessWidget {
  const CinemaBreakdownBarsCard({
    super.key,
    required this.title,
    required this.buckets,
    this.maxRows = 6,
  });

  final String title;
  final List<FiraStatBreakdownBucket> buckets;
  final int maxRows;

  @override
  Widget build(BuildContext context) {
    if (buckets.isEmpty) return const SizedBox.shrink();
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.cinema);
    final visible = buckets.take(maxRows).toList(growable: false);
    final peak = visible.fold<int>(1, (m, b) => math.max(m, b.count));

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FiraSectionHeader(title: title),
          const SizedBox(height: FiraSpacing.sm + 2),
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0) const SizedBox(height: FiraSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    visible[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  '${visible[i].count}',
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: 0,
                end: (visible[i].count / peak).clamp(0.0, 1.0),
              ),
              duration: dur,
              curve: FiraCurves.cinema,
              builder: (_, val, _) => ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                child: SizedBox(
                  height: 6,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: colors.surfaceVariant),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: val,
                        child: ColoredBox(color: colors.accent),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
