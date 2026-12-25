// 2026 Minimalist Cinema poster cards and 3-tab discovery sections
// (Airing Schedule, Bangumi Trending/Ranking with tag filters, and Watchlist
// with status filters) for `OnlineAnimePage`.
//
// Zero heavy bordered boxes; frameless 2:3 posters + subtle hairlines; all
// colors strictly sourced from `tokens.dart`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'anime_hover_card.dart';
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
      width: 284,
      child: AnimeHoverSurfaceCard(
        padding: const EdgeInsets.all(FiraSpacing.sm),
        onTap: () => onTap(bgm),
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
                        FiraMetaTag(
                          label: '★ ${bgm.rating!.toStringAsFixed(1)}',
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
    );
  }
}

/// Frameless 2:3 poster thumbnail with subtle specular hairline rim.
class AnimeSmallPosterThumb extends StatelessWidget {
  const AnimeSmallPosterThumb({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.badgeText,
  });

  final String? url;
  final double width;
  final double height;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final hasUrl = url != null && url!.trim().isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.control),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: colors.surfaceVariant,
          border: Border.all(color: colors.hairlineBorder),
          borderRadius: BorderRadius.circular(FiraRadius.control),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasUrl)
              Image.network(
                url!,
                width: width,
                height: height,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
                cacheWidth: (width * 2).round().clamp(160, 320),
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.movie_filter_rounded,
                    color: colors.onSurfaceVariant,
                    size: 24,
                  ),
                ),
              )
            else
              Center(
                child: Icon(
                  Icons.movie_filter_rounded,
                  color: colors.onSurfaceVariant,
                  size: 24,
                ),
              ),
            if (badgeText != null && badgeText!.isNotEmpty)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: FiraPalette.oledBackground.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(FiraRadius.tag),
                  ),
                  child: Text(
                    badgeText!,
                    style: const TextStyle(
                      color: FiraPalette.cinemaWhiteButton,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Tab 1: Bangumi Airing Schedule with sleek weekday pills and frameless 2:3 posters.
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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final items = (calendarAsync.asData?.value ?? const <BangumiAiringItem>[])
        .where((e) => e.weekday == selectedWeekday)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FiraDurations.fast,
          switchInCurve: Curves.easeOutCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.topLeft,
            children: [
              ...previousChildren,
              ?currentChild,
            ],
          ),
          child: calendarAsync.isLoading
              ? Padding(
                  key: const ValueKey('sched_loading'),
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.lg),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Flexible(
                        child: Text(
                          zh ? '正在加载每日放送...' : 'Loading airing schedule...',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                )
              : items.isEmpty
              ? Padding(
                  key: ValueKey('sched_empty_$selectedWeekday'),
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.lg),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Flexible(
                        child: Text(
                          zh ? '离线模式或暂无今日放送数据' : 'Schedule unavailable offline',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                )
              : LayoutBuilder(
                  key: ValueKey('sched_day_$selectedWeekday'),
                  builder: (context, constraints) {
                    const spacing = FiraSpacing.md;
                    final maxW = constraints.maxWidth;
                    final cols = ((maxW + spacing) / (136 + spacing))
                        .floor()
                        .clamp(2, 8);
                    final tileW = ((maxW - spacing * (cols - 1)) / cols)
                        .clamp(108.0, 184.0);
                    return Wrap(
                      spacing: spacing,
                      runSpacing: FiraSpacing.lg,
                      children: [
                        for (final item in items)
                          _FramelessAnimePosterTile(
                            width: tileW,
                            title: item.title,
                            subtitle:
                                (item.episodeCount != null &&
                                    item.episodeCount! > 0)
                                ? (zh
                                      ? '共 ${item.episodeCount} 话'
                                      : '${item.episodeCount} eps')
                                : null,
                            coverUrl: item.coverUrl,
                            rating: item.score,
                            onTap: () => onTapAnime(item),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Tab 2: Bangumi Trending / Ranking with curated genre tag filter chips.
class BangumiTrendingSection extends StatelessWidget {
  const BangumiTrendingSection({
    super.key,
    required this.trendingAsync,
    required this.selectedTag,
    required this.onSelectTag,
    required this.onTapSubject,
  });

  final AsyncValue<List<BangumiSubjectDetail>> trendingAsync;
  final String? selectedTag;
  final ValueChanged<String?> onSelectTag;
  final ValueChanged<BangumiSubjectDetail> onTapSubject;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final items = trendingAsync.asData?.value ?? const <BangumiSubjectDetail>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text(l10n.animeTagAll),
                selected: selectedTag == null,
                onSelected: (_) => onSelectTag(null),
              ),
              for (final tag in BangumiAnimeEnricher.discoveryTags) ...[
                const SizedBox(width: FiraSpacing.xs),
                ChoiceChip(
                  label: Text(tag),
                  selected: selectedTag == tag,
                  onSelected: (_) => onSelectTag(tag),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FiraDurations.fast,
          switchInCurve: Curves.easeOutCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.topLeft,
            children: [
              ...previousChildren,
              ?currentChild,
            ],
          ),
          child: trendingAsync.isLoading
              ? Padding(
                  key: const ValueKey('trend_loading'),
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.lg),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Flexible(
                        child: Text(
                          zh ? '正在加载热门番剧...' : 'Loading trending anime...',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                )
              : items.isEmpty
              ? Padding(
                  key: ValueKey('trend_empty_$selectedTag'),
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.lg),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.local_fire_department_outlined,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Flexible(
                        child: Text(
                          zh ? '离线模式或暂无热门番剧数据' : 'Trending unavailable offline',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                )
              : LayoutBuilder(
                  key: ValueKey('trend_tag_$selectedTag'),
                  builder: (context, constraints) {
                    const spacing = FiraSpacing.md;
                    final maxW = constraints.maxWidth;
                    final cols = ((maxW + spacing) / (136 + spacing))
                        .floor()
                        .clamp(2, 8);
                    final tileW = ((maxW - spacing * (cols - 1)) / cols)
                        .clamp(108.0, 184.0);
                    return Wrap(
                      spacing: spacing,
                      runSpacing: FiraSpacing.lg,
                      children: [
                        for (final subject in items)
                          _FramelessAnimePosterTile(
                            width: tileW,
                            title: subject.title,
                            subtitle: subject.airDate,
                            coverUrl: subject.coverUrl,
                            rating: subject.rating,
                            onTap: () => onTapSubject(subject),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Localized label helper for all 4 Kazumi watchlist statuses.
String kazumiWatchStatusLabel(
  KazumiWatchStatus status,
  AppLocalizations l10n,
  bool isZh,
) => switch (status) {
  KazumiWatchStatus.watching => l10n.animeStatusWatching,
  KazumiWatchStatus.planToWatch => l10n.animeStatusPlan,
  KazumiWatchStatus.completed => l10n.animeStatusCompleted,
  KazumiWatchStatus.onHold => isZh ? '搁置' : 'On Hold',
};

/// Tab 3: Watchlist ("我的追番") with status filters (`全部 / 在看 / 想看 / 看过 / 搁置`).
class AnimeWatchlistSection extends StatelessWidget {
  const AnimeWatchlistSection({
    super.key,
    required this.records,
    required this.rules,
    required this.selectedStatus,
    required this.onSelectStatus,
    required this.onChangeStatus,
    required this.onOpenRecord,
    this.onFallbackSearch,
  });

  final List<KazumiWatchRecord> records;
  final List<KazumiRuleModel> rules;
  final KazumiWatchStatus? selectedStatus;
  final ValueChanged<KazumiWatchStatus?> onSelectStatus;
  final void Function(KazumiWatchRecord record, KazumiWatchStatus next)
  onChangeStatus;
  final void Function(KazumiRuleModel rule, KazumiWatchRecord record)
  onOpenRecord;
  final ValueChanged<KazumiWatchRecord>? onFallbackSearch;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final filtered = selectedStatus == null
        ? records
        : records
              .where((r) => r.watchStatus == selectedStatus)
              .toList(growable: false);

    String statusLabel(KazumiWatchStatus status) =>
        kazumiWatchStatusLabel(status, l10n, zh);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text(l10n.animeStatusAll),
                selected: selectedStatus == null,
                onSelected: (_) => onSelectStatus(null),
              ),
              for (final st in KazumiWatchStatus.values) ...[
                const SizedBox(width: FiraSpacing.xs),
                ChoiceChip(
                  label: Text(statusLabel(st)),
                  selected: selectedStatus == st,
                  onSelected: (_) => onSelectStatus(st),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
            child: Text(
              l10n.animeWatchlistEmpty,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = FiraSpacing.md;
              final maxW = constraints.maxWidth;
              final cols = ((maxW + spacing) / (288 + spacing))
                  .floor()
                  .clamp(1, 4);
              final cardW = (maxW - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final rec in filtered)
                    _WatchlistTile(
                      width: cardW,
                      record: rec,
                      rule: rules
                          .where((r) => r.name == rec.ruleName)
                          .firstOrNull,
                      statusLabel: statusLabel(rec.watchStatus),
                      allStatusLabel: statusLabel,
                      onOpen: (rule) => onOpenRecord(rule, rec),
                      onFallbackSearch: onFallbackSearch == null
                          ? null
                          : () => onFallbackSearch!(rec),
                      onChangeStatus: (st) => onChangeStatus(rec, st),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _WatchlistTile extends StatelessWidget {
  const _WatchlistTile({
    required this.width,
    required this.record,
    required this.rule,
    required this.statusLabel,
    required this.allStatusLabel,
    required this.onOpen,
    this.onFallbackSearch,
    required this.onChangeStatus,
  });

  final double width;
  final KazumiWatchRecord record;
  final KazumiRuleModel? rule;
  final String statusLabel;
  final String Function(KazumiWatchStatus) allStatusLabel;
  final ValueChanged<KazumiRuleModel> onOpen;
  final VoidCallback? onFallbackSearch;
  final ValueChanged<KazumiWatchStatus> onChangeStatus;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      width: width,
      child: AnimeHoverSurfaceCard(
        padding: const EdgeInsets.all(FiraSpacing.sm),
        onTap: rule != null ? () => onOpen(rule!) : onFallbackSearch,
        child: Row(
          children: [
            AnimeSmallPosterThumb(
              url: record.coverUrl,
              width: 56,
              height: 84,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      record.ruleName,
                      if (record.lastEpisodeName.isNotEmpty)
                        record.lastEpisodeName,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  PopupMenuButton<KazumiWatchStatus>(
                    initialValue: record.watchStatus,
                    onSelected: onChangeStatus,
                    itemBuilder: (_) => [
                      for (final st in KazumiWatchStatus.values)
                        PopupMenuItem(
                          value: st,
                          child: Text(allStatusLabel(st)),
                        ),
                    ],
                    child: FiraMetaTag(label: statusLabel),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FramelessAnimePosterTile extends StatefulWidget {
  const _FramelessAnimePosterTile({
    this.width = 132,
    required this.title,
    this.subtitle,
    this.coverUrl,
    this.rating,
    required this.onTap,
  });

  final double width;
  final String title;
  final String? subtitle;
  final String? coverUrl;
  final double? rating;
  final VoidCallback onTap;

  @override
  State<_FramelessAnimePosterTile> createState() =>
      _FramelessAnimePosterTileState();
}

class _FramelessAnimePosterTileState extends State<_FramelessAnimePosterTile> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnimations ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = (!isMobile && _hovered) || _focused;
    final scale = disableAnimations
        ? 1.0
        : (_pressed ? 0.965 : (highlighted ? 1.035 : 1.0));

    final tileWidth = widget.width;
    final tileHeight = tileWidth * 1.5;
    final tile = SizedBox(
      width: tileWidth,
      child: Focus(
        onFocusChange: (hasFocus) {
          if (_focused != hasFocus) setState(() => _focused = hasFocus);
        },
        child: GestureDetector(
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedScale(
                scale: scale,
                duration: dur,
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: dur,
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(FiraRadius.control),
                    boxShadow: highlighted
                        ? [
                            BoxShadow(
                              color: FiraPalette.oledBackground.withValues(
                                alpha: 0.42,
                              ),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ]
                        : const [],
                  ),
                  child: Stack(
                    children: [
                      AnimeSmallPosterThumb(
                        url: widget.coverUrl,
                        width: tileWidth,
                        height: tileHeight,
                        badgeText: (widget.rating != null && widget.rating! > 0)
                            ? '★ ${widget.rating!.toStringAsFixed(1)}'
                            : null,
                      ),
                      if (!isMobile || _focused)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: highlighted ? 1.0 : 0.0,
                              duration: dur,
                              curve: Curves.easeOutCubic,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.control,
                                  ),
                                  border: Border.all(
                                    color: colors.accent.withValues(
                                      alpha: _focused ? 0.9 : 0.6,
                                    ),
                                    width: _focused ? 1.8 : 1.2,
                                  ),
                                  color: FiraPalette.oledBackground.withValues(
                                    alpha: 0.24,
                                  ),
                                ),
                                child: const Center(
                                  child: CircleAvatar(
                                    radius: 18,
                                    backgroundColor:
                                        FiraPalette.cinemaWhiteButton,
                                    child: Icon(
                                      Icons.play_arrow_rounded,
                                      color: FiraPalette.cinemaWhiteInk,
                                      size: 22,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.xs + 2),
              Text(
                widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  widget.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? tile
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              child: tile,
            ),
    );
  }
}

/// Tab 4: Watch History ("观看历史") sorted by most recently watched with resume info.
class AnimeHistorySection extends StatelessWidget {
  const AnimeHistorySection({
    super.key,
    required this.records,
    required this.rules,
    required this.onOpenRecord,
    this.onFallbackSearch,
  });

  final List<KazumiWatchRecord> records;
  final List<KazumiRuleModel> rules;
  final void Function(KazumiRuleModel rule, KazumiWatchRecord record)
  onOpenRecord;
  final ValueChanged<KazumiWatchRecord>? onFallbackSearch;

  static String _formatPos(int ms) {
    if (ms <= 0) return '';
    final totalSec = ms ~/ 1000;
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final sorted = [...records]
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));

    if (sorted.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
        child: Text(
          zh ? '暂无观看历史' : 'No watch history yet',
          style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = FiraSpacing.md;
        final maxW = constraints.maxWidth;
        final cols = ((maxW + spacing) / (288 + spacing)).floor().clamp(1, 4);
        final cardW = (maxW - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final rec in sorted)
              SizedBox(
                width: cardW,
                child: AnimeHoverSurfaceCard(
                  padding: const EdgeInsets.all(FiraSpacing.sm),
                  onTap: () {
                    final rule = rules
                        .where((r) => r.name == rec.ruleName)
                        .firstOrNull;
                    if (rule != null) {
                      onOpenRecord(rule, rec);
                    } else {
                      onFallbackSearch?.call(rec);
                    }
                  },
                  child: Row(
                      children: [
                        AnimeSmallPosterThumb(
                          url: rec.coverUrl,
                          width: 56,
                          height: 84,
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                rec.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  rec.ruleName,
                                  if (rec.lastEpisodeName.isNotEmpty)
                                    rec.lastEpisodeName,
                                  if (_formatPos(rec.lastPositionMs).isNotEmpty)
                                    _formatPos(rec.lastPositionMs),
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: FiraSpacing.xs),
                              FiraMetaTag(
                                label: zh ? '继续观看' : 'Resume',
                                tone: FiraMetaTagTone.accent,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
        );
      },
    );
  }
}
