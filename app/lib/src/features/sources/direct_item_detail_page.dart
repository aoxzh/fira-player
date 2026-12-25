// Zero-Index Direct Mode live item detail & instant playback page (Jellyfin / Emby / Plex).
// - Hinge-aware FiraTwoPane split on expanded+ tablets, book, and spannedVertical foldables;
// - Full-bleed cinema hero on compact phones & non-hinged medium widths;
// - Optimistic watched/favorite toggles with rollback on error;
// - 1-tap instant Play / Resume / Start Over via directResolvePlayback + auto-refresh on return.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../player/video_player_page.dart';

class DirectItemDetailPage extends ConsumerStatefulWidget {
  const DirectItemDetailPage({
    super.key,
    required this.source,
    required this.remoteId,
    this.initialItem,
    this.initialDetail,
    @visibleForTesting this.onLaunchPlayerForTest,
  });

  final FiraSource source;
  final String remoteId;
  final FiraDirectMediaItem? initialItem;
  final FiraDirectItemDetail? initialDetail;

  /// Test hook intercepting the pushed [VideoPlayerPage] in headless widget tests.
  @visibleForTesting
  final void Function(VideoPlayerPage page)? onLaunchPlayerForTest;

  @override
  ConsumerState<DirectItemDetailPage> createState() =>
      _DirectItemDetailPageState();
}

class _DirectItemDetailPageState extends ConsumerState<DirectItemDetailPage> {
  FiraDirectItemDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _overviewExpanded = false;
  bool _resolvingPlayback = false;
  bool _togglingWatched = false;
  bool _togglingFavorite = false;
  bool? _watchedOverride;
  bool? _favoriteOverride;
  int? _selectedSeasonNo;

  @override
  void initState() {
    super.initState();
    if (widget.initialDetail != null) {
      _detail = widget.initialDetail;
      _loading = false;
      _syncSeasonSelection(widget.initialDetail!);
    } else {
      unawaited(_loadDetail());
    }
  }

  void _syncSeasonSelection(FiraDirectItemDetail detail) {
    if (detail.seasons.isEmpty) {
      _selectedSeasonNo = null;
      return;
    }
    if (!detail.seasons.any((s) => s.seasonNo == _selectedSeasonNo)) {
      _selectedSeasonNo = detail.seasons.first.seasonNo;
    }
  }

  Future<void> _loadDetail({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final fetched = await ref
          .read(firaCoreProvider)
          .directGetItemDetail(widget.source.id, widget.remoteId);
      if (!mounted) return;
      setState(() {
        _detail = fetched;
        _loading = false;
        _error = null;
        _watchedOverride = null;
        _favoriteOverride = null;
        _syncSeasonSelection(fetched);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  bool get _isWatched =>
      _watchedOverride ?? _detail?.isWatched ?? widget.initialItem?.isWatched ?? false;
  bool get _isFavorite =>
      _favoriteOverride ?? _detail?.isFavorite ?? widget.initialItem?.isFavorite ?? false;
  AppLocalizations get _l10n => AppLocalizations.of(context);
  String get _title => _detail?.title ?? widget.initialItem?.title ?? _l10n.directItemFallbackTitle;
  String? get _originalTitle => _detail?.originalTitle ?? widget.initialItem?.originalTitle;
  String get _kind => _detail?.kind ?? widget.initialItem?.kind ?? 'movie';
  int? get _year => _detail?.year ?? widget.initialItem?.year;
  double? get _rating => _detail?.rating ?? widget.initialItem?.rating;
  int get _runtimeMs => _detail?.runtimeMs ?? widget.initialItem?.runtimeMs ?? 0;
  int get _positionMs => _detail?.positionMs ?? widget.initialItem?.positionMs ?? 0;
  String? get _posterUrl => _detail?.posterUrl ?? widget.initialItem?.posterUrl;
  String? get _backdropUrl => _detail?.backdropUrl ?? widget.initialItem?.backdropUrl;
  String? get _clearlogoUrl => _detail?.clearlogoUrl;
  String? get _overview => _detail?.overview ?? widget.initialItem?.overview;
  String? get _resolutionBadge => _detail?.resolutionBadge ?? widget.initialItem?.resolutionBadge;
  String? get _hdrBadge => _detail?.hdrBadge ?? widget.initialItem?.hdrBadge;
  String? get _videoCodec => _detail?.videoCodec ?? widget.initialItem?.videoCodec;

  FiraDirectSeason? get _activeSeason {
    final seasons = _detail?.seasons ?? const [];
    if (seasons.isEmpty) return null;
    for (final s in seasons) {
      if (s.seasonNo == _selectedSeasonNo) return s;
    }
    return seasons.first;
  }

  FiraDirectMediaItem? _resolvePrimaryEpisode() {
    final detail = _detail;
    if (detail == null || detail.seasons.isEmpty) return null;
    for (final s in detail.seasons) {
      for (final ep in s.episodes) {
        if (!ep.isWatched && ep.positionMs > 0) return ep;
      }
    }
    for (final s in detail.seasons) {
      for (final ep in s.episodes) {
        if (!ep.isWatched) return ep;
      }
    }
    return _activeSeason?.episodes.firstOrNull ?? detail.seasons.first.episodes.firstOrNull;
  }

  Future<void> _toggleWatched() async {
    if (_togglingWatched) return;
    final previous = _isWatched;
    final next = !previous;
    setState(() {
      _togglingWatched = true;
      _watchedOverride = next;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .directSetWatched(widget.source.id, widget.remoteId, watched: next);
      if (!mounted) return;
      setState(() => _togglingWatched = false);
      _showSnack(next ? _l10n.mediaSnackMarkedWatched : _l10n.mediaSnackMarkedUnwatched);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _togglingWatched = false;
        _watchedOverride = previous;
      });
      _showSnack(_l10n.directUpdateWatchedFailed('$e'));
    }
  }

  Future<void> _toggleFavorite() async {
    if (_togglingFavorite) return;
    final previous = _isFavorite;
    final next = !previous;
    setState(() {
      _togglingFavorite = true;
      _favoriteOverride = next;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .directSetFavorite(widget.source.id, widget.remoteId, favorite: next);
      if (!mounted) return;
      setState(() => _togglingFavorite = false);
      _showSnack(next ? _l10n.mediaSnackAddedFavorites : _l10n.mediaSnackRemovedFavorites);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _togglingFavorite = false;
        _favoriteOverride = previous;
      });
      _showSnack(_l10n.directUpdateFavoriteFailed('$e'));
    }
  }

  Future<void> _launchPlayback({
    required String targetRemoteId,
    bool startFromBeginning = false,
  }) async {
    if (_resolvingPlayback) return;
    setState(() => _resolvingPlayback = true);
    try {
      final session = await ref
          .read(firaCoreProvider)
          .directResolvePlayback(widget.source.id, targetRemoteId);
      if (!mounted) return;
      setState(() => _resolvingPlayback = false);
      final page = VideoPlayerPage(
        target: session.toPlaybackTarget(),
        startFromBeginning: startFromBeginning,
      );
      if (widget.onLaunchPlayerForTest != null) {
        widget.onLaunchPlayerForTest!(page);
        await _loadDetail(silent: true);
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
      if (mounted) await _loadDetail(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _resolvingPlayback = false);
      _showSnack(_l10n.directStartPlaybackFailed('$e'));
    }
  }

  void _openEpisodeDetail(FiraDirectMediaItem ep) {
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => DirectItemDetailPage(
              source: widget.source,
              remoteId: ep.remoteId,
              initialItem: ep,
              onLaunchPlayerForTest: widget.onLaunchPlayerForTest,
            ),
          ),
        )
        .then((_) {
          if (mounted) unawaited(_loadDetail(silent: true));
        });
  }

  static String _formatRuntime(int ms) {
    if (ms <= 0) return '';
    final totalMin = (ms / 60000).round();
    if (totalMin < 60) return '${totalMin}m';
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }

  static String _formatTimestamp(int ms) {
    if (ms <= 0) return '0:00';
    final sec = ms ~/ 1000;
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    return bytes >= gb
        ? '${(bytes / gb).toStringAsFixed(2)} GB'
        : '${(bytes / mb).toStringAsFixed(0)} MB';
  }

  static String _episodeCode(FiraDirectMediaItem item) {
    final s = item.seasonNo;
    final e = item.episodeNo;
    if (s != null && e != null) {
      return 'S${s.toString().padLeft(2, '0')}E${e.toString().padLeft(2, '0')}';
    }
    return e != null ? 'E${e.toString().padLeft(2, '0')}' : (item.subtitle ?? '');
  }

  Widget _buildTitleOrLogo(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final logoUrl = _clearlogoUrl;
    final fallback = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_title, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1.15)),
        if (_originalTitle != null && _originalTitle!.trim().isNotEmpty && _originalTitle!.trim() != _title.trim())
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(_originalTitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
          ),
      ],
    );
    if (logoUrl == null || logoUrl.isEmpty) return fallback;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 56, maxWidth: 280),
          child: Image.network(logoUrl, fit: BoxFit.contain, alignment: Alignment.centerLeft, errorBuilder: (_, _, _) => fallback),
        ),
        const SizedBox(height: 4),
        Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelMedium?.copyWith(color: colors.onSurfaceVariant)),
      ],
    );
  }

  Widget _buildMetaStrip(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final runtimeLabel = _formatRuntime(_runtimeMs);
    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.xs + 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TechBadge(label: widget.source.kind.toUpperCase(), tone: TechBadgeTone.cyan, icon: Icons.bolt_rounded),
        if (_year != null)
          Text('$_year', style: tt.bodyMedium?.copyWith(color: colors.onSurfaceVariant, fontWeight: FontWeight.w600)),
        if (_rating != null && _rating! > 0)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.star_rounded, size: 16, color: colors.flameGold),
              const SizedBox(width: 3),
              Text(_rating!.toStringAsFixed(1), style: tt.bodyMedium?.copyWith(color: colors.flameGold, fontWeight: FontWeight.w700)),
            ],
          ),
        if (runtimeLabel.isNotEmpty)
          Text(runtimeLabel, style: tt.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
        if (_isWatched)
          TechBadge(label: _l10n.directWatchedBadge, tone: TechBadgeTone.gold, icon: Icons.check_circle_rounded),
      ],
    );
  }

  Widget _buildTechBadges() {
    final detail = _detail;
    final badges = <Widget>[
      if (_resolutionBadge?.isNotEmpty ?? false) TechBadge(label: _resolutionBadge!, tone: TechBadgeTone.cyan),
      if (_hdrBadge?.isNotEmpty ?? false) TechBadge(label: _hdrBadge!, tone: TechBadgeTone.gold),
      if (_videoCodec?.isNotEmpty ?? false) TechBadge(label: _videoCodec!.toUpperCase()),
      if (detail != null && detail.container.isNotEmpty) TechBadge(label: detail.container.toUpperCase()),
      if (detail != null && detail.fileSize > 0) TechBadge(label: _formatBytes(detail.fileSize)),
      if (detail != null && detail.chapters.isNotEmpty)
        TechBadge(label: _l10n.directChaptersCount(detail.chapters.length), icon: Icons.bookmark_outline_rounded),
      if (detail != null && detail.segments.isNotEmpty)
        TechBadge(label: _l10n.directIntroSkipBadge, tone: TechBadgeTone.flame, icon: Icons.fast_forward_rounded),
    ];
    if (badges.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: FiraSpacing.xs + 2, runSpacing: FiraSpacing.xs + 2, children: badges);
  }

  Widget _buildActionBar(BuildContext context) {
    final colors = context.firaColors;
    final isSeries = _kind == 'series';
    final primaryEp = isSeries ? _resolvePrimaryEpisode() : null;
    final playRemoteId = primaryEp?.remoteId ?? widget.remoteId;
    final playPosMs = primaryEp?.positionMs ?? _positionMs;
    final playWatched = primaryEp?.isWatched ?? _isWatched;
    final hasResume = playPosMs > 10000 && !playWatched;
    final playLabel = isSeries && primaryEp != null
        ? (hasResume
              ? _l10n.directResumeEpisodeAt(_episodeCode(primaryEp), _formatTimestamp(playPosMs))
              : _l10n.directPlayEpisode(_episodeCode(primaryEp)))
        : (hasResume ? _l10n.directResumeAt(_formatTimestamp(playPosMs)) : _l10n.actionPlay);

    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          key: const Key('direct_detail_play_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: colors.cinemaWhiteButton,
            foregroundColor: colors.cinemaWhiteInk,
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg, vertical: FiraSpacing.md),
          ),
          onPressed: _resolvingPlayback
              ? null
              : () => unawaited(_launchPlayback(targetRemoteId: playRemoteId)),
          icon: _resolvingPlayback
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: colors.cinemaWhiteInk),
                )
              : const Icon(Icons.play_arrow_rounded, size: 22),
          label: Text(playLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (hasResume)
          OutlinedButton.icon(
            key: const Key('direct_detail_start_over_btn'),
            onPressed: _resolvingPlayback
                ? null
                : () => unawaited(
                    _launchPlayback(targetRemoteId: playRemoteId, startFromBeginning: true),
                  ),
            icon: const Icon(Icons.replay_rounded, size: 18),
            label: Text(_l10n.mediaActionStartOver),
          ),
        FiraGlassSurface(
          tier: FiraGlassTier.pill,
          child: IconButton(
            key: const Key('direct_detail_watched_btn'),
            tooltip: _isWatched ? _l10n.mediaActionMarkUnwatched : _l10n.mediaActionMarkWatched,
            onPressed: _togglingWatched ? null : _toggleWatched,
            icon: Icon(
              _isWatched ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
              color: _isWatched ? colors.flameGold : colors.onSurface,
            ),
          ),
        ),
        FiraGlassSurface(
          tier: FiraGlassTier.pill,
          child: IconButton(
            key: const Key('direct_detail_favorite_btn'),
            tooltip: _isFavorite ? _l10n.directRemoveFavorite : _l10n.mediaActionAddToFavorites,
            onPressed: _togglingFavorite ? null : _toggleFavorite,
            icon: Icon(
              _isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: _isFavorite ? colors.accent : colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPosterFrame(BuildContext context, {required double width}) {
    final colors = context.firaColors;
    final placeholder = Center(
      child: Icon(Icons.movie_creation_outlined, size: 40, color: colors.onSurfaceVariant.withValues(alpha: 0.45)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.md),
      child: SizedBox(
        width: width,
        child: AspectRatio(
          aspectRatio: 2 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [colors.surfaceVariant, colors.surfaceElevated],
                  ),
                ),
                child: _detailNetImg(_posterUrl, placeholder),
              ),
              if (_positionMs > 0 && _runtimeMs > 0 && !_isWatched)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: LinearProgressIndicator(
                    value: (_positionMs / _runtimeMs).clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: colors.scrim,
                    valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context) {
    final danger = context.firaColors.danger;
    return FiraGlassSurface(
      key: const Key('direct_detail_error_banner'),
      tier: FiraGlassTier.panel,
      borderRadius: BorderRadius.circular(FiraRadius.md),
      tintColor: danger.withValues(alpha: 0.12),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: danger),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              _error ?? _l10n.directLoadItemFailed,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: danger),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          FilledButton.tonal(
            key: const Key('direct_detail_retry_btn'),
            onPressed: () => unawaited(_loadDetail()),
            child: Text(_l10n.updaterRetry),
          ),
        ],
      ),
    );
  }

  Widget _buildRightContent(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final detail = _detail;
    final activeSeason = _activeSeason;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_error != null) ...[
          _buildErrorBanner(context),
          const SizedBox(height: FiraSpacing.md),
        ],
        if (_loading && detail == null) ...[
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (_overview != null && _overview!.trim().isNotEmpty) ...[
          Text(_l10n.mediaDetailOverview, style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: FiraSpacing.xs + 2),
          Text(
            _overview!.trim(),
            maxLines: _overviewExpanded ? null : 4,
            overflow: _overviewExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
          ),
          if (_overview!.length > 180)
            TextButton(
              onPressed: () => setState(() => _overviewExpanded = !_overviewExpanded),
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 4)),
              child: Text(_overviewExpanded ? _l10n.mediaDetailShowLess : _l10n.directReadMore),
            ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (detail != null && detail.genres.isNotEmpty) ...[
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs + 2,
            children: [for (final g in detail.genres) TechBadge(label: g)],
          ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (detail != null && detail.seasons.isNotEmpty) ...[
          Row(
            children: [
              Text(_l10n.mediaDetailEpisodesHeading, style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              DropdownButton<int>(
                key: const Key('direct_detail_season_dropdown'),
                value: activeSeason?.seasonNo,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(FiraRadius.md),
                items: [
                  for (final s in detail.seasons)
                    DropdownMenuItem<int>(
                      value: s.seasonNo,
                      child: Text(s.title.isNotEmpty ? s.title : _l10n.mediaDetailSeasonNumber(s.seasonNo)),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _selectedSeasonNo = v);
                },
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          if (activeSeason != null)
            for (final ep in activeSeason.episodes)
              _DirectEpisodeCard(
                episode: ep,
                episodeCode: _episodeCode(ep),
                runtimeLabel: _formatRuntime(ep.runtimeMs),
                onTap: () => _openEpisodeDetail(ep),
                onPlay: () => unawaited(_launchPlayback(targetRemoteId: ep.remoteId)),
              ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (detail != null && detail.castAndCrew.isNotEmpty) ...[
          Text(_l10n.personTitle, style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: FiraSpacing.sm),
          SizedBox(
            key: const Key('direct_detail_cast_rail'),
            height: 118,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: detail.castAndCrew.length,
              separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
              itemBuilder: (_, idx) => _DirectPersonTile(person: detail.castAndCrew[idx]),
            ),
          ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (detail != null && detail.streams.isNotEmpty) ...[
          Text(_l10n.directMediaTracks, style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: FiraSpacing.sm),
          FiraGlassSurface(
            tier: FiraGlassTier.panel,
            borderRadius: BorderRadius.circular(FiraRadius.md),
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Column(
              children: [
                for (var i = 0; i < detail.streams.length; i++) ...[
                  if (i > 0) Divider(height: 12, color: colors.hairlineBorder),
                  Row(
                    children: [
                      TechBadge(
                        label: detail.streams[i].kind.toUpperCase(),
                        tone: detail.streams[i].kind == 'video'
                            ? TechBadgeTone.cyan
                            : detail.streams[i].kind == 'audio'
                            ? TechBadgeTone.gold
                            : TechBadgeTone.neutral,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Text(
                          [
                            detail.streams[i].codec.toUpperCase(),
                            if (detail.streams[i].language?.isNotEmpty ?? false)
                              detail.streams[i].language!.toUpperCase(),
                            if (detail.streams[i].title?.isNotEmpty ?? false)
                              detail.streams[i].title!,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildLeftStickyPane(BuildContext context) {
    final colors = context.firaColors;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.panel),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_backdropUrl?.isNotEmpty ?? false)
            Opacity(opacity: 0.28, child: _detailNetImg(_backdropUrl, const SizedBox.shrink())),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [colors.surfaceElevated.withValues(alpha: 0.55), scaffoldBg.withValues(alpha: 0.94)],
              ),
            ),
          ),
          FiraGlassSurface(
            key: const Key('direct_detail_left_pane'),
            tier: FiraGlassTier.panel,
            opacity: 0.68,
            borderRadius: BorderRadius.circular(FiraRadius.panel),
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: _buildPosterFrame(context, width: 170)),
                  const SizedBox(height: FiraSpacing.lg),
                  _buildTitleOrLogo(context),
                  const SizedBox(height: FiraSpacing.sm),
                  _buildMetaStrip(context),
                  const SizedBox(height: FiraSpacing.md),
                  _buildActionBar(context),
                  const SizedBox(height: FiraSpacing.md),
                  _buildTechBadges(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactHero(BuildContext context) {
    final colors = context.firaColors;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final heroFallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.cinemaCyan.withValues(alpha: 0.16), scaffoldBg],
        ),
      ),
    );
    return RefreshIndicator(
      onRefresh: () => _loadDetail(silent: true),
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          Stack(
            children: [
              SizedBox(height: 240, width: double.infinity, child: _detailNetImg(_backdropUrl, heroFallback)),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [scaffoldBg.withValues(alpha: 0.25), scaffoldBg],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(FiraSpacing.lg, 104, FiraSpacing.lg, FiraSpacing.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _buildPosterFrame(context, width: 104),
                    const SizedBox(width: FiraSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildTitleOrLogo(context),
                          const SizedBox(height: FiraSpacing.xs + 2),
                          _buildMetaStrip(context),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(FiraSpacing.lg, FiraSpacing.sm, FiraSpacing.lg, FiraSpacing.xxl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildActionBar(context),
                const SizedBox(height: FiraSpacing.md),
                _buildTechBadges(),
                const SizedBox(height: FiraSpacing.lg),
                _buildRightContent(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.source.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: _l10n.castRefresh,
            onPressed: () => unawaited(_loadDetail()),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FiraTwoPane(
        key: const Key('direct_detail_two_pane'),
        proportion: 0.40,
        minTwoPaneWidth: 840.0,
        paneGap: FiraSpacing.lg,
        padding: adaptive.shouldUseTwoPane
            ? EdgeInsets.fromLTRB(gutter, FiraSpacing.md, gutter, FiraSpacing.lg)
            : EdgeInsets.zero,
        startPane: _buildLeftStickyPane(context),
        endPane: RefreshIndicator(
          onRefresh: () => _loadDetail(silent: true),
          child: SingleChildScrollView(
            key: const Key('direct_detail_right_pane'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: FiraSpacing.xxl),
            child: _buildRightContent(context),
          ),
        ),
        compactBuilder: (context, _, _) => _buildCompactHero(context),
      ),
    );
  }
}

Widget _detailNetImg(String? url, Widget fallback) =>
    url != null && url.isNotEmpty
    ? Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback)
    : fallback;

class _DirectEpisodeCard extends StatelessWidget {
  const _DirectEpisodeCard({
    required this.episode,
    required this.episodeCode,
    required this.runtimeLabel,
    required this.onTap,
    required this.onPlay,
  });
  final FiraDirectMediaItem episode;
  final String episodeCode;
  final String runtimeLabel;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final progress = episode.progressFraction;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
      child: FiraGlassSurface(
        key: Key('direct_episode_card_${episode.remoteId}'),
        tier: FiraGlassTier.panel,
        borderRadius: BorderRadius.circular(FiraRadius.md),
        padding: const EdgeInsets.all(FiraSpacing.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(FiraRadius.sm),
          onTap: onTap,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.sm),
                child: SizedBox(
                  width: 136,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(color: colors.surfaceVariant),
                          child: _detailNetImg(
                            episode.backdropUrl ?? episode.posterUrl,
                            Center(child: Icon(Icons.tv_rounded, color: colors.onSurfaceVariant)),
                          ),
                        ),
                        if (episode.isWatched)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: BoxDecoration(
                                color: FiraPalette.oledBackground.withValues(alpha: 0.78),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.check_rounded, size: 12, color: colors.flameGold),
                            ),
                          ),
                        if (progress > 0.02 && !episode.isWatched)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor: colors.scrim,
                              valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (episodeCode.isNotEmpty) ...[
                          TechBadge(label: episodeCode, tone: TechBadgeTone.cyan),
                          const SizedBox(width: FiraSpacing.xs + 2),
                        ],
                        if (runtimeLabel.isNotEmpty)
                          Text(runtimeLabel, style: tt.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(episode.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    if (episode.overview?.trim().isNotEmpty ?? false)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          episode.overview!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                key: Key('direct_episode_play_${episode.remoteId}'),
                tooltip: AppLocalizations.of(context).directPlayEpisodeTooltip,
                onPressed: onPlay,
                icon: const Icon(Icons.play_circle_filled_rounded, size: 30),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DirectPersonTile extends StatelessWidget {
  const _DirectPersonTile({required this.person});
  final FiraDirectPerson person;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final initials = person.name.trim().isNotEmpty ? person.name.trim().substring(0, 1).toUpperCase() : '?';
    return SizedBox(
      width: 78,
      child: Column(
        children: [
          ClipOval(
            child: SizedBox(
              width: 58,
              height: 58,
              child: _detailNetImg(
                person.imageUrl,
                DecoratedBox(
                  decoration: BoxDecoration(color: colors.surfaceVariant),
                  child: Center(
                    child: Text(initials, style: TextStyle(fontWeight: FontWeight.w700, color: colors.onSurfaceVariant)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(person.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: tt.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
          if (person.role?.trim().isNotEmpty ?? false)
            Text(
              person.role!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: tt.labelSmall?.copyWith(fontSize: 10, color: colors.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
