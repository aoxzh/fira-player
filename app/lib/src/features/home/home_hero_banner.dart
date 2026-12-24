// 2026 影院无边框全幅 Hero 舞台（Apple TV+ / Infuse 8 视觉：58vh 全宽无缝暗角融入黑曜石画布、
// 纯白高对比 Play 主按钮、毛玻璃 Details 按钮、极简单行元数据与细条轮播指示器）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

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
    final wide = context.widthClass >= WindowWidthClass.expanded;
    final screenH = MediaQuery.sizeOf(context).height;
    final heroHeight = wide
        ? (screenH * 0.58).clamp(360.0, 540.0)
        : (screenH * 0.44).clamp(300.0, 400.0);
    final horizontalPad = wide
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    final metaParts = <String>[
      if (item.year != null) '${item.year}',
      if (item.rating != null && item.rating! > 0)
        '★ ${item.rating!.toStringAsFixed(1)}',
      if (item.kind == 'series' && item.childCount > 0)
        zh ? '${item.childCount} 集' : '${item.childCount} Episodes',
    ];

    Widget stage = SizedBox(
      height: heroHeight,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildBackdrop(artPath, item.title),
          // Left theatrical reading vignette
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const [0.0, 0.45, 0.82, 1.0],
                colors: [
                  canvasBg.withValues(alpha: 0.92),
                  canvasBg.withValues(alpha: 0.58),
                  canvasBg.withValues(alpha: 0.14),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          // Seamless bottom vignette melting straight into #07070A canvas
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.38, 0.78, 1.0],
                colors: [
                  canvasBg.withValues(alpha: 0.28),
                  Colors.transparent,
                  canvasBg.withValues(alpha: 0.78),
                  canvasBg,
                ],
              ),
            ),
          ),
          if (widget.trailingTopAction != null)
            Positioned(
              top: FiraSpacing.md,
              right: horizontalPad,
              child: widget.trailingTopAction!,
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              FiraSpacing.xl,
              horizontalPad,
              FiraSpacing.xl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      (wide
                              ? Theme.of(context).textTheme.displaySmall
                              : Theme.of(context).textTheme.headlineMedium)
                          ?.copyWith(
                            color: FiraPalette.cinemaWhiteButton,
                            fontWeight: FontWeight.w800,
                            height: 1.08,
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
                            alpha: 0.82,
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
                if (item.overview != null &&
                    item.overview!.trim().isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.sm + 2),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: Text(
                      item.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: FiraPalette.cinemaWhiteButton.withValues(
                          alpha: 0.72,
                        ),
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: FiraSpacing.lg),
                Row(
                  children: [
                    // High-contrast Apple TV / Infuse crisp white primary Play pill
                    FilledButton.icon(
                      key: const Key('hero_play_cta'),
                      style: FilledButton.styleFrom(
                        backgroundColor: FiraPalette.cinemaWhiteButton,
                        foregroundColor: FiraPalette.cinemaWhiteInk,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 12,
                        ),
                      ),
                      onPressed: () => widget.onPlay(item),
                      icon: const Icon(Icons.play_arrow_rounded, size: 22),
                      label: Text(
                        item.positionMs > 0 && !item.isWatched
                            ? l10n.actionResume
                            : l10n.actionPlay,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm + 2),
                    // Translucent glass Details pill
                    OutlinedButton.icon(
                      key: const Key('hero_details_cta'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: colors.glassSurface,
                        foregroundColor: FiraPalette.cinemaWhiteButton,
                        side: BorderSide(color: colors.hairlineBorder),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                      ),
                      onPressed: () => widget.onOpenDetail(item),
                      icon: const Icon(Icons.info_outline_rounded, size: 18),
                      label: Text(zh ? '查看详情' : 'Details'),
                    ),
                    const Spacer(),
                    if (featured.length > 1)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (int i = 0; i < featured.length; i++)
                            GestureDetector(
                              onTap: () => setState(() => _index = i),
                              child: AnimatedContainer(
                                duration: FiraDurations.fast,
                                width: i == currentIdx ? 22 : 6,
                                height: 3.5,
                                margin: const EdgeInsets.only(left: 5),
                                decoration: BoxDecoration(
                                  color: i == currentIdx
                                      ? FiraPalette.cinemaWhiteButton
                                      : FiraPalette.cinemaWhiteButton
                                            .withValues(alpha: 0.28),
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.pill,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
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
        child: stage,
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
