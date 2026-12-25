// 影视详情页（影院横幅海报、技术规格徽章、主次操作栏、演职员跳转、分季单集与媒体轨道明细）。

import 'dart:async';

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
import 'edit_metadata_dialog.dart';
import 'fix_match_dialog.dart';
import 'media_context_menu.dart';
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
    @visibleForTesting this.onLaunchPlayerForTest,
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

  /// 测试钩子：拦截推入的 [VideoPlayerPage] 实例以验证参数传递（生产环境为 null）。
  @visibleForTesting
  final void Function(VideoPlayerPage page)? onLaunchPlayerForTest;

  @override
  ConsumerState<MediaDetailPage> createState() => _MediaDetailPageState();
}

class _MediaDetailPageState extends ConsumerState<MediaDetailPage> {
  bool? _favoriteOverride;
  bool? _watchedOverride;
  final Map<int, bool> _localEpisodeWatchedOverrides = <int, bool>{};
  bool _overviewExpanded = false;
  int? _selectedSeason;
  int _selectedVersionIndex = 0;
  int _selectedAudioIndex = 0;
  int _selectedSubtitleIndex = 0;
  bool _audioChipTouched = false;
  bool _subChipTouched = false;
  bool _resolvingPlayback = false;
  bool _writingNfo = false;
  bool _preloadingEpisodes = false;
  bool _downloadingSeason = false;

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  void _showSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message), action: action));
  }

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
    final core = ref.read(firaCoreProvider);
    try {
      if (summary.id > 0) {
        await core.setItemWatched(summary.id, watched: next);
        if (next) unawaited(triggerAutoCleanWatchedIfEnabled(core));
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
    if (version == null || version.path.isEmpty) return base;
    FiraPlaybackTarget? remote;
    if (!version.isLocal) {
      if (version.sourceId <= 0) return base;
      remote = await core.resolveRemoteFilePlayback(
        version.sourceId,
        version.path,
      );
      if (remote == null) return base;
    }
    return FiraPlaybackTarget(
      itemId: item.id,
      itemUid: item.uid,
      title: base?.title ?? item.title,
      subtitle: remote != null
          ? version.versionLabel
          : (base?.subtitle ?? version.versionLabel),
      uri: remote?.uri ?? version.path,
      viaProxy: remote?.viaProxy ?? false,
      container: version.container.isNotEmpty
          ? version.container
          : (remote?.container ?? ''),
      sizeBytes: version.sizeBytes > 0
          ? version.sizeBytes
          : (remote?.sizeBytes ?? 0),
      resumePositionMs: base?.resumePositionMs ?? item.positionMs,
      durationMs: version.durationMs > 0
          ? version.durationMs
          : (base?.durationMs ?? item.durationMs),
      externalSubtitles:
          base?.externalSubtitles ?? remote?.externalSubtitles ?? const [],
    );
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
    bool startFromBeginning = false,
    int? initialAudioIndex,
    int? initialSubtitleIndex,
  }) async {
    if (_resolvingPlayback) return;
    setState(() => _resolvingPlayback = true);
    try {
      final resolved = await _resolveTargetForVersion(item, selectedVersion);
      if (!mounted) return;
      if (resolved == null) {
        _showSnack(
          _isZh(context)
              ? '当前未检测到可用播放源（离线/预览模式）'
              : 'Playback source unavailable in offline preview',
        );
        return;
      }
      final target = startFromBeginning
          ? FiraPlaybackTarget(
              itemId: resolved.itemId,
              itemUid: resolved.itemUid,
              title: resolved.title,
              subtitle: resolved.subtitle,
              uri: resolved.uri,
              viaProxy: resolved.viaProxy,
              container: resolved.container,
              sizeBytes: resolved.sizeBytes,
              resumePositionMs: 0,
              durationMs: resolved.durationMs,
              externalSubtitles: resolved.externalSubtitles,
            )
          : resolved;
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
      final playerPage = VideoPlayerPage(
        target: target,
        queue: queue,
        initialAudioIndex: initialAudioIndex,
        initialSubtitleIndex: initialSubtitleIndex,
        startFromBeginning: startFromBeginning,
      );
      if (widget.onLaunchPlayerForTest != null) {
        widget.onLaunchPlayerForTest!(playerPage);
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => playerPage),
      );
    } catch (e) {
      if (mounted) {
        _showSnack(
          _isZh(context) ? '无法解析播放地址：$e' : 'Failed to resolve playback: $e',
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
      _showSnack(l10n.externalPlayerNoneDetected);
      return;
    }

    final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
    if (!mounted) return;
    if (target == null) {
      _showSnack(l10n.externalPlayerLaunchFailed);
      return;
    }

    DetectedExternalPlayer? chosen = preferredId != null
        ? installed.where((p) => p.descriptor.id == preferredId).firstOrNull
        : null;
    chosen ??= installed.length == 1
        ? installed.first
        : await showModalBottomSheet<DetectedExternalPlayer>(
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
    _showSnack(
      result.ok
          ? l10n.externalPlayerLaunched(chosen.descriptor.displayName)
          : '${l10n.externalPlayerLaunchFailed}: ${result.errorMessage ?? ''}',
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

  Future<void> _markSeasonWatchedState(
    int seriesId,
    int? seasonNo,
    List<FiraMediaItem> seasonEpisodes, {
    required bool watched,
  }) async {
    final zh = _isZh(context);
    final core = ref.read(firaCoreProvider);
    var updatedCount = 0;
    if (seriesId > 0 && seasonNo != null) {
      try {
        updatedCount = await core.setSeasonWatched(
          seriesId,
          seasonNumber: seasonNo,
          watched: watched,
        );
      } on FiraCoreUnavailableException {
        updatedCount = await core.markSeriesOrSeasonWatched(
          seriesId: seriesId,
          seasonNo: seasonNo,
          watched: watched,
        );
      }
    } else if (seriesId > 0) {
      await core.setItemWatched(seriesId, watched: watched);
      updatedCount = seasonEpisodes.length;
    }
    if (watched) unawaited(triggerAutoCleanWatchedIfEnabled(core));
    if (!mounted) return;
    setState(() {
      _watchedOverride = watched;
      for (final ep in seasonEpisodes) {
        _localEpisodeWatchedOverrides[ep.id] = watched;
      }
    });
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    final count = updatedCount > 0 ? updatedCount : seasonEpisodes.length;
    _showSnack(
      watched
          ? (zh ? '已标记本季 $count 集为已观看' : 'Marked $count episodes as watched')
          : (zh ? '已标记本季 $count 集为未观看' : 'Marked $count episodes as unwatched'),
    );
  }

  Future<void> _toggleEpisodeWatched(FiraMediaItem episode) async {
    final next = !episode.isWatched;
    final core = ref.read(firaCoreProvider);
    setState(() => _localEpisodeWatchedOverrides[episode.id] = next);
    try {
      await core.setItemWatched(episode.id, watched: next);
      if (next) unawaited(triggerAutoCleanWatchedIfEnabled(core));
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    } catch (_) {
      if (mounted) {
        setState(() => _localEpisodeWatchedOverrides[episode.id] = !next);
      }
    }
  }

  Future<void> _writeNfo(FiraMediaItem summary, {bool overwrite = false}) async {
    if (_writingNfo || summary.id <= 0) return;
    setState(() => _writingNfo = true);
    final zh = _isZh(context);
    try {
      final report = await ref
          .read(firaCoreProvider)
          .writeNfoForItem(summary.id, overwrite: overwrite);
      if (!mounted) return;
      if (report.isSkippedExisting && !overwrite) {
        _showSnack(
          zh ? 'NFO 已存在，已跳过：${report.path}' : 'NFO already exists: ${report.path}',
          action: SnackBarAction(
            label: zh ? '覆盖写入' : 'Overwrite',
            onPressed: () => _writeNfo(summary, overwrite: true),
          ),
        );
      } else {
        _showSnack(
          zh ? '已写回 NFO：${report.path}' : 'NFO written: ${report.path}',
        );
      }
    } catch (e) {
      _showSnack(zh ? '写回 NFO 失败：$e' : 'Failed to write NFO: $e');
    } finally {
      if (mounted) setState(() => _writingNfo = false);
    }
  }

  Future<void> _downloadEntireSeason(
    int seasonNo,
    List<FiraMediaItem> seasonEpisodes,
  ) async {
    if (_downloadingSeason) return;
    final eligible = seasonEpisodes.where((e) => e.id > 0).toList(growable: false);
    if (eligible.isEmpty) return;
    setState(() => _downloadingSeason = true);
    final zh = _isZh(context);
    final core = ref.read(firaCoreProvider);
    var queued = 0;
    var hitMetered = false;
    Object? lastErr;
    try {
      for (final ep in eligible) {
        try {
          await core.offlineEnqueue(ep.id);
          queued++;
        } catch (e) {
          if (isWifiOnlyMeteredError(e)) {
            hitMetered = true;
            break;
          }
          lastErr = e;
        }
      }
      if (queued > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
        ref.invalidate(offlineDownloadsProvider);
        ref.invalidate(offlineStorageProvider);
      }
      final seasonTag = seasonNo == 0
          ? (zh ? '特别篇' : 'Specials')
          : (zh ? '第 $seasonNo 季' : 'Season $seasonNo');
      if (hitMetered) {
        _showSnack(
          zh
              ? '当前为移动网络，仅 Wi-Fi 下载已阻止整季缓存（已入队 $queued 集）'
              : 'Wi-Fi-only download blocked on metered network ($queued queued)',
        );
      } else if (queued == 0 && lastErr != null) {
        _showSnack(zh ? '整季下载失败：$lastErr' : 'Season download failed: $lastErr');
      } else {
        _showSnack(
          zh
              ? '已将$seasonTag共 $queued 集加入离线下载队列'
              : 'Queued $queued episodes from $seasonTag for offline download',
        );
      }
    } finally {
      if (mounted) setState(() => _downloadingSeason = false);
    }
  }

  Future<void> _preloadNextUnwatched(
    FiraMediaItem summary,
    List<FiraMediaItem> episodes,
  ) async {
    if (_preloadingEpisodes) return;
    setState(() => _preloadingEpisodes = true);
    final zh = _isZh(context);
    try {
      final core = ref.read(firaCoreProvider);
      String? rawCount;
      try {
        rawCount = await core.getSetting('offline.auto_download_count');
      } catch (_) {}
      final count = parseAutoDownloadCount(rawCount);
      var targetIds = await core.planNextUnwatchedEpisodes(
        summary.id,
        count: count,
      );
      if (targetIds.isEmpty &&
          !core.nativeAvailable &&
          core is! FiraLibraryBridgeHooks) {
        targetIds = episodes
            .where((ep) => !ep.isWatched && ep.id > 0)
            .take(count)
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
      _showSnack(
        queued == 0
            ? (zh ? '没有待缓存的未观看剧集' : 'No unwatched episodes to preload')
            : (zh
                  ? '已加入 $queued 集到离线缓存队列'
                  : 'Queued $queued unwatched episodes for offline download'),
      );
    } catch (e) {
      _showSnack(
        isWifiOnlyMeteredError(e)
            ? (zh
                  ? '当前为移动网络，仅 Wi-Fi 下载已阻止缓存'
                  : 'Wi-Fi-only download blocked on metered network')
            : (zh ? '预缓存剧集失败：$e' : 'Failed to preload episodes: $e'),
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
    _showSnack(
      zh
          ? '已绑定匹配：${result.title} (${result.provider.toUpperCase()} ${result.providerId})'
          : 'Matched: ${result.title} (${result.provider.toUpperCase()} ${result.providerId})',
    );
  }

  Future<void> _openEditMetadata(FiraMediaItem summary) async {
    final zh = _isZh(context);
    final saved = await showEditMetadataDialog(context, item: summary);
    if (saved != true || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    _showSnack(zh ? '已保存元数据更改' : 'Metadata changes saved');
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
    final episodes = applyEpisodeWatchedOverrides(
      detail.episodes,
      _localEpisodeWatchedOverrides,
    );
    final groupedSeasons = groupEpisodesBySeason(episodes);
    final seasonKeys = sortedSeasonKeys(groupedSeasons.keys);
    final activeSeason =
        _selectedSeason != null && groupedSeasons.containsKey(_selectedSeason)
        ? _selectedSeason
        : (seasonKeys.isNotEmpty ? seasonKeys.first : null);
    final primaryPlayItem = resolvePrimaryPlayItem(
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

    final hasAudioStreams = detail.streams.any(
      (s) => s.kind.toLowerCase() == 'audio',
    );
    final hasSubStreams = detail.streams.any(
      (s) => s.kind.toLowerCase() == 'subtitle',
    );
    final activeSeasonEpisodes = activeSeason != null
        ? (groupedSeasons[activeSeason] ?? const <FiraMediaItem>[])
        : const <FiraMediaItem>[];
    final zh = _isZh(context);

    SliverToBoxAdapter section(Widget child, {double bottom = FiraSpacing.sm}) =>
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xl, gutter, bottom),
            child: child,
          ),
        );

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
              onPlayPrimary: () => _playItem(
                primaryPlayItem,
                orderedEpisodes: episodes,
                selectedVersion: activeVersion,
                initialAudioIndex: hasAudioStreams ? _selectedAudioIndex : null,
                initialSubtitleIndex:
                    hasSubStreams ? _selectedSubtitleIndex : null,
              ),
              onStartOver: () => _playItem(
                primaryPlayItem,
                orderedEpisodes: episodes,
                selectedVersion: activeVersion,
                startFromBeginning: true,
                initialAudioIndex: hasAudioStreams ? _selectedAudioIndex : null,
                initialSubtitleIndex:
                    hasSubStreams ? _selectedSubtitleIndex : null,
              ),
              onAddToCollection: () =>
                  showCollectionPickerSheet(context, itemId: summary.id),
              onOfflineDownload: () async {
                try {
                  await ref
                      .read(firaCoreProvider)
                      .offlineEnqueue(primaryPlayItem.id);
                  ref.read(libraryRefreshTickProvider.notifier).bump();
                  _showSnack(l10n.offlineDownloading);
                } catch (e) {
                  _showSnack(
                    isWifiOnlyMeteredError(e)
                        ? (zh
                              ? '当前为移动网络，仅 Wi-Fi 下载已阻止缓存'
                              : 'Wi-Fi-only download blocked on metered network')
                        : '$e',
                  );
                }
              },
              onDownloadSeason:
                  isSeries &&
                      activeSeason != null &&
                      activeSeasonEpisodes.isNotEmpty
                  ? () => _downloadEntireSeason(
                      activeSeason,
                      activeSeasonEpisodes,
                    )
                  : null,
              downloadingSeason: _downloadingSeason,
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
              onEditMetadata: summary.id > 0
                  ? () => _openEditMetadata(summary)
                  : null,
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
              onSelectAudioIndex: (i) => setState(() {
                _selectedAudioIndex = i;
                _audioChipTouched = true;
              }),
              onSelectSubtitleIndex: (i) => setState(() {
                _selectedSubtitleIndex = i;
                _subChipTouched = true;
              }),
              versions: versions,
              selectedVersionIndex: _selectedVersionIndex,
              onPickVersion: versions.length > 1
                  ? () => _showVersionPickerSheet(versions)
                  : null,
              heroTag: widget.heroTag,
            ),
          ),
          if (summary.overview != null && summary.overview!.trim().isNotEmpty)
            section(
              MediaDetailOverviewSection(
                overview: summary.overview!.trim(),
                expanded: _overviewExpanded,
                onToggle: () =>
                    setState(() => _overviewExpanded = !_overviewExpanded),
              ),
            ),
          if (credits.isNotEmpty)
            section(
              MediaDetailCastSection(
                credits: credits,
                onPersonTap: (person) =>
                    _openPersonDetail(context, person, summary),
              ),
            ),
          if (isSeries)
            section(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (activeSeason != null && activeSeasonEpisodes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      child: OutlinedButton.icon(
                        key: const Key('download_entire_season_btn'),
                        onPressed: _downloadingSeason
                            ? null
                            : () => _downloadEntireSeason(
                                activeSeason,
                                activeSeasonEpisodes,
                              ),
                        icon: _downloadingSeason
                            ? const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.downloading_rounded, size: 17),
                        label: Text(zh ? '下载整季' : 'Download Entire Season'),
                      ),
                    ),
                  MediaDetailEpisodesSection(
                    seasonKeys: seasonKeys,
                    groupedSeasons: groupedSeasons,
                    activeSeason: activeSeason,
                    seriesBackdropPath:
                        summary.backdropPath ?? summary.posterPath,
                    onSelectSeason: (s) => setState(() => _selectedSeason = s),
                    onPlayEpisode: (ep, list) => _playItem(
                      ep,
                      orderedEpisodes: list,
                      initialAudioIndex:
                          _audioChipTouched ? _selectedAudioIndex : null,
                      initialSubtitleIndex:
                          _subChipTouched ? _selectedSubtitleIndex : null,
                    ),
                    onToggleEpisodeWatched: _toggleEpisodeWatched,
                    onEpisodeSecondaryTapUp: (ep, pos) =>
                        handleMediaCardSecondaryTap(
                          context: context,
                          ref: ref,
                          item: ep,
                          globalPosition: pos,
                          onPlay: () => _playItem(
                            ep,
                            orderedEpisodes: activeSeasonEpisodes,
                          ),
                          onToggleWatched: () => _toggleEpisodeWatched(ep),
                        ),
                    onEpisodeLongPress: (ep) => handleMediaCardLongPress(
                      context: context,
                      ref: ref,
                      item: ep,
                      onPlay: () => _playItem(
                        ep,
                        orderedEpisodes: activeSeasonEpisodes,
                      ),
                      onToggleWatched: () => _toggleEpisodeWatched(ep),
                    ),
                    onMarkSeasonWatched: activeSeason != null
                        ? () => _markSeasonWatchedState(
                            summary.id,
                            activeSeason,
                            activeSeasonEpisodes,
                            watched: true,
                          )
                        : null,
                    onMarkSeasonUnwatched: activeSeason != null
                        ? () => _markSeasonWatchedState(
                            summary.id,
                            activeSeason,
                            activeSeasonEpisodes,
                            watched: false,
                          )
                        : null,
                    onPreloadNextUnwatched: summary.id > 0
                        ? () => _preloadNextUnwatched(summary, episodes)
                        : null,
                    preloadingEpisodes: _preloadingEpisodes,
                  ),
                ],
              ),
            ),
          if (similarItems.isNotEmpty)
            section(
              MediaDetailSimilarSection(
                items: similarItems,
                onTapItem: (sim) => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MediaDetailPage(initialItem: sim),
                  ),
                ),
              ),
            ),
          if (detail.streams.isNotEmpty ||
              detail.container.isNotEmpty ||
              detail.fileSize > 0)
            section(
              MediaDetailStreamsSection(detail: detail),
              bottom: FiraSpacing.xxxl,
            )
          else
            const SliverToBoxAdapter(
              child: SizedBox(height: FiraSpacing.xxxl),
            ),
        ],
      ),
    );
  }
}
