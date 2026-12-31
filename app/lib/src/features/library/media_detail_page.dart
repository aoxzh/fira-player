// 影视详情页（影院横幅海报、技术规格徽章、主次操作栏、演职员跳转、分季单集与媒体轨道明细）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_player.dart';
import '../../platform/reveal_file.dart';
import '../../shared/widgets/shimmer_skeleton.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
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
import 'media_detail_playback_helper.dart';
import 'media_detail_sections.dart';
import 'media_detail_series_skip_sheet.dart';
import 'media_detail_split_layout.dart';
import 'media_info_sheet.dart';
import 'media_share_sheet.dart';
import 'person_detail_page.dart';
import 'season_subtitle_batch_service.dart';
import 'season_subtitle_batch_sheet.dart';

class MediaDetailPage extends ConsumerStatefulWidget {
  const MediaDetailPage({
    super.key,
    required this.initialItem,
    this.initialDetail,
    this.initialCredits = const [],
    this.initialSimilarItems,
    this.initialVersions,
    this.initialExtraMetadata,
    this.onEnrichTap,
    this.heroTag,
    @visibleForTesting this.onLaunchPlayerForTest,
  });

  final FiraMediaItem initialItem;
  final FiraMediaDetail? initialDetail;
  final List<MediaCreditPerson> initialCredits;
  final List<FiraMediaItem>? initialSimilarItems;
  final List<FiraMediaVersion>? initialVersions;
  final FiraMediaExtraMetadata? initialExtraMetadata;
  final VoidCallback? onEnrichTap;
  final Object? heroTag;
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
  bool _versionManuallySelected = false;
  int _selectedAudioIndex = 0;
  int _selectedSubtitleIndex = 0;
  bool _audioChipTouched = false;
  bool _subChipTouched = false;
  bool _resolvingPlayback = false;
  bool _writingNfo = false;
  bool _preloadingEpisodes = false;
  bool _downloadingSeason = false;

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
  ) => resolveMediaDetailPlaybackTarget(
    core: ref.read(firaCoreProvider),
    item: item,
    version: version,
    activeProfileId: ref.read(activeFamilyProfileProvider).asData?.value.id,
  );

  Future<void> _showVersionPickerSheet(List<FiraMediaVersion> versions) async {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final picked = await showFiraAdaptiveSheet<int>(
      context: context,
      title: l10n.mediaDetailSelectVersion,
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs),
          children: [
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
      setState(() {
        _selectedVersionIndex = picked;
        _versionManuallySelected = true;
      });
    }
  }

  Future<void> _playItem(
    FiraMediaItem item, {
    List<FiraMediaItem> orderedEpisodes = const [],
    FiraMediaVersion? selectedVersion,
    bool startFromBeginning = false,
    int? overridePositionMs,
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
          AppLocalizations.of(context).mediaDetailOfflinePreviewUnavailable,
        );
        return;
      }
      final target = overridePositionMs != null
          ? resolved.copyWith(resumePositionMs: overridePositionMs)
          : (startFromBeginning
                ? resolved.copyWith(resumePositionMs: 0)
                : resolved);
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
        FiraCinemaPageRoute<void>(builder: (_) => playerPage),
      );
    } catch (e) {
      if (mounted) {
        _showSnack(
          AppLocalizations.of(context).mediaDetailResolveFailed('$e'),
        );
      }
    } finally {
      if (mounted) setState(() => _resolvingPlayback = false);
    }
  }

  Future<void> _openInExternalPlayer(
    FiraMediaItem item, {
    FiraMediaVersion? selectedVersion,
  }) async {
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

    final target = await _resolveTargetForVersion(item, selectedVersion);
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
      FiraCinemaPageRoute<void>(
        builder: (_) => PersonDetailPage(
          person: personData,
          onCreditTap: (credit) {
            final match = allLibrary
                .where((m) => m.id == credit.itemId)
                .firstOrNull;
            if (match != null && match.id != currentSummary.id) {
              Navigator.of(context).push(
                FiraCinemaPageRoute<void>(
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
    final l10n = AppLocalizations.of(context);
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
          ? l10n.mediaDetailMarkedSeasonWatched(count)
          : l10n.mediaDetailMarkedSeasonUnwatched(count),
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
    final l10n = AppLocalizations.of(context);
    try {
      final report = await ref
          .read(firaCoreProvider)
          .writeNfoForItem(summary.id, overwrite: overwrite);
      if (!mounted) return;
      if (report.isSkippedExisting && !overwrite) {
        _showSnack(
          l10n.mediaDetailNfoExists(report.path),
          action: SnackBarAction(
            label: l10n.mediaDetailNfoOverwrite,
            onPressed: () => _writeNfo(summary, overwrite: true),
          ),
        );
      } else {
        _showSnack(l10n.mediaDetailNfoWritten(report.path));
      }
    } catch (e) {
      _showSnack(l10n.mediaDetailNfoFailed('$e'));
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
    final l10n = AppLocalizations.of(context);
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
          ? l10n.mediaDetailSpecials
          : l10n.mediaDetailSeasonNumber(seasonNo);
      if (hitMetered) {
        _showSnack(l10n.mediaDetailSeasonMeteredBlocked(queued));
      } else if (queued == 0 && lastErr != null) {
        _showSnack(l10n.mediaDetailSeasonDownloadFailed('$lastErr'));
      } else {
        _showSnack(l10n.mediaDetailSeasonDownloadQueued(queued, seasonTag));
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
    final l10n = AppLocalizations.of(context);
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
            ? l10n.mediaDetailNoUnwatchedPreload
            : l10n.mediaDetailPreloadQueued(queued),
      );
    } catch (e) {
      _showSnack(
        isWifiOnlyMeteredError(e)
            ? l10n.mediaDetailMeteredBlocked
            : l10n.mediaDetailPreloadFailed('$e'),
      );
    } finally {
      if (mounted) setState(() => _preloadingEpisodes = false);
    }
  }

  Future<void> _openFixMatch(FiraMediaItem summary) async {
    final l10n = AppLocalizations.of(context);
    final result = await showFixMatchDialog(context, item: summary);
    if (result == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    ref.invalidate(enrichCandidatesProvider);
    _showSnack(
      l10n.mediaSnackMatched(
        result.title,
        result.provider.toUpperCase(),
        result.providerId,
      ),
    );
  }

  Future<void> _openEditMetadata(FiraMediaItem summary, {bool isMetadataLocked = false}) async {
    final l10n = AppLocalizations.of(context);
    final saved = await showEditMetadataDialog(context, item: summary, isMetadataLocked: isMetadataLocked);
    if (saved != true || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.initialItem.id));
    _showSnack(l10n.mediaSnackMetadataSaved);
  }

  Future<void> _openSeriesSkipConfig(FiraMediaItem summary) async {
    final saved = await showSeriesSkipConfigSheet(
      context,
      ref: ref,
      seriesId: summary.id,
      seriesTitle: summary.title,
    );
    if (saved == null || !mounted) return;
    final locale = Localizations.localeOf(context);
    final introStr = formatSkipSeconds(saved.introSec, locale);
    final outroStr = formatSkipSeconds(saved.outroSec, locale);
    final msg = switch (locale.languageCode.toLowerCase()) {
      'ja' => 'スキップ設定を保存しました（OP: $introStr · ED: $outroStr）',
      'zh' =>
        (locale.scriptCode == 'Hant' ||
                locale.countryCode == 'TW' ||
                locale.countryCode == 'HK')
            ? '已儲存片頭/片尾跳過設定（片頭: $introStr · 片尾: $outroStr）'
            : '已保存片头/片尾跳过设置（片头: $introStr · 片尾: $outroStr）',
      _ => 'Saved skip settings (Intro: $introStr · Outro: $outroStr)',
    };
    _showSnack(msg);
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
    ref.listen<AsyncValue<FiraUserProfile>>(activeFamilyProfileProvider, (
      prev,
      next,
    ) {
      final prevId = prev?.asData?.value.id;
      final nextId = next.asData?.value.id;
      if (prevId != null && nextId != null && prevId != nextId && mounted) {
        setState(() {
          _watchedOverride = null;
          _localEpisodeWatchedOverrides.clear();
        });
      }
    });

    final detailAsync = ref.watch(mediaDetailProvider(widget.initialItem.id));
    if (widget.initialDetail == null &&
        detailAsync.isLoading &&
        !detailAsync.hasValue) {
      return Scaffold(
        body: MediaDetailLoadingSkeleton(
          isSeries:
              widget.initialItem.kind == 'series' ||
              widget.initialItem.kind == 'anime',
          onBack: () => Navigator.of(context).maybePop(),
        ),
      );
    }
    if (widget.initialDetail == null &&
        detailAsync.hasError &&
        isProfileRestrictedDetailError(detailAsync.error)) {
      return MediaDetailProfileRestrictedView(
        onBack: () => Navigator.of(context).maybePop(),
      );
    }
    final detail =
        detailAsync.asData?.value ??
        widget.initialDetail ??
        FiraMediaDetail(summary: widget.initialItem);
    final summary = detail.summary;

    final isFavorite = _favoriteOverride ?? summary.isFavorite;
    final isWatched = _watchedOverride ?? summary.isWatched;
    final splitChildren = splitRegularEpisodesAndExtras(detail.episodes);
    final isSeries =
        summary.kind == 'series' || splitChildren.episodes.isNotEmpty;
    final episodes = applyEpisodeWatchedOverrides(
      splitChildren.episodes,
      _localEpisodeWatchedOverrides,
    );
    final extras = splitChildren.extras;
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
    final manualVersion = _versionManuallySelected ? activeVersion : null;
    final credits = _resolveCredits(summary);
    final similarItems = _resolveSimilarItems(summary);
    final extraMetadata =
        widget.initialExtraMetadata ??
        ref.watch(mediaExtraMetadataProvider(summary.id)).asData?.value ??
        FiraMediaExtraMetadata.empty;

    final hasAudioStreams = detail.streams.any(
      (s) => s.kind.toLowerCase() == 'audio',
    );
    final hasSubStreams = detail.streams.any(
      (s) => s.kind.toLowerCase() == 'subtitle',
    );
    final activeSeasonEpisodes = activeSeason != null
        ? (groupedSeasons[activeSeason] ?? const <FiraMediaItem>[])
        : const <FiraMediaItem>[];
    final downloadSeasonCallback =
        isSeries && activeSeason != null && activeSeasonEpisodes.isNotEmpty
        ? () => _downloadEntireSeason(activeSeason, activeSeasonEpisodes)
        : null;

    final heroConfig = MediaDetailHeroConfig(
      detail: detail,
      primaryPlayItem: primaryPlayItem,
      isFavorite: isFavorite,
      isWatched: isWatched,
      isSeries: isSeries,
      resolvingPlayback: _resolvingPlayback,
      canRevealFile: canRevealFiles,
      onBack: () => Navigator.of(context).maybePop(),
      onToggleFavorite: () => _toggleFavorite(summary, isFavorite),
      onToggleWatched: () => _toggleWatched(summary, isWatched),
      onPlayPrimary: () => _playItem(
        primaryPlayItem,
        orderedEpisodes: episodes,
        selectedVersion: manualVersion,
        initialAudioIndex:
            _audioChipTouched && hasAudioStreams ? _selectedAudioIndex : null,
        initialSubtitleIndex:
            _subChipTouched && hasSubStreams ? _selectedSubtitleIndex : null,
      ),
      onStartOver: () => _playItem(
        primaryPlayItem,
        orderedEpisodes: episodes,
        selectedVersion: manualVersion,
        startFromBeginning: true,
        initialAudioIndex:
            _audioChipTouched && hasAudioStreams ? _selectedAudioIndex : null,
        initialSubtitleIndex:
            _subChipTouched && hasSubStreams ? _selectedSubtitleIndex : null,
      ),
      onAddToCollection: () =>
          showCollectionPickerSheet(context, itemId: summary.id),
      onOfflineDownload: () async {
        try {
          final core = ref.read(firaCoreProvider);
          if (manualVersion != null && manualVersion.fileId > 0) {
            await core.offlineEnqueueForFile(
              primaryPlayItem.id,
              fileId: manualVersion.fileId,
            );
          } else {
            await core.offlineEnqueue(primaryPlayItem.id);
          }
          ref.read(libraryRefreshTickProvider.notifier).bump();
          _showSnack(l10n.offlineDownloading);
        } catch (e) {
          _showSnack(
            isWifiOnlyMeteredError(e) ? l10n.mediaDetailMeteredBlocked : '$e',
          );
        }
      },
      onDownloadSeason: downloadSeasonCallback,
      downloadingSeason: _downloadingSeason,
      onCast: () => showCastDeviceSheet(
        context,
        itemId: primaryPlayItem.id,
        positionMs: primaryPlayItem.positionMs,
      ),
      onOpenExternalPlayer: () => _openInExternalPlayer(
        primaryPlayItem,
        selectedVersion: manualVersion,
      ),
      onRevealFile: () async {
        final target = await _resolveTargetForVersion(
          primaryPlayItem,
          manualVersion,
        );
        if (target != null && !target.viaProxy) {
          await revealFile(target.uri);
        }
      },
      onEnrichTap: widget.onEnrichTap,
      onFixMatch: () => _openFixMatch(summary),
      onEditMetadata: summary.id > 0
          ? () => _openEditMetadata(summary, isMetadataLocked: extraMetadata.lockData)
          : null,
      onShowMediaInfo: () => showMediaInfoSheet(
        context,
        detail: detail,
        primaryPlayItem: primaryPlayItem,
        versions: versions,
        selectedVersionIndex: _selectedVersionIndex,
      ),
      onShare: summary.id > 0
          ? () => showMediaShareSheet(context, item: summary)
          : null,
      onWriteNfo: () => _writeNfo(summary),
      writingNfo: _writingNfo,
      onConfigureSeriesSkip: isSeries && summary.id > 0
          ? () => _openSeriesSkipConfig(summary)
          : null,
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
      extraMetadata: extraMetadata,
    );

    void onPlayEpisode(FiraMediaItem ep, List<FiraMediaItem> list) => _playItem(
      ep,
      orderedEpisodes: list,
      initialAudioIndex: _audioChipTouched ? _selectedAudioIndex : null,
      initialSubtitleIndex: _subChipTouched ? _selectedSubtitleIndex : null,
    );

    void onEpisodeSecondaryTap(FiraMediaItem ep, Offset pos) =>
        handleMediaCardSecondaryTap(
          context: context,
          ref: ref,
          item: ep,
          globalPosition: pos,
          onPlay: () => _playItem(ep, orderedEpisodes: activeSeasonEpisodes),
          onToggleWatched: () => _toggleEpisodeWatched(ep),
        );

    void onEpisodeLongPress(FiraMediaItem ep) => handleMediaCardLongPress(
      context: context,
      ref: ref,
      item: ep,
      onPlay: () => _playItem(ep, orderedEpisodes: activeSeasonEpisodes),
      onToggleWatched: () => _toggleEpisodeWatched(ep),
    );

    final markWatchedCb = activeSeason != null
        ? () => _markSeasonWatchedState(
            summary.id,
            activeSeason,
            activeSeasonEpisodes,
            watched: true,
          )
        : null;
    final markUnwatchedCb = activeSeason != null
        ? () => _markSeasonWatchedState(
            summary.id,
            activeSeason,
            activeSeasonEpisodes,
            watched: false,
          )
        : null;
    final preloadCb = summary.id > 0
        ? () => _preloadNextUnwatched(summary, episodes)
        : null;
    void openSimilar(FiraMediaItem sim) => Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => MediaDetailPage(initialItem: sim),
      ),
    );

    final subBatch = ref.watch(seasonSubtitleBatchProvider);
    final subBatchRunningThisSeason =
        subBatch.running && subBatch.matchesSeason(summary.id, activeSeason);
    final subBatchProgressLabel =
        subBatchRunningThisSeason && subBatch.total > 0
        ? '${subBatch.completed}/${subBatch.total}'
        : null;
    final batchSubtitlesCb =
        isSeries && activeSeason != null && activeSeasonEpisodes.isNotEmpty
        ? () => showSeasonSubtitleBatchSheet(
            context,
            seriesId: summary.id,
            seriesTitle: summary.title,
            seasonNo: activeSeason,
            episodes: activeSeasonEpisodes,
          )
        : null;

    return Scaffold(
      body: SeasonSubtitleBatchScope(
        onOpenBatchSubtitles: batchSubtitlesCb,
        running: subBatchRunningThisSeason,
        progressLabel: subBatchProgressLabel,
        child: MediaDetailAdaptiveBody(
          heroConfig: heroConfig,
          sections: MediaDetailSectionsConfig(
            overviewExpanded: _overviewExpanded,
            onToggleOverview: () =>
                setState(() => _overviewExpanded = !_overviewExpanded),
            credits: credits,
            onPersonTap: (person) => _openPersonDetail(context, person, summary),
            seasonKeys: seasonKeys,
            groupedSeasons: groupedSeasons,
            activeSeason: activeSeason,
            activeSeasonEpisodes: activeSeasonEpisodes,
            onSelectSeason: (s) => setState(() => _selectedSeason = s),
            onPlayEpisode: onPlayEpisode,
            onToggleEpisodeWatched: _toggleEpisodeWatched,
            onEpisodeSecondaryTapUp: onEpisodeSecondaryTap,
            onEpisodeLongPress: onEpisodeLongPress,
            onDownloadSeason: downloadSeasonCallback,
            onMarkSeasonWatched: markWatchedCb,
            onMarkSeasonUnwatched: markUnwatchedCb,
            onPreloadNextUnwatched: preloadCb,
            preloadingEpisodes: _preloadingEpisodes,
            extras: extras,
            onPlayExtra: (extra) => _playItem(extra),
            bookmarksSection: primaryPlayItem.uid.trim().isNotEmpty
                ? MediaDetailBookmarksSection(
                    itemUid: primaryPlayItem.uid,
                    onJumpToPositionMs: (posMs) => _playItem(
                      primaryPlayItem,
                      orderedEpisodes: episodes,
                      selectedVersion: manualVersion,
                      overridePositionMs: posMs,
                    ),
                  )
                : null,
            similarItems: similarItems,
            onTapSimilarItem: openSimilar,
            extraMetadata: extraMetadata,
          ),
        ),
      ),
    );
  }
}
