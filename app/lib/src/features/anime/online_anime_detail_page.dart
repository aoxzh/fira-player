// 在线番剧详情与选集页：Bangumi 封面/评分/标签/剧情简介、多线路标签、
// 分集中文标题与单集剧情概要、已看标记、追番收藏、规则源切换，点击剧集直接解析视频流启动播放。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../player/player_cinema_drawers.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_service.dart';
import 'kazumi_webview_sniffer.dart';
import 'online_anime_cards.dart';
import 'online_anime_detail_widgets.dart';

class OnlineAnimeDetailPage extends ConsumerStatefulWidget {
  const OnlineAnimeDetailPage({
    super.key,
    required this.rule,
    required this.item,
    this.alternatives = const [],
    this.initialRoadIndex = 0,
    this.bangumiSubjectId,
    this.initialCoverUrl,
  });

  final KazumiRuleModel rule;
  final KazumiSearchItem item;

  /// 同名番剧在其他规则中的备选条目，支持一键换源。
  final List<(KazumiRuleModel, KazumiSearchItem)> alternatives;
  final int initialRoadIndex;

  /// 可选预匹配的 Bangumi Subject ID（从每日放送表或搜索卡片带入）。
  final int? bangumiSubjectId;

  /// 可选预加载海报封面 URL。
  final String? initialCoverUrl;

  @override
  ConsumerState<OnlineAnimeDetailPage> createState() =>
      _OnlineAnimeDetailPageState();
}

class _OnlineAnimeDetailPageState extends ConsumerState<OnlineAnimeDetailPage> {
  late KazumiRuleModel _activeRule;
  late KazumiSearchItem _activeItem;
  bool _loading = true;
  bool _resolving = false;
  bool _synopsisExpanded = false;
  bool _reverseEpisodeOrder = false;
  String? _error;
  String? _lastResolveDiagnostic;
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
      if (mounted) {
        final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
        final label = formatKazumiFailureLabel(
          classifyKazumiFailure(e),
          isZh: zh,
        );
        setState(() => _error = '$label\n$e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<(FiraPlaybackTarget, Map<String, String>?)?> _resolveEpisodeAt(
    KazumiRoad road,
    int epIndex,
    String? coverUrl, {
    int? roadIndexOverride,
  }) async {
    if (epIndex < 0 || epIndex >= road.episodes.length) return null;
    final ep = road.episodes[epIndex];
    final resolvedRoadIdx = roadIndexOverride ?? _selectedRoad;
    String? streamUrl;
    var headers = _activeRule.buildRequestHeaders();

    Object? lastError;
    if (!_activeRule.useWebview) {
      try {
        final resolved = await ref
            .read(kazumiEngineProvider)
            .resolveEpisodeStream(_activeRule, ep.url);
        if (resolved.isPlayable) {
          streamUrl = resolved.streamUrl;
          headers = resolved.httpHeaders;
        }
      } catch (e) {
        lastError = e;
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      final sniffed = await ref
          .read(kazumiWebViewSnifferProvider)
          .sniff(rule: _activeRule, pageUrl: ep.url);
      if (sniffed.isPlayable) {
        streamUrl = sniffed.streamUrl;
        headers = sniffed.httpHeaders;
      } else if (sniffed.error != null) {
        lastError ??= sniffed.error;
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      // Auto-fallback: if the selected road failed (e.g. a broken `/share/`
      // road while another road has direct `.m3u8` links), automatically probe
      // matching episode index on sibling roads before giving up!
      for (var altRoadIdx = 0; altRoadIdx < _roads.length; altRoadIdx++) {
        if (altRoadIdx == resolvedRoadIdx) continue;
        final altRoad = _roads[altRoadIdx];
        if (epIndex >= altRoad.episodes.length) continue;
        final altEp = altRoad.episodes[epIndex];
        final altUri = Uri.tryParse(altEp.url);
        if (altUri != null && isDirectPlayableMediaUri(altUri)) {
          streamUrl = altEp.url;
          headers = _activeRule.buildRequestHeaders();
          break;
        }
        try {
          final altResolved = await ref
              .read(kazumiEngineProvider)
              .resolveEpisodeStream(_activeRule, altEp.url);
          if (altResolved.isPlayable) {
            streamUrl = altResolved.streamUrl;
            headers = altResolved.httpHeaders;
            break;
          }
        } catch (_) {}
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      if (mounted) {
        final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
        _lastResolveDiagnostic = formatKazumiFailureLabel(
          classifyKazumiFailure(lastError, needsWebView: true),
          isZh: zh,
        );
      }
      return null;
    }
    _lastResolveDiagnostic = null;

    final existingRec = ref
        .read(kazumiHistoryProvider)
        .where((r) => r.key == '${_activeRule.name}::${_activeItem.detailUrl}')
        .firstOrNull;
    final resumeMs = (existingRec != null &&
            existingRec.lastRoadIndex == resolvedRoadIdx &&
            existingRec.lastEpisodeIndex == epIndex &&
            existingRec.lastPositionMs > 0)
        ? existingRec.lastPositionMs
        : 0;

    await ref
        .read(kazumiHistoryProvider.notifier)
        .upsertWatchProgress(
          ruleName: _activeRule.name,
          title: _activeItem.title,
          detailUrl: _activeItem.detailUrl,
          coverUrl: coverUrl ?? _activeItem.coverUrl,
          roadIndex: resolvedRoadIdx,
          episodeIndex: epIndex,
          episodeName: ep.name,
          positionMs: resumeMs,
        );

    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'kazumi:${_activeRule.name}:${ep.url.hashCode}',
      title: _activeItem.title,
      subtitle: '${_activeRule.name} · ${ep.name}',
      uri: streamUrl,
      viaProxy: false,
      container: streamUrl.toLowerCase().contains('.m3u8') ? 'hls' : 'mp4',
      sizeBytes: 0,
      resumePositionMs: resumeMs,
      durationMs: 0,
    );
    return (target, headers);
  }

  Future<void> _showWebviewFallbackDialog(
    KazumiRoad road,
    int epIndex,
    String pageUrl,
  ) async {
    final l10n = AppLocalizations.of(context);
    final ep = road.episodes[epIndex];
    final pasted = await showKazumiManualStreamFallbackDialog(
      context,
      pageUrl: pageUrl,
      diagnosticReason: _lastResolveDiagnostic,
    );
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

  Future<void> _playEpisode(
    KazumiRoad road,
    int epIndex,
    String? coverUrl,
  ) async {
    if (_resolving) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _resolving = true);
    try {
      final resolved = await _resolveEpisodeAt(road, epIndex, coverUrl);
      if (!mounted) return;
      if (resolved == null) {
        setState(() => _resolving = false);
        await _showWebviewFallbackDialog(
          road,
          epIndex,
          road.episodes[epIndex].url,
        );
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
      final routeOptions = [
        for (final r in _roads)
          PlayerRouteOption(
            name: r.name,
            episodes: [
              for (final ep in r.episodes)
                PlayerRouteEpisode(name: ep.name, url: ep.url),
            ],
          ),
      ];
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: resolved.$1,
            httpHeaders: resolved.$2,
            queue: FiraPlaybackQueue(items: queueItems, currentIndex: epIndex),
            onResolveQueueEpisode: (nextIdx) => _resolveEpisodeAt(road, nextIdx, coverUrl),
            routes: routeOptions,
            initialRouteIndex: _selectedRoad,
            onResolveRouteEpisode: (routeIdx, epIdx) =>
                (routeIdx < 0 || routeIdx >= _roads.length)
                    ? Future.value(null)
                    : _resolveEpisodeAt(_roads[routeIdx], epIdx, coverUrl, roadIndexOverride: routeIdx),
          ),
        ),
      );
    } catch (e) {
      if (mounted) messenger?.showSnackBar(SnackBar(content: Text('$e')));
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
    final enrichAsync = ref.watch(
      bangumiAnimeEnrichmentProvider((
        title: _activeItem.title,
        subjectId: widget.bangumiSubjectId,
      )),
    );
    final enrichment = enrichAsync.asData?.value;
    final subject = enrichment?.subject;
    final effectiveCover =
        _activeItem.coverUrl ?? widget.initialCoverUrl ?? subject?.coverUrl;
    final hasEpisodePlots =
        enrichment != null && enrichment.episodesByNumber.isNotEmpty;

    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final activeRoad = _roads.isNotEmpty
        ? _roads[_selectedRoad.clamp(0, _roads.length - 1)]
        : null;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              leading: canPop
                  ? IconButton(
                      key: const Key('online_anime_detail_back_btn'),
                      tooltip: l10n.playerBack,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  : null,
              title: _activeItem.title,
              subtitle: _activeRule.name,
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              actions: [
                IconButton(
                  key: const Key('online_anime_detail_favorite_btn'),
                  tooltip: l10n.animeTrackFavorite,
                  onPressed: () => ref
                      .read(kazumiHistoryProvider.notifier)
                      .toggleFavorite(
                        ruleName: _activeRule.name,
                        title: _activeItem.title,
                        detailUrl: _activeItem.detailUrl,
                        coverUrl: effectiveCover,
                      ),
                  icon: Icon(
                    isFavorite
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    color: isFavorite ? colors.accent : null,
                  ),
                ),
                IconButton(
                  key: const Key('online_anime_detail_refresh_btn'),
                  tooltip: l10n.castRefresh,
                  onPressed: _loading ? null : _loadRoads,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Expanded(
              child: CustomScrollView(
                slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.lg,
              ),
              child: FiraSurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimeDetailPosterCover(url: effectiveCover),
                        const SizedBox(width: FiraSpacing.lg),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: FiraSpacing.sm,
                                runSpacing: FiraSpacing.xs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  FiraMetaTag(label: _activeRule.name),
                                  if (subject?.rating != null &&
                                      subject!.rating! > 0)
                                    FiraMetaTag(
                                      label:
                                          '★ ${subject.rating!.toStringAsFixed(1)}',
                                    ),
                                  if (isFavorite)
                                    FiraMetaTag(
                                      label: l10n.animeTrackedBadge,
                                      tone: FiraMetaTagTone.accent,
                                    ),
                                  if (record != null &&
                                      record.lastEpisodeName.isNotEmpty)
                                    FiraMetaTag(label: record.lastEpisodeName),
                                ],
                              ),
                              const SizedBox(height: FiraSpacing.sm),
                              Text(
                                _activeItem.title,
                                style: textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (subject?.originalTitle != null &&
                                  subject!.originalTitle!.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  subject.originalTitle!,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (subject?.airDate != null &&
                                  subject!.airDate!.isNotEmpty) ...[
                                const SizedBox(height: FiraSpacing.xs),
                                Text(
                                  subject.airDate!,
                                  style: textTheme.labelMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (subject != null &&
                                  subject.tags.isNotEmpty) ...[
                                const SizedBox(height: FiraSpacing.sm),
                                Wrap(
                                  spacing: FiraSpacing.xs,
                                  runSpacing: FiraSpacing.xs,
                                  children: [
                                    for (final tag in subject.tags)
                                      FiraMetaTag(label: tag),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                      if (subject?.summary != null &&
                          subject!.summary!.isNotEmpty) ...[
                        const SizedBox(height: FiraSpacing.md),
                        Text(
                          l10n.animeSynopsisTitle,
                          style: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: FiraSpacing.xs),
                        GestureDetector(
                          onTap: () => setState(
                            () => _synopsisExpanded = !_synopsisExpanded,
                          ),
                          child: AnimatedSize(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : FiraDurations.fast,
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topLeft,
                            child: Text(
                              subject.summary!,
                              maxLines: _synopsisExpanded ? null : 3,
                              overflow: _synopsisExpanded
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ],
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
                      const SizedBox(height: FiraSpacing.md),
                      Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (activeRoad != null &&
                              activeRoad.episodes.isNotEmpty)
                            FilledButton.icon(
                              key: const Key('anime_resume_play_btn'),
                              onPressed: _resolving
                                  ? null
                                  : () {
                                      final targetEp =
                                          (record != null &&
                                              record.lastRoadIndex ==
                                                  _selectedRoad)
                                          ? record.lastEpisodeIndex.clamp(
                                              0,
                                              activeRoad.episodes.length - 1,
                                            )
                                          : 0;
                                      unawaited(
                                        _playEpisode(
                                          activeRoad,
                                          targetEp,
                                          effectiveCover,
                                        ),
                                      );
                                    },
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                              ),
                              label: Text(
                                record != null &&
                                        record.lastEpisodeName.isNotEmpty
                                    ? '${Localizations.localeOf(context).languageCode.startsWith('zh') ? '续播' : 'Resume'} · ${record.lastEpisodeName}'
                                    : l10n.actionPlay,
                              ),
                            ),
                          PopupMenuButton<KazumiWatchStatus>(
                            key: const Key('anime_status_selector'),
                            initialValue:
                                record?.watchStatus ??
                                KazumiWatchStatus.watching,
                            onSelected: (st) => ref
                                .read(kazumiHistoryProvider.notifier)
                                .setWatchStatus(
                                  ruleName: _activeRule.name,
                                  title: _activeItem.title,
                                  detailUrl: _activeItem.detailUrl,
                                  status: st,
                                  coverUrl: effectiveCover,
                                ),
                            itemBuilder: (_) {
                              final zh = Localizations.localeOf(
                                context,
                              ).languageCode.startsWith('zh');
                              return [
                                for (final st in KazumiWatchStatus.values)
                                  PopupMenuItem(
                                    value: st,
                                    child: Text(
                                      kazumiWatchStatusLabel(st, l10n, zh),
                                    ),
                                  ),
                              ];
                            },
                            child: Chip(
                              avatar: const Icon(
                                Icons.bookmark_add_outlined,
                                size: 16,
                              ),
                              label: Text(
                                kazumiWatchStatusLabel(
                                  record?.watchStatus ??
                                      KazumiWatchStatus.watching,
                                  l10n,
                                  Localizations.localeOf(
                                    context,
                                  ).languageCode.startsWith('zh'),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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
                child: Row(
                  children: [
                    Expanded(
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
                                onSelected: (_) =>
                                    setState(() => _selectedRoad = i),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    TextButton.icon(
                      key: const Key('anime_ep_sort_toggle'),
                      onPressed: () => setState(
                        () => _reverseEpisodeOrder = !_reverseEpisodeOrder,
                      ),
                      icon: Icon(
                        _reverseEpisodeOrder
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded,
                        size: 16,
                      ),
                      label: Text(
                        Localizations.localeOf(
                              context,
                            ).languageCode.startsWith('zh')
                            ? (_reverseEpisodeOrder ? '倒序' : '正序')
                            : (_reverseEpisodeOrder ? 'Newest' : 'Oldest'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (activeRoad != null && hasEpisodePlots)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  0,
                  gutter,
                  FiraSpacing.xxxl,
                ),
                sliver: SliverList.separated(
                  itemCount: activeRoad.episodes.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: FiraSpacing.sm),
                  itemBuilder: (context, visualIdx) {
                    final idx = _reverseEpisodeOrder
                        ? activeRoad.episodes.length - 1 - visualIdx
                        : visualIdx;
                    final ep = activeRoad.episodes[idx];
                    final epMeta = enrichment.matchEpisode(ep.name, idx);
                    final isLastWatched =
                        record != null &&
                        record.lastRoadIndex == _selectedRoad &&
                        record.lastEpisodeIndex == idx;
                    return AnimeEnrichedEpisodeTile(
                      episode: ep,
                      meta: epMeta,
                      isLastWatched: isLastWatched,
                      disabled: _resolving,
                      onTap: () => _playEpisode(activeRoad, idx, effectiveCover),
                    );
                  },
                ),
              )
            else if (activeRoad != null)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  0,
                  gutter,
                  FiraSpacing.xxxl,
                ),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, visualIdx) {
                    final idx = _reverseEpisodeOrder
                        ? activeRoad.episodes.length - 1 - visualIdx
                        : visualIdx;
                    final ep = activeRoad.episodes[idx];
                    final isLastWatched =
                        record != null &&
                        record.lastRoadIndex == _selectedRoad &&
                        record.lastEpisodeIndex == idx;
                    return InkWell(
                      onTap: _resolving
                          ? null
                          : () => _playEpisode(activeRoad, idx, effectiveCover),
                      borderRadius: BorderRadius.circular(FiraRadius.control),
                      child: Container(
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(
                          horizontal: FiraSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: isLastWatched
                              ? colors.accentSoft
                              : colors.surfaceElevated,
                          borderRadius: BorderRadius.circular(
                            FiraRadius.control,
                          ),
                          border: Border.all(
                            color: isLastWatched
                                ? colors.accent
                                : colors.hairlineBorder,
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
            ),
          ],
        ),
      ),
    );
  }
}
