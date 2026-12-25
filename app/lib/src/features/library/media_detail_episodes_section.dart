// 影视详情页分季与单集筛选区块（All / Unwatched 筛选、已看进度摘要与批量标记本季已看/未看）。

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'media_detail_episode_card.dart';

enum _EpisodeFilterMode { all, unwatched }

/// 分季切换、All/Unwatched 筛选芯片与单集剧照网格。
class MediaDetailEpisodesSection extends StatefulWidget {
  const MediaDetailEpisodesSection({
    super.key,
    required this.seasonKeys,
    required this.groupedSeasons,
    required this.activeSeason,
    required this.onSelectSeason,
    required this.onPlayEpisode,
    this.seriesBackdropPath,
    this.onMarkSeasonWatched,
    this.onMarkSeasonUnwatched,
    this.onToggleEpisodeWatched,
    this.onEpisodeSecondaryTapUp,
    this.onEpisodeLongPress,
    this.onPreloadNextUnwatched,
    this.preloadingEpisodes = false,
  });

  final List<int> seasonKeys;
  final Map<int, List<FiraMediaItem>> groupedSeasons;
  final int? activeSeason;
  final ValueChanged<int> onSelectSeason;
  final void Function(FiraMediaItem episode, List<FiraMediaItem> seasonEpisodes)
  onPlayEpisode;
  final String? seriesBackdropPath;
  final VoidCallback? onMarkSeasonWatched;
  final VoidCallback? onMarkSeasonUnwatched;
  final ValueChanged<FiraMediaItem>? onToggleEpisodeWatched;
  final void Function(FiraMediaItem episode, Offset globalPosition)?
  onEpisodeSecondaryTapUp;
  final ValueChanged<FiraMediaItem>? onEpisodeLongPress;
  final VoidCallback? onPreloadNextUnwatched;
  final bool preloadingEpisodes;

  @override
  State<MediaDetailEpisodesSection> createState() =>
      _MediaDetailEpisodesSectionState();
}

class _MediaDetailEpisodesSectionState
    extends State<MediaDetailEpisodesSection> {
  _EpisodeFilterMode _filter = _EpisodeFilterMode.all;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final episodes = widget.activeSeason != null
        ? (widget.groupedSeasons[widget.activeSeason] ??
              const <FiraMediaItem>[])
        : const <FiraMediaItem>[];
    final watchedCount = episodes.where((e) => e.isWatched).length;
    final unwatchedCount = episodes.length - watchedCount;
    final visibleEpisodes = _filter == _EpisodeFilterMode.unwatched
        ? episodes.where((e) => !e.isWatched).toList(growable: false)
        : episodes;

    String seasonLabel(int s) =>
        s == 0 ? l10n.mediaDetailSpecials : l10n.mediaDetailSeasonNumber(s);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.mediaDetailEpisodesHeading,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '(${episodes.length})',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (episodes.isNotEmpty && watchedCount > 0)
                  FiraMetaTag(
                    key: const Key('season_watched_progress_tag'),
                    label: zh
                        ? '已看 $watchedCount/${episodes.length}'
                        : '$watchedCount/${episodes.length} watched',
                    tone: watchedCount == episodes.length
                        ? FiraMetaTagTone.success
                        : FiraMetaTagTone.neutral,
                  ),
              ],
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                if (widget.onPreloadNextUnwatched != null &&
                    episodes.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('preload_next_episodes_btn'),
                    onPressed: widget.preloadingEpisodes
                        ? null
                        : widget.onPreloadNextUnwatched,
                    icon: widget.preloadingEpisodes
                        ? const SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.download_for_offline_outlined,
                            size: 17,
                          ),
                    label: Text(l10n.mediaDetailPreloadNext3),
                  ),
                if (widget.onMarkSeasonWatched != null && episodes.isNotEmpty)
                  TextButton.icon(
                    key: const Key('mark_season_watched_btn'),
                    onPressed: widget.onMarkSeasonWatched,
                    icon: const Icon(Icons.done_all_rounded, size: 17),
                    label: Text(l10n.mediaDetailMarkSeasonWatched),
                  ),
                if (widget.onMarkSeasonUnwatched != null && watchedCount > 0)
                  TextButton.icon(
                    key: const Key('mark_season_unwatched_btn'),
                    onPressed: widget.onMarkSeasonUnwatched,
                    icon: const Icon(Icons.remove_done_rounded, size: 17),
                    label: Text(l10n.mediaDetailMarkSeasonUnwatched),
                  ),
              ],
            ),
          ],
        ),
        if (widget.seasonKeys.isNotEmpty || episodes.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (widget.seasonKeys.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < widget.seasonKeys.length; i++) ...[
                        if (i > 0) const SizedBox(width: FiraSpacing.sm),
                        ChoiceChip(
                          label: Text(seasonLabel(widget.seasonKeys[i])),
                          selected: widget.seasonKeys[i] == widget.activeSeason,
                          onSelected: (_) =>
                              widget.onSelectSeason(widget.seasonKeys[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              if (episodes.isNotEmpty)
                Wrap(
                  spacing: FiraSpacing.xs + 2,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    ChoiceChip(
                      key: const Key('episode_filter_all'),
                      label: Text(
                        zh
                            ? '全部 (${episodes.length})'
                            : 'All (${episodes.length})',
                      ),
                      selected: _filter == _EpisodeFilterMode.all,
                      onSelected: (_) =>
                          setState(() => _filter = _EpisodeFilterMode.all),
                    ),
                    ChoiceChip(
                      key: const Key('episode_filter_unwatched'),
                      label: Text(
                        zh
                            ? '未观看 ($unwatchedCount)'
                            : 'Unwatched ($unwatchedCount)',
                      ),
                      selected: _filter == _EpisodeFilterMode.unwatched,
                      onSelected: (_) => setState(
                        () => _filter = _EpisodeFilterMode.unwatched,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
        const SizedBox(height: FiraSpacing.lg),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FiraDurations.fast,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: episodes.isEmpty
              ? Align(
                  key: ValueKey('season_empty_${widget.activeSeason}'),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    l10n.mediaDetailNoEpisodes,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : visibleEpisodes.isEmpty
              ? FiraSurfaceCard(
                  key: const Key('episode_filter_all_watched_empty'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.lg,
                    vertical: FiraSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 20,
                        color: colors.success,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Text(
                          zh
                              ? '本季所有分集均已观看'
                              : 'All episodes in this season are watched.',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      TextButton(
                        key: const Key('episode_filter_reset_btn'),
                        onPressed: () =>
                            setState(() => _filter = _EpisodeFilterMode.all),
                        child: Text(zh ? '显示全部' : 'Show All'),
                      ),
                    ],
                  ),
                )
              : LayoutBuilder(
                  key: ValueKey(
                    'season_grid_${widget.activeSeason}_${_filter.name}_${visibleEpisodes.length}',
                  ),
                  builder: (context, constraints) {
                    const spacing = FiraSpacing.lg;
                    final cols = constraints.maxWidth >= 1080
                        ? 3
                        : (constraints.maxWidth >= 600 ? 2 : 1);
                    final cardWidth =
                        (constraints.maxWidth - spacing * (cols - 1)) / cols;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (var i = 0; i < visibleEpisodes.length; i++)
                          SizedBox(
                            width: cardWidth,
                            child: MediaDetailEpisodeCard(
                              episode: visibleEpisodes[i],
                              fallbackIndex:
                                  episodes.indexOf(visibleEpisodes[i]) + 1,
                              zh: zh,
                              seriesBackdropPath: widget.seriesBackdropPath,
                              onTap: () => widget.onPlayEpisode(
                                visibleEpisodes[i],
                                episodes,
                              ),
                              onToggleWatched:
                                  widget.onToggleEpisodeWatched != null
                                  ? () => widget.onToggleEpisodeWatched!(
                                      visibleEpisodes[i],
                                    )
                                  : null,
                              onSecondaryTapUp:
                                  widget.onEpisodeSecondaryTapUp != null
                                  ? (pos) => widget.onEpisodeSecondaryTapUp!(
                                      visibleEpisodes[i],
                                      pos,
                                    )
                                  : null,
                              onLongPress: widget.onEpisodeLongPress != null
                                  ? () => widget.onEpisodeLongPress!(
                                      visibleEpisodes[i],
                                    )
                                  : null,
                            ),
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
