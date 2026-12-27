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
import 'anime_cf_verify_dialog.dart';
import 'bangumi_anime_enricher.dart';
import 'kazumi_rule_service.dart';
import 'kazumi_source_sheet.dart';
import 'kazumi_webview_sniffer.dart';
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
  AnimeSourceDiagnostic? _errorDiagnostic;
  AnimeSourceDiagnostic? _lastResolveDiagnosticInfo;
  final Set<String> _autoPromptedCfUrls = {};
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

  Future<void> _loadRoads({bool allowAutoCfPrompt = true}) async {
    setState(() {
      _loading = true;
      _error = null;
      _errorDiagnostic = null;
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
        final diag = AnimeSourceDiagnostic.diagnose(
          e,
          sourceName: _activeRule.name,
          targetUrl: _activeItem.detailUrl,
        );
        final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
        setState(() {
          _errorDiagnostic = diag;
          _error = '${diag.message(isZh: zh)}\n$e';
        });
        if (allowAutoCfPrompt &&
            diag.isCloudflare &&
            ref.read(animeAutoPromptCfVerifyProvider) &&
            _autoPromptedCfUrls.add(_activeItem.detailUrl)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            unawaited(
              _openBuiltInBrowserForRoads(
                mode: AnimeBrowserDialogMode.cloudflareVerify,
              ),
            );
          });
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openBuiltInBrowserForRoads({
    required AnimeBrowserDialogMode mode,
  }) async {
    final targetUrl =
        _errorDiagnostic?.targetUrl ??
        (isValidKazumiHttpUrl(_activeItem.detailUrl)
            ? _activeItem.detailUrl
            : _activeRule.baseURL);
    final launcher = ref.read(animeCfVerifyLauncherProvider);
    final result = await launcher(
      context,
      url: targetUrl,
      sourceName: _activeRule.name,
      mode: mode,
    );
    if (!mounted || result == null || !result.verified) return;
    await KazumiDioClient.instance.saveVerifiedSession(
      url: result.finalUrl,
      secondaryUrl: _activeRule.baseURL,
      cookieHeader: result.cookieHeader,
      userAgent: result.userAgent,
    );
    if (mounted) {
      await _loadRoads(allowAutoCfPrompt: false);
    }
  }

  Future<void> _switchToAnotherSource(String? coverUrl) async {
    if (widget.alternatives.length > 1) {
      final currentIdx = widget.alternatives.indexWhere(
        (alt) => alt.$1.name == _activeRule.name,
      );
      final next =
          widget.alternatives[(currentIdx + 1) % widget.alternatives.length];
      setState(() {
        _activeRule = next.$1;
        _activeItem = next.$2;
        _selectedRoad = 0;
      });
      await _loadRoads();
      return;
    }
    await showKazumiSourceSheet(
      context,
      keyword: _activeItem.title,
      bangumiSubjectId: widget.bangumiSubjectId,
      coverUrl: coverUrl ?? _activeItem.coverUrl,
      onSelectResult: (rule, item, _) {
        if (!mounted) return;
        setState(() {
          _activeRule = rule;
          _activeItem = item;
          _selectedRoad = 0;
        });
        unawaited(_loadRoads());
      },
    );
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
          headers = KazumiDioClient.instance.headersForOrigin(
            altEp.url,
            baseHeaders: _activeRule.buildRequestHeaders(),
          );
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
        } catch (e) {
          lastError ??= e;
        }
      }
    }

    if (streamUrl == null || streamUrl.isEmpty) {
      _lastResolveDiagnosticInfo = AnimeSourceDiagnostic.diagnose(
        lastError,
        sourceName: _activeRule.name,
        targetUrl: ep.url,
        emptyStreamOrEpisodes: lastError == null,
      );
      return null;
    }
    _lastResolveDiagnosticInfo = null;
    headers = KazumiDioClient.instance.headersForOrigin(
      streamUrl,
      baseHeaders: headers,
    );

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

  Future<bool> _verifyEpisodeInBuiltInBrowser(
    String pageUrl, {
    required AnimeBrowserDialogMode mode,
  }) async {
    final launcher = ref.read(animeCfVerifyLauncherProvider);
    final result = await launcher(
      context,
      url: pageUrl,
      sourceName: _activeRule.name,
      mode: mode,
    );
    if (!mounted || result == null || !result.verified) return false;
    await KazumiDioClient.instance.saveVerifiedSession(
      url: result.finalUrl,
      secondaryUrl: _activeRule.baseURL,
      cookieHeader: result.cookieHeader,
      userAgent: result.userAgent,
    );
    return true;
  }

  Future<void> _showWebviewFallbackDialog(
    KazumiRoad road,
    int epIndex,
    String pageUrl,
    String? coverUrl,
  ) async {
    final l10n = AppLocalizations.of(context);
    final ep = road.episodes[epIndex];
    final diag =
        _lastResolveDiagnosticInfo ??
        AnimeSourceDiagnostic.diagnose(
          null,
          sourceName: _activeRule.name,
          targetUrl: pageUrl,
          emptyStreamOrEpisodes: true,
        );

    final action = await showAnimeStreamErrorDialog(
      context,
      diagnostic: diag,
      pageUrl: pageUrl,
      autoPromptEnabled: ref.read(animeAutoPromptCfVerifyProvider),
      onToggleAutoPrompt: (v) =>
          ref.read(animeAutoPromptCfVerifyProvider.notifier).setEnabled(v),
    );
    if (action == null || !mounted) return;

    switch (action.kind) {
      case AnimeStreamErrorActionKind.verifyCloudflare:
        final verified = await _verifyEpisodeInBuiltInBrowser(
          diag.targetUrl ?? pageUrl,
          mode: AnimeBrowserDialogMode.cloudflareVerify,
        );
        if (verified && mounted) {
          unawaited(
            _playEpisode(road, epIndex, coverUrl, allowAutoCfPrompt: false),
          );
        }
      case AnimeStreamErrorActionKind.checkInBuiltInBrowser:
        final retryRequested = await _verifyEpisodeInBuiltInBrowser(
          diag.targetUrl ?? pageUrl,
          mode: AnimeBrowserDialogMode.inspectSite,
        );
        if (retryRequested && mounted) {
          unawaited(
            _playEpisode(road, epIndex, coverUrl, allowAutoCfPrompt: false),
          );
        }
      case AnimeStreamErrorActionKind.switchSource:
        await _switchToAnotherSource(coverUrl);
      case AnimeStreamErrorActionKind.retry:
        unawaited(
          _playEpisode(road, epIndex, coverUrl, allowAutoCfPrompt: false),
        );
      case AnimeStreamErrorActionKind.playManualUrl:
        final pasted = action.manualUrl?.trim() ?? '';
        if (pasted.isEmpty) return;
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
              httpHeaders: KazumiDioClient.instance.headersForOrigin(
                pasted,
                baseHeaders: _activeRule.buildRequestHeaders(),
              ),
            ),
          ),
        );
    }
  }

  Future<void> _playEpisode(
    KazumiRoad road,
    int epIndex,
    String? coverUrl, {
    bool allowAutoCfPrompt = true,
  }) async {
    if (_resolving) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _resolving = true);
    try {
      var resolved = await _resolveEpisodeAt(road, epIndex, coverUrl);
      if (!mounted) return;
      final epUrl = road.episodes[epIndex].url;
      if (resolved == null &&
          allowAutoCfPrompt &&
          (_lastResolveDiagnosticInfo?.isCloudflare ?? false) &&
          ref.read(animeAutoPromptCfVerifyProvider) &&
          _autoPromptedCfUrls.add(epUrl)) {
        setState(() => _resolving = false);
        final verified = await _verifyEpisodeInBuiltInBrowser(
          _lastResolveDiagnosticInfo?.targetUrl ?? epUrl,
          mode: AnimeBrowserDialogMode.cloudflareVerify,
        );
        if (!mounted) return;
        if (verified) {
          setState(() => _resolving = true);
          resolved = await _resolveEpisodeAt(road, epIndex, coverUrl);
          if (!mounted) return;
        }
      }
      if (resolved == null) {
        setState(() => _resolving = false);
        await _showWebviewFallbackDialog(
          road,
          epIndex,
          epUrl,
          coverUrl,
        );
        return;
      }
      final playbackTarget = resolved.$1;
      final playbackHeaders = resolved.$2;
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
            target: playbackTarget,
            httpHeaders: playbackHeaders,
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
              child: AnimeDetailHeroCard(
                activeRule: _activeRule,
                activeItem: _activeItem,
                effectiveCover: effectiveCover,
                subject: subject,
                record: record,
                isFavorite: isFavorite,
                synopsisExpanded: _synopsisExpanded,
                onToggleSynopsis: () => setState(
                  () => _synopsisExpanded = !_synopsisExpanded,
                ),
                alternatives: widget.alternatives,
                onSelectAlternative: (rule, item) {
                  if (rule.name == _activeRule.name) return;
                  setState(() {
                    _activeRule = rule;
                    _activeItem = item;
                    _selectedRoad = 0;
                  });
                  unawaited(_loadRoads());
                },
                activeRoad: activeRoad,
                selectedRoad: _selectedRoad,
                resolving: _resolving,
                onPlayEpisode: (road, epIndex) => unawaited(
                  _playEpisode(road, epIndex, effectiveCover),
                ),
                onChangeWatchStatus: (st) => ref
                    .read(kazumiHistoryProvider.notifier)
                    .setWatchStatus(
                      ruleName: _activeRule.name,
                      title: _activeItem.title,
                      detailUrl: _activeItem.detailUrl,
                      status: st,
                      coverUrl: effectiveCover,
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
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.md,
                  gutter,
                  FiraSpacing.xxxl,
                ),
                child: AnimeSourceErrorCard(
                  diagnostic:
                      _errorDiagnostic ??
                      AnimeSourceDiagnostic.diagnose(
                        _error,
                        sourceName: _activeRule.name,
                        targetUrl: _activeItem.detailUrl,
                      ),
                  autoPromptEnabled: ref.watch(animeAutoPromptCfVerifyProvider),
                  onToggleAutoPrompt: (v) => ref
                      .read(animeAutoPromptCfVerifyProvider.notifier)
                      .setEnabled(v),
                  onVerifyInBuiltInBrowser: () => unawaited(
                    _openBuiltInBrowserForRoads(
                      mode: AnimeBrowserDialogMode.cloudflareVerify,
                    ),
                  ),
                  onSwitchSource: () =>
                      unawaited(_switchToAnotherSource(effectiveCover)),
                  onCheckInBuiltInBrowser: () => unawaited(
                    _openBuiltInBrowserForRoads(
                      mode: AnimeBrowserDialogMode.inspectSite,
                    ),
                  ),
                  onRetry: () => unawaited(_loadRoads()),
                ),
              ),
            )
          else if (_roads.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.md,
                  gutter,
                  FiraSpacing.xxxl,
                ),
                child: AnimeSourceErrorCard(
                  diagnostic: AnimeSourceDiagnostic.diagnose(
                    null,
                    sourceName: _activeRule.name,
                    targetUrl: _activeItem.detailUrl,
                    emptyStreamOrEpisodes: true,
                  ),
                  onSwitchSource: () =>
                      unawaited(_switchToAnotherSource(effectiveCover)),
                  onCheckInBuiltInBrowser: () => unawaited(
                    _openBuiltInBrowserForRoads(
                      mode: AnimeBrowserDialogMode.inspectSite,
                    ),
                  ),
                  onRetry: () => unawaited(_loadRoads()),
                ),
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
