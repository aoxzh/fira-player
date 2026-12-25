// 2026 影院无边框全幅 Hero 舞台（Apple TV+ / Infuse 8 视觉：58vh 全宽无缝暗角融入黑曜石画布、
// 纯白高对比 Play 主按钮、毛玻璃 Details 按钮、极简单行元数据与细条轮播指示器）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../../widgets/tech_badge.dart';

/// 根据窗口宽度与高度分级计算影院 Hero 舞台自适应高度。
double resolveHomeHeroHeight(FiraAdaptiveInfo adaptive) {
  final screenH = adaptive.size.height;
  if (adaptive.heightClass == WindowHeightClass.compact) {
    return (screenH * 0.56).clamp(220.0, 280.0);
  }
  return switch (adaptive.widthClass) {
    WindowWidthClass.compact => (screenH * 0.45).clamp(300.0, 380.0),
    WindowWidthClass.medium => (screenH * 0.40).clamp(280.0, 360.0),
    WindowWidthClass.expanded ||
    WindowWidthClass.large ||
    WindowWidthClass.extraLarge => (screenH * 0.52).clamp(340.0, 480.0),
  };
}

/// 首页顶部无边框全幅影院 Hero 轮播舞台。
class HomeHeroBanner extends StatefulWidget {
  const HomeHeroBanner({
    super.key,
    required this.items,
    required this.onPlay,
    required this.onOpenDetail,
    this.fullBleed = true,
    this.trailingTopAction,
  });

  final List<FiraMediaItem> items;
  final ValueChanged<FiraMediaItem> onPlay;
  final ValueChanged<FiraMediaItem> onOpenDetail;
  final bool fullBleed;
  final Widget? trailingTopAction;

  @override
  State<HomeHeroBanner> createState() => _HomeHeroBannerState();
}

class _HomeHeroBannerState extends State<HomeHeroBanner> {
  int _index = 0;
  late List<FiraMediaItem> _featured;

  @override
  void initState() {
    super.initState();
    _featured = _pickFeatured(widget.items);
  }

  @override
  void didUpdateWidget(covariant HomeHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items)) {
      _featured = _pickFeatured(widget.items);
    }
  }

  @override
  Widget build(BuildContext context) {
    final featured = _featured;
    if (featured.isEmpty) return const SizedBox.shrink();
    final currentIdx = _index % featured.length;
    final item = featured[currentIdx];
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final canvasBg = Theme.of(context).scaffoldBackgroundColor;
    final artPath = item.backdropPath ?? item.posterPath;
    final adaptive = FiraAdaptiveInfo.of(context);
    final wide = adaptive.isExpandedOrLarger;
    final narrow = adaptive.size.width < 480;
    final shortHeight = adaptive.heightClass == WindowHeightClass.compact;
    final heroHeight = resolveHomeHeroHeight(adaptive);
    final horizontalPad = adaptive.horizontalGutter;

    final metaParts = <String>[
      if (item.year != null) '${item.year}',
      if (item.rating != null && item.rating! > 0)
        '★ ${item.rating!.toStringAsFixed(1)}',
      if (item.kind == 'series' && item.childCount > 0)
        zh ? '${item.childCount} 集' : '${item.childCount} Episodes',
    ];

    final isResuming = item.positionMs > 0 && !item.isWatched;
    final eyebrow = isResuming
        ? (zh ? '继续观看' : 'CONTINUE WATCHING')
        : (zh ? '精选影院' : 'FEATURED');
    final backdropDuration = FiraMotion.resolveDuration(
      context,
      FiraDurations.slow,
    );

    Widget stage = SizedBox(
      key: const Key('home_hero_stage'),
      height: heroHeight,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: backdropDuration,
            switchInCurve: FiraCurves.cinema,
            switchOutCurve: FiraCurves.exit,
            child: SizedBox.expand(
              key: ValueKey('hero_bg_${item.id}_$currentIdx'),
              child: _buildBackdrop(artPath, item.title),
            ),
          ),
          // Left theatrical reading vignette
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const [0.0, 0.42, 0.78, 1.0],
                colors: [
                  canvasBg.withValues(alpha: 0.94),
                  canvasBg.withValues(alpha: 0.62),
                  canvasBg.withValues(alpha: 0.16),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          // Seamless top-to-bottom theatrical vignette melting into obsidian canvas
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.28, 0.74, 1.0],
                colors: [
                  canvasBg.withValues(alpha: 0.36),
                  Colors.transparent,
                  canvasBg.withValues(alpha: 0.8),
                  canvasBg,
                ],
              ),
            ),
          ),
          if (widget.trailingTopAction != null)
            Positioned(
              top: FiraSpacing.md,
              right: horizontalPad,
              left: horizontalPad,
              child: Align(
                alignment: Alignment.topRight,
                child: widget.trailingTopAction!,
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              shortHeight
                  ? FiraSpacing.md
                  : (wide ? FiraSpacing.xl : FiraSpacing.lg),
              horizontalPad,
              shortHeight
                  ? FiraSpacing.md
                  : (wide ? FiraSpacing.xl : FiraSpacing.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FiraAnimatedSwitch(
                  alignment: Alignment.bottomLeft,
                  duration: FiraDurations.normal,
                  slideOffset: const Offset(0, 0.04),
                  child: Column(
                    key: ValueKey('hero_meta_${item.id}_$currentIdx'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Crisp cinema eyebrow micro-tag
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: colors.accent,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: colors.accent.withValues(alpha: 0.6),
                                  blurRadius: 8,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            eyebrow,
                            style: TextStyle(
                              color: FiraPalette.cinemaWhiteButton.withValues(
                                alpha: 0.78,
                              ),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.3,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: FiraSpacing.xs + 2),
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            (wide
                                    ? Theme.of(context).textTheme.displaySmall
                                    : Theme.of(
                                        context,
                                      ).textTheme.headlineMedium)
                                ?.copyWith(
                                  color: FiraPalette.cinemaWhiteButton,
                                  fontWeight: FontWeight.w800,
                                  height: 1.08,
                                  shadows: [
                                    Shadow(
                                      color: canvasBg.withValues(alpha: 0.5),
                                      blurRadius: 18,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                      ),
                      const SizedBox(height: FiraSpacing.sm + 2),
                      // Clean single metadata line + monochrome spec micro-badges
                      Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (metaParts.isNotEmpty)
                            Text(
                              metaParts.join(' · '),
                              style: TextStyle(
                                color: FiraPalette.cinemaWhiteButton.withValues(
                                  alpha: 0.86,
                                ),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (item.resolutionBadge != null)
                            TechBadge(
                              label: item.resolutionBadge!,
                              tone: TechBadgeTone.cyan,
                            ),
                          if (item.hdrBadge != null)
                            TechBadge(
                              label: item.hdrBadge!,
                              tone: TechBadgeTone.gold,
                            ),
                        ],
                      ),
                      if (!shortHeight &&
                          item.overview != null &&
                          item.overview!.trim().isNotEmpty) ...[
                        const SizedBox(height: FiraSpacing.sm + 2),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 540),
                          child: Text(
                            item.overview!.trim(),
                            maxLines: heroHeight < 300 ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: FiraPalette.cinemaWhiteButton.withValues(
                                alpha: 0.74,
                              ),
                              fontSize: 14,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(
                  height: shortHeight || narrow
                      ? FiraSpacing.sm + 2
                      : FiraSpacing.lg,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs + 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          // High-contrast Apple TV / Infuse crisp white primary Play pill
                          FiraPressScale(
                            pressedScale: 0.97,
                            hoverScale: 1.02,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.button,
                            ),
                            child: FilledButton.icon(
                              key: const Key('hero_play_cta'),
                              style: FilledButton.styleFrom(
                                backgroundColor: FiraPalette.cinemaWhiteButton,
                                foregroundColor: FiraPalette.cinemaWhiteInk,
                                padding: EdgeInsets.symmetric(
                                  horizontal: narrow ? 16 : 24,
                                  vertical: narrow ? 10 : 12,
                                ),
                              ),
                              onPressed: () => widget.onPlay(item),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 22,
                              ),
                              label: Text(
                                isResuming ? l10n.actionResume : l10n.actionPlay,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          // Translucent glass Details pill
                          FiraPressScale(
                            pressedScale: 0.97,
                            hoverScale: 1.02,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.button,
                            ),
                            child: OutlinedButton.icon(
                              key: const Key('hero_details_cta'),
                              style: OutlinedButton.styleFrom(
                                backgroundColor: colors.glassSurface,
                                foregroundColor: FiraPalette.cinemaWhiteButton,
                                side: BorderSide(color: colors.hairlineBorder),
                                padding: EdgeInsets.symmetric(
                                  horizontal: narrow ? 14 : 20,
                                  vertical: narrow ? 10 : 12,
                                ),
                              ),
                              onPressed: () => widget.onOpenDetail(item),
                              icon: const Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                              ),
                              label: Text(zh ? '查看详情' : 'Details'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (featured.length > 1) ...[
                      const SizedBox(width: FiraSpacing.sm),
                      _HeroIndicatorBar(
                        count: featured.length,
                        currentIndex: currentIdx,
                        showNavChevrons: wide,
                        onSelect: (i) => setState(() => _index = i),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (!widget.fullBleed) {
      stage = ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.xl),
            border: Border.all(color: colors.hairlineBorder, width: 0.75),
          ),
          child: stage,
        ),
      );
    }

    return RepaintBoundary(child: stage);
  }

  Widget _buildBackdrop(String? artPath, String seed) {
    final trimmed = artPath?.trim() ?? '';
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final cacheW = isMobile ? 800 : 1280;
    final quality = isMobile ? FilterQuality.low : FilterQuality.medium;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        gaplessPlayback: true,
        filterQuality: quality,
        errorBuilder: (_, _, _) => _HeroFallbackBg(seed: seed),
      );
    }
    if (trimmed.isNotEmpty) {
      return Image.file(
        File(trimmed),
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        gaplessPlayback: true,
        filterQuality: quality,
        errorBuilder: (_, _, _) => _HeroFallbackBg(seed: seed),
      );
    }
    return _HeroFallbackBg(seed: seed);
  }

  List<FiraMediaItem> _pickFeatured(List<FiraMediaItem> all) {
    final ranked = all.toList()
      ..sort((a, b) {
        int score(FiraMediaItem m) {
          var s = 0;
          if (m.backdropPath != null && m.backdropPath!.isNotEmpty) s += 4;
          if (m.overview != null && m.overview!.trim().isNotEmpty) s += 3;
          if (m.hdrBadge != null) s += 2;
          if (m.resolutionBadge == '4K') s += 2;
          if ((m.rating ?? 0) >= 8.0) s += 2;
          return s;
        }

        return score(b).compareTo(score(a));
      });
    return ranked.take(5).toList();
  }
}

class _HeroIndicatorBar extends StatelessWidget {
  const _HeroIndicatorBar({
    required this.count,
    required this.currentIndex,
    required this.showNavChevrons,
    required this.onSelect,
  });

  final int count;
  final int currentIndex;
  final bool showNavChevrons;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.normal);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showNavChevrons) ...[
          _HeroNavButton(
            key: const Key('hero_prev_btn'),
            icon: Icons.chevron_left_rounded,
            onTap: () => onSelect((currentIndex - 1 + count) % count),
          ),
          const SizedBox(width: 6),
        ],
        for (int i = 0; i < count; i++)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: Key('hero_indicator_$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
                child: AnimatedContainer(
                  duration: dur,
                  curve: FiraSprings.fastEffectsCurve,
                  width: i == currentIndex ? 26 : 7,
                  height: 4,
                  decoration: BoxDecoration(
                    color: i == currentIndex
                        ? FiraPalette.cinemaWhiteButton
                        : FiraPalette.cinemaWhiteButton.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    boxShadow: i == currentIndex
                        ? [
                            BoxShadow(
                              color: colors.accent.withValues(alpha: 0.35),
                              blurRadius: 8,
                            ),
                          ]
                        : const [],
                  ),
                ),
              ),
            ),
          ),
        if (showNavChevrons) ...[
          const SizedBox(width: 6),
          _HeroNavButton(
            key: const Key('hero_next_btn'),
            icon: Icons.chevron_right_rounded,
            onTap: () => onSelect((currentIndex + 1) % count),
          ),
        ],
      ],
    );
  }
}

class _HeroNavButton extends StatelessWidget {
  const _HeroNavButton({
    super.key,
    required this.icon,
    required this.onTap,
  });

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FiraPressScale(
      onTap: onTap,
      pressedScale: 0.92,
      hoverScale: 1.08,
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: FiraGlassSurface(
        tier: FiraGlassTier.pill,
        enableDesktopBlur: true,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(
            icon,
            size: 18,
            color: FiraPalette.cinemaWhiteButton,
          ),
        ),
      ),
    );
  }
}

class _HeroFallbackBg extends StatelessWidget {
  const _HeroFallbackBg({required this.seed});
  final String seed;

  @override
  Widget build(BuildContext context) {
    final hueShift = (seed.hashCode.abs() % 36) - 18;
    final left = HSLColor.fromAHSL(
      1,
      (236 + hueShift) % 360,
      0.24,
      0.10,
    ).toColor();
    final right = HSLColor.fromAHSL(
      1,
      (24 + (hueShift ~/ 2)) % 360,
      0.42,
      0.14,
    ).toColor();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [left, right],
        ),
      ),
    );
  }
}
