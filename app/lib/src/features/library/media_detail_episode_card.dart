// 影视详情页 16:9 分集剧照卡片（悬停/聚焦微浮 + 按压回弹 + 平滑进度条）。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'media_detail_hero.dart';

/// 16:9 分集剧照卡片（优先显示分集剧照，缺失时降级至剧集横幅或影院渐变占位，含平滑进度条、时长与两行剧情）。
class MediaDetailEpisodeCard extends StatefulWidget {
  const MediaDetailEpisodeCard({
    super.key,
    required this.episode,
    required this.fallbackIndex,
    required this.zh,
    required this.onTap,
    this.onToggleWatched,
    this.onSecondaryTapUp,
    this.onLongPress,
    this.seriesBackdropPath,
    this.maxTitleLines = 2,
  });

  final FiraMediaItem episode;
  final int fallbackIndex;
  final bool zh;
  final VoidCallback onTap;
  final VoidCallback? onToggleWatched;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;
  final String? seriesBackdropPath;
  final int maxTitleLines;

  @override
  State<MediaDetailEpisodeCard> createState() => _MediaDetailEpisodeCardState();
}

class _MediaDetailEpisodeCardState extends State<MediaDetailEpisodeCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  String _pickLocale(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) {
    final lang = locale.languageCode.toLowerCase();
    if (lang == 'ja') return ja;
    if (lang == 'zh') {
      final isHant =
          locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK';
      return isHant ? zhHant : zhHans;
    }
    return widget.zh ? zhHans : en;
  }

  @override
  Widget build(BuildContext context) {
    final episode = widget.episode;
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animDuration = disableAnimations ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = (!isMobile && _hovered) || _focused;
    final epNo = episode.episodeNo ?? widget.fallbackIndex;
    final epBadge = episode.seasonNo != null && episode.seasonNo! > 0
        ? 'S${episode.seasonNo.toString().padLeft(2, '0')} · E${epNo.toString().padLeft(2, '0')}'
        : 'E${epNo.toString().padLeft(2, '0')}';
    final stillPath = episode.backdropPath ?? episode.posterPath;
    final resolvedArtwork = (stillPath != null && stillPath.trim().isNotEmpty)
        ? stillPath
        : widget.seriesBackdropPath;
    final hasDedicatedStill = stillPath != null && stillPath.trim().isNotEmpty;
    final progress = episode.progressFraction.clamp(0.0, 1.0);
    final targetScale = _pressed
        ? 0.985
        : (highlighted ? 1.015 : 1.0);

    final card = AnimatedScale(
      scale: disableAnimations ? 1.0 : targetScale,
      duration: animDuration,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: animDuration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.stillCard),
          border: Border.all(
            color: _focused
                ? colors.accent
                : highlighted
                ? colors.accent.withValues(alpha: 0.5)
                : colors.hairlineBorder,
            width: _focused ? 1.6 : (highlighted ? 1.1 : 0.75),
          ),
          boxShadow: highlighted
              ? [
                  BoxShadow(
                    color: colors.accent.withValues(
                      alpha: _focused ? 0.24 : 0.12,
                    ),
                    blurRadius: 16,
                  ),
                ]
              : const [],
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapUp: widget.onSecondaryTapUp != null
              ? (details) => widget.onSecondaryTapUp!(details.globalPosition)
              : null,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(FiraRadius.stillCard),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onFocusChange: (hasFocus) {
                if (_focused != hasFocus) setState(() => _focused = hasFocus);
                if (hasFocus) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    if (Scrollable.maybeOf(context) == null) return;
                    Scrollable.ensureVisible(
                      context,
                      alignment: 0.5,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : FiraDurations.normal,
                      curve: Curves.easeOutCubic,
                    );
                  });
                }
              },
              onHighlightChanged: _setPressed,
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              borderRadius: BorderRadius.circular(FiraRadius.stillCard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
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
                              FiraPalette.oledBackground.withValues(
                                alpha: 0.16,
                              ),
                              FiraPalette.oledBackground.withValues(
                                alpha: 0.64,
                              ),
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
                              borderRadius: BorderRadius.circular(
                                FiraRadius.xs,
                              ),
                            ),
                            child: Text(
                              formatMediaRuntime(
                                episode.durationMs,
                                zh: widget.zh,
                              ),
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
                            key: Key('episode_watched_badge_${episode.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.xs + 3,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: FiraPalette.darkBackground.withValues(
                                alpha: 0.84,
                              ),
                              borderRadius: BorderRadius.circular(
                                FiraRadius.pill,
                              ),
                              border: Border.all(
                                color: FiraPalette.darkFlameGold.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.check_circle_rounded,
                                  size: 14,
                                  color: FiraPalette.darkFlameGold,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  _pickLocale(
                                    locale,
                                    en: 'Watched',
                                    zhHans: '已看',
                                    zhHant: '已看',
                                    ja: '視聴済み',
                                  ),
                                  style: const TextStyle(
                                    color: FiraPalette.cinemaWhiteButton,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (progress > 0 &&
                          !episode.isWatched &&
                          episode.durationMs > episode.positionMs)
                        Positioned(
                          left: FiraSpacing.sm,
                          bottom: FiraSpacing.sm + 2,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.xs + 2,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: FiraPalette.oledBackground.withValues(
                                alpha: 0.80,
                              ),
                              borderRadius: BorderRadius.circular(FiraRadius.xs),
                            ),
                            child: Text(
                              _pickLocale(
                                locale,
                                en: '${formatMediaRuntime(episode.durationMs - episode.positionMs, zh: false)} left',
                                zhHans: '剩余 ${formatMediaRuntime(episode.durationMs - episode.positionMs, zh: true)}',
                                zhHant: '剩餘 ${formatMediaRuntime(episode.durationMs - episode.positionMs, zh: true)}',
                                ja: '残り ${formatMediaRuntime(episode.durationMs - episode.positionMs, zh: false)}',
                              ),
                              style: const TextStyle(
                                color: FiraPalette.cinemaWhiteButton,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      Center(
                        child: AnimatedOpacity(
                          opacity: isMobile
                              ? 0.92
                              : (highlighted ? 1.0 : 0.72),
                          duration: animDuration,
                          curve: Curves.easeOutCubic,
                          child: AnimatedScale(
                            scale: disableAnimations
                                ? 1.0
                                : (_pressed
                                      ? 0.90
                                      : (highlighted ? 1.14 : 0.96)),
                            duration: animDuration,
                            curve: Curves.easeOutCubic,
                            child: AnimatedContainer(
                              key: Key('episode_play_badge_${episode.id}'),
                              duration: animDuration,
                              curve: Curves.easeOutCubic,
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: highlighted
                                    ? FiraPalette.cinemaWhiteButton
                                    : FiraPalette.oledBackground.withValues(
                                        alpha: 0.62,
                                      ),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(
                                    alpha: highlighted ? 0.9 : 0.28,
                                  ),
                                  width: 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: FiraPalette.oledBackground
                                        .withValues(
                                          alpha: highlighted ? 0.52 : 0.30,
                                        ),
                                    blurRadius: highlighted ? 14 : 8,
                                  ),
                                ],
                              ),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                color: highlighted
                                    ? FiraPalette.cinemaWhiteInk
                                    : FiraPalette.cinemaWhiteButton,
                                size: 25,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (progress > 0 && !episode.isWatched)
                        Positioned(
                          key: Key('episode_progress_bar_${episode.id}'),
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: progress),
                            duration: animDuration,
                            curve: Curves.easeOutCubic,
                            builder: (_, animatedValue, _) =>
                                LinearProgressIndicator(
                                  value: animatedValue,
                                  minHeight: 4.0,
                                  backgroundColor: FiraPalette.oledBackground
                                      .withValues(alpha: 0.55),
                                  valueColor: AlwaysStoppedAnimation(
                                    colors.accent,
                                  ),
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: widget.maxTitleLines == 1
                            ? CrossAxisAlignment.center
                            : CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              episode.title,
                              maxLines: widget.maxTitleLines,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (episode.durationMs > 0) ...[
                            const SizedBox(width: FiraSpacing.sm),
                            Text(
                              formatMediaRuntime(
                                episode.durationMs,
                                zh: widget.zh,
                              ),
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                          if (widget.onToggleWatched != null) ...[
                            const SizedBox(width: FiraSpacing.xs),
                            IconButton(
                              key: Key('episode_toggle_watched_${episode.id}'),
                              tooltip: episode.isWatched
                                  ? _pickLocale(
                                      locale,
                                      en: 'Mark Unwatched',
                                      zhHans: '标记为未看',
                                      zhHant: '標記為未看',
                                      ja: '未視聴にする',
                                    )
                                  : _pickLocale(
                                      locale,
                                      en: 'Mark Watched',
                                      zhHans: '标记为已看',
                                      zhHant: '標記為已看',
                                      ja: '視聴済みにする',
                                    ),
                              constraints: BoxConstraints(
                                minWidth: isMobile
                                    ? FiraSizes.touchTargetMin
                                    : 36,
                                minHeight: isMobile
                                    ? FiraSizes.touchTargetMin
                                    : 36,
                              ),
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.standard,
                              style: IconButton.styleFrom(
                                tapTargetSize: isMobile
                                    ? MaterialTapTargetSize.padded
                                    : MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: widget.onToggleWatched,
                              icon: Icon(
                                episode.isWatched
                                    ? Icons.check_circle_rounded
                                    : Icons.check_circle_outline_rounded,
                                size: 19,
                                color: episode.isWatched
                                    ? colors.flameGold
                                    : colors.onSurfaceVariant,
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
                              TechBadge(
                                label: episode.videoCodec!.toUpperCase(),
                              ),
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
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? card
          : MouseRegion(
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              cursor: SystemMouseCursors.click,
              child: card,
            ),
    );
  }
}
