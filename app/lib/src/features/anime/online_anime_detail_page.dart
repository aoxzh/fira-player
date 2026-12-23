// 在线番剧详情与选集页：多线路标签（线路 1 / 线路 2）、剧集网格、已看标记、追番收藏、
// 规则源切换，点击剧集直接解析视频流并携带 Referer / User-Agent 启动 VideoPlayerPage。

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import 'kazumi_rule_service.dart';

class OnlineAnimeDetailPage extends ConsumerStatefulWidget {
  const OnlineAnimeDetailPage({
    super.key,
    required this.rule,
    required this.item,
    this.alternatives = const [],
    this.initialRoadIndex = 0,
  });

  final KazumiRuleModel rule;
  final KazumiSearchItem item;

  /// 同名番剧在其他规则中的备选条目，支持一键换源。
  final List<(KazumiRuleModel, KazumiSearchItem)> alternatives;
  final int initialRoadIndex;

  @override
  ConsumerState<OnlineAnimeDetailPage> createState() =>
      _OnlineAnimeDetailPageState();
}

class _OnlineAnimeDetailPageState extends ConsumerState<OnlineAnimeDetailPage> {
  late KazumiRuleModel _activeRule;
  late KazumiSearchItem _activeItem;
  bool _loading = true;
  bool _resolving = false;
  String? _error;
  List<KazumiRoad> _roads = const [];
  int _selectedRoad = 0;

  @override
  void initState() {
    super.initState();
    _activeRule = widget.rule;
    _activeItem = widget.item;
    _selectedRoad = widget.initialRoadIndex;
    unawaited(_loadRoads());
  }

  Future<void> _loadRoads() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final roads = await ref
          .read(kazumiEngineProvider)
          .fetchRoads(_activeRule, _activeItem.detailUrl);
      if (!mounted) return;
      setState(() {
        _roads = roads;
        _selectedRoad = roads.isEmpty
            ? 0
            : _selectedRoad.clamp(0, roads.length - 1);
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<(FiraPlaybackTarget, Map<String, String>?)?> _resolveEpisodeAt(
    KazumiRoad road,
    int epIndex,
  ) async {
    if (epIndex < 0 || epIndex >= road.episodes.length) return null;
    final ep = road.episodes[epIndex];
    final resolved = await ref
        .read(kazumiEngineProvider)
        .resolveEpisodeStream(_activeRule, ep.url);
    if (!resolved.isPlayable) return null;

    await ref
        .read(kazumiHistoryProvider.notifier)
        .upsertWatchProgress(
          ruleName: _activeRule.name,
          title: _activeItem.title,
          detailUrl: _activeItem.detailUrl,
          coverUrl: _activeItem.coverUrl,
          roadIndex: _selectedRoad,
          episodeIndex: epIndex,
          episodeName: ep.name,
        );

    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'kazumi:${_activeRule.name}:${ep.url.hashCode}',
      title: _activeItem.title,
      subtitle: '${_activeRule.name} · ${ep.name}',
      uri: resolved.streamUrl!,
      viaProxy: false,
      container: resolved.streamUrl!.toLowerCase().contains('.m3u8')
          ? 'hls'
          : 'mp4',
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: 0,
    );
    return (target, resolved.httpHeaders);
  }

  Future<void> _showWebviewFallbackDialog(
    KazumiRoad road,
    int epIndex,
    String pageUrl,
  ) async {
    final l10n = AppLocalizations.of(context);
    final ep = road.episodes[epIndex];
    final pasteCtrl = TextEditingController();
    final pasted = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.animeManualPlayTitle),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.animeStreamFailed,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: context.firaColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              OutlinedButton.icon(
                onPressed: () async {
                  final ok = await openExternalUrl(pageUrl);
                  if (!ok) {
                    await Clipboard.setData(ClipboardData(text: pageUrl));
                  }
                },
                icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                label: Text(l10n.animeOpenInBrowser),
              ),
              const SizedBox(height: FiraSpacing.md),
              TextField(
                controller: pasteCtrl,
                decoration: InputDecoration(
                  labelText: l10n.animePasteStreamUrl,
                  hintText: l10n.animePasteStreamHint,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.serverCancel),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(pasteCtrl.text.trim()),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(l10n.actionPlay),
          ),
        ],
      ),
    );
    pasteCtrl.dispose();
    if (pasted == null || pasted.isEmpty || !mounted) return;
    if (!isValidKazumiHttpUrl(pasted)) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(l10n.animeStreamFailed)));
      return;
    }
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'kazumi:${_activeRule.name}:${ep.url.hashCode}',
      title: _activeItem.title,
      subtitle: '${_activeRule.name} · ${ep.name}',
      uri: pasted,
      viaProxy: false,
      container: pasted.toLowerCase().contains('.m3u8') ? 'hls' : 'mp4',
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: 0,
    );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          httpHeaders: _activeRule.buildRequestHeaders(),
        ),
      ),
    );
  }

  Future<void> _playEpisode(KazumiRoad road, int epIndex) async {
    if (_resolving) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _resolving = true);
    try {
      final resolved = await _resolveEpisodeAt(road, epIndex);
      if (!mounted) return;
      if (resolved == null) {
        setState(() => _resolving = false);
        await _showWebviewFallbackDialog(road, epIndex, road.episodes[epIndex].url);
        return;
      }
      final queueItems = [
        for (var i = 0; i < road.episodes.length; i++)
          FiraMediaItem(
            id: i + 1,
            uid: 'kazumi:${_activeRule.name}:${road.episodes[i].url.hashCode}',
            kind: 'episode',
            episodeNo: i + 1,
            title: road.episodes[i].name,
            durationMs: 0,
            positionMs: 0,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          ),
      ];
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: resolved.$1,
            httpHeaders: resolved.$2,
            queue: FiraPlaybackQueue(items: queueItems, currentIndex: epIndex),
            onResolveQueueEpisode: (nextIdx) => _resolveEpisodeAt(road, nextIdx),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger?.showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final history = ref.watch(kazumiHistoryProvider);
    final record = history
        .where((r) => r.key == '${_activeRule.name}::${_activeItem.detailUrl}')
        .firstOrNull;
    final isFavorite = record?.isFavorite ?? false;
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final activeRoad = _roads.isNotEmpty
        ? _roads[_selectedRoad.clamp(0, _roads.length - 1)]
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _activeItem.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: l10n.animeTrackFavorite,
            onPressed: () => ref
                .read(kazumiHistoryProvider.notifier)
                .toggleFavorite(
                  ruleName: _activeRule.name,
                  title: _activeItem.title,
                  detailUrl: _activeItem.detailUrl,
                  coverUrl: _activeItem.coverUrl,
                ),
            icon: Icon(
              isFavorite ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              color: isFavorite ? colors.flameGold : null,
            ),
          ),
          IconButton(
            tooltip: l10n.castRefresh,
            onPressed: _loading ? null : _loadRoads,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.lg,
              ),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TechBadge(
                            label: _activeRule.name,
                            tone: TechBadgeTone.flame,
                          ),
                          if (isFavorite)
                            TechBadge(
                              label: l10n.animeTrackedBadge,
                              tone: TechBadgeTone.gold,
                            ),
                          if (record != null && record.lastEpisodeName.isNotEmpty)
                            TechBadge(
                              label: record.lastEpisodeName,
                              tone: TechBadgeTone.cyan,
                            ),
                        ],
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      Text(
                        _activeItem.title,
                        style: textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (widget.alternatives.length > 1) ...[
                        const SizedBox(height: FiraSpacing.md),
                        Wrap(
                          spacing: FiraSpacing.xs,
                          runSpacing: FiraSpacing.xs,
                          children: [
                            for (final alt in widget.alternatives)
                              ChoiceChip(
                                label: Text(alt.$1.name),
                                selected: alt.$1.name == _activeRule.name,
                                onSelected: (_) {
                                  if (alt.$1.name == _activeRule.name) return;
                                  setState(() {
                                    _activeRule = alt.$1;
                                    _activeItem = alt.$2;
                                    _selectedRoad = 0;
                                  });
                                  unawaited(_loadRoads());
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_resolving)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: Row(
                  children: [
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Text(l10n.animeResolvingStream),
                  ],
                ),
              ),
            ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: FiraMascot(pose: FiraMascotPose.flying, size: 120),
              ),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: FiraEmptyState(
                pose: FiraMascotPose.shocked,
                title: l10n.animeStreamFailed,
                body: _error,
              ),
            )
          else if (_roads.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: FiraEmptyState(
                pose: FiraMascotPose.thinking,
                title: l10n.animeNoSearchResults,
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xs,
                  gutter,
                  FiraSpacing.md,
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _roads.length; i++) ...[
                        if (i > 0) const SizedBox(width: FiraSpacing.sm),
                        ChoiceChip(
                          label: Text(
                            '${l10n.animeRouteLabel(i + 1)} (${_roads[i].episodes.length})',
                          ),
                          selected: _selectedRoad == i,
                          onSelected: (_) => setState(() => _selectedRoad = i),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (activeRoad != null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  0,
                  gutter,
                  FiraSpacing.xxxl,
                ),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, idx) {
                    final ep = activeRoad.episodes[idx];
                    final isLastWatched =
                        record != null &&
                        record.lastRoadIndex == _selectedRoad &&
                        record.lastEpisodeIndex == idx;
                    return InkWell(
                      onTap: _resolving
                          ? null
                          : () => _playEpisode(activeRoad, idx),
                      borderRadius: BorderRadius.circular(FiraRadius.md),
                      child: Container(
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(
                          horizontal: FiraSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: isLastWatched
                              ? colors.accentSoft
                              : colors.surfaceElevated,
                          borderRadius: BorderRadius.circular(FiraRadius.md),
                          border: Border.all(
                            color: isLastWatched
                                ? colors.accent
                                : colors.outline,
                          ),
                        ),
                        child: Text(
                          ep.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            fontWeight: isLastWatched
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: isLastWatched
                                ? colors.accent
                                : Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    );
                  }, childCount: activeRoad.episodes.length),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 150,
                    mainAxisSpacing: FiraSpacing.sm,
                    crossAxisSpacing: FiraSpacing.sm,
                    childAspectRatio: 2.6,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
