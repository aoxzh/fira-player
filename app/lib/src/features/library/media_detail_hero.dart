// 影视详情页 Hero 头图、技术规格徽章、操作栏与分集剧照卡片。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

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
    required this.onAddToCollection,
    required this.onOfflineDownload,
    required this.onCast,
    required this.onOpenExternalPlayer,
    required this.onRevealFile,
    this.onEnrichTap,
    this.onWriteNfo,
    this.writingNfo = false,
    this.selectedAudioIndex = 0,
    this.selectedSubtitleIndex = 0,
    this.onSelectAudioIndex,
    this.onSelectSubtitleIndex,
    this.versions = const [],
    this.selectedVersionIndex = 0,
    this.onPickVersion,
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
  final VoidCallback onAddToCollection;
  final VoidCallback onOfflineDownload;
  final VoidCallback onCast;
  final VoidCallback onOpenExternalPlayer;
  final VoidCallback onRevealFile;
  final VoidCallback? onEnrichTap;
  final VoidCallback? onWriteNfo;
  final bool writingNfo;
  final int selectedAudioIndex;
  final int selectedSubtitleIndex;
  final ValueChanged<int>? onSelectAudioIndex;
  final ValueChanged<int>? onSelectSubtitleIndex;
  final List<FiraMediaVersion> versions;
  final int selectedVersionIndex;
  final VoidCallback? onPickVersion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final summary = detail.summary;
    final wide = context.widthClass >= WindowWidthClass.medium;
    final topPad = MediaQuery.paddingOf(context).top;

    final headerMeta = _buildHeaderMeta(context, detail, isSeries, zh);
    final techBadges = _buildTechBadges(detail);
    final actionBar = _buildActionBar(l10n, colors, zh);

    return Stack(
      children: [
        Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: [
              MediaDetailArtwork(
                path: summary.backdropPath ?? summary.posterPath,
                seed: summary.title,
                isBackdrop: true,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.42, 0.82, 1.0],
                    colors: [
                      FiraPalette.darkBackground.withValues(alpha: 0.6),
                      FiraPalette.darkBackground.withValues(alpha: 0.72),
                      FiraPalette.darkBackground.withValues(alpha: 0.92),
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
                    zh
                        ? (isFavorite ? '取消收藏' : '收藏')
                        : (isFavorite ? 'Unfavorite' : 'Favorite'),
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
                    _posterBox(summary, 172, 258),
                    const SizedBox(width: FiraSpacing.xl),
                    Expanded(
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
                  ],
                )
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _posterBox(summary, 108, 162),
                    const SizedBox(width: FiraSpacing.lg),
                    Expanded(child: headerMeta),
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

  Widget _posterBox(FiraMediaItem item, double width, double height) =>
      Container(
        width: width, height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
          boxShadow: [BoxShadow(color: FiraPalette.oledBackground.withValues(alpha: 0.54), blurRadius: 20, offset: const Offset(0, 10))],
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

  Widget _buildHeaderMeta(
    BuildContext context,
    FiraMediaDetail detail,
    bool isSeries,
    bool zh,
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
            if (summary.durationMs > 0) Text(formatMediaRuntime(summary.durationMs, zh: zh), style: metaStyle),
            if (isSeries && detail.episodes.isNotEmpty)
              Text(zh ? '共 ${detail.episodes.length} 集' : '${detail.episodes.length} Episodes', style: metaStyle),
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
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs + 2,
      children: [
        if (opticalLabel != null)
          TechBadge(label: opticalLabel, tone: TechBadgeTone.cyan),
        if (s.resolutionBadge?.isNotEmpty == true) TechBadge(label: s.resolutionBadge!, tone: TechBadgeTone.cyan),
        if (s.hdrBadge?.isNotEmpty == true) TechBadge(label: s.hdrBadge!, tone: TechBadgeTone.gold),
        if (s.videoCodec?.isNotEmpty == true) TechBadge(label: s.videoCodec!.toUpperCase()),
        if (container.isNotEmpty && opticalLabel == null) TechBadge(label: container),
        if (detail.fileSize > 0) TechBadge(label: formatMediaFileSize(detail.fileSize)),
      ],
    );
  }

  Widget _buildActionBar(
    AppLocalizations l10n,
    FiraColors colors,
    bool zh,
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
      VoidCallback onPressed,
    ) => OutlinedButton.icon(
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
            secondaryBtn(
              isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              isFavorite ? colors.danger : FiraPalette.cinemaWhiteButton,
              zh
                  ? (isFavorite ? '已收藏' : '收藏')
                  : (isFavorite ? 'Favorited' : 'Favorite'),
              onToggleFavorite,
            ),
            secondaryBtn(
              isWatched
                  ? Icons.check_circle_rounded
                  : Icons.check_circle_outline_rounded,
              isWatched
                  ? FiraPalette.darkFlameGold
                  : FiraPalette.cinemaWhiteButton,
              zh
                  ? (isWatched ? '已观看' : '标记已看')
                  : (isWatched ? 'Watched' : 'Mark Watched'),
              onToggleWatched,
            ),
            if (summary.id > 0)
              secondaryBtn(
                Icons.playlist_add_rounded,
                FiraPalette.cinemaWhiteButton,
                l10n.collectionsAddToList,
                onAddToCollection,
              ),
            if (primaryPlayItem.id > 0)
              secondaryBtn(
                Icons.download_for_offline_outlined,
                FiraPalette.cinemaWhiteButton,
                l10n.offlineDownload,
                onOfflineDownload,
              ),
            if (primaryPlayItem.id > 0)
              secondaryBtn(
                Icons.cast_rounded,
                FiraPalette.cinemaWhiteButton,
                l10n.castActionLabel,
                onCast,
              ),
            if (primaryPlayItem.id > 0)
              secondaryBtn(
                Icons.open_in_new_rounded,
                FiraPalette.cinemaWhiteButton,
                l10n.externalPlayerOpenWith,
                onOpenExternalPlayer,
              ),
            if (canRevealFile && primaryPlayItem.id > 0)
              secondaryBtn(
                Icons.folder_open_rounded,
                FiraPalette.cinemaWhiteButton,
                l10n.revealInFolder,
                onRevealFile,
              ),
            if (onEnrichTap != null)
              secondaryBtn(
                Icons.auto_awesome_rounded,
                FiraPalette.cinemaWhiteButton,
                zh ? '重新刮削' : 'Enrich',
                onEnrichTap!,
              ),
            if (summary.id > 0 && onWriteNfo != null)
              OutlinedButton.icon(
                key: const Key('detail_write_nfo_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: FiraPalette.cinemaWhiteButton,
                  backgroundColor: colors.glassSurface,
                  side: BorderSide(color: colors.hairlineBorder),
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md + 2,
                    vertical: FiraSpacing.sm,
                  ),
                ),
                onPressed: writingNfo ? null : onWriteNfo,
                icon: writingNfo
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(
                        Icons.description_outlined,
                        size: 17,
                        color: FiraPalette.cinemaWhiteButton,
                      ),
                label: Text(zh ? '写回 NFO' : 'Write NFO'),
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
                    '${zh ? '版本' : 'Version'}: ${versions[selectedVersionIndex.clamp(0, versions.length - 1)].versionLabel}',
                  ),
                  onPressed: onPickVersion,
                ),
              if (audioTracks.isNotEmpty && onSelectAudioIndex != null)
                ActionChip(
                  key: const Key('preplay_audio_chip'),
                  avatar: const Icon(Icons.audiotrack_rounded, size: 15),
                  label: Text(
                    '${zh ? '音轨' : 'Audio'}: ${audioTracks[selectedAudioIndex.clamp(0, audioTracks.length - 1)].language?.toUpperCase() ?? audioTracks[selectedAudioIndex.clamp(0, audioTracks.length - 1)].codec.toUpperCase()}',
                  ),
                  onPressed: () => onSelectAudioIndex!(
                    (selectedAudioIndex + 1) % audioTracks.length,
                  ),
                ),
              if (subTracks.isNotEmpty && onSelectSubtitleIndex != null)
                ActionChip(
                  key: const Key('preplay_sub_chip'),
                  avatar: const Icon(Icons.subtitles_rounded, size: 15),
                  label: Text(
                    '${zh ? '字幕' : 'Sub'}: ${subTracks[selectedSubtitleIndex.clamp(0, subTracks.length - 1)].language?.toUpperCase() ?? subTracks[selectedSubtitleIndex.clamp(0, subTracks.length - 1)].codec.toUpperCase()}',
                  ),
                  onPressed: () => onSelectSubtitleIndex!(
                    (selectedSubtitleIndex + 1) % subTracks.length,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 16:9 分集剧照卡片（优先显示分集剧照，缺失时降级至剧集横幅或影院渐变占位，含进度条、时长与两行剧情）。
class MediaDetailEpisodeCard extends StatelessWidget {
  const MediaDetailEpisodeCard({
    super.key,
    required this.episode,
    required this.fallbackIndex,
    required this.zh,
    required this.onTap,
    this.seriesBackdropPath,
  });

  final FiraMediaItem episode;
  final int fallbackIndex;
  final bool zh;
  final VoidCallback onTap;
  final String? seriesBackdropPath;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final epNo = episode.episodeNo ?? fallbackIndex;
    final epBadge = episode.seasonNo != null && episode.seasonNo! > 0
        ? 'S${episode.seasonNo.toString().padLeft(2, '0')} · E${epNo.toString().padLeft(2, '0')}'
        : 'E${epNo.toString().padLeft(2, '0')}';
    final stillPath = episode.backdropPath ?? episode.posterPath;
    final resolvedArtwork = (stillPath != null && stillPath.trim().isNotEmpty)
        ? stillPath
        : seriesBackdropPath;
    final hasDedicatedStill = stillPath != null && stillPath.trim().isNotEmpty;

    return RepaintBoundary(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FiraRadius.stillCard),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(FiraRadius.stillCard),
            border: Border.all(color: colors.hairlineBorder, width: 0.75),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(FiraRadius.stillCard),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MediaDetailArtwork(
                        key: ValueKey('episode_still_${episode.id}'),
                        path: resolvedArtwork,
                        seed: '${episode.title}_$epBadge',
                        isBackdrop: true,
                        showFilmPlaceholderIcon: !hasDedicatedStill,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              FiraPalette.oledBackground.withValues(alpha: 0.18),
                              FiraPalette.oledBackground.withValues(alpha: 0.62),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: FiraSpacing.sm,
                        left: FiraSpacing.sm,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.sm,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: FiraPalette.darkBackground.withValues(
                              alpha: 0.84,
                            ),
                            borderRadius: BorderRadius.circular(FiraRadius.xs),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Text(
                            epBadge,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                      if (episode.durationMs > 0)
                        Positioned(
                          right: FiraSpacing.sm,
                          bottom: FiraSpacing.sm,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.xs + 2,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: FiraPalette.oledBackground.withValues(
                                alpha: 0.8,
                              ),
                              borderRadius: BorderRadius.circular(FiraRadius.xs),
                            ),
                            child: Text(
                              formatMediaRuntime(episode.durationMs, zh: zh),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    if (episode.isWatched)
                      Positioned(
                        top: FiraSpacing.sm,
                        right: FiraSpacing.sm,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: FiraPalette.darkBackground.withValues(
                              alpha: 0.8,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: FiraPalette.darkFlameGold,
                          ),
                        ),
                      ),
                    Center(
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.accent.withValues(alpha: 0.88),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                    ),
                    if (episode.progressFraction > 0 && !episode.isWatched)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: episode.progressFraction,
                          minHeight: 3.5,
                          backgroundColor: Colors.white24,
                          valueColor: AlwaysStoppedAnimation(colors.accent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          episode.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (episode.durationMs > 0) ...[
                        const SizedBox(width: FiraSpacing.sm),
                        Text(
                          formatMediaRuntime(episode.durationMs, zh: zh),
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (episode.overview != null &&
                      episode.overview!.trim().isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.xs + 2),
                    Text(
                      episode.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ],
                  if (episode.resolutionBadge != null ||
                      episode.hdrBadge != null ||
                      episode.videoCodec != null) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        if (episode.resolutionBadge != null)
                          TechBadge(
                            label: episode.resolutionBadge!,
                            tone: TechBadgeTone.cyan,
                          ),
                        if (episode.hdrBadge != null)
                          TechBadge(
                            label: episode.hdrBadge!,
                            tone: TechBadgeTone.gold,
                          ),
                        if (episode.videoCodec != null &&
                            episode.videoCodec!.isNotEmpty)
                          TechBadge(label: episode.videoCodec!.toUpperCase()),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      ),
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

String formatMediaRuntime(int durationMs, {required bool zh}) {
  final mins = (durationMs / 60000).round();
  if (mins <= 0) return zh ? '< 1 分钟' : '< 1m';
  final h = mins ~/ 60;
  final m = mins % 60;
  if (h > 0 && m > 0) return zh ? '$h 小时 $m 分钟' : '${h}h ${m}m';
  return h > 0 ? (zh ? '$h 小时' : '${h}h') : (zh ? '$m 分钟' : '${m}m');
}

String formatMediaTimestamp(Duration d) {
  final sec = d.inSeconds.clamp(0, 86400 * 10);
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  final ms = '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return h > 0 ? '$h:$ms' : ms;
}
