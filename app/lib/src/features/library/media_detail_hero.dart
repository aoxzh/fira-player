// 影视详情页 Hero 头图、技术规格徽章、操作栏与分集剧照卡片。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

export 'media_detail_episode_card.dart';

/// 详情页顶部沉浸式 Hero 横幅与操作栏。
class MediaDetailHeroBanner extends StatelessWidget {
  const MediaDetailHeroBanner({
    super.key,
    required this.detail,
    required this.primaryPlayItem,
    required this.isFavorite,
    required this.isWatched,
    required this.isSeries,
    required this.resolvingPlayback,
    required this.gutter,
    required this.canRevealFile,
    required this.onBack,
    required this.onToggleFavorite,
    required this.onToggleWatched,
    required this.onPlayPrimary,
    this.onStartOver,
    required this.onAddToCollection,
    required this.onOfflineDownload,
    required this.onCast,
    required this.onOpenExternalPlayer,
    required this.onRevealFile,
    this.onEnrichTap,
    this.onFixMatch,
    this.onEditMetadata,
    this.onDownloadSeason,
    this.downloadingSeason = false,
    this.onShowMediaInfo,
    this.onWriteNfo,
    this.writingNfo = false,
    this.selectedAudioIndex = 0,
    this.selectedSubtitleIndex = 0,
    this.onSelectAudioIndex,
    this.onSelectSubtitleIndex,
    this.versions = const [],
    this.selectedVersionIndex = 0,
    this.onPickVersion,
    this.heroTag,
  });

  final FiraMediaDetail detail;
  final FiraMediaItem primaryPlayItem;
  final bool isFavorite;
  final bool isWatched;
  final bool isSeries;
  final bool resolvingPlayback;
  final double gutter;
  final bool canRevealFile;
  final VoidCallback onBack;
  final VoidCallback onToggleFavorite;
  final VoidCallback onToggleWatched;
  final VoidCallback onPlayPrimary;
  final VoidCallback? onStartOver;
  final VoidCallback onAddToCollection;
  final VoidCallback onOfflineDownload;
  final VoidCallback onCast;
  final VoidCallback onOpenExternalPlayer;
  final VoidCallback onRevealFile;
  final VoidCallback? onEnrichTap;
  final VoidCallback? onFixMatch;
  final VoidCallback? onEditMetadata;
  final VoidCallback? onDownloadSeason;
  final bool downloadingSeason;
  final VoidCallback? onShowMediaInfo;
  final VoidCallback? onWriteNfo;
  final bool writingNfo;
  final int selectedAudioIndex;
  final int selectedSubtitleIndex;
  final ValueChanged<int>? onSelectAudioIndex;
  final ValueChanged<int>? onSelectSubtitleIndex;
  final List<FiraMediaVersion> versions;
  final int selectedVersionIndex;
  final VoidCallback? onPickVersion;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final summary = detail.summary;
    final wide = context.widthClass >= WindowWidthClass.medium;
    final topPad = MediaQuery.paddingOf(context).top;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final entranceDuration = disableAnimations
        ? Duration.zero
        : FiraDurations.normal;
    final backdropKey =
        summary.backdropPath ?? summary.posterPath ?? summary.title;

    final headerMeta = _buildHeaderMeta(context, l10n, detail, isSeries);
    final techBadges = _buildTechBadges(detail);
    final actionBar = _buildActionBar(l10n, colors);

    return Stack(
      children: [
        Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : FiraDurations.slow,
                switchInCurve: Curves.easeOutCubic,
                child: SizedBox.expand(
                  key: ValueKey('hero_backdrop_$backdropKey'),
                  child: MediaDetailArtwork(
                    path: summary.backdropPath ?? summary.posterPath,
                    seed: summary.title,
                    isBackdrop: true,
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.42, 0.82, 1.0],
                    colors: [
                      FiraPalette.darkBackground.withValues(alpha: 0.56),
                      FiraPalette.darkBackground.withValues(alpha: 0.72),
                      FiraPalette.darkBackground.withValues(alpha: 0.93),
                      scaffoldBg,
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            topPad + FiraSpacing.sm,
            gutter,
            FiraSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _circleHeroBtn(
                    Icons.arrow_back_rounded,
                    l10n.playerBack,
                    onBack,
                  ),
                  const Spacer(),
                  _circleHeroBtn(
                    isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    isFavorite
                        ? l10n.mediaActionUnfavorite
                        : l10n.mediaActionFavorite,
                    onToggleFavorite,
                    color: isFavorite ? colors.danger : Colors.white,
                  ),
                ],
              ),
              SizedBox(height: wide ? FiraSpacing.xl : FiraSpacing.md),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _HeroChoreographyItem(
                      duration: entranceDuration,
                      disableAnimations: disableAnimations,
                      slideOffset: const Offset(0, 0.03),
                      startScale: 0.96,
                      child: _posterBox(summary, 172, 258),
                    ),
                    const SizedBox(width: FiraSpacing.xl),
                    Expanded(
                      child: _HeroChoreographyItem(
                        duration: entranceDuration,
                        disableAnimations: disableAnimations,
                        slideOffset: const Offset(0, 0.04),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            headerMeta,
                            const SizedBox(height: FiraSpacing.md),
                            techBadges,
                            const SizedBox(height: FiraSpacing.lg),
                            actionBar,
                          ],
                        ),
                      ),
                    ),
                  ],
                )
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _HeroChoreographyItem(
                      duration: entranceDuration,
                      disableAnimations: disableAnimations,
                      slideOffset: const Offset(0, 0.03),
                      startScale: 0.96,
                      child: _posterBox(summary, 108, 162),
                    ),
                    const SizedBox(width: FiraSpacing.lg),
                    Expanded(
                      child: _HeroChoreographyItem(
                        duration: entranceDuration,
                        disableAnimations: disableAnimations,
                        slideOffset: const Offset(0, 0.04),
                        child: headerMeta,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                techBadges,
                const SizedBox(height: FiraSpacing.lg),
                actionBar,
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _circleHeroBtn(
    IconData icon,
    String tooltip,
    VoidCallback onPressed, {
    Color color = Colors.white,
  }) => Material(
    color: FiraPalette.darkBackground.withValues(alpha: 0.54),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, color: color),
    ),
  );

  Widget _posterBox(FiraMediaItem item, double width, double height) {
    Widget poster = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 0.85,
        ),
        boxShadow: [
          BoxShadow(
            color: FiraPalette.oledBackground.withValues(alpha: 0.56),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
        child: MediaDetailArtwork(
          path: item.posterPath ?? item.backdropPath,
          seed: item.title,
          isBackdrop: false,
        ),
      ),
    );
    if (heroTag != null) {
      poster = Hero(tag: heroTag!, child: poster);
    }
    return poster;
  }

  Widget _buildHeaderMeta(
    BuildContext context,
    AppLocalizations l10n,
    FiraMediaDetail detail,
    bool isSeries,
  ) {
    final summary = detail.summary;
    final textTheme = Theme.of(context).textTheme;
    const metaStyle = TextStyle(
      color: Colors.white70,
      fontSize: 13,
      fontWeight: FontWeight.w500,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          summary.title,
          style: textTheme.headlineMedium?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            height: 1.18,
          ),
        ),
        if (summary.originalTitle != null &&
            summary.originalTitle!.trim().isNotEmpty &&
            summary.originalTitle != summary.title) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            summary.originalTitle!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(color: Colors.white70),
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (summary.rating != null && summary.rating! > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star_rounded, size: 15, color: FiraPalette.darkFlameGold),
                  const SizedBox(width: 3),
                  Text(
                    summary.rating!.toStringAsFixed(1),
                    style: const TextStyle(
                      color: FiraPalette.cinemaWhiteButton,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            if (summary.year != null) Text('${summary.year}', style: metaStyle),
            if (summary.durationMs > 0) Text(formatMediaRuntime(summary.durationMs, l10n: l10n), style: metaStyle),
            if (isSeries && detail.episodes.isNotEmpty)
              Text(l10n.mediaDetailEpisodesCount(detail.episodes.length), style: metaStyle),
          ],
        ),
      ],
    );
  }

  String? _opticalDiscBadgeLabel(FiraMediaDetail detail) {
    final c = detail.container.trim().toLowerCase();
    if (c == 'bdmv') return 'BLU-RAY BDMV';
    if (c == 'bdmv_iso' || c == 'iso') return 'BLU-RAY ISO';
    if (c == 'dvd') return 'DVD-VIDEO';
    for (final v in versions) {
      final vc = v.container.trim().toLowerCase();
      final vp = v.path.toLowerCase();
      if (vc == 'bdmv' ||
          vp.contains('/bdmv/') ||
          vp.contains(r'\bdmv\') ||
          vp.endsWith('.bdmv') ||
          vp.endsWith('.mpls')) {
        return 'BLU-RAY BDMV';
      }
      if (vc == 'bdmv_iso' || vc == 'iso' || vp.endsWith('.iso')) {
        return 'BLU-RAY ISO';
      }
      if (vc == 'dvd' || vp.contains('/video_ts/') || vp.contains(r'\video_ts\')) {
        return 'DVD-VIDEO';
      }
    }
    return null;
  }

  Widget _buildTechBadges(FiraMediaDetail detail) {
    final s = detail.summary;
    final container = detail.container.trim().toUpperCase();
    final opticalLabel = _opticalDiscBadgeLabel(detail);
    final extraBadges = extractAudioSubtitleBadges(detail.streams);
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs + 2,
      children: [
        if (opticalLabel != null)
          TechBadge(label: opticalLabel, tone: TechBadgeTone.cyan),
        if (s.resolutionBadge?.isNotEmpty == true)
          TechBadge(label: s.resolutionBadge!, tone: TechBadgeTone.cyan),
        if (s.hdrBadge?.isNotEmpty == true)
          TechBadge(label: s.hdrBadge!, tone: TechBadgeTone.gold),
        if (s.videoCodec?.isNotEmpty == true)
          TechBadge(label: s.videoCodec!.toUpperCase()),
        if (container.isNotEmpty && opticalLabel == null)
          TechBadge(label: container),
        if (detail.fileSize > 0)
          TechBadge(label: formatMediaFileSize(detail.fileSize)),
        for (final b in extraBadges) TechBadge(label: b.label, tone: b.tone),
      ],
    );
  }

  Widget _buildActionBar(
    AppLocalizations l10n,
    FiraColors colors,
  ) {
    final summary = detail.summary;
    final effectiveWatched = primaryPlayItem.id == summary.id
        ? isWatched
        : primaryPlayItem.isWatched;
    final canResume = primaryPlayItem.positionMs > 0 && !effectiveWatched;
    final epTag = isSeries && primaryPlayItem.id != summary.id
        ? 'S${(primaryPlayItem.seasonNo ?? 1).toString().padLeft(2, '0')}E${(primaryPlayItem.episodeNo ?? 1).toString().padLeft(2, '0')}'
        : null;
    final ts = formatMediaTimestamp(
      Duration(milliseconds: primaryPlayItem.positionMs),
    );
    final playLabel = canResume
        ? (epTag != null
              ? '${l10n.actionResume} · $epTag ($ts)'
              : '${l10n.actionResume} · $ts')
        : (epTag != null ? '${l10n.actionPlay} · $epTag' : l10n.actionPlay);

    Widget secondaryBtn(
      IconData icon,
      Color iconColor,
      String label,
      VoidCallback onPressed, {
      Key? buttonKey,
    }) => OutlinedButton.icon(
      key: buttonKey,
      style: OutlinedButton.styleFrom(
        foregroundColor: FiraPalette.cinemaWhiteButton,
        backgroundColor: colors.glassSurface,
        side: BorderSide(color: colors.hairlineBorder),
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.md + 2,
          vertical: FiraSpacing.sm,
        ),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 17, color: iconColor),
      label: Text(label),
    );

    final audioTracks = detail.streams
        .where((s) => s.kind.toLowerCase() == 'audio')
        .toList(growable: false);
    final subTracks = detail.streams
        .where((s) => s.kind.toLowerCase() == 'subtitle')
        .toList(growable: false);

    PopupMenuItem<String> menuItem(
      Key key,
      String value,
      IconData icon,
      String label, {
      bool enabled = true,
    }) => PopupMenuItem<String>(
      key: key,
      enabled: enabled,
      value: value,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: FiraSpacing.sm),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );

    final moreEntries = <PopupMenuEntry<String>>[
      if (summary.id > 0)
        menuItem(
          const Key('detail_menu_add_collection'),
          'collection',
          Icons.playlist_add_rounded,
          l10n.collectionsAddToList,
        ),
      if (primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_offline'),
          'offline',
          Icons.download_for_offline_outlined,
          l10n.offlineDownload,
        ),
      if (isSeries && onDownloadSeason != null)
        menuItem(
          const Key('detail_menu_download_season'),
          'download_season',
          Icons.downloading_rounded,
          l10n.mediaActionDownloadSeason,
          enabled: !downloadingSeason,
        ),
      if (primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_cast'),
          'cast',
          Icons.cast_rounded,
          l10n.castActionLabel,
        ),
      if (canRevealFile && primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_reveal_file'),
          'reveal',
          Icons.folder_open_rounded,
          l10n.revealInFolder,
        ),
      if (onEnrichTap != null)
        menuItem(
          const Key('detail_menu_enrich'),
          'enrich',
          Icons.auto_awesome_rounded,
          l10n.mediaActionRefreshMetadata,
        ),
      if (onFixMatch != null)
        menuItem(
          const Key('detail_fix_match_btn'),
          'fix_match',
          Icons.auto_fix_high_rounded,
          l10n.mediaActionFixMatch,
        ),
      if (summary.id > 0 && onEditMetadata != null)
        menuItem(
          const Key('detail_edit_metadata_btn'),
          'edit_metadata',
          Icons.edit_note_rounded,
          l10n.mediaActionEditMetadata,
        ),
      if (onShowMediaInfo != null)
        menuItem(
          const Key('detail_media_info_btn'),
          'media_info',
          Icons.info_outline_rounded,
          l10n.mediaActionMediaInfo,
        ),
      if (summary.id > 0 && onWriteNfo != null)
        menuItem(
          const Key('detail_write_nfo_btn'),
          'write_nfo',
          Icons.description_outlined,
          l10n.mediaActionWriteNfo,
          enabled: !writingNfo,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('detail_primary_play_cta'),
              style: FilledButton.styleFrom(
                backgroundColor: FiraPalette.cinemaWhiteButton,
                foregroundColor: FiraPalette.cinemaWhiteInk,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.xl,
                  vertical: FiraSpacing.md,
                ),
              ),
              onPressed: resolvingPlayback ? null : onPlayPrimary,
              icon: resolvingPlayback
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: FiraPalette.cinemaWhiteInk,
                      ),
                    )
                  : Icon(
                      _opticalDiscBadgeLabel(detail) != null
                          ? Icons.album_rounded
                          : Icons.play_arrow_rounded,
                      size: 22,
                    ),
              label: Text(
                playLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (canResume && onStartOver != null)
              secondaryBtn(
                Icons.replay_rounded,
                FiraPalette.cinemaWhiteButton,
                l10n.mediaActionStartOver,
                onStartOver!,
                buttonKey: const Key('detail_start_over_btn'),
              ),
            secondaryBtn(
              isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              isFavorite ? colors.danger : FiraPalette.cinemaWhiteButton,
              isFavorite
                  ? l10n.mediaActionFavorited
                  : l10n.mediaActionFavorite,
              onToggleFavorite,
            ),
            secondaryBtn(
              isWatched
                  ? Icons.check_circle_rounded
                  : Icons.check_circle_outline_rounded,
              isWatched
                  ? FiraPalette.darkFlameGold
                  : FiraPalette.cinemaWhiteButton,
              isWatched
                  ? l10n.personWatchedBadge
                  : l10n.mediaActionMarkWatched,
              onToggleWatched,
            ),
            if (primaryPlayItem.id > 0)
              secondaryBtn(
                Icons.open_in_new_rounded,
                FiraPalette.cinemaWhiteButton,
                l10n.externalPlayerOpenWith,
                onOpenExternalPlayer,
              ),
            if (moreEntries.isNotEmpty)
              PopupMenuButton<String>(
                key: const Key('detail_more_actions_btn'),
                tooltip: l10n.mediaActionMore,
                onSelected: (value) {
                  switch (value) {
                    case 'collection':
                      onAddToCollection();
                    case 'offline':
                      onOfflineDownload();
                    case 'download_season':
                      onDownloadSeason?.call();
                    case 'cast':
                      onCast();
                    case 'reveal':
                      onRevealFile();
                    case 'enrich':
                      onEnrichTap?.call();
                    case 'fix_match':
                      onFixMatch?.call();
                    case 'edit_metadata':
                      onEditMetadata?.call();
                    case 'media_info':
                      onShowMediaInfo?.call();
                    case 'write_nfo':
                      onWriteNfo?.call();
                  }
                },
                itemBuilder: (_) => moreEntries,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm + 1,
                  ),
                  decoration: BoxDecoration(
                    color: colors.glassSurface,
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (writingNfo || downloadingSeason)
                        const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: FiraPalette.cinemaWhiteButton,
                          ),
                        )
                      else
                        const Icon(
                          Icons.more_horiz_rounded,
                          size: 20,
                          color: FiraPalette.cinemaWhiteButton,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        if ((versions.length > 1 && onPickVersion != null) ||
            (audioTracks.isNotEmpty && onSelectAudioIndex != null) ||
            (subTracks.isNotEmpty && onSelectSubtitleIndex != null)) ...[
          const SizedBox(height: FiraSpacing.sm + 2),
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs,
            children: [
              if (versions.length > 1 && onPickVersion != null)
                ActionChip(
                  key: const Key('preplay_version_chip'),
                  avatar: const Icon(Icons.layers_rounded, size: 15),
                  label: Text(
                    l10n.mediaDetailVersionChip(
                      versions[selectedVersionIndex.clamp(0, versions.length - 1)].versionLabel,
                    ),
                  ),
                  onPressed: onPickVersion,
                ),
              if (audioTracks.isNotEmpty && onSelectAudioIndex != null)
                ActionChip(
                  key: const Key('preplay_audio_chip'),
                  avatar: const Icon(Icons.audiotrack_rounded, size: 15),
                  label: Text(
                    l10n.mediaDetailAudioChip(
                      audioTracks[selectedAudioIndex.clamp(0, audioTracks.length - 1)].language?.toUpperCase() ?? audioTracks[selectedAudioIndex.clamp(0, audioTracks.length - 1)].codec.toUpperCase(),
                    ),
                  ),
                  onPressed: () => onSelectAudioIndex!(
                    (selectedAudioIndex + 1) % audioTracks.length,
                  ),
                ),
              if (subTracks.isNotEmpty && onSelectSubtitleIndex != null)
                ActionChip(
                  key: const Key('preplay_sub_chip'),
                  avatar: Icon(
                    selectedSubtitleIndex < 0
                        ? Icons.subtitles_off_rounded
                        : Icons.subtitles_rounded,
                    size: 15,
                  ),
                  label: Text(
                    l10n.mediaDetailSubChip(
                      selectedSubtitleIndex < 0
                          ? l10n.playerNoSubtitles
                          : (subTracks[selectedSubtitleIndex.clamp(0, subTracks.length - 1)].language?.toUpperCase() ?? subTracks[selectedSubtitleIndex.clamp(0, subTracks.length - 1)].codec.toUpperCase()),
                    ),
                  ),
                  onPressed: () {
                    final next = selectedSubtitleIndex < 0
                        ? 0
                        : (selectedSubtitleIndex + 1 < subTracks.length
                              ? selectedSubtitleIndex + 1
                              : -1);
                    onSelectSubtitleIndex!(next);
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HeroChoreographyItem extends StatelessWidget {
  const _HeroChoreographyItem({
    required this.duration,
    required this.disableAnimations,
    required this.child,
    this.slideOffset = const Offset(0, 0.04),
    this.startScale = 1.0,
  });

  final Duration duration;
  final bool disableAnimations;
  final Widget child;
  final Offset slideOffset;
  final double startScale;

  @override
  Widget build(BuildContext context) {
    if (disableAnimations || duration == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (_, t, inner) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(
            slideOffset.dx * 120 * (1 - t),
            slideOffset.dy * 120 * (1 - t),
          ),
          child: startScale == 1.0
              ? inner
              : Transform.scale(
                  scale: startScale + (1.0 - startScale) * t,
                  child: inner,
                ),
        ),
      ),
      child: child,
    );
  }
}

/// 详情页海报/剧照渲染（支持本地缓存文件、HTTP(S) 剧照链接及影院渐变降级）。
class MediaDetailArtwork extends StatelessWidget {
  const MediaDetailArtwork({
    super.key,
    required this.path,
    required this.seed,
    required this.isBackdrop,
    this.showFilmPlaceholderIcon = false,
  });

  final String? path;
  final String seed;
  final bool isBackdrop;
  final bool showFilmPlaceholderIcon;

  @override
  Widget build(BuildContext context) {
    final trimmed = path?.trim() ?? '';
    final targetWidth = isBackdrop ? 640 : 400;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        cacheWidth: targetWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    if (trimmed.isNotEmpty) {
      return Image.file(
        File(trimmed),
        fit: BoxFit.cover,
        cacheWidth: targetWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }
    return _fallback();
  }

  Widget _fallback() {
    final hueShift = (seed.hashCode.abs() % 40) - 20;
    final top = HSLColor.fromAHSL(1, (252 + hueShift) % 360, 0.36, isBackdrop ? 0.13 : 0.16).toColor();
    final bottom = HSLColor.fromAHSL(1, (18 + (hueShift ~/ 2)) % 360, 0.66, isBackdrop ? 0.20 : 0.24).toColor();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [top, bottom]),
      ),
      child: (isBackdrop && !showFilmPlaceholderIcon)
          ? const SizedBox.expand()
          : Center(child: Icon(Icons.local_fire_department_rounded, size: 36, color: Colors.white.withValues(alpha: 0.55))),
    );
  }
}

String formatMediaChannels(int ch) =>
    switch (ch) { 1 => '1.0', 2 => '2.0', 6 => '5.1', 8 => '7.1', _ => '${ch}ch' };

String formatMediaFileSize(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(0)} MB';
  if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
  return '$bytes B';
}

String formatMediaRuntime(
  int durationMs, {
  AppLocalizations? l10n,
  bool zh = false,
}) {
  final mins = (durationMs / 60000).round();
  if (mins <= 0) return l10n?.mediaRuntimeLessThanMin ?? (zh ? '< 1 分钟' : '< 1m');
  final h = mins ~/ 60;
  final m = mins % 60;
  if (h > 0 && m > 0) {
    return l10n?.mediaRuntimeHoursMins(h, m) ?? (zh ? '$h 小时 $m 分钟' : '${h}h ${m}m');
  }
  return h > 0
      ? (l10n?.mediaRuntimeHours(h) ?? (zh ? '$h 小时' : '${h}h'))
      : (l10n?.mediaRuntimeMins(m) ?? (zh ? '$m 分钟' : '${m}m'));
}

String formatMediaTimestamp(Duration d) {
  final sec = d.inSeconds.clamp(0, 86400 * 10);
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  final ms = '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return h > 0 ? '$h:$ms' : ms;
}

/// Tech badge descriptor extracted from audio & subtitle streams.
@immutable
class MediaStreamBadgeSpec {
  const MediaStreamBadgeSpec(this.label, this.tone);

  final String label;
  final TechBadgeTone tone;
}

/// Extracts concise Infuse-style audio (`ATMOS`, `TRUEHD`, `DTS-HD`, `EAC3`, `5.1`/`7.1`)
/// and subtitle (`ASS`, `PGS`) tech badges from [streams].
List<MediaStreamBadgeSpec> extractAudioSubtitleBadges(
  List<FiraMediaStream> streams,
) {
  final badges = <MediaStreamBadgeSpec>[];
  final seen = <String>{};
  void add(String label, TechBadgeTone tone) {
    if (seen.add(label)) {
      badges.add(MediaStreamBadgeSpec(label, tone));
    }
  }

  final audios = streams.where((s) => s.kind.toLowerCase() == 'audio');
  var hasAtmos = false;
  String? bestAudioCodec;
  var bestAudioRank = -1;
  var maxChannels = 0;

  for (final a in audios) {
    final codec = a.codec.trim().toLowerCase();
    final title = (a.title ?? '').trim().toLowerCase();
    final combined = '$codec $title';
    if (combined.contains('atmos') ||
        combined.contains('joc') ||
        combined.contains('ec-3+joc')) {
      hasAtmos = true;
    }
    if ((a.channels ?? 0) > maxChannels) {
      maxChannels = a.channels!;
    }
    final (label, rank) = switch (combined) {
      final c when c.contains('truehd') || c.contains('mlp') => ('TRUEHD', 6),
      final c when c.contains('dts:x') || c.contains('dtsx') => ('DTS:X', 6),
      final c
          when c.contains('dts-hd') ||
              c.contains('dts_hd') ||
              c.contains('dtshd') ||
              c.contains('dts-ma') ||
              c.contains('dts hd') =>
        ('DTS-HD', 5),
      final c when c.contains('eac3') || c.contains('ec-3') || c.contains('ec3') =>
        ('EAC3', 4),
      final c when c.contains('dts') => ('DTS', 3),
      final c when c.contains('flac') => ('FLAC', 3),
      final c when c.contains('ac3') || c.contains('ac-3') => ('AC3', 2),
      final c when c.contains('opus') => ('OPUS', 1),
      final c when c.contains('aac') => ('AAC', 1),
      _ => (null, -1),
    };
    if (label != null && rank > bestAudioRank) {
      bestAudioRank = rank;
      bestAudioCodec = label;
    }
  }

  if (hasAtmos) add('ATMOS', TechBadgeTone.gold);
  if (bestAudioCodec != null) add(bestAudioCodec, TechBadgeTone.flame);
  if (maxChannels >= 8) {
    add('7.1', TechBadgeTone.neutral);
  } else if (maxChannels >= 6) {
    add('5.1', TechBadgeTone.neutral);
  }

  final subs = streams.where((s) => s.kind.toLowerCase() == 'subtitle');
  var subBadgesAdded = 0;
  for (final s in subs) {
    if (subBadgesAdded >= 2) break;
    final codec = s.codec.trim().toLowerCase();
    final label = switch (codec) {
      final c when c == 'ass' || c == 'ssa' || c.contains('ass') => 'ASS',
      final c when c.contains('pgs') || c.contains('hdmv_pgs') => 'PGS',
      _ => null,
    };
    if (label != null && !seen.contains(label)) {
      add(label, TechBadgeTone.neutral);
      subBadgesAdded++;
    }
  }
  return badges;
}
