// Peach-Mitao Entity-First Online NSFW Detail & Playback Page.
//
// Features:
// - Unified `SafeArea` + `FiraPageHeader(leading: BackButton)` (no raw `AppBar`)
// - Hero cover respecting discreet blur + quick toggle
// - Release code / date / duration / studio / series metadata (strict badge budget <= 5)
// - Clickable Actors & Tags chips (popping back with `NsfwDetailEntityTap` to search immediately)
// - Stream / Quality selector chips (`1080p`, `720p`, `HLS`, etc.) + optional Preview Trailer
// - Favorite & Want toggles persisted strictly in isolated `nsfwOnlineLibraryProvider`
// - Horizontal Sample Stills strip (blur-aware)
// - `VideoPlayerPage` playback with `httpHeaders`, resume `positionMs`, and in-player
//   `routes` / `onResolveRouteEpisode` quality/line switching
// - Auto-pops immediately when `nsfwVaultUnlockedProvider` locks

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../player/player_cinema_drawers.dart';
import '../player/video_player_page.dart';
import 'nsfw_creator_profile_page.dart';
import 'nsfw_detail_iwara_sections.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_store.dart';
import 'nsfw_online_widgets.dart';
import 'nsfw_vault_widgets.dart';

/// Returned via `Navigator.pop` when the user taps a performer or tag chip
/// inside `NsfwOnlineDetailPage` to trigger an immediate search in the hub.
class NsfwDetailEntityTap {
  const NsfwDetailEntityTap({required this.query});

  final String query;
}

class NsfwOnlineDetailPage extends ConsumerStatefulWidget {
  const NsfwOnlineDetailPage({
    super.key,
    required this.source,
    required this.summary,
    this.initialBlurThumbnails = true,
    this.onLaunchPlayer,
  });

  final NsfwSourceConfig source;
  final NsfwVideoSummary summary;
  final bool initialBlurThumbnails;

  /// Optional test seam for intercepting `VideoPlayerPage` launches in widget tests.
  final Future<void> Function(
    FiraPlaybackTarget target,
    Map<String, String>? httpHeaders,
    List<PlayerRouteOption> routes,
    int initialRouteIndex,
  )?
  onLaunchPlayer;

  @override
  ConsumerState<NsfwOnlineDetailPage> createState() =>
      _NsfwOnlineDetailPageState();
}

class _NsfwOnlineDetailPageState extends ConsumerState<NsfwOnlineDetailPage> {
  late bool _blurThumbnails;
  bool _loading = true;
  NsfwSourceFailure? _failure;
  NsfwVideoDetail? _detail;
  int _selectedStreamIdx = 0;
  bool _liked = false;
  bool _togglingLike = false;

  @override
  void initState() {
    super.initState();
    _blurThumbnails = widget.initialBlurThumbnails;
    unawaited(_loadDetail());
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _failure = null;
    });
    try {
      final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
      final detail = await ref
          .read(nsfwSourceEngineProvider)
          .fetchDetail(
            widget.source,
            itemId: widget.summary.itemId,
            summary: widget.summary,
            secret: secret,
          );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _selectedStreamIdx = 0;
        _liked = detail.liked;
        _loading = false;
      });
    } on NsfwSourceFailure catch (f) {
      if (mounted) {
        setState(() {
          _failure = f;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _failure = NsfwHttpClient.classifyException(e);
          _loading = false;
        });
      }
    }
  }

  FiraPlaybackTarget _buildTarget(
    NsfwVideoDetail detail,
    NsfwStreamOption stream, {
    required int resumeMs,
  }) => FiraPlaybackTarget(
    itemId: 0,
    itemUid: 'nsfw_online:${widget.source.id}:${detail.summary.itemId}',
    title: detail.summary.title,
    subtitle: '${widget.source.name} · ${stream.displayLabel}',
    uri: stream.url,
    viaProxy: false,
    container: stream.format,
    sizeBytes: 0,
    resumePositionMs: stream.isPreview ? 0 : resumeMs,
    durationMs: (detail.mergedDurationSec ?? 0) * 1000,
  );

  Future<void> _playStream(
    NsfwVideoDetail detail,
    int index, {
    bool isPreview = false,
  }) async {
    final list = isPreview ? detail.previewStreams : detail.streams;
    if (list.isEmpty) return;
    final safeIdx = index.clamp(0, list.length - 1);
    final chosen = list[safeIdx];

    final existing = ref
        .read(nsfwOnlineLibraryProvider)
        .where((e) => e.key == detail.summary.key)
        .firstOrNull;
    final resumeMs = isPreview ? 0 : (existing?.lastPositionMs ?? 0);

    if (!isPreview) {
      await ref
          .read(nsfwOnlineLibraryProvider.notifier)
          .upsertWatchProgress(
            summary: detail.summary,
            streamLabel: chosen.displayLabel,
            positionMs: resumeMs,
            durationMs: (detail.mergedDurationSec ?? 0) * 1000,
          );
    }

    final target = _buildTarget(detail, chosen, resumeMs: resumeMs);
    final routes = [
      for (final s in detail.streams)
        PlayerRouteOption(
          name: s.displayLabel,
          episodes: [PlayerRouteEpisode(name: detail.summary.title, url: s.url)],
        ),
    ];

    if (widget.onLaunchPlayer != null) {
      await widget.onLaunchPlayer!(
        target,
        chosen.headers.isEmpty ? null : chosen.headers,
        routes,
        isPreview ? 0 : safeIdx,
      );
      return;
    }

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          httpHeaders: chosen.headers.isEmpty ? null : chosen.headers,
          routes: isPreview ? const [] : routes,
          initialRouteIndex: isPreview ? 0 : safeIdx,
          onResolveRouteEpisode: isPreview
              ? null
              : (routeIdx, _) async {
                  if (routeIdx < 0 || routeIdx >= detail.streams.length) {
                    return null;
                  }
                  final alt = detail.streams[routeIdx];
                  return (
                    _buildTarget(detail, alt, resumeMs: 0),
                    alt.headers.isEmpty ? null : alt.headers,
                  );
                },
        ),
      ),
    );
  }

  Future<void> _openCreatorProfile({
    required String username,
    String? userId,
    String? displayName,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NsfwCreatorProfilePage(
          source: widget.source,
          username: username,
          userId: userId,
          displayName: displayName,
          initialBlurThumbnails: _blurThumbnails,
        ),
      ),
    );
  }

  Future<void> _promptDownload(NsfwVideoDetail detail) async {
    if (detail.streams.isEmpty) return;
    final picked = await showNsfwDownloadQualityDialog(
      context,
      streams: detail.streams,
    );
    if (picked == null || !mounted) return;
    try {
      await ref
          .read(nsfwDownloadManagerProvider.notifier)
          .enqueueDownload(
            summary: detail.summary,
            stream: picked,
            allowLan: widget.source.allowLan,
          );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            NsfwL10n.of(context).downloadQueuedSnack(picked.displayLabel),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  Future<void> _toggleIwaraLike(NsfwVideoDetail detail) async {
    if (_togglingLike) return;
    final secret = ref.read(nsfwOnlineSecretsProvider)[widget.source.id];
    if (secret == null || (secret.token?.trim().isEmpty ?? true)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(NsfwL10n.of(context).signInRequiredAction)),
      );
      return;
    }
    setState(() => _togglingLike = true);
    final next = !_liked;
    try {
      await ref
          .read(nsfwSourceEngineProvider)
          .iwaraAdapter
          .toggleLike(
            widget.source,
            videoId: detail.summary.itemId,
            liked: next,
            secret: secret,
          );
      if (!mounted) return;
      setState(() {
        _liked = next;
        _togglingLike = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingLike = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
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
    final nl = NsfwL10n.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final detail = _detail;
    final summary = detail?.summary ?? widget.summary;
    final entry = ref
        .watch(nsfwOnlineLibraryProvider)
        .where((e) => e.key == summary.key)
        .firstOrNull;
    final isFavorite = entry?.isFavorite ?? false;
    final isWanted = entry?.isWanted ?? false;

    return Scaffold(
      key: const Key('nsfw_online_detail_page'),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Unified FiraPageHeader (zero raw AppBar) with strict action budget
            FiraPageHeader(
              title: summary.code ?? summary.title,
              subtitle: widget.source.name,
              leading: IconButton(
                key: const Key('nsfw_detail_back_btn'),
                tooltip: l10n.nsfwVaultBackTooltip,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.sm,
              ),
              actions: [
                IconButton(
                  key: const Key('nsfw_detail_blur_btn'),
                  tooltip: _blurThumbnails
                      ? l10n.nsfwVaultBlurTooltipOn
                      : l10n.nsfwVaultBlurTooltipOff,
                  onPressed: () =>
                      setState(() => _blurThumbnails = !_blurThumbnails),
                  icon: Icon(
                    _blurThumbnails
                        ? Icons.blur_on_rounded
                        : Icons.blur_off_rounded,
                  ),
                ),
                IconButton(
                  key: const Key('nsfw_detail_refresh_btn'),
                  tooltip: l10n.castRefresh,
                  onPressed: _loading ? null : _loadDetail,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      FiraSpacing.sm,
                      gutter,
                      FiraSpacing.xxxl,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildHeroHeader(
                            context,
                            adaptive,
                            summary,
                            detail,
                            entry,
                            isFavorite: isFavorite,
                            isWanted: isWanted,
                          ),
                          const SizedBox(height: FiraSpacing.lg),
                          if (_loading)
                            const Center(
                              child: Padding(
                                padding: EdgeInsets.all(FiraSpacing.xl),
                                child: CircularProgressIndicator(),
                              ),
                            )
                          else if (_failure != null)
                            NsfwFailureBanner(
                              failure: _failure!,
                              sourceName: widget.source.name,
                              onRetry: _loadDetail,
                            )
                          else if (detail != null) ...[
                            _buildStreamsSection(context, detail),
                            if (widget.source.adapterType ==
                                    NsfwSourceAdapterType.iwaraApi &&
                                (detail.mergedCreatorUsername != null ||
                                    detail.mergedCreatorName != null)) ...[
                              const SizedBox(height: FiraSpacing.md),
                              _buildCreatorBadgeRow(context, detail),
                            ],
                            if (detail.mergedActors.isNotEmpty) ...[
                              const SizedBox(height: FiraSpacing.lg),
                              _buildEntityChipsSection(
                                context,
                                title: nl.performersSection,
                                keyPrefix: 'nsfw_detail_actor_',
                                icon: Icons.person_outline_rounded,
                                values: detail.mergedActors,
                                onTapValue:
                                    widget.source.adapterType ==
                                            NsfwSourceAdapterType.iwaraApi &&
                                        detail.mergedCreatorUsername != null
                                    ? (val) => unawaited(
                                        _openCreatorProfile(
                                          username:
                                              detail.mergedCreatorUsername!,
                                          userId: detail.mergedCreatorId,
                                          displayName: val,
                                        ),
                                      )
                                    : null,
                              ),
                            ],
                            if (detail.mergedTags.isNotEmpty) ...[
                              const SizedBox(height: FiraSpacing.lg),
                              _buildEntityChipsSection(
                                context,
                                title: nl.tagsSection,
                                keyPrefix: 'nsfw_detail_tag_',
                                icon: Icons.tag_rounded,
                                values: detail.mergedTags,
                              ),
                            ],
                            if (detail.sampleImages.isNotEmpty) ...[
                              const SizedBox(height: FiraSpacing.lg),
                              _buildSampleStillsStrip(context, detail),
                            ],
                            if (detail.description != null &&
                                detail.description!.trim().isNotEmpty) ...[
                              const SizedBox(height: FiraSpacing.lg),
                              FiraSectionHeader(title: nl.synopsisHeader),
                              const SizedBox(height: FiraSpacing.xs),
                              FiraSurfaceCard(
                                padding: const EdgeInsets.all(FiraSpacing.md),
                                child: Text(
                                  detail.description!.trim(),
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color:
                                            context.firaColors.onSurfaceVariant,
                                        height: 1.5,
                                      ),
                                ),
                              ),
                            ],
                            if (widget.source.adapterType ==
                                NsfwSourceAdapterType.iwaraApi) ...[
                              const SizedBox(height: FiraSpacing.lg),
                              NsfwDetailCommentsSection(
                                source: widget.source,
                                videoId: detail.summary.itemId,
                                onTapAuthor: (username, uid, display) =>
                                    unawaited(
                                      _openCreatorProfile(
                                        username: username,
                                        userId: uid,
                                        displayName: display,
                                      ),
                                    ),
                              ),
                              const SizedBox(height: FiraSpacing.md),
                              NsfwDetailRelatedSection(
                                source: widget.source,
                                videoId: detail.summary.itemId,
                                blurThumbnails: _blurThumbnails,
                                onOpenVideo: (related) =>
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => NsfwOnlineDetailPage(
                                          source: widget.source,
                                          summary: related,
                                          initialBlurThumbnails:
                                              _blurThumbnails,
                                          onLaunchPlayer: widget.onLaunchPlayer,
                                        ),
                                      ),
                                    ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroHeader(
    BuildContext context,
    FiraAdaptiveInfo adaptive,
    NsfwVideoSummary summary,
    NsfwVideoDetail? detail,
    NsfwWatchEntry? entry, {
    required bool isFavorite,
    required bool isWanted,
  }) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    // Max 4 calm neutral badges (obeying Section 3.3 <= 5 tech/meta badges)
    final badges = <String>[
      if (summary.code != null && summary.code!.isNotEmpty) summary.code!,
      if (summary.qualityBadge != null && summary.qualityBadge!.isNotEmpty)
        summary.qualityBadge!,
      if (summary.formattedDuration != null) summary.formattedDuration!,
      if (detail?.mergedStudio != null && detail!.mergedStudio!.isNotEmpty)
        detail.mergedStudio!,
    ].take(4).toList(growable: false);

    final subtitleLine = <String>[
      if (detail?.mergedReleaseDate != null &&
          detail!.mergedReleaseDate!.isNotEmpty)
        detail.mergedReleaseDate!,
      if (detail?.mergedSeries != null && detail!.mergedSeries!.isNotEmpty)
        detail.mergedSeries!,
    ].join(' · ');

    final streams = detail?.streams ?? const <NsfwStreamOption>[];
    final hasResume = (entry?.lastPositionMs ?? 0) > 0;
    final selectedStream = streams.isNotEmpty
        ? streams[_selectedStreamIdx.clamp(0, streams.length - 1)]
        : null;

    final cover = NsfwDiscreetPosterThumb(
      url: summary.bestArtworkUrl,
      width: adaptive.isCompact ? 116 : 220,
      height: adaptive.isCompact ? 160 : 142,
      blurThumbnail: _blurThumbnails,
      blurLayerKey: const Key('nsfw_detail_cover_blur_layer'),
      fallbackLabel: summary.code ?? summary.title,
    );

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          summary.title,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (subtitleLine.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            subtitleLine,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        if (badges.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final b in badges)
                FiraMetaTag(label: b, tone: FiraMetaTagTone.neutral),
            ],
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
        // Aligned action row: 1 Primary CTA + 2 Secondary + optional Trailer
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          children: [
            FilledButton.icon(
              key: const Key('nsfw_detail_play_btn'),
              onPressed: (detail == null || streams.isEmpty)
                  ? null
                  : () => unawaited(_playStream(detail, _selectedStreamIdx)),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text(
                selectedStream != null
                    ? '${hasResume ? nl.resume : nl.play} · ${selectedStream.label}'
                    : (hasResume ? nl.resume : nl.play),
              ),
            ),
            if (detail != null && detail.streams.isNotEmpty)
              OutlinedButton.icon(
                key: const Key('nsfw_detail_download_btn'),
                onPressed: () => unawaited(_promptDownload(detail)),
                icon: const Icon(Icons.download_rounded, size: 17),
                label: Text(nl.downloadAction),
              ),
            if (detail != null &&
                widget.source.adapterType == NsfwSourceAdapterType.iwaraApi)
              OutlinedButton.icon(
                key: const Key('nsfw_detail_like_btn'),
                onPressed: _togglingLike
                    ? null
                    : () => unawaited(_toggleIwaraLike(detail)),
                icon: Icon(
                  _liked
                      ? Icons.thumb_up_rounded
                      : Icons.thumb_up_outlined,
                  size: 17,
                  color: _liked ? colors.accent : null,
                ),
                label: Text(_liked ? nl.likedAction : nl.likeAction),
              ),
            if (detail != null && detail.previewStreams.isNotEmpty)
              OutlinedButton.icon(
                key: const Key('nsfw_detail_preview_btn'),
                onPressed: () =>
                    unawaited(_playStream(detail, 0, isPreview: true)),
                icon: const Icon(Icons.movie_filter_outlined, size: 17),
                label: Text(nl.previewTrailer),
              ),
            OutlinedButton.icon(
              key: const Key('nsfw_detail_favorite_btn'),
              onPressed: () => ref
                  .read(nsfwOnlineLibraryProvider.notifier)
                  .toggleFavorite(summary),
              icon: Icon(
                isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 17,
                color: isFavorite ? colors.danger : null,
              ),
              label: Text(nl.favorite),
            ),
            OutlinedButton.icon(
              key: const Key('nsfw_detail_want_btn'),
              onPressed: () => ref
                  .read(nsfwOnlineLibraryProvider.notifier)
                  .toggleWanted(summary),
              icon: Icon(
                isWanted
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_add_outlined,
                size: 17,
                color: isWanted ? colors.accent : null,
              ),
              label: Text(nl.want),
            ),
          ],
        ),
      ],
    );

    if (adaptive.isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cover,
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitleLine.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        subtitleLine,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.sm),
                      Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: FiraSpacing.xs,
                        children: [
                          for (final b in badges)
                            FiraMetaTag(
                              label: b,
                              tone: FiraMetaTagTone.neutral,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              FilledButton.icon(
                key: const Key('nsfw_detail_play_btn'),
                onPressed: (detail == null || streams.isEmpty)
                    ? null
                    : () => unawaited(_playStream(detail, _selectedStreamIdx)),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(hasResume ? nl.resume : nl.play),
              ),
              if (detail != null && detail.streams.isNotEmpty)
                OutlinedButton.icon(
                  key: const Key('nsfw_detail_download_btn'),
                  onPressed: () => unawaited(_promptDownload(detail)),
                  icon: const Icon(Icons.download_rounded, size: 17),
                  label: Text(nl.downloadAction),
                ),
              if (detail != null &&
                  widget.source.adapterType == NsfwSourceAdapterType.iwaraApi)
                OutlinedButton.icon(
                  key: const Key('nsfw_detail_like_btn'),
                  onPressed: _togglingLike
                      ? null
                      : () => unawaited(_toggleIwaraLike(detail)),
                  icon: Icon(
                    _liked
                        ? Icons.thumb_up_rounded
                        : Icons.thumb_up_outlined,
                    size: 17,
                    color: _liked ? colors.accent : null,
                  ),
                  label: Text(_liked ? nl.likedAction : nl.likeAction),
                ),
              if (detail != null && detail.previewStreams.isNotEmpty)
                OutlinedButton.icon(
                  key: const Key('nsfw_detail_preview_btn'),
                  onPressed: () =>
                      unawaited(_playStream(detail, 0, isPreview: true)),
                  icon: const Icon(Icons.movie_filter_outlined, size: 17),
                  label: Text(nl.previewTrailer),
                ),
              OutlinedButton.icon(
                key: const Key('nsfw_detail_favorite_btn'),
                onPressed: () => ref
                    .read(nsfwOnlineLibraryProvider.notifier)
                    .toggleFavorite(summary),
                icon: Icon(
                  isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 17,
                  color: isFavorite ? colors.danger : null,
                ),
                label: Text(nl.favorite),
              ),
              OutlinedButton.icon(
                key: const Key('nsfw_detail_want_btn'),
                onPressed: () => ref
                    .read(nsfwOnlineLibraryProvider.notifier)
                    .toggleWanted(summary),
                icon: Icon(
                  isWanted
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_add_outlined,
                  size: 17,
                  color: isWanted ? colors.accent : null,
                ),
                label: Text(nl.want),
              ),
            ],
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        cover,
        const SizedBox(width: FiraSpacing.lg),
        Expanded(child: infoColumn),
      ],
    );
  }

  Widget _buildStreamsSection(BuildContext context, NsfwVideoDetail detail) {
    final nl = NsfwL10n.of(context);
    if (detail.streams.isEmpty) {
      return FiraEmptyState(
        pose: FiraMascotPose.thinking,
        title: nl.streamsHeader,
        body: nl.noStreamsAvailable,
        primaryAction: OutlinedButton(
          onPressed: _loadDetail,
          child: Text(nl.retry),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(
          title: nl.streamsHeader,
          count: detail.streams.length,
        ),
        const SizedBox(height: FiraSpacing.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < detail.streams.length; i++) ...[
                if (i > 0) const SizedBox(width: FiraSpacing.xs),
                ChoiceChip(
                  key: Key('nsfw_stream_chip_$i'),
                  label: Text(
                    '${detail.streams[i].displayLabel} (${detail.streams[i].format.toUpperCase()})',
                  ),
                  selected: _selectedStreamIdx == i,
                  onSelected: (_) => setState(() => _selectedStreamIdx = i),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCreatorBadgeRow(
    BuildContext context,
    NsfwVideoDetail detail,
  ) {
    final username =
        detail.mergedCreatorUsername ?? detail.mergedCreatorName ?? '';
    final display =
        detail.mergedCreatorName ?? detail.mergedCreatorUsername ?? '';
    if (username.isEmpty) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: ActionChip(
        key: const Key('nsfw_detail_creator_chip'),
        avatar: const Icon(Icons.account_circle_outlined, size: 18),
        label: Text(
          display == username ? '@$username' : '$display (@$username)',
        ),
        onPressed: () => unawaited(
          _openCreatorProfile(
            username: username,
            userId: detail.mergedCreatorId,
            displayName: display,
          ),
        ),
      ),
    );
  }

  Widget _buildEntityChipsSection(
    BuildContext context, {
    required String title,
    required String keyPrefix,
    required IconData icon,
    required List<String> values,
    ValueChanged<String>? onTapValue,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(title: title, count: values.length),
        const SizedBox(height: FiraSpacing.xs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < values.length; i++) ...[
                if (i > 0) const SizedBox(width: FiraSpacing.xs),
                ActionChip(
                  key: Key('$keyPrefix${values[i]}'),
                  avatar: Icon(icon, size: 15),
                  label: Text(values[i]),
                  onPressed: onTapValue != null
                      ? () => onTapValue(values[i])
                      : () => Navigator.of(
                          context,
                        ).pop(NsfwDetailEntityTap(query: values[i])),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSampleStillsStrip(BuildContext context, NsfwVideoDetail detail) {
    final nl = NsfwL10n.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(
          title: nl.sampleStillsHeader,
          count: detail.sampleImages.length,
        ),
        const SizedBox(height: FiraSpacing.sm),
        SizedBox(
          height: 112,
          child: ListView.separated(
            key: const Key('nsfw_detail_samples_strip'),
            scrollDirection: Axis.horizontal,
            itemCount: detail.sampleImages.length,
            separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.sm),
            itemBuilder: (_, idx) => NsfwDiscreetPosterThumb(
              url: detail.sampleImages[idx],
              width: 180,
              height: 112,
              blurThumbnail: _blurThumbnails,
              blurLayerKey: Key('nsfw_detail_sample_blur_$idx'),
            ),
          ),
        ),
      ],
    );
  }
}
