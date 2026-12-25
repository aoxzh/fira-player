// 影视详情页（影院横幅海报、技术规格徽章、主次操作栏、演职员跳转、分季单集与媒体轨道明细）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../platform/external_player.dart';
import '../../platform/reveal_file.dart';
import '../../theme/theme.dart';
import '../cast/cast_device_sheet.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';
import '../settings/tv_external_player_card.dart';
import '../sources/bluray_folder_opener.dart';
import 'collection_picker_sheet.dart';
import 'fix_match_dialog.dart';
import 'media_detail_hero.dart';
import 'media_detail_sections.dart';
import 'media_info_sheet.dart';
import 'person_detail_page.dart';

class MediaDetailPage extends ConsumerStatefulWidget {
  const MediaDetailPage({
    super.key,
    required this.initialItem,
    this.initialDetail,
    this.initialCredits = const [],
    this.initialSimilarItems,
    this.initialVersions,
    this.onEnrichTap,
    this.heroTag,
  });

  final FiraMediaItem initialItem;

  /// 可选预加载详情（用于离线兜底与 Widget 测试直接注入）。
  final FiraMediaDetail? initialDetail;

  /// 可选预加载演职员名单（未注入时自动从 Rust `listItemCredits` 实时加载）。
  final List<MediaCreditPerson> initialCredits;

  /// 可选相似影片推荐列表（未注入时自动从 Rust `listSimilarItems` 实时加载）。
  final List<FiraMediaItem>? initialSimilarItems;

  /// 可选多版本列表（未注入时自动从 Rust `listItemVersions` 实时加载）。
  final List<FiraMediaVersion>? initialVersions;

  /// 可选元数据重新刮削回调（由上层接入 TMDB / Bangumi 刮削流程）。
  final VoidCallback? onEnrichTap;

  /// 可选 Hero 共享元素标签（仅在调用方保证页面内唯一时传入）。
  final Object? heroTag;

  @override
  ConsumerState<MediaDetailPage> createState() => _MediaDetailPageState();
}

class _MediaDetailPageState extends ConsumerState<MediaDetailPage> {
  bool? _favoriteOverride;
  bool? _watchedOverride;
  final Set<int> _locallyWatchedEpisodeIds = <int>{};
  bool _overviewExpanded = false;
  int? _selectedSeason;
  int _selectedVersionIndex = 0;
  int _selectedAudioIndex = 0;
  int _selectedSubtitleIndex = 0;
  bool _resolvingPlayback = false;
  bool _writingNfo = false;
  bool _preloadingEpisodes = false;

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

  Future<void> _toggleWatched(
    FiraMediaItem summary,
    bool current, {
    bool isSeries = false,
  }) async {
    final next = !current;
    setState(() => _watchedOverride = next);
    final core = ref.read(firaCoreProvider);
    final durMs = summary.durationMs > 0 ? summary.durationMs : 1000;
    try {
      if (isSeries && summary.id > 0) {
        final updated = await core.markSeriesOrSeasonWatched(
          seriesId: summary.id,
          seasonNo: null,
          watched: next,
        );
        if (updated == 0) {
          await core.saveWatchProgress(
            itemUid: summary.uid,
            positionMs: next ? durMs : 0,
            durationMs: durMs,
          );
        }
      } else {
        await core.saveWatchProgress(
          itemUid: summary.uid,
          positionMs: next ? durMs : 0,
          durationMs: durMs,
        );
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    } catch (_) {
      if (mounted) setState(() => _watchedOverride = current);
    }
  }

  Future<FiraPlaybackTarget?> _resolveTargetForVersion(
    FiraMediaItem item,
    FiraMediaVersion? version,
  ) async {
    final core = ref.read(firaCoreProvider);
    final base = await core.resolvePlayback(item.id);
    if (version == null) return base;
    if (version.isLocal && version.path.isNotEmpty) {
      return FiraPlaybackTarget(
        itemId: item.id,
        itemUid: item.uid,
        title: base?.title ?? item.title,
        subtitle: base?.subtitle ?? version.versionLabel,
        uri: version.path,
        viaProxy: false,
        container: version.container,
        sizeBytes: version.sizeBytes,
        resumePositionMs: base?.resumePositionMs ?? item.positionMs,
        durationMs: version.durationMs > 0
            ? version.durationMs
            : (base?.durationMs ?? item.durationMs),
        externalSubtitles: base?.externalSubtitles ?? const [],
      );
    }
    if (version.sourceId > 0 && version.path.isNotEmpty) {
      final remote = await core.resolveRemoteFilePlayback(
        version.sourceId,
        version.path,
      );
      if (remote != null) {
        return FiraPlaybackTarget(
          itemId: item.id,
          itemUid: item.uid,
          title: base?.title ?? item.title,
          subtitle: version.versionLabel,
          uri: remote.uri,
          viaProxy: remote.viaProxy,
          container: version.container.isNotEmpty
              ? version.container
              : remote.container,
          sizeBytes: version.sizeBytes > 0 ? version.sizeBytes : remote.sizeBytes,
          resumePositionMs: base?.resumePositionMs ?? item.positionMs,
          durationMs: version.durationMs > 0
              ? version.durationMs
              : (base?.durationMs ?? item.durationMs),
          externalSubtitles: base?.externalSubtitles ?? remote.externalSubtitles,
        );
      }
    }
    return base;
  }

  Future<void> _showVersionPickerSheet(List<FiraMediaVersion> versions) async {
    final zh = _isZh(context);
    final colors = context.firaColors;
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                zh ? '选择播放版本' : 'Select Version',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (var i = 0; i < versions.length; i++)
              ListTile(
                key: Key('version_option_$i'),
                leading: Icon(
                  i == _selectedVersionIndex
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: i == _selectedVersionIndex
                      ? colors.accent
                      : colors.onSurfaceVariant,
                ),
                title: Text(versions[i].versionLabel),
                subtitle: Text(
                  [
                    if (versions[i].resolution != null) versions[i].resolution!,
                    if (versions[i].hdrType.isNotEmpty &&
                        versions[i].hdrType.toLowerCase() != 'sdr')
                      versions[i].hdrType,
                    if (versions[i].videoCodec != null)
                      versions[i].videoCodec!.toUpperCase(),
                    if (versions[i].sizeBytes > 0)
                      formatMediaFileSize(versions[i].sizeBytes),
                    versions[i].sourceName,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.of(ctx).pop(i),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _selectedVersionIndex = picked);
    }
  }

  Future<void> _playItem(
    FiraMediaItem item, {
    List<FiraMediaItem> orderedEpisodes = const [],
    FiraMediaVersion? selectedVersion,
  }) async {
    if (_resolvingPlayback) return;
    setState(() => _resolvingPlayback = true);
    try {
      final target = await _resolveTargetForVersion(item, selectedVersion);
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
      if (await tryOpenLocalOpticalDiscForTarget(
        context,
        target: target,
        ref: ref,
        mediaItemId: item.id,
      )) {
        return;
      }
      if (!mounted) return;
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isZh(context) ? '无法解析播放地址：$e' : 'Failed to resolve playback: $e',
            ),
          ),
        );
      }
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

  Future<void> _openPersonDetail(
    BuildContext context,
    MediaCreditPerson person,
    FiraMediaItem currentSummary,
  ) async {
    final core = ref.read(firaCoreProvider);
    final allLibrary =
        ref.read(libraryMediaProvider(null)).asData?.value ?? const [];
    PersonDetailData? liveData;
    try {
      final resolvedId =
          person.personId ?? await core.findPersonByName(person.name);
      if (resolvedId != null && resolvedId > 0) {
        final detail = await core.getPersonDetail(resolvedId);
        if (detail != null) {
          final parsedRoles = detail.roles.map(parsePersonRole).toSet().toList();
          liveData = PersonDetailData(
            name: detail.name,
            originalName: detail.originalName ?? person.originalName,
            avatarPath: detail.profileImagePath ?? person.avatarPath,
            roles: parsedRoles.isEmpty ? [person.role] : parsedRoles,
            biography: detail.biography ?? person.biography,
            credits: [
              for (final c in detail.credits)
                PersonCreditEntry.fromMediaItem(
                  c.item,
                  role: parsePersonRole(c.role),
                  character: c.characterName,
                ),
            ],
          );
        }
      }
    } catch (_) {}

    if (!context.mounted) return;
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

    final personData =
        liveData ??
        PersonDetailData(
          name: person.name,
          originalName: person.originalName,
          avatarPath: person.avatarPath,
          roles: [person.role],
          biography: person.biography,
          credits: matching,
        );

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PersonDetailPage(
          person: personData,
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

  Future<void> _markSeasonWatched(
    int seriesId,
    int? seasonNo,
    List<FiraMediaItem> seasonEpisodes,
  ) async {
    final zh = _isZh(context);
    final core = ref.read(firaCoreProvider);
    final updatedCount = seriesId > 0
        ? await core.markSeriesOrSeasonWatched(
            seriesId: seriesId,
            seasonNo: seasonNo,
            watched: true,
          )
        : 0;
    if (updatedCount == 0) {
      for (final ep in seasonEpisodes) {
        final durMs = ep.durationMs > 0 ? ep.durationMs : 1000;
        await core.saveWatchProgress(
          itemUid: ep.uid,
          positionMs: durMs,
          durationMs: durMs,
        );
      }
    }
    setState(() {
      _watchedOverride = true;
      for (final ep in seasonEpisodes) {
        _locallyWatchedEpisodeIds.add(ep.id);
      }
    });
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    if (!mounted) return;
    final count = updatedCount > 0 ? updatedCount : seasonEpisodes.length;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          zh ? '已标记本季 $count 集为已观看' : 'Marked $count episodes as watched',
        ),
      ),
    );
  }

  Future<void> _writeNfo(FiraMediaItem summary, {bool overwrite = false}) async {
    if (_writingNfo || summary.id <= 0) return;
    setState(() => _writingNfo = true);
    final zh = _isZh(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final report = await ref
          .read(firaCoreProvider)
          .writeNfoForItem(summary.id, overwrite: overwrite);
      if (!mounted) return;
      if (report.isSkippedExisting && !overwrite) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              zh
                  ? 'NFO 已存在，已跳过：${report.path}'
                  : 'NFO already exists: ${report.path}',
            ),
            action: SnackBarAction(
              label: zh ? '覆盖写入' : 'Overwrite',
              onPressed: () => _writeNfo(summary, overwrite: true),
            ),
          ),
        );
      } else {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              zh ? '已写回 NFO：${report.path}' : 'NFO written: ${report.path}',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(zh ? '写回 NFO 失败：$e' : 'Failed to write NFO: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _writingNfo = false);
    }
  }

  Future<void> _preloadNextUnwatched(
    FiraMediaItem summary,
    List<FiraMediaItem> episodes,
  ) async {
    if (_preloadingEpisodes) return;
    setState(() => _preloadingEpisodes = true);
    final zh = _isZh(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final core = ref.read(firaCoreProvider);
      var targetIds = await core.planNextUnwatchedEpisodes(
        summary.id,
        count: 3,
      );
      if (targetIds.isEmpty &&
          !core.nativeAvailable &&
          core is! FiraLibraryBridgeHooks) {
        targetIds = episodes
            .where((ep) => !ep.isWatched && ep.id > 0)
            .take(3)
            .map((ep) => ep.id)
            .toList(growable: false);
      }
      var queued = 0;
      for (final epId in targetIds) {
        await core.offlineEnqueue(epId);
        queued++;
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(offlineDownloadsProvider);
      ref.invalidate(offlineStorageProvider);
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            queued == 0
                ? (zh ? '没有待缓存的未观看剧集' : 'No unwatched episodes to preload')
                : (zh
                      ? '已加入 $queued 集到离线缓存队列'
                      : 'Queued $queued unwatched episodes for offline download'),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(zh ? '预缓存剧集失败：$e' : 'Failed to preload episodes: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _preloadingEpisodes = false);
    }
  }

  Future<void> _openFixMatch(FiraMediaItem summary) async {
    final zh = _isZh(context);
    final result = await showFixMatchDialog(context, item: summary);
    if (result == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    ref.invalidate(enrichCandidatesProvider);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '已绑定匹配：${result.title} (${result.provider.toUpperCase()} ${result.providerId})'
              : 'Matched: ${result.title} (${result.provider.toUpperCase()} ${result.providerId})',
        ),
      ),
    );
  }

  List<FiraMediaItem> _resolveSimilarItems(FiraMediaItem summary) {
    if (widget.initialSimilarItems != null) return widget.initialSimilarItems!;
    final live =
        ref.watch(similarItemsProvider(summary.id)).asData?.value ?? const [];
    if (live.isNotEmpty) return live;
    final all = ref.watch(libraryMediaProvider(null)).asData?.value ?? const [];
    return all
        .where((m) => m.id != summary.id && m.kind == summary.kind)
        .take(10)
        .toList(growable: false);
  }

  List<MediaCreditPerson> _resolveCredits(FiraMediaItem summary) {
    if (widget.initialCredits.isNotEmpty) return widget.initialCredits;
    final live =
        ref.watch(itemCreditsProvider(summary.id)).asData?.value ?? const [];
    return live.map(MediaCreditPerson.fromCore).toList(growable: false);
  }

  List<FiraMediaVersion> _resolveVersions(FiraMediaItem primaryPlayItem) {
    if (widget.initialVersions != null) return widget.initialVersions!;
    return ref.watch(itemVersionsProvider(primaryPlayItem.id)).asData?.value ??
        const [];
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
    final episodes = _locallyWatchedEpisodeIds.isEmpty
        ? detail.episodes
        : [
            for (final ep in detail.episodes)
              _locallyWatchedEpisodeIds.contains(ep.id) && !ep.isWatched
                  ? FiraMediaItem(
                      id: ep.id,
                      uid: ep.uid,
                      kind: ep.kind,
                      title: ep.title,
                      originalTitle: ep.originalTitle,
                      year: ep.year,
                      overview: ep.overview,
                      rating: ep.rating,
                      seasonNo: ep.seasonNo,
                      episodeNo: ep.episodeNo,
                      posterPath: ep.posterPath,
                      backdropPath: ep.backdropPath,
                      resolutionBadge: ep.resolutionBadge,
                      hdrBadge: ep.hdrBadge,
                      videoCodec: ep.videoCodec,
                      durationMs: ep.durationMs,
                      positionMs: ep.durationMs > 0 ? ep.durationMs : 1000,
                      isWatched: true,
                      isFavorite: ep.isFavorite,
                      childCount: ep.childCount,
                    )
                  : ep,
          ];
    final groupedSeasons = _groupSeasons(episodes);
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
    final versions = _resolveVersions(primaryPlayItem);
    final activeVersion = versions.length > 1
        ? versions[_selectedVersionIndex.clamp(0, versions.length - 1)]
        : null;
    final credits = _resolveCredits(summary);
    final similarItems = _resolveSimilarItems(summary);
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
              onToggleWatched: () =>
                  _toggleWatched(summary, isWatched, isSeries: isSeries),
              onPlayPrimary: () => _playItem(
                primaryPlayItem,
                orderedEpisodes: episodes,
                selectedVersion: activeVersion,
              ),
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
              onFixMatch: () => _openFixMatch(summary),
              onShowMediaInfo: () => showMediaInfoSheet(
                context,
                detail: detail,
                primaryPlayItem: primaryPlayItem,
                versions: versions,
                selectedVersionIndex: _selectedVersionIndex,
              ),
              onWriteNfo: () => _writeNfo(summary),
              writingNfo: _writingNfo,
              selectedAudioIndex: _selectedAudioIndex,
              selectedSubtitleIndex: _selectedSubtitleIndex,
              onSelectAudioIndex: (i) =>
                  setState(() => _selectedAudioIndex = i),
              onSelectSubtitleIndex: (i) =>
                  setState(() => _selectedSubtitleIndex = i),
              versions: versions,
              selectedVersionIndex: _selectedVersionIndex,
              onPickVersion: versions.length > 1
                  ? () => _showVersionPickerSheet(versions)
                  : null,
              heroTag: widget.heroTag,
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
          if (credits.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: MediaDetailCastSection(
                  credits: credits,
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
                          summary.id,
                          activeSeason,
                          groupedSeasons[activeSeason] ?? const [],
                        )
                      : null,
                  onPreloadNextUnwatched: summary.id > 0
                      ? () => _preloadNextUnwatched(summary, episodes)
                      : null,
                  preloadingEpisodes: _preloadingEpisodes,
                ),
              ),
            ),
          if (similarItems.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xl,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: MediaDetailSimilarSection(
                  items: similarItems,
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
