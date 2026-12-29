// 影视详情页分季与单集筛选区块（All / Unwatched 筛选、长剧分段标签、剧照卡片/紧凑数字格切换、已看进度摘要与批量标记本季已看/未看）。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import 'episode_layout_heuristic.dart';
import 'media_detail_episode_card.dart';
import 'media_detail_season_header.dart';
import 'season_subtitle_batch_sheet.dart';

enum _EpisodeFilterMode { all, unwatched }

/// Presentation mode for episodes within a season.
enum EpisodeListViewMode {
  /// 16:9 still cards with synopsis, duration, and tech badges.
  cards,

  /// High-density numbered episode grid optimized for long series & TV DPAD.
  compactGrid,
}

/// Seasons strictly larger than this count automatically display range tabs.
const int kEpisodeRangeThreshold = 36;

/// Number of episodes per range tab (`1–30`, `31–60`, `61–90`, ...).
const int kEpisodeRangeChunkSize = 30;

/// One contiguous slice of episodes for long-series range grouping.
@immutable
class EpisodeRangeChunk {
  const EpisodeRangeChunk({
    required this.index,
    required this.startIndex,
    required this.endIndex,
    required this.label,
    required this.episodes,
  });

  final int index;
  final int startIndex;
  final int endIndex;
  final String label;
  final List<FiraMediaItem> episodes;
}

/// Splits [episodes] into `1–30`, `31–60`, ... chunks when
/// `episodes.length > threshold`; otherwise returns an empty list.
List<EpisodeRangeChunk> buildEpisodeRangeChunks(
  List<FiraMediaItem> episodes, {
  int threshold = kEpisodeRangeThreshold,
  int chunkSize = kEpisodeRangeChunkSize,
}) {
  if (episodes.length <= threshold || chunkSize <= 0) {
    return const <EpisodeRangeChunk>[];
  }
  final chunks = <EpisodeRangeChunk>[];
  var chunkIdx = 0;
  for (var start = 0; start < episodes.length; start += chunkSize) {
    final end = math.min(start + chunkSize, episodes.length);
    final slice = episodes.sublist(start, end);
    chunks.add(
      EpisodeRangeChunk(
        index: chunkIdx,
        startIndex: start,
        endIndex: end,
        label: '${start + 1}–$end',
        episodes: slice,
      ),
    );
    chunkIdx++;
  }
  return chunks;
}

/// Picks the chunk containing the first unwatched episode, defaulting to `0`.
int resolveInitialEpisodeRangeIndex(List<EpisodeRangeChunk> chunks) {
  if (chunks.isEmpty) return 0;
  for (var i = 0; i < chunks.length; i++) {
    if (chunks[i].episodes.any((e) => !e.isWatched)) {
      return i;
    }
  }
  return 0;
}

/// 分季切换、All/Unwatched 筛选芯片、长剧集范围标签、卡片/紧凑数字格视图与单集网格。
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
    this.onBatchSeasonSubtitles,
    this.batchSubtitlesRunning = false,
    this.batchSubtitlesProgressLabel,
    this.initialViewMode = EpisodeListViewMode.cards,
    this.extraMetadata = FiraMediaExtraMetadata.empty,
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
  final VoidCallback? onBatchSeasonSubtitles;
  final bool batchSubtitlesRunning;
  final String? batchSubtitlesProgressLabel;
  final EpisodeListViewMode initialViewMode;
  final FiraMediaExtraMetadata extraMetadata;

  @override
  State<MediaDetailEpisodesSection> createState() =>
      _MediaDetailEpisodesSectionState();
}

class _MediaDetailEpisodesSectionState
    extends State<MediaDetailEpisodesSection> {
  _EpisodeFilterMode _filter = _EpisodeFilterMode.all;
  late EpisodeListViewMode _viewMode;
  int _activeRangeIndex = 0;
  bool _userPickedRange = false;

  @override
  void initState() {
    super.initState();
    _viewMode = widget.initialViewMode;
    _activeRangeIndex = _computeDefaultRangeIndex();
  }

  @override
  void didUpdateWidget(covariant MediaDetailEpisodesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSeason != widget.activeSeason) {
      _userPickedRange = false;
      _activeRangeIndex = _computeDefaultRangeIndex();
    } else if (!_userPickedRange &&
        oldWidget.groupedSeasons != widget.groupedSeasons) {
      _activeRangeIndex = _computeDefaultRangeIndex();
    }
  }

  List<FiraMediaItem> _activeEpisodes() => widget.activeSeason != null
      ? (widget.groupedSeasons[widget.activeSeason] ?? const <FiraMediaItem>[])
      : const <FiraMediaItem>[];

  int _computeDefaultRangeIndex() {
    final all = _activeEpisodes();
    final visible = _filter == _EpisodeFilterMode.unwatched
        ? all.where((e) => !e.isWatched).toList(growable: false)
        : all;
    final chunks = buildEpisodeRangeChunks(visible);
    return resolveInitialEpisodeRangeIndex(chunks);
  }

  static String _t(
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final zh = locale.languageCode.startsWith('zh');
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final isTv = context.uiProfile.isTv;
    final batchScope = SeasonSubtitleBatchScope.maybeOf(context);
    final batchSubtitlesCb =
        widget.onBatchSeasonSubtitles ?? batchScope?.onOpenBatchSubtitles;
    final batchSubtitlesRunning =
        widget.batchSubtitlesRunning || (batchScope?.running ?? false);
    final batchSubtitlesProgressLabel =
        widget.batchSubtitlesProgressLabel ?? batchScope?.progressLabel;
    final episodes = _activeEpisodes();
    final watchedCount = episodes.where((e) => e.isWatched).length;
    final unwatchedCount = episodes.length - watchedCount;
    final visibleEpisodes = _filter == _EpisodeFilterMode.unwatched
        ? episodes.where((e) => !e.isWatched).toList(growable: false)
        : episodes;

    // Precompute O(1) fallback index lookup so 1000-episode series never do O(N^2) indexOf.
    final fallbackIndexById = <int, int>{
      for (var i = 0; i < episodes.length; i++) episodes[i].id: i + 1,
    };

    final rangeChunks = buildEpisodeRangeChunks(visibleEpisodes);
    final safeRangeIndex = rangeChunks.isEmpty
        ? 0
        : _activeRangeIndex.clamp(0, rangeChunks.length - 1);
    final pagedEpisodes = rangeChunks.isEmpty
        ? visibleEpisodes
        : rangeChunks[safeRangeIndex].episodes;

    String seasonLabel(int s) => formatSeasonChipLabel(
      s,
      widget.extraMetadata.seasonFor(s),
      l10n,
    );
    final activeSeasonMeta = widget.activeSeason != null
        ? widget.extraMetadata.seasonFor(widget.activeSeason!)
        : null;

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
                    label: _t(
                      locale,
                      en: '$watchedCount/${episodes.length} watched',
                      zhHans: '已看 $watchedCount/${episodes.length}',
                      zhHant: '已看 $watchedCount/${episodes.length}',
                      ja: '$watchedCount/${episodes.length} 視聴済み',
                    ),
                    tone: watchedCount == episodes.length
                        ? FiraMetaTagTone.success
                        : FiraMetaTagTone.neutral,
                  ),
              ],
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (batchSubtitlesCb != null && episodes.isNotEmpty)
                  _SeasonBatchSubtitlesButton(
                    isTv: isTv,
                    running: batchSubtitlesRunning,
                    label: batchSubtitlesProgressLabel != null
                        ? '${_t(locale, en: 'Batch Subtitles', zhHans: '整季字幕', zhHant: '整季字幕', ja: 'シーズン字幕')} $batchSubtitlesProgressLabel'
                        : _t(
                            locale,
                            en: 'Batch Subtitles',
                            zhHans: '整季字幕',
                            zhHant: '整季字幕',
                            ja: 'シーズン字幕',
                          ),
                    onActivate: batchSubtitlesCb,
                  ),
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
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      key: const Key('episode_filter_all'),
                      label: Text(
                        _t(
                          locale,
                          en: 'All (${episodes.length})',
                          zhHans: '全部 (${episodes.length})',
                          zhHant: '全部 (${episodes.length})',
                          ja: 'すべて (${episodes.length})',
                        ),
                      ),
                      selected: _filter == _EpisodeFilterMode.all,
                      onSelected: (_) => setState(() {
                        _filter = _EpisodeFilterMode.all;
                        _userPickedRange = false;
                        _activeRangeIndex = _computeDefaultRangeIndex();
                      }),
                    ),
                    ChoiceChip(
                      key: const Key('episode_filter_unwatched'),
                      label: Text(
                        _t(
                          locale,
                          en: 'Unwatched ($unwatchedCount)',
                          zhHans: '未观看 ($unwatchedCount)',
                          zhHant: '未觀看 ($unwatchedCount)',
                          ja: '未視聴 ($unwatchedCount)',
                        ),
                      ),
                      selected: _filter == _EpisodeFilterMode.unwatched,
                      onSelected: (_) => setState(() {
                        _filter = _EpisodeFilterMode.unwatched;
                        _userPickedRange = false;
                        _activeRangeIndex = _computeDefaultRangeIndex();
                      }),
                    ),
                    SegmentedButton<EpisodeListViewMode>(
                      key: const Key('episode_view_mode_segmented'),
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: FiraSpacing.xs + 2),
                        ),
                      ),
                      segments: [
                        ButtonSegment<EpisodeListViewMode>(
                          value: EpisodeListViewMode.cards,
                          tooltip: _t(
                            locale,
                            en: 'Episode Cards',
                            zhHans: '剧照卡片',
                            zhHant: '劇照卡片',
                            ja: 'カード表示',
                          ),
                          icon: const Icon(
                            Icons.view_agenda_outlined,
                            key: Key('episode_view_mode_cards'),
                            size: 16,
                          ),
                        ),
                        ButtonSegment<EpisodeListViewMode>(
                          value: EpisodeListViewMode.compactGrid,
                          tooltip: _t(
                            locale,
                            en: 'Compact Number Grid',
                            zhHans: '紧凑选集网格',
                            zhHant: '緊湊選集網格',
                            ja: 'コンパクト番号グリッド',
                          ),
                          icon: const Icon(
                            Icons.apps_rounded,
                            key: Key('episode_view_mode_compact'),
                            size: 16,
                          ),
                        ),
                      ],
                      selected: {_viewMode},
                      onSelectionChanged: (set) =>
                          setState(() => _viewMode = set.first),
                    ),
                  ],
                ),
            ],
          ),
          if (activeSeasonMeta != null && activeSeasonMeta.hasDisplayContent) ...[
            const SizedBox(height: FiraSpacing.sm),
            MediaDetailSeasonHeaderCard(
              seasonMeta: activeSeasonMeta,
              fallbackTitle: seasonLabel(widget.activeSeason!),
            ),
          ],
        ],
        if (rangeChunks.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          SingleChildScrollView(
            key: const Key('episode_range_tabs'),
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < rangeChunks.length; i++) ...[
                  if (i > 0) const SizedBox(width: FiraSpacing.xs + 2),
                  ChoiceChip(
                    key: Key('episode_range_tab_$i'),
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      rangeChunks[i].label,
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    selected: i == safeRangeIndex,
                    onSelected: (_) => setState(() {
                      _activeRangeIndex = i;
                      _userPickedRange = true;
                    }),
                  ),
                ],
              ],
            ),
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
                          _t(
                            locale,
                            en: 'All episodes in this season are watched.',
                            zhHans: '本季所有分集均已观看',
                            zhHant: '本季所有分集均已觀看',
                            ja: 'このシーズンの全エピソードを視聴済みです。',
                          ),
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      TextButton(
                        key: const Key('episode_filter_reset_btn'),
                        onPressed: () => setState(() {
                          _filter = _EpisodeFilterMode.all;
                          _userPickedRange = false;
                          _activeRangeIndex = _computeDefaultRangeIndex();
                        }),
                        child: Text(
                          _t(
                            locale,
                            en: 'Show All',
                            zhHans: '显示全部',
                            zhHant: '顯示全部',
                            ja: 'すべて表示',
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : _viewMode == EpisodeListViewMode.compactGrid
              ? GridView.builder(
                  key: ValueKey(
                    'season_grid_compact_${widget.activeSeason}_${_filter.name}_${safeRangeIndex}_${pagedEpisodes.length}',
                  ),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: pagedEpisodes.length,
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: isTv ? 96.0 : 76.0,
                    mainAxisExtent: isTv ? 64.0 : 54.0,
                    crossAxisSpacing: FiraSpacing.sm,
                    mainAxisSpacing: FiraSpacing.sm,
                  ),
                  itemBuilder: (context, idx) {
                    final ep = pagedEpisodes[idx];
                    final fallbackIdx =
                        fallbackIndexById[ep.id] ??
                        ((rangeChunks.isEmpty
                                ? 0
                                : rangeChunks[safeRangeIndex].startIndex) +
                            idx +
                            1);
                    return _CompactEpisodeNumberTile(
                      episode: ep,
                      fallbackIndex: fallbackIdx,
                      isTv: isTv,
                      onTap: () => widget.onPlayEpisode(ep, episodes),
                      onSecondaryTapUp: widget.onEpisodeSecondaryTapUp != null
                          ? (pos) => widget.onEpisodeSecondaryTapUp!(ep, pos)
                          : null,
                      onLongPress: widget.onEpisodeLongPress != null
                          ? () => widget.onEpisodeLongPress!(ep)
                          : null,
                    );
                  },
                )
              : LayoutBuilder(
                  key: ValueKey(
                    'season_grid_cards_${widget.activeSeason}_${_filter.name}_${safeRangeIndex}_${pagedEpisodes.length}',
                  ),
                  builder: (context, constraints) {
                    const spacing = FiraSpacing.lg;
                    final layoutPlan = analyzeEpisodeTitleLayout(pagedEpisodes);
                    final textScale =
                        MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
                    if (layoutPlan.mode ==
                        EpisodeAdaptiveLayoutMode.wideTitleCards) {
                      final wideCols = layoutPlan.recommendedColumns(
                        constraints.maxWidth,
                        isTv: isTv,
                      );
                      final hasAnyInProgress = pagedEpisodes.any(
                        (e) => e.progressFraction > 0.01 && !e.isWatched,
                      );
                      final baseFontSize = isTv ? 15.0 : 13.0;
                      final titleBlockHeight =
                          layoutPlan.recommendedTitleMaxLines *
                          baseFontSize *
                          1.48 *
                          textScale;
                      final wideMainAxisExtent = math.max(
                        isTv ? 112.0 : 100.0,
                        (FiraSpacing.md * 2) +
                            math.max(FiraSizes.touchTargetMin, titleBlockHeight) +
                            (hasAnyInProgress ? (FiraSpacing.xs + 10.0) : 0.0) +
                            12.0,
                      );
                      return GridView.builder(
                        key: const Key('episode_wide_title_grid_view'),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: pagedEpisodes.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: wideCols,
                          crossAxisSpacing: spacing,
                          mainAxisSpacing: FiraSpacing.md,
                          mainAxisExtent: wideMainAxisExtent,
                        ),
                        itemBuilder: (context, idx) {
                          final ep = pagedEpisodes[idx];
                          final fallbackIdx =
                              fallbackIndexById[ep.id] ??
                              ((rangeChunks.isEmpty
                                      ? 0
                                      : rangeChunks[safeRangeIndex].startIndex) +
                                  idx +
                                  1);
                          return WideTitleEpisodeCard(
                            episode: ep,
                            fallbackIndex: fallbackIdx,
                            maxTitleLines: layoutPlan.recommendedTitleMaxLines,
                            isTv: isTv,
                            onTap: () => widget.onPlayEpisode(ep, episodes),
                            onToggleWatched: widget.onToggleEpisodeWatched != null
                                ? () => widget.onToggleEpisodeWatched!(ep)
                                : null,
                            onSecondaryTapUp:
                                widget.onEpisodeSecondaryTapUp != null
                                ? (pos) =>
                                      widget.onEpisodeSecondaryTapUp!(ep, pos)
                                : null,
                            onLongPress: widget.onEpisodeLongPress != null
                                ? () => widget.onEpisodeLongPress!(ep)
                                : null,
                          );
                        },
                      );
                    }

                    final cols = layoutPlan.recommendedCardColumns(
                      constraints.maxWidth,
                      isTv: isTv,
                    );
                    final cardWidth =
                        (constraints.maxWidth - spacing * (cols - 1)) / cols;
                    final mediaHeight = cardWidth * 9 / 16;
                    final cardTitleMaxLines = math.max(
                      1,
                      layoutPlan.recommendedTitleMaxLines,
                    );
                    final hasOverview = pagedEpisodes.any(
                      (e) =>
                          e.overview != null && e.overview!.trim().isNotEmpty,
                    );
                    final hasBadges = pagedEpisodes.any(
                      (e) =>
                          e.resolutionBadge != null ||
                          e.hdrBadge != null ||
                          (e.videoCodec != null && e.videoCodec!.isNotEmpty),
                    );
                    final platform = Theme.of(context).platform;
                    final isTouchCard =
                        platform == TargetPlatform.android ||
                        platform == TargetPlatform.iOS;
                    final toggleRowMinHeight =
                        widget.onToggleEpisodeWatched != null
                        ? (isTouchCard ? FiraSizes.touchTargetMin : 36.0)
                        : 0.0;
                    final titleRowHeight = math.max(
                      toggleRowMinHeight,
                      (22.0 * cardTitleMaxLines + 6.0) * textScale,
                    );
                    final footerHeight =
                        (FiraSpacing.md * 2) +
                        titleRowHeight +
                        (hasOverview
                            ? (46.0 * textScale + FiraSpacing.xs + 2)
                            : 0.0) +
                        (hasBadges ? (30.0 * textScale + FiraSpacing.sm) : 0.0) +
                        14.0;
                    final mainAxisExtent = mediaHeight + footerHeight;

                    return GridView.builder(
                      key: const Key('episode_cards_grid_view'),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: pagedEpisodes.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        crossAxisSpacing: spacing,
                        mainAxisSpacing: spacing,
                        mainAxisExtent: mainAxisExtent,
                      ),
                      itemBuilder: (context, idx) {
                        final ep = pagedEpisodes[idx];
                        final fallbackIdx =
                            fallbackIndexById[ep.id] ??
                            ((rangeChunks.isEmpty
                                    ? 0
                                    : rangeChunks[safeRangeIndex].startIndex) +
                                idx +
                                1);
                        return MediaDetailEpisodeCard(
                          episode: ep,
                          fallbackIndex: fallbackIdx,
                          zh: zh,
                          maxTitleLines: cardTitleMaxLines,
                          seriesBackdropPath: widget.seriesBackdropPath,
                          onTap: () => widget.onPlayEpisode(ep, episodes),
                          onToggleWatched: widget.onToggleEpisodeWatched != null
                              ? () => widget.onToggleEpisodeWatched!(ep)
                              : null,
                          onSecondaryTapUp:
                              widget.onEpisodeSecondaryTapUp != null
                              ? (pos) =>
                                    widget.onEpisodeSecondaryTapUp!(ep, pos)
                              : null,
                          onLongPress: widget.onEpisodeLongPress != null
                              ? () => widget.onEpisodeLongPress!(ep)
                              : null,
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// High-density numbered episode tile with TV DPAD focus & progress bar.
class _CompactEpisodeNumberTile extends StatelessWidget {
  const _CompactEpisodeNumberTile({
    required this.episode,
    required this.fallbackIndex,
    required this.isTv,
    required this.onTap,
    this.onSecondaryTapUp,
    this.onLongPress,
  });

  final FiraMediaItem episode;
  final int fallbackIndex;
  final bool isTv;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final epNo = episode.episodeNo ?? fallbackIndex;
    final progress = episode.progressFraction.clamp(0.0, 1.0);
    final inProgress = progress > 0.01 && !episode.isWatched;
    final tooltipText = episode.title.trim().isNotEmpty
        ? 'E${epNo.toString().padLeft(2, '0')} · ${episode.title.trim()}'
        : 'E${epNo.toString().padLeft(2, '0')}';

    final tileBody = Tooltip(
      message: tooltipText,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: onSecondaryTapUp != null
            ? (details) => onSecondaryTapUp!(details.globalPosition)
            : null,
        onLongPress: onLongPress,
        child: Container(
          key: Key('episode_compact_tile_${episode.id}'),
          decoration: BoxDecoration(
            color: inProgress
                ? colors.accentSoft
                : colors.surfaceElevated,
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(
              color: inProgress
                  ? colors.accent.withValues(alpha: 0.55)
                  : episode.isWatched
                  ? colors.flameGold.withValues(alpha: 0.35)
                  : colors.hairlineBorder,
              width: inProgress ? 1.1 : 0.75,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Text(
                  '$epNo',
                  style: (isTv ? textTheme.titleMedium : textTheme.titleSmall)
                      ?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: inProgress
                            ? colors.accent
                            : episode.isWatched
                            ? colors.onSurfaceVariant
                            : colors.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              if (episode.isWatched)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(
                    Icons.check_circle_rounded,
                    key: Key('episode_compact_watched_${episode.id}'),
                    size: 13,
                    color: colors.flameGold,
                  ),
                ),
              if (inProgress)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    key: Key('episode_compact_progress_${episode.id}'),
                    value: progress,
                    minHeight: 3.0,
                    backgroundColor: colors.scrim,
                    valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return TvFocusableCard(
      onActivate: onTap,
      borderRadius: FiraRadius.control,
      focusedScale: isTv ? 1.06 : 1.02,
      semanticLabel: tooltipText,
      child: tileBody,
    );
  }
}

/// TV-DPAD 可聚焦的「整季字幕 / Batch Subtitles」分季头操作按钮。
class _SeasonBatchSubtitlesButton extends StatelessWidget {
  const _SeasonBatchSubtitlesButton({
    required this.isTv,
    required this.running,
    required this.label,
    required this.onActivate,
  });

  final bool isTv;
  final bool running;
  final String label;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return TvFocusableCard(
      key: const Key('batch_season_subtitles_btn'),
      onActivate: onActivate,
      borderRadius: FiraRadius.control,
      focusedScale: isTv ? 1.06 : 1.02,
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.md,
          vertical: FiraSpacing.xs + 3,
        ),
        decoration: BoxDecoration(
          color: running ? colors.accentSoft : colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.control),
          border: Border.all(
            color: running
                ? colors.accent.withValues(alpha: 0.6)
                : colors.hairlineBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (running)
              SizedBox.square(
                dimension: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.accent,
                ),
              )
            else
              Icon(
                Icons.subtitles_outlined,
                size: 17,
                color: colors.accent,
              ),
            const SizedBox(width: FiraSpacing.xs + 2),
            Text(
              label,
              style: textTheme.labelLarge?.copyWith(
                color: running ? colors.accent : colors.onSurface,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
