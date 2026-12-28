// F3: Searchable Per-Profile Watch History Timeline Tab.
// Supports text search, status filtering (All / Watched / In Progress),
// 1-tap Resume / Rewatch with active profileId, and per-entry Remove from History.

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_detail_page.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import 'viewing_stats_charts.dart';
import 'viewing_stats_models.dart';

enum _HistoryFilter { all, watched, inProgress }

class WatchHistoryTimelineView extends ConsumerStatefulWidget {
  const WatchHistoryTimelineView({
    super.key,
    required this.entries,
    required this.profileId,
    required this.gutter,
    required this.bottomPad,
    this.onRemovedEntry,
  });

  final List<FiraWatchHistoryEntry> entries;
  final int profileId;
  final double gutter;
  final double bottomPad;
  final ValueChanged<String>? onRemovedEntry;

  @override
  ConsumerState<WatchHistoryTimelineView> createState() =>
      _WatchHistoryTimelineViewState();
}

class _WatchHistoryTimelineViewState
    extends ConsumerState<WatchHistoryTimelineView> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  _HistoryFilter _filter = _HistoryFilter.all;
  final Set<String> _locallyRemovedUids = <String>{};
  bool _launching = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _formatDateGroup(DateTime? dt, Locale locale) {
    if (dt == null) {
      return statsL10n(
        locale,
        en: 'Earlier',
        zhHans: '更早',
        zhHant: '更早',
        ja: '以前',
      );
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(target).inDays;
    if (diffDays <= 0) {
      return statsL10n(
        locale,
        en: 'Today',
        zhHans: '今天',
        zhHant: '今天',
        ja: '今日',
      );
    }
    if (diffDays == 1) {
      return statsL10n(
        locale,
        en: 'Yesterday',
        zhHans: '昨天',
        zhHant: '昨天',
        ja: '昨日',
      );
    }
    if (diffDays <= 7) {
      return statsL10n(
        locale,
        en: 'This Week',
        zhHans: '本周',
        zhHant: '本週',
        ja: '今週',
      );
    }
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
  }

  String _formatClock(DateTime? dt) {
    if (dt == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}';
  }

  Future<void> _playEntry(
    FiraWatchHistoryEntry entry, {
    required bool startOver,
  }) async {
    if (_launching || entry.item.id <= 0) return;
    setState(() => _launching = true);
    try {
      final core = ref.read(firaCoreProvider);
      final target = await core.resolvePlayback(entry.item.id);
      if (!mounted) return;
      if (target == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).mediaPlaybackUnavailable),
          ),
        );
        return;
      }
      final scopedTarget = target.copyWith(
        profileId: target.profileId ?? widget.profileId,
        resumePositionMs: startOver ? 0 : target.resumePositionMs,
      );
      if (await tryOpenLocalOpticalDiscForTarget(
        context,
        target: scopedTarget,
        ref: ref,
        mediaItemId: entry.item.id,
      )) {
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: scopedTarget,
            startFromBeginning: startOver,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _removeEntry(FiraWatchHistoryEntry entry) async {
    final locale = Localizations.localeOf(context);
    setState(() => _locallyRemovedUids.add(entry.item.uid));
    try {
      await ref
          .read(firaCoreProvider)
          .removeWatchHistoryEntry(
            entry.item.uid,
            profileId: widget.profileId > 0 ? widget.profileId : null,
          );
      widget.onRemovedEntry?.call(entry.item.uid);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(detailedViewingStatsProvider);
      ref.invalidate(viewingStatsProvider);
      ref.invalidate(continueWatchingProvider);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            statsL10n(
              locale,
              en: 'Removed "${entry.item.title}" from watch history',
              zhHans: '已从观影历史移除「${entry.item.title}」',
              zhHant: '已從觀影歷史移除「${entry.item.title}」',
              ja: '視聴履歴から「${entry.item.title}」を削除しました',
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _locallyRemovedUids.remove(entry.item.uid));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final needle = _query.trim().toLowerCase();

    final filtered = widget.entries
        .where((e) {
          if (_locallyRemovedUids.contains(e.item.uid)) return false;
          if (_filter == _HistoryFilter.watched && !e.item.isWatched) {
            return false;
          }
          if (_filter == _HistoryFilter.inProgress && e.item.isWatched) {
            return false;
          }
          if (needle.isEmpty) return true;
          final hay =
              '${e.item.title} ${e.item.originalTitle ?? ''}'.toLowerCase();
          return hay.contains(needle);
        })
        .toList(growable: false);

    return Column(
      key: const Key('watch_history_timeline_view'),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            FiraSpacing.sm,
            widget.gutter,
            FiraSpacing.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('watch_history_search_field'),
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: statsL10n(
                    locale,
                    en: 'Search watch history...',
                    zhHans: '搜索观影历史记录…',
                    zhHant: '搜尋觀影歷史記錄…',
                    ja: '視聴履歴を検索…',
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.clear_rounded, size: 18),
                        )
                      : null,
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                spacing: FiraSpacing.xs,
                children: [
                  ChoiceChip(
                    key: const Key('history_filter_all'),
                    label: Text(l10n.libraryAll),
                    selected: _filter == _HistoryFilter.all,
                    onSelected: (_) =>
                        setState(() => _filter = _HistoryFilter.all),
                  ),
                  ChoiceChip(
                    key: const Key('history_filter_watched'),
                    label: Text(l10n.statsWatched),
                    selected: _filter == _HistoryFilter.watched,
                    onSelected: (_) =>
                        setState(() => _filter = _HistoryFilter.watched),
                  ),
                  ChoiceChip(
                    key: const Key('history_filter_in_progress'),
                    label: Text(
                      statsL10n(
                        locale,
                        en: 'In Progress',
                        zhHans: '观看中',
                        zhHant: '觀看中',
                        ja: '視聴途中',
                      ),
                    ),
                    selected: _filter == _HistoryFilter.inProgress,
                    onSelected: (_) =>
                        setState(() => _filter = _HistoryFilter.inProgress),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? FiraEmptyState(
                  key: const Key('watch_history_empty'),
                  pose: FiraMascotPose.sleeping,
                  mascotSize: 108,
                  title: l10n.statsRecentWatched,
                  body: l10n.statsEmpty,
                )
              : ListView.builder(
                  key: const Key('watch_history_list'),
                  padding: EdgeInsets.fromLTRB(
                    widget.gutter,
                    0,
                    widget.gutter,
                    widget.bottomPad,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (ctx, idx) {
                    final entry = filtered[idx];
                    final groupLabel = _formatDateGroup(entry.playedAt, locale);
                    final prevGroup = idx > 0
                        ? _formatDateGroup(filtered[idx - 1].playedAt, locale)
                        : null;
                    final showHeader = groupLabel != prevGroup;
                    final item = entry.item;
                    final hasPoster =
                        item.posterPath != null &&
                        item.posterPath!.trim().isNotEmpty;
                    final epTag =
                        item.seasonNo != null && item.episodeNo != null
                        ? 'S${item.seasonNo!.toString().padLeft(2, '0')}E${item.episodeNo!.toString().padLeft(2, '0')}'
                        : null;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showHeader)
                          Padding(
                            padding: EdgeInsets.only(
                              top: idx == 0 ? FiraSpacing.xs : FiraSpacing.md,
                              bottom: FiraSpacing.xs + 2,
                            ),
                            child: FiraSectionHeader(title: groupLabel),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                          child: FiraSurfaceCard(
                            padding: EdgeInsets.zero,
                            child: Material(
                              type: MaterialType.transparency,
                              borderRadius: BorderRadius.circular(
                                FiraRadius.card,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                key: Key('watch_history_row_${item.id}'),
                                onTap: () => Navigator.of(context).push(
                                  FiraCinemaPageRoute<void>(
                                    builder: (_) =>
                                        MediaDetailPage(initialItem: item),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(FiraSpacing.sm + 2),
                                  child: Row(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(
                                          FiraRadius.control,
                                        ),
                                        child: SizedBox(
                                          width: 44,
                                          height: 62,
                                          child: hasPoster
                                              ? Image.file(
                                                  File(item.posterPath!),
                                                  fit: BoxFit.cover,
                                                  cacheWidth: 160,
                                                  errorBuilder: (_, _, _) =>
                                                      _posterFallback(colors),
                                                )
                                              : _posterFallback(colors),
                                        ),
                                      ),
                                      const SizedBox(width: FiraSpacing.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodyMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              [
                                                ?epTag,
                                                if (item.year != null)
                                                  '${item.year}',
                                                ?item.resolutionBadge,
                                                if (entry.playedAt != null)
                                                  _formatClock(entry.playedAt),
                                              ].join(' · '),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          FiraRadius.pill,
                                                        ),
                                                    child: SizedBox(
                                                      height: 4,
                                                      child: Stack(
                                                        fit: StackFit.expand,
                                                        children: [
                                                          ColoredBox(
                                                            color: colors
                                                                .surfaceVariant,
                                                          ),
                                                          FractionallySizedBox(
                                                            alignment: Alignment
                                                                .centerLeft,
                                                            widthFactor:
                                                                (entry.progressPercent /
                                                                        100.0)
                                                                    .clamp(
                                                                      0.0,
                                                                      1.0,
                                                                    ),
                                                            child: ColoredBox(
                                                              color:
                                                                  item.isWatched
                                                                  ? colors
                                                                        .success
                                                                  : colors
                                                                        .accent,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(
                                                  width: FiraSpacing.sm,
                                                ),
                                                Text(
                                                  '${entry.progressPercent.round()}%',
                                                  style: textTheme.labelSmall
                                                      ?.copyWith(
                                                        color: colors
                                                            .onSurfaceVariant,
                                                        fontFeatures: const [
                                                          FontFeature.tabularFigures(),
                                                        ],
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: FiraSpacing.xs),
                                      IconButton(
                                        key: Key(
                                          'watch_history_play_${item.id}',
                                        ),
                                        tooltip: item.isWatched
                                            ? statsL10n(
                                                locale,
                                                en: 'Rewatch',
                                                zhHans: '重看',
                                                zhHant: '重看',
                                                ja: 'もう一度再生',
                                              )
                                            : l10n.actionResume,
                                        onPressed: _launching
                                            ? null
                                            : () => unawaited(
                                                _playEntry(
                                                  entry,
                                                  startOver: item.isWatched,
                                                ),
                                              ),
                                        icon: Icon(
                                          item.isWatched
                                              ? Icons.replay_rounded
                                              : Icons.play_arrow_rounded,
                                        ),
                                      ),
                                      IconButton(
                                        key: Key(
                                          'watch_history_remove_${item.id}',
                                        ),
                                        tooltip: statsL10n(
                                          locale,
                                          en: 'Remove from History',
                                          zhHans: '从历史中移除',
                                          zhHant: '從歷史中移除',
                                          ja: '履歴から削除',
                                        ),
                                        onPressed: () =>
                                            unawaited(_removeEntry(entry)),
                                        icon: Icon(
                                          Icons.delete_outline_rounded,
                                          color: colors.onSurfaceVariant,
                                          size: 20,
                                        ),
                                      ),
                                    ],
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
      ],
    );
  }

  Widget _posterFallback(FiraColors colors) => ColoredBox(
    color: colors.surfaceVariant,
    child: Center(
      child: Icon(
        Icons.movie_outlined,
        size: 20,
        color: colors.onSurfaceVariant,
      ),
    ),
  );
}
