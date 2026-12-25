// Isolated Kazumi-style Online NSFW Detail & Playback Page.
//
// Features:
// - Road/line switcher + episode list (with reverse order toggle & last-watched highlight)
// - Cross-source switcher when multiple NSFW rules match the same title
// - Stream resolution via KazumiRuleEngine + KazumiWebViewSniffer (Android/Windows/desktop)
//   + sibling-road auto-fallback + manual stream fallback dialog
// - Playback via VideoPlayerPage with full route/queue switching
// - Discreet thumbnail blur toggle respected on cover artwork
// - Favorites & watch history strictly isolated in `nsfwOnlineHistoryProvider`
// - Automatically closes if the NSFW session locks (background pause / quick lock / plugin disabled)

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../anime/kazumi_webview_sniffer.dart';
import '../anime/online_anime_detail_widgets.dart';
import '../player/player_cinema_drawers.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import 'nsfw_online_store.dart';
import 'nsfw_vault_widgets.dart';

class NsfwOnlineDetailPage extends ConsumerStatefulWidget {
  const NsfwOnlineDetailPage({
    super.key,
    required this.rule,
    required this.item,
    this.alternatives = const [],
    this.initialRoadIndex = 0,
    this.initialBlurThumbnails = true,
  });

  final KazumiRuleModel rule;
  final KazumiSearchItem item;

  /// Alternative matches from other enabled NSFW rules for quick source switching.
  final List<(KazumiRuleModel, KazumiSearchItem)> alternatives;
  final int initialRoadIndex;
  final bool initialBlurThumbnails;

  @override
  ConsumerState<NsfwOnlineDetailPage> createState() =>
      _NsfwOnlineDetailPageState();
}

class _NsfwOnlineDetailPageState extends ConsumerState<NsfwOnlineDetailPage> {
  late KazumiRuleModel _activeRule;
  late KazumiSearchItem _activeItem;
  late bool _blurThumbnails;
  bool _loading = true;
  bool _resolving = false;
  bool _reverseEpisodeOrder = false;
  String? _error;
  String? _lastResolveDiagnostic;
  List<KazumiRoad> _roads = const [];
  int _selectedRoad = 0;
  int? _selectedEpisodeIndex;

  @override
  void initState() {
    super.initState();
    _activeRule = widget.rule;
    _activeItem = widget.item;
    _selectedRoad = widget.initialRoadIndex;
    _blurThumbnails = widget.initialBlurThumbnails;
    unawaited(_loadRoads());
  }

  Future<void> _loadRoads() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final roads = await ref
          .read(nsfwOnlineEngineProvider)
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
    int epIndex, {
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
            .read(nsfwOnlineEngineProvider)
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
              .read(nsfwOnlineEngineProvider)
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
        .read(nsfwOnlineHistoryProvider)
        .where((r) => r.key == '${_activeRule.name}::${_activeItem.detailUrl}')
        .firstOrNull;
    final resumeMs = (existingRec != null &&
            existingRec.lastRoadIndex == resolvedRoadIdx &&
            existingRec.lastEpisodeIndex == epIndex &&
            existingRec.lastPositionMs > 0)
        ? existingRec.lastPositionMs
        : 0;

    await ref
        .read(nsfwOnlineHistoryProvider.notifier)
        .upsertWatchProgress(
          ruleName: _activeRule.name,
          title: _activeItem.title,
          detailUrl: _activeItem.detailUrl,
          coverUrl: _activeItem.coverUrl,
          roadIndex: resolvedRoadIdx,
          episodeIndex: epIndex,
          episodeName: ep.name,
          positionMs: resumeMs,
        );

    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'nsfw_online:${_activeRule.name}:${ep.url.hashCode}',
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

  Future<void> _showManualFallback(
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
      itemUid: 'nsfw_online:${_activeRule.name}:${ep.url.hashCode}',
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
    if (epIndex < 0 || epIndex >= road.episodes.length) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _resolving = true;
      _selectedEpisodeIndex = epIndex;
    });
    try {
      final resolved = await _resolveEpisodeAt(road, epIndex);
      if (!mounted) return;
      if (resolved == null) {
        setState(() => _resolving = false);
        await _showManualFallback(road, epIndex, road.episodes[epIndex].url);
        return;
      }
      final queueItems = [
        for (var i = 0; i < road.episodes.length; i++)
          FiraMediaItem(
            id: i + 1,
            uid:
                'nsfw_online:${_activeRule.name}:${road.episodes[i].url.hashCode}',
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
            onResolveQueueEpisode: (nextIdx) =>
                _resolveEpisodeAt(road, nextIdx),
            routes: routeOptions,
            initialRouteIndex: _selectedRoad,
            onResolveRouteEpisode: (routeIdx, epIdx) =>
                (routeIdx < 0 || routeIdx >= _roads.length)
                ? Future.value(null)
                : _resolveEpisodeAt(
                    _roads[routeIdx],
                    epIdx,
                    roadIndexOverride: routeIdx,
                  ),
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
    ref.listen<bool>(nsfwVaultUnlockedProvider, (prev, next) {
      if (prev == true && !next && mounted) {
        Navigator.of(context).maybePop();
      }
    });

    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final history = ref.watch(nsfwOnlineHistoryProvider);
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
      key: const Key('nsfw_online_detail_page'),
      appBar: AppBar(
        title: Text(
          _activeItem.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            key: const Key('nsfw_detail_blur_btn'),
            tooltip: _blurThumbnails
                ? l10n.nsfwVaultBlurTooltipOn
                : l10n.nsfwVaultBlurTooltipOff,
            onPressed: () => setState(() => _blurThumbnails = !_blurThumbnails),
            icon: Icon(
              _blurThumbnails
                  ? Icons.blur_on_rounded
                  : Icons.blur_off_rounded,
            ),
          ),
          IconButton(
            key: const Key('nsfw_detail_favorite_btn'),
            tooltip: l10n.nsfwOnlineTabFavorites,
            onPressed: () => ref
                .read(nsfwOnlineHistoryProvider.notifier)
                .toggleFavorite(
                  ruleName: _activeRule.name,
                  title: _activeItem.title,
                  detailUrl: _activeItem.detailUrl,
                  coverUrl: _activeItem.coverUrl,
                ),
            icon: Icon(
              isFavorite
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              color: isFavorite ? colors.accent : null,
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NsfwDiscreetPosterThumb(
                        url: _activeItem.coverUrl,
                        width: 108,
                        height: 156,
                        blurThumbnail: _blurThumbnails,
                        blurLayerKey: const Key('nsfw_detail_cover_blur_layer'),
                        fallbackLabel: _activeItem.title,
                      ),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _activeItem.title,
                              style: textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            Wrap(
                              spacing: FiraSpacing.xs,
                              runSpacing: FiraSpacing.xs,
                              children: [
                                FiraMetaTag(label: _activeRule.name),
                                if (_activeRule.useWebview)
                                  const FiraMetaTag(label: 'WebView'),
                                if (record != null &&
                                    record.lastEpisodeName.isNotEmpty)
                                  FiraMetaTag(
                                    label: record.lastEpisodeName,
                                    tone: FiraMetaTagTone.success,
                                  ),
                              ],
                            ),
                            if (widget.alternatives.length > 1) ...[
                              const SizedBox(height: FiraSpacing.sm),
                              Text(
                                l10n.nsfwOnlineSwitchSource,
                                style: textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: FiraSpacing.xxs),
                              Wrap(
                                spacing: FiraSpacing.xs,
                                runSpacing: FiraSpacing.xs,
                                children: [
                                  for (final alt in widget.alternatives)
                                    ChoiceChip(
                                      label: Text(alt.$1.name),
                                      selected:
                                          alt.$1.name == _activeRule.name &&
                                          alt.$2.detailUrl ==
                                              _activeItem.detailUrl,
                                      onSelected: (_) {
                                        if (alt.$1.name == _activeRule.name &&
                                            alt.$2.detailUrl ==
                                                _activeItem.detailUrl) {
                                          return;
                                        }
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
                    ],
                  ),
                  if (_resolving) ...[
                    const SizedBox(height: FiraSpacing.md),
                    Row(
                      children: [
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Text(
                          l10n.nsfwOnlineResolvingStream,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: FiraSpacing.lg),
                  if (_loading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(FiraSpacing.xl),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (_error != null)
                    FiraEmptyState(
                      pose: FiraMascotPose.shocked,
                      title: l10n.nsfwVaultLoadFailed,
                      body: _error,
                      primaryAction: OutlinedButton(
                        onPressed: _loadRoads,
                        child: Text(l10n.nsfwVaultRetry),
                      ),
                    )
                  else if (_roads.isEmpty)
                    FiraEmptyState(
                      pose: FiraMascotPose.thinking,
                      title: l10n.nsfwOnlineEpisodeList,
                      body: l10n.nsfwOnlineNoRoads,
                      primaryAction: OutlinedButton(
                        onPressed: _loadRoads,
                        child: Text(l10n.nsfwVaultRetry),
                      ),
                    )
                  else ...[
                    // Road / Line switcher
                    if (_roads.length > 1) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < _roads.length; i++) ...[
                              if (i > 0) const SizedBox(width: FiraSpacing.xs),
                              ChoiceChip(
                                key: Key('nsfw_road_chip_$i'),
                                label: Text(
                                  '${_roads[i].name} (${_roads[i].episodes.length})',
                                ),
                                selected: _selectedRoad == i,
                                onSelected: (_) => setState(() {
                                  _selectedRoad = i;
                                  _selectedEpisodeIndex = null;
                                }),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.md),
                    ],
                    if (activeRoad != null) ...[
                      if (activeRoad.episodes.isNotEmpty) ...[
                        _buildEpisodeNavBar(context, activeRoad, record),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: FiraSectionHeader(
                              title: l10n.nsfwOnlineEpisodeList,
                              count: activeRoad.episodes.length,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => setState(
                              () =>
                                  _reverseEpisodeOrder = !_reverseEpisodeOrder,
                            ),
                            icon: Icon(
                              _reverseEpisodeOrder
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 16,
                            ),
                            label: Text(l10n.nsfwOnlineReverseOrder),
                          ),
                        ],
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      _buildEpisodeGrid(activeRoad, record),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeNavBar(
    BuildContext context,
    KazumiRoad road,
    KazumiWatchRecord? record,
  ) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final recordedIdx =
        (record != null &&
            record.lastRoadIndex == _selectedRoad &&
            record.lastEpisodeName.isNotEmpty)
        ? record.lastEpisodeIndex
        : null;
    final currentIdx = (_selectedEpisodeIndex ?? recordedIdx ?? 0).clamp(
      0,
      road.episodes.length - 1,
    );
    final hasPrev = currentIdx > 0;
    final hasNext = currentIdx < road.episodes.length - 1;
    final currentEp = road.episodes[currentIdx];

    return FiraSurfaceCard(
      key: const Key('nsfw_detail_episode_nav_bar'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.sm + 2,
        vertical: FiraSpacing.sm,
      ),
      child: Wrap(
        spacing: FiraSpacing.xs,
        runSpacing: FiraSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            key: const Key('nsfw_detail_prev_ep_btn'),
            onPressed: (_resolving || !hasPrev)
                ? null
                : () => unawaited(_playEpisode(road, currentIdx - 1)),
            icon: const Icon(Icons.skip_previous_rounded, size: 17),
            label: Text(zh ? '上一集' : 'Prev Ep'),
          ),
          FilledButton.icon(
            key: const Key('nsfw_detail_play_current_btn'),
            onPressed: _resolving
                ? null
                : () => unawaited(_playEpisode(road, currentIdx)),
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(
              '${recordedIdx != null ? (zh ? '继续: ' : 'Resume: ') : (zh ? '播放: ' : 'Play: ')}${currentEp.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          OutlinedButton.icon(
            key: const Key('nsfw_detail_next_ep_btn'),
            onPressed: (_resolving || !hasNext)
                ? null
                : () => unawaited(_playEpisode(road, currentIdx + 1)),
            icon: const Icon(Icons.skip_next_rounded, size: 17),
            label: Text(zh ? '下一集' : 'Next Ep'),
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeGrid(KazumiRoad road, KazumiWatchRecord? record) {
    final indices = [
      for (var i = 0; i < road.episodes.length; i++) i,
    ];
    final ordered = _reverseEpisodeOrder ? indices.reversed.toList() : indices;
    final colors = context.firaColors;

    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.sm,
      children: [
        for (final epIdx in ordered)
          Builder(
            builder: (context) {
              final ep = road.episodes[epIdx];
              final isLastWatched =
                  record != null &&
                  record.lastRoadIndex == _selectedRoad &&
                  record.lastEpisodeIndex == epIdx &&
                  record.lastEpisodeName.isNotEmpty;
              return ActionChip(
                key: Key('nsfw_episode_chip_$epIdx'),
                backgroundColor: isLastWatched ? colors.accentSoft : null,
                side: isLastWatched
                    ? BorderSide(color: colors.accent.withValues(alpha: 0.45))
                    : null,
                avatar: isLastWatched
                    ? Icon(
                        Icons.play_arrow_rounded,
                        size: 16,
                        color: colors.accent,
                      )
                    : null,
                label: Text(ep.name),
                onPressed: _resolving
                    ? null
                    : () => unawaited(_playEpisode(road, epIdx)),
              );
            },
          ),
      ],
    );
  }
}
