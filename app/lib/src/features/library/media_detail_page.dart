// 影视详情页（影院横幅海报、技术规格徽章、主次操作栏、演职员跳转、分季单集与媒体轨道明细）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../platform/external_player.dart';
import '../../platform/reveal_file.dart';
import '../../theme/theme.dart';
import '../cast/cast_device_sheet.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import '../settings/tv_external_player_card.dart';
import 'collection_picker_sheet.dart';
import 'media_detail_hero.dart';
import 'media_detail_sections.dart';
import 'person_detail_page.dart';

class MediaDetailPage extends ConsumerStatefulWidget {
  const MediaDetailPage({
    super.key,
    required this.initialItem,
    this.initialDetail,
    this.initialCredits = const [],
    this.initialSimilarItems,
    this.onEnrichTap,
  });

  final FiraMediaItem initialItem;

  /// 可选预加载详情（用于离线兜底与 Widget 测试直接注入）。
  final FiraMediaDetail? initialDetail;

  /// 可选预加载演职员名单（支持点击跳转 [PersonDetailPage]，待 Rust DB 接口就绪后自动灌入）。
  final List<MediaCreditPerson> initialCredits;

  /// 可选相似影片推荐列表（More Like This；未提供时自动按片库同类型匹配）。
  final List<FiraMediaItem>? initialSimilarItems;

  /// 可选元数据重新刮削回调（由上层接入 TMDB / Bangumi 刮削流程）。
  final VoidCallback? onEnrichTap;

  @override
  ConsumerState<MediaDetailPage> createState() => _MediaDetailPageState();
}

class _MediaDetailPageState extends ConsumerState<MediaDetailPage> {
  bool? _favoriteOverride;
  bool? _watchedOverride;
  bool _overviewExpanded = false;
  int? _selectedSeason;
  int _selectedAudioIndex = 0;
  int _selectedSubtitleIndex = 0;
  bool _resolvingPlayback = false;

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _toggleFavorite(FiraMediaItem summary, bool current) async {
    final next = !current;
    setState(() => _favoriteOverride = next);
    try {
      await ref.read(firaCoreProvider).setFavorite(summary.id, next);
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (_) {
      if (mounted) setState(() => _favoriteOverride = current);
    }
  }

  Future<void> _toggleWatched(FiraMediaItem summary, bool current) async {
    final next = !current;
    setState(() => _watchedOverride = next);
    final durMs = summary.durationMs > 0 ? summary.durationMs : 1000;
    try {
      await ref.read(firaCoreProvider).saveWatchProgress(
        itemUid: summary.uid,
        positionMs: next ? durMs : 0,
        durationMs: durMs,
      );
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (_) {
      if (mounted) setState(() => _watchedOverride = current);
    }
  }

  Future<void> _playItem(
    FiraMediaItem item, {
    List<FiraMediaItem> orderedEpisodes = const [],
  }) async {
    if (_resolvingPlayback) return;
    setState(() => _resolvingPlayback = true);
    try {
      final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
      if (!mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isZh(context)
                  ? '当前未检测到可用播放源（离线/预览模式）'
                  : 'Playback source unavailable in offline preview',
            ),
          ),
        );
        return;
      }
      FiraPlaybackQueue? queue;
      if (orderedEpisodes.length > 1) {
        final idx = orderedEpisodes.indexWhere((e) => e.id == item.id);
        if (idx >= 0) {
          queue = FiraPlaybackQueue(items: orderedEpisodes, currentIndex: idx);
        }
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: target, queue: queue),
        ),
      );
    } finally {
      if (mounted) setState(() => _resolvingPlayback = false);
    }
  }

  Future<void> _openInExternalPlayer(FiraMediaItem item) async {
    final l10n = AppLocalizations.of(context);
    final customPath = ref.read(customExternalPlayerPathProvider);
    final preferredId = ref.read(preferredExternalPlayerProvider);
    final installed = detectInstalledPlayers(
      customExecutablePath: customPath.isEmpty ? null : customPath,
    );
    if (installed.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(l10n.externalPlayerNoneDetected)),
        );
      }
      return;
    }

    final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
    if (!mounted) return;
    if (target == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(l10n.externalPlayerLaunchFailed)),
      );
      return;
    }

    DetectedExternalPlayer? chosen;
    if (preferredId != null) {
      chosen = installed
          .where((p) => p.descriptor.id == preferredId)
          .firstOrNull;
    }
    if (chosen == null) {
      if (installed.length == 1) {
        chosen = installed.first;
      } else {
        chosen = await showModalBottomSheet<DetectedExternalPlayer>(
          context: context,
          builder: (ctx) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    l10n.externalPlayerOpenWith,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                for (final player in installed)
                  ListTile(
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: Text(player.descriptor.displayName),
                    subtitle: Text(
                      player.resolvedExecutable,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.of(ctx).pop(player),
                  ),
              ],
            ),
          ),
        );
      }
    }
    if (chosen == null || !mounted) return;

    final result = await launchExternalPlayer(
      descriptor: chosen.descriptor,
      resolvedExecutable: chosen.resolvedExecutable,
      request: ExternalPlayerLaunchRequest(
        mediaTarget: target.uri,
        subtitlePath: target.externalSubtitles.isNotEmpty
            ? target.externalSubtitles.first.uri
            : null,
        title: target.title,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          result.ok
              ? l10n.externalPlayerLaunched(chosen.descriptor.displayName)
              : '${l10n.externalPlayerLaunchFailed}: ${result.errorMessage ?? ''}',
        ),
      ),
    );
  }

  void _openPersonDetail(
    BuildContext context,
    MediaCreditPerson person,
    FiraMediaItem currentSummary,
  ) {
    final allLibrary =
        ref.read(libraryMediaProvider(null)).asData?.value ?? const [];
    final matching = <PersonCreditEntry>[
      PersonCreditEntry.fromMediaItem(
        currentSummary,
        role: person.role,
        character: person.character,
      ),
    ];
    final needle = person.name.trim().toLowerCase();
    for (final item in allLibrary) {
      if (item.id == currentSummary.id) continue;
      final hay = '${item.overview ?? ''} ${item.title}'.toLowerCase();
      if (needle.length >= 2 && hay.contains(needle)) {
        matching.add(
          PersonCreditEntry.fromMediaItem(item, role: person.role),
        );
      }
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PersonDetailPage(
          person: PersonDetailData(
            name: person.name,
            originalName: person.originalName,
            avatarPath: person.avatarPath,
            roles: [person.role],
            biography: person.biography,
            credits: matching,
          ),
          onCreditTap: (credit) {
            final match = allLibrary
                .where((m) => m.id == credit.itemId)
                .firstOrNull;
            if (match != null && match.id != currentSummary.id) {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MediaDetailPage(initialItem: match),
                ),
              );
            } else {
              Navigator.of(context).maybePop();
            }
          },
        ),
      ),
    );
  }

  Future<void> _markSeasonWatched(List<FiraMediaItem> seasonEpisodes) async {
    final zh = _isZh(context);
    final core = ref.read(firaCoreProvider);
    for (final ep in seasonEpisodes) {
      final durMs = ep.durationMs > 0 ? ep.durationMs : 1000;
      await core.saveWatchProgress(
        itemUid: ep.uid,
        positionMs: durMs,
        durationMs: durMs,
      );
    }
    setState(() => _watchedOverride = true);
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '已标记本季 ${seasonEpisodes.length} 集为已观看'
              : 'Marked ${seasonEpisodes.length} episodes as watched',
        ),
      ),
    );
  }

  List<FiraMediaItem> _resolveSimilarItems(FiraMediaItem summary) {
    if (widget.initialSimilarItems != null) return widget.initialSimilarItems!;
    final all = ref.watch(libraryMediaProvider(null)).asData?.value ?? const [];
    return all
        .where((m) => m.id != summary.id && m.kind == summary.kind)
        .take(10)
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final detail =
        ref.watch(mediaDetailProvider(widget.initialItem.id)).asData?.value ??
        widget.initialDetail ??
        FiraMediaDetail(summary: widget.initialItem);
    final summary = detail.summary;

    final isFavorite = _favoriteOverride ?? summary.isFavorite;
    final isWatched = _watchedOverride ?? summary.isWatched;
    final isSeries = summary.kind == 'series' || detail.episodes.isNotEmpty;
    final groupedSeasons = _groupSeasons(detail.episodes);
    final seasonKeys = _sortedSeasonKeys(groupedSeasons.keys);
    final activeSeason =
        _selectedSeason != null && groupedSeasons.containsKey(_selectedSeason)
        ? _selectedSeason
        : (seasonKeys.isNotEmpty ? seasonKeys.first : null);
    final primaryPlayItem = _resolvePrimaryPlayItem(
      summary,
      groupedSeasons,
      seasonKeys,
    );
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: MediaDetailHeroBanner(
              detail: detail,
              primaryPlayItem: primaryPlayItem,
              isFavorite: isFavorite,
              isWatched: isWatched,
              isSeries: isSeries,
              resolvingPlayback: _resolvingPlayback,
              gutter: gutter,
              canRevealFile: canRevealFiles,
              onBack: () => Navigator.of(context).maybePop(),
              onToggleFavorite: () => _toggleFavorite(summary, isFavorite),
              onToggleWatched: () => _toggleWatched(summary, isWatched),
              onPlayPrimary: () =>
                  _playItem(primaryPlayItem, orderedEpisodes: detail.episodes),
              onAddToCollection: () =>
                  showCollectionPickerSheet(context, itemId: summary.id),
              onOfflineDownload: () async {
                final messenger = ScaffoldMessenger.maybeOf(context);
                try {
                  await ref
                      .read(firaCoreProvider)
                      .offlineEnqueue(primaryPlayItem.id);
                  ref.read(libraryRefreshTickProvider.notifier).bump();
                  if (mounted) {
                    messenger?.showSnackBar(
                      SnackBar(content: Text(l10n.offlineDownloading)),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    messenger?.showSnackBar(SnackBar(content: Text('$e')));
                  }
                }
              },
              onCast: () => showCastDeviceSheet(
                context,
                itemId: primaryPlayItem.id,
                positionMs: primaryPlayItem.positionMs,
              ),
              onOpenExternalPlayer: () =>
                  _openInExternalPlayer(primaryPlayItem),
              onRevealFile: () async {
                final target = await ref
                    .read(firaCoreProvider)
                    .resolvePlayback(primaryPlayItem.id);
                if (target != null && !target.viaProxy) {
                  await revealFile(target.uri);
                }
              },
              onEnrichTap: widget.onEnrichTap,
              selectedAudioIndex: _selectedAudioIndex,
              selectedSubtitleIndex: _selectedSubtitleIndex,
              onSelectAudioIndex: (i) =>
                  setState(() => _selectedAudioIndex = i),
              onSelectSubtitleIndex: (i) =>
                  setState(() => _selectedSubtitleIndex = i),
            ),
          ),
          if (summary.overview != null && summary.overview!.trim().isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: MediaDetailOverviewSection(
                  overview: summary.overview!.trim(),
                  expanded: _overviewExpanded,
                  onToggle: () =>
                      setState(() => _overviewExpanded = !_overviewExpanded),
                ),
              ),
            ),
          if (widget.initialCredits.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: MediaDetailCastSection(
                  credits: widget.initialCredits,
                  onPersonTap: (person) =>
                      _openPersonDetail(context, person, summary),
                ),
              ),
            ),
          if (isSeries)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: MediaDetailEpisodesSection(
                  seasonKeys: seasonKeys,
                  groupedSeasons: groupedSeasons,
                  activeSeason: activeSeason,
                  seriesBackdropPath: summary.backdropPath ?? summary.posterPath,
                  onSelectSeason: (s) => setState(() => _selectedSeason = s),
                  onPlayEpisode: (ep, list) =>
                      _playItem(ep, orderedEpisodes: list),
                  onMarkSeasonWatched: activeSeason != null
                      ? () => _markSeasonWatched(
                          groupedSeasons[activeSeason] ?? const [],
                        )
                      : null,
                ),
              ),
            ),
          if (_resolveSimilarItems(summary).isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: MediaDetailSimilarSection(
                  items: _resolveSimilarItems(summary),
                  onTapItem: (sim) => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MediaDetailPage(initialItem: sim),
                    ),
                  ),
                ),
              ),
            ),
          if (detail.streams.isNotEmpty ||
              detail.container.isNotEmpty ||
              detail.fileSize > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.xxxl,
                ),
                child: MediaDetailStreamsSection(detail: detail),
              ),
            )
          else
            const SliverToBoxAdapter(
              child: SizedBox(height: FiraSpacing.xxxl),
            ),
        ],
      ),
    );
  }

  Map<int, List<FiraMediaItem>> _groupSeasons(List<FiraMediaItem> episodes) {
    final map = <int, List<FiraMediaItem>>{};
    for (final ep in episodes) {
      map.putIfAbsent(ep.seasonNo ?? 1, () => []).add(ep);
    }
    for (final list in map.values) {
      list.sort((a, b) {
        final cmp = (a.episodeNo ?? 0).compareTo(b.episodeNo ?? 0);
        return cmp != 0 ? cmp : a.title.compareTo(b.title);
      });
    }
    return map;
  }

  /// 正片季（1, 2, ...）排前，第 0 季（特别篇 / Specials）排后。
  List<int> _sortedSeasonKeys(Iterable<int> keys) => keys.toList()
    ..sort(
      (a, b) => a == 0 && b != 0
          ? 1
          : (b == 0 && a != 0 ? -1 : a.compareTo(b)),
    );

  FiraMediaItem _resolvePrimaryPlayItem(
    FiraMediaItem summary,
    Map<int, List<FiraMediaItem>> groupedSeasons,
    List<int> sortedSeasons,
  ) {
    final ordered = [for (final s in sortedSeasons) ...?groupedSeasons[s]];
    if (ordered.isEmpty) return summary;
    for (final ep in ordered) {
      if (!ep.isWatched && ep.positionMs > 0) return ep;
    }
    for (final ep in ordered) {
      if (!ep.isWatched) return ep;
    }
    return ordered.first;
  }
}
