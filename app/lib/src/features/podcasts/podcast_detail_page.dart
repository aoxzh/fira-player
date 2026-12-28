// Episode detail list and 1-tap VideoPlayerPage launcher for a subscribed
// Podcast / Video RSS feed, with local resume progress & episode queue.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import '../plugins/plugin_l10n.dart';
import 'podcast_service.dart';

/// Builds a [FiraPlaybackTarget] for a podcast episode (honoring saved resume ms).
FiraPlaybackTarget buildPodcastPlaybackTarget(
  PodcastFeed feed,
  PodcastEpisode episode, {
  int resumePositionMs = 0,
}) {
  final lower = episode.mediaUrl.toLowerCase();
  final container = lower.contains('.m3u8')
      ? 'hls'
      : lower.contains('.webm')
      ? 'webm'
      : lower.contains('.mkv')
      ? 'mkv'
      : lower.contains('.mp3')
      ? 'mp3'
      : 'mp4';
  return FiraPlaybackTarget(
    itemId: 0,
    itemUid: 'podcast:${episode.id}',
    title: episode.title,
    subtitle: feed.title,
    uri: episode.mediaUrl,
    viaProxy: false,
    container: container,
    sizeBytes: 0,
    resumePositionMs: resumePositionMs,
    durationMs: episode.durationSec * 1000,
  );
}

class PodcastDetailPage extends ConsumerWidget {
  const PodcastDetailPage({
    super.key,
    required this.feedId,
    this.onPlayEpisode,
  });

  final String feedId;
  final void Function(PodcastFeed feed, PodcastEpisode episode)? onPlayEpisode;

  String _formatDuration(int secs) {
    if (secs <= 0) return '';
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    if (h > 0) {
      return '${h}h ${m.toString().padLeft(2, '0')}m';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _playEpisode(
    BuildContext context,
    WidgetRef ref,
    PodcastFeed feed,
    int index,
  ) async {
    final ep = feed.episodes[index];
    if (onPlayEpisode != null) {
      onPlayEpisode!(feed, ep);
      return;
    }
    final prog = ref.read(podcastStateProvider).progressByEpisodeId[ep.id];
    final resumeMs = (prog != null && !prog.completed) ? prog.positionMs : 0;
    final target = buildPodcastPlaybackTarget(
      feed,
      ep,
      resumePositionMs: resumeMs,
    );
    final queue = feed.episodes.length > 1
        ? FiraPlaybackQueue(
            items: [
              for (var i = 0; i < feed.episodes.length; i++)
                FiraMediaItem(
                  id: i + 1,
                  uid: 'podcast:${feed.episodes[i].id}',
                  kind: 'episode',
                  episodeNo: i + 1,
                  title: feed.episodes[i].title,
                  durationMs: feed.episodes[i].durationSec * 1000,
                  positionMs: 0,
                  isWatched: false,
                  isFavorite: false,
                  childCount: 0,
                ),
            ],
            currentIndex: index,
          )
        : null;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          queue: queue,
          onResolveQueueEpisode: queue == null
              ? null
              : (nextIdx) async {
                  if (nextIdx < 0 || nextIdx >= feed.episodes.length) {
                    return null;
                  }
                  final nextEp = feed.episodes[nextIdx];
                  final nextProg = ref
                      .read(podcastStateProvider)
                      .progressByEpisodeId[nextEp.id];
                  final nextResume = (nextProg != null && !nextProg.completed)
                      ? nextProg.positionMs
                      : 0;
                  return (
                    buildPodcastPlaybackTarget(
                      feed,
                      nextEp,
                      resumePositionMs: nextResume,
                    ),
                    null,
                  );
                },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(podcastStateProvider);
    final feed = state.feeds.where((f) => f.id == feedId).firstOrNull;
    final colors = context.firaColors;
    final gutter = FiraAdaptiveInfo.of(context).horizontalGutter;

    if (feed == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(AppLocalizations.of(context).playerBack),
            ),
          ),
        ),
      );
    }

    final refreshing = state.refreshingFeedIds.contains(feed.id);
    return Scaffold(
      key: Key('podcast_detail_page_${feed.id}'),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.xs,
              ),
              child: FiraPageHeader(
                leading: IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                title: feed.title,
                subtitle: feed.author.isNotEmpty ? feed.author : feed.feedUrl,
                actions: [
                  IconButton(
                    tooltip: pluginText(
                      context,
                      en: 'Refresh Feed',
                      zhHans: '刷新订阅',
                      zhHant: '重新整理訂閱',
                      ja: 'フィードを更新',
                    ),
                    onPressed: refreshing
                        ? null
                        : () => unawaited(
                            ref
                                .read(podcastStateProvider.notifier)
                                .refreshFeed(feed.id),
                          ),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: pluginText(
                      context,
                      en: 'Unsubscribe',
                      zhHans: '取消订阅',
                      zhHant: '取消訂閱',
                      ja: '購読解除',
                    ),
                    onPressed: () async {
                      await ref
                          .read(podcastStateProvider.notifier)
                          .deleteFeed(feed.id);
                      if (context.mounted) Navigator.of(context).maybePop();
                    },
                    icon: Icon(Icons.delete_outline_rounded, color: colors.danger),
                  ),
                ],
              ),
            ),
            if (refreshing) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  gutter,
                  MediaQuery.paddingOf(context).bottom + FiraSpacing.xxl,
                ),
                itemCount: feed.episodes.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: FiraSpacing.xs + 2),
                itemBuilder: (ctx, idx) {
                  final ep = feed.episodes[idx];
                  final prog = state.progressByEpisodeId[ep.id];
                  final dur = _formatDuration(ep.durationSec);
                  return FiraSurfaceCard(
                    key: Key('podcast_episode_tile_$idx'),
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    onTap: () => unawaited(_playEpisode(context, ref, feed, idx)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              ep.isVideo
                                  ? Icons.play_circle_outline_rounded
                                  : Icons.headphones_rounded,
                              size: 22,
                              color: colors.accent,
                            ),
                            const SizedBox(width: FiraSpacing.sm),
                            Expanded(
                              child: Text(
                                ep.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (dur.isNotEmpty) ...[
                              const SizedBox(width: FiraSpacing.xs),
                              FiraMetaTag(label: dur),
                            ],
                            if (prog?.completed == true) ...[
                              const SizedBox(width: FiraSpacing.xs),
                              Icon(
                                Icons.check_circle_rounded,
                                size: 18,
                                color: colors.success,
                              ),
                            ],
                          ],
                        ),
                        if (ep.description.isNotEmpty) ...[
                          const SizedBox(height: FiraSpacing.xs),
                          Text(
                            ep.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                        if (prog != null &&
                            !prog.completed &&
                            prog.fraction > 0.02) ...[
                          const SizedBox(height: FiraSpacing.xs + 2),
                          LinearProgressIndicator(
                            value: prog.fraction,
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
