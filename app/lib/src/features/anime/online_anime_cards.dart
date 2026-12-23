// Poster cards and Bangumi airing schedule section extracted from
// `online_anime_page.dart` to keep each feature file concise and modular.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_service.dart';

class AnimeSearchPosterCard extends ConsumerWidget {
  const AnimeSearchPosterCard({
    super.key,
    required this.rule,
    required this.item,
    required this.onTap,
  });

  final KazumiRuleModel rule;
  final KazumiSearchItem item;
  final ValueChanged<BangumiSubjectDetail?> onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final bgmAsync = ref.watch(bangumiSearchSubjectProvider(item.title));
    final bgm = bgmAsync.asData?.value;
    final effectiveCover = item.coverUrl ?? bgm?.coverUrl;

    return SizedBox(
      width: 280,
      child: Material(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(FiraRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onTap(bgm),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: colors.outline),
              borderRadius: BorderRadius.circular(FiraRadius.md),
            ),
            padding: const EdgeInsets.all(FiraSpacing.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimeSmallPosterThumb(
                  url: effectiveCover,
                  width: 72,
                  height: 108,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (bgm?.rating != null && bgm!.rating! > 0)
                            TechBadge(
                              label: '★ ${bgm.rating!.toStringAsFixed(1)}',
                              tone: TechBadgeTone.gold,
                            ),
                          if (bgm?.airDate != null && bgm!.airDate!.isNotEmpty)
                            Text(
                              bgm.airDate!,
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                      if (bgm?.summary != null && bgm!.summary!.isNotEmpty) ...[
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          bgm.summary!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AnimeSmallPosterThumb extends StatelessWidget {
  const AnimeSmallPosterThumb({
    super.key,
    required this.url,
    required this.width,
    required this.height,
  });

  final String? url;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final hasUrl = url != null && url!.trim().isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.sm),
      child: Container(
        width: width,
        height: height,
        color: colors.surfaceVariant,
        child: hasUrl
            ? Image.network(
                url!,
                width: width,
                height: height,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: (width * 2).round(),
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.movie_filter_rounded,
                    color: colors.onSurfaceVariant,
                    size: 24,
                  ),
                ),
              )
            : Center(
                child: Icon(
                  Icons.movie_filter_rounded,
                  color: colors.onSurfaceVariant,
                  size: 24,
                ),
              ),
      ),
    );
  }
}

class BangumiScheduleSection extends StatelessWidget {
  const BangumiScheduleSection({
    super.key,
    required this.calendarAsync,
    required this.selectedWeekday,
    required this.onSelectWeekday,
    required this.onTapAnime,
  });

  final AsyncValue<List<BangumiAiringItem>> calendarAsync;
  final int selectedWeekday;
  final ValueChanged<int> onSelectWeekday;
  final ValueChanged<BangumiAiringItem> onTapAnime;

  static const _dayLabelsZh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  static const _dayLabelsEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final items = (calendarAsync.asData?.value ?? const <BangumiAiringItem>[])
        .where((e) => e.weekday == selectedWeekday)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              Icons.calendar_month_rounded,
              color: colors.flameGold,
              size: 20,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Text(
              l10n.animeScheduleTitle,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var d = 1; d <= 7; d++) ...[
                if (d > 1) const SizedBox(width: FiraSpacing.xs),
                ChoiceChip(
                  label: Text(zh ? _dayLabelsZh[d - 1] : _dayLabelsEn[d - 1]),
                  selected: selectedWeekday == d,
                  onSelected: (_) => onSelectWeekday(d),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        if (calendarAsync.isLoading)
          const LinearProgressIndicator()
        else if (items.isEmpty)
          Text(
            zh ? '离线模式或暂无今日放送数据' : 'Schedule unavailable offline',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          )
        else
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (final item in items)
                SizedBox(
                  width: 248,
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(FiraRadius.lg),
                      onTap: () => onTapAnime(item),
                      child: Padding(
                        padding: const EdgeInsets.all(FiraSpacing.sm),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AnimeSmallPosterThumb(
                              url: item.coverUrl,
                              width: 56,
                              height: 84,
                            ),
                            const SizedBox(width: FiraSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  if (item.score != null &&
                                      item.score! > 0) ...[
                                    const SizedBox(height: FiraSpacing.xs),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.star_rounded,
                                          size: 14,
                                          color: colors.flameGold,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          item.score!.toStringAsFixed(1),
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: colors.flameGold,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
