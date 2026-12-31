// 影视详情页 Hero 头图、技术规格徽章、操作栏与分集剧照卡片。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'media_detail_rich_meta.dart';
import 'media_detail_season_header.dart';
import 'media_detail_split_layout.dart';

export 'media_detail_episode_card.dart';

/// 详情页顶部沉浸式 Hero 横幅与操作栏（用于紧凑手机与非铰链中屏纵向影院流）。
class MediaDetailHeroBanner extends StatelessWidget {
  const MediaDetailHeroBanner({
    super.key,
    required this.config,
    required this.gutter,
  });

  final MediaDetailHeroConfig config;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final detail = config.detail;
    final summary = detail.summary;
    final wide = context.widthClass >= WindowWidthClass.medium;
    final topPad = MediaQuery.paddingOf(context).top;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final entranceDuration = disableAnimations
        ? Duration.zero
        : FiraDurations.normal;
    final backdropKey =
        summary.backdropPath ?? summary.posterPath ?? summary.title;

    final headerMeta = MediaDetailHeaderMeta(
      detail: detail,
      isSeries: config.isSeries,
      extraMetadata: config.extraMetadata,
    );
    final techBadges = MediaDetailTechBadges(
      detail: detail,
      versions: config.versions,
    );
    final hasResumeProgress =
        config.primaryPlayItem.positionMs > 0 &&
        !config.primaryPlayItem.isWatched &&
        config.primaryPlayItem.durationMs > 0;
    final resumeProgress = hasResumeProgress
        ? MediaDetailResumeProgressStrip(
            item: config.primaryPlayItem,
            isSeries: config.isSeries,
            summaryId: summary.id,
          )
        : null;
    final actionBar = MediaDetailActionBar(config: config);

    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedSwitcher(
                  duration: disableAnimations
                      ? Duration.zero
                      : FiraDurations.slow,
                  switchInCurve: FiraSprings.fastEffectsCurve,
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
                      colors: isDark
                          ? [
                              scaffoldBg.withValues(alpha: 0.56),
                              scaffoldBg.withValues(alpha: 0.72),
                              scaffoldBg.withValues(alpha: 0.93),
                              scaffoldBg,
                            ]
                          : [
                              scaffoldBg.withValues(alpha: 0.46),
                              scaffoldBg.withValues(alpha: 0.78),
                              scaffoldBg.withValues(alpha: 0.95),
                              scaffoldBg,
                            ],
                    ),
                  ),
                ),
              ],
            ),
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
                  MediaDetailCircleGlassButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: l10n.playerBack,
                    onPressed: config.onBack,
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
                      child: MediaDetailPosterBox(
                        item: summary,
                        width: 172,
                        height: 258,
                        heroTag: config.heroTag,
                      ),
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
                            if (resumeProgress != null) ...[
                              const SizedBox(height: FiraSpacing.md),
                              resumeProgress,
                            ],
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
                      child: MediaDetailPosterBox(
                        item: summary,
                        width: 108,
                        height: 162,
                        heroTag: config.heroTag,
                      ),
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
                if (resumeProgress != null) ...[
                  const SizedBox(height: FiraSpacing.md),
                  resumeProgress,
                ],
                const SizedBox(height: FiraSpacing.lg),
                actionBar,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 详情页顶部悬浮 Liquid Glass 圆形返回/收藏按钮。
class MediaDetailCircleGlassButton extends StatelessWidget {
  const MediaDetailCircleGlassButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    return FiraGlassSurface(
      tier: FiraGlassTier.pill,
      enableDesktopBlur: true,
      tintColor: isDark ? FiraPalette.darkBackground : colors.surfaceElevated,
      opacity: isDark ? 0.62 : 0.88,
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, color: color ?? colors.onSurface),
      ),
    );
  }
}

/// 2:3 电影海报精装相框（带共享元素 Hero 支持）。
class MediaDetailPosterBox extends StatelessWidget {
  const MediaDetailPosterBox({
    super.key,
    required this.item,
    required this.width,
    required this.height,
    this.heroTag,
  });

  final FiraMediaItem item;
  final double width;
  final double height;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    Widget poster = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.16)
              : colors.hairlineBorder,
          width: 0.85,
        ),
        boxShadow: [
          BoxShadow(
            color: (isDark ? FiraPalette.oledBackground : colors.glassShadow)
                .withValues(alpha: isDark ? 0.56 : 0.24),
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
}

/// 详情页标题、原名、评分、年份、时长与集数元信息块。
class MediaDetailHeaderMeta extends StatelessWidget {
  const MediaDetailHeaderMeta({
    super.key,
    required this.detail,
    required this.isSeries,
    this.compactTitle = false,
    this.extraMetadata = FiraMediaExtraMetadata.empty,
  });

  final FiraMediaDetail detail;
  final bool isSeries;
  final bool compactTitle;
  final FiraMediaExtraMetadata extraMetadata;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final summary = detail.summary;
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryInk = colors.onSurface;
    final secondaryInk = isDark ? Colors.white70 : colors.onSurfaceVariant;
    final metaStyle = TextStyle(
      color: secondaryInk,
      fontSize: 13,
      fontWeight: FontWeight.w500,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MediaDetailClearlogoOrTitle(
          title: summary.title,
          clearlogoPath: extraMetadata.localClearlogo,
          compactTitle: compactTitle,
          titleStyle:
              (compactTitle ? textTheme.titleLarge : textTheme.headlineMedium)
                  ?.copyWith(
                    color: primaryInk,
                    fontWeight: FontWeight.w800,
                    height: 1.16,
                  ),
        ),
        if (summary.originalTitle != null &&
            summary.originalTitle!.trim().isNotEmpty &&
            summary.originalTitle != summary.title) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            summary.originalTitle!,
            maxLines: compactTitle ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(color: secondaryInk),
          ),
        ],
        SizedBox(height: compactTitle ? FiraSpacing.sm : FiraSpacing.md),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (summary.rating != null && summary.rating! > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.star_rounded,
                    size: 15,
                    color: colors.flameGold,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    summary.rating!.toStringAsFixed(1),
                    style: TextStyle(
                      color: primaryInk,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            if (summary.year != null) Text('${summary.year}', style: metaStyle),
            if ((extraMetadata.contentRating ?? extraMetadata.mpaa)
                    ?.trim()
                    .isNotEmpty ??
                false)
              MediaDetailContentRatingPill(
                rating: (extraMetadata.contentRating ?? extraMetadata.mpaa)!,
              ),
            if (summary.durationMs > 0)
              Text(
                formatMediaRuntime(summary.durationMs, l10n: l10n),
                style: metaStyle,
              ),
            if (isSeries && detail.episodes.isNotEmpty)
              Text(
                l10n.mediaDetailEpisodesCount(detail.episodes.length),
                style: metaStyle,
              ),
            if (detail.container.trim().isNotEmpty &&
                opticalDiscBadgeLabel(detail, const []) == null)
              Text(detail.container.trim().toUpperCase(), style: metaStyle),
            if (detail.fileSize > 0)
              Text(formatMediaFileSize(detail.fileSize), style: metaStyle),
            if (extraMetadata.lockData) const MediaDetailMetadataLockedBadge(),
          ],
        ),
      ],
    );
  }
}

String? opticalDiscBadgeLabel(
  FiraMediaDetail detail,
  List<FiraMediaVersion> versions,
) {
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
    if (vc == 'dvd' ||
        vp.contains('/video_ts/') ||
        vp.contains(r'\video_ts\')) {
      return 'DVD-VIDEO';
    }
  }
  return null;
}

/// 详情页视频/HDR/音频/字幕/光盘技术规格徽章组（严格遵循设计规范，最多 5 个精选徽章）。
class MediaDetailTechBadges extends StatelessWidget {
  const MediaDetailTechBadges({
    super.key,
    required this.detail,
    this.versions = const [],
  });

  static const int maxCuratedBadges = 5;

  final FiraMediaDetail detail;
  final List<FiraMediaVersion> versions;

  /// Returns up to [maxCuratedBadges] (5) prioritized technical badge labels.
  static List<String> curateBadgeLabels(
    FiraMediaDetail detail, [
    List<FiraMediaVersion> versions = const [],
  ]) {
    final s = detail.summary;
    final opticalLabel = opticalDiscBadgeLabel(detail, versions);
    final extraBadges = extractAudioSubtitleBadges(detail.streams);
    final labels = <String>[];
    final seen = <String>{};
    void add(String? raw) {
      if (raw == null || labels.length >= maxCuratedBadges) return;
      final clean = raw.trim();
      if (clean.isEmpty || !seen.add(clean.toUpperCase())) return;
      labels.add(clean);
    }

    add(opticalLabel);
    add(s.resolutionBadge);
    add(s.hdrBadge);
    add(s.videoCodec?.toUpperCase());
    for (final b in extraBadges) {
      add(b.label);
    }
    return labels;
  }

  @override
  Widget build(BuildContext context) {
    final labels = curateBadgeLabels(detail, versions);
    if (labels.isEmpty) return const SizedBox.shrink();
    return Wrap(
      key: const Key('detail_tech_badges'),
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs + 2,
      children: [for (final label in labels) FiraMetaTag(label: label)],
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
  if (mins <= 0) {
    if (l10n != null) return l10n.mediaRuntimeLessThanMin;
    if (zh) return '< 1 分钟';
    return '< 1m';
  }
  final h = mins ~/ 60;
  final m = mins % 60;
  if (h > 0 && m > 0) {
    if (l10n != null) return l10n.mediaRuntimeHoursMins(h, m);
    if (zh) return '$h 小时 $m 分钟';
    return '${h}h ${m}m';
  }
  if (h > 0) {
    if (l10n != null) return l10n.mediaRuntimeHours(h);
    if (zh) return '$h 小时';
    return '${h}h';
  }
  if (l10n != null) return l10n.mediaRuntimeMins(m);
  if (zh) return '$m 分钟';
  return '${m}m';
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
