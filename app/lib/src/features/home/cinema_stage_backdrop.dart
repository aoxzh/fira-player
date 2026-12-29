// 3-way S-curve feathered 16:9 cinema backdrop stage built strictly on tokens.dart.
// When no landscape backdrop still is available, switches automatically to anti-stretch
// Mode B: blurred ambient poster backdrop + crisp 2:3 poster card anchored on the trailing edge.

import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

/// Rendering mode resolved for [CinemaStageBackdrop].
enum CinemaStageBackdropMode {
  /// Landscape 16:9 backdrop still with 3-way S-curve edge feathering.
  featheredLandscape,

  /// Anti-stretch Mode B: blurred ambient fill + crisp 2:3 poster card.
  ambientPosterFallback,

  /// No artwork available; obsidian gradient stage.
  empty,
}

/// Determines which backdrop rendering mode to use for the given artwork paths.
CinemaStageBackdropMode resolveCinemaStageBackdropMode({
  String? backdropPath,
  String? posterPath,
}) {
  if (backdropPath != null && backdropPath.trim().isNotEmpty) {
    return CinemaStageBackdropMode.featheredLandscape;
  }
  if (posterPath != null && posterPath.trim().isNotEmpty) {
    return CinemaStageBackdropMode.ambientPosterFallback;
  }
  return CinemaStageBackdropMode.empty;
}

/// 3-way S-curve feathered 16:9 cinema stage backdrop for Desktop & TV surfaces.
class CinemaStageBackdrop extends StatelessWidget {
  const CinemaStageBackdrop({
    super.key,
    this.backdropPath,
    this.posterPath,
    this.child,
    this.aspectRatio = 16 / 9,
    this.ambientBlurSigma = 24.0,
    this.posterCardWidthFactor = 0.22,
    this.maxHeight,
    this.imageBuilder,
  });

  /// Landscape backdrop path (local file or `http(s)` URL).
  final String? backdropPath;

  /// Portrait 2:3 poster path used for anti-stretch Mode B fallback.
  final String? posterPath;

  /// Optional foreground overlay content (title, actions, metadata).
  final Widget? child;

  /// Stage aspect ratio when [maxHeight] is omitted.
  final double aspectRatio;

  /// Blur sigma for the ambient Mode B poster background.
  final double ambientBlurSigma;

  /// Fraction of stage width occupied by the crisp 2:3 poster card in Mode B.
  final double posterCardWidthFactor;

  /// Optional explicit stage height override.
  final double? maxHeight;

  /// Optional custom image builder for tests or cached loaders.
  final Widget Function(BuildContext context, String path, BoxFit fit)?
  imageBuilder;

  @override
  Widget build(BuildContext context) {
    final mode = resolveCinemaStageBackdropMode(
      backdropPath: backdropPath,
      posterPath: posterPath,
    );
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseBg = isDark ? scaffoldBg : FiraPalette.lightBackground;

    final stage = ColoredBox(
      color: baseBg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          switch (mode) {
            CinemaStageBackdropMode.featheredLandscape =>
              _buildLandscapeLayer(context, backdropPath!.trim()),
            CinemaStageBackdropMode.ambientPosterFallback =>
              _buildAmbientPosterBackground(context, posterPath!.trim(), baseBg),
            CinemaStageBackdropMode.empty => _buildEmptyStage(context, baseBg),
          },
          // 1) Left-to-right S-curve feather for crisp foreground typography.
          _buildSCurveFeather(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            color: baseBg,
            alphas: isDark
                ? const [0.98, 0.90, 0.62, 0.24, 0.04, 0.0]
                : const [0.98, 0.92, 0.68, 0.28, 0.05, 0.0],
            stops: const [0.0, 0.18, 0.36, 0.56, 0.78, 1.0],
          ),
          // 2) Bottom-to-top S-curve melt into page canvas.
          _buildSCurveFeather(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            color: baseBg,
            alphas: const [1.0, 0.86, 0.48, 0.14, 0.0],
            stops: const [0.0, 0.16, 0.36, 0.62, 1.0],
          ),
          // 3) Subtle top-edge S-curve feather for floating chrome / status bar readability.
          _buildSCurveFeather(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            color: baseBg,
            alphas: isDark
                ? const [0.62, 0.30, 0.08, 0.0]
                : const [0.46, 0.20, 0.05, 0.0],
            stops: const [0.0, 0.16, 0.34, 0.52],
          ),
          // Mode B crisp 2:3 poster card sits ABOVE the 3-way background feathers
          // so its artwork stays crisp and unobstructed in both Light & Dark themes.
          if (mode == CinemaStageBackdropMode.ambientPosterFallback)
            _buildModeBPosterOverlay(context, posterPath!.trim()),
          ?child,
        ],
      ),
    );

    final clippedStage = RepaintBoundary(child: ClipRect(child: stage));
    if (maxHeight != null) {
      return SizedBox(
        key: const Key('cinema_stage_backdrop'),
        width: double.infinity,
        height: maxHeight,
        child: clippedStage,
      );
    }

    return AspectRatio(
      key: const Key('cinema_stage_backdrop'),
      aspectRatio: aspectRatio,
      child: clippedStage,
    );
  }

  Widget _buildLandscapeLayer(BuildContext context, String path) {
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    return KeyedSubtree(
      key: const Key('cinema_stage_mode_landscape'),
      child: _buildImage(
        context,
        path,
        BoxFit.cover,
        cacheWidth: isMobile ? 800 : 1280,
        filterQuality: isMobile ? FilterQuality.low : FilterQuality.medium,
      ),
    );
  }

  Widget _buildAmbientPosterBackground(
    BuildContext context,
    String path,
    Color baseBg,
  ) {
    return Stack(
      key: const Key('cinema_stage_mode_poster_fallback'),
      fit: StackFit.expand,
      children: [
        // Ambient blurred poster background (anti-stretch). Downscale decode
        // before applying sigma-24 blur to slash GPU fill-rate & VRAM cost.
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: ambientBlurSigma,
              sigmaY: ambientBlurSigma,
              tileMode: TileMode.mirror,
            ),
            child: Opacity(
              opacity: 0.55,
              child: _buildImage(
                context,
                path,
                BoxFit.cover,
                cacheWidth: 240,
                filterQuality: FilterQuality.low,
              ),
            ),
          ),
        ),
        // Soft ambient veil so the crisp poster pops cleanly.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: baseBg.withValues(alpha: 0.38),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildModeBPosterOverlay(BuildContext context, String path) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 640.0;
        final maxPosterWByHeight = constraints.maxHeight.isFinite
            ? ((constraints.maxHeight - 32.0).clamp(48.0, double.infinity) *
                  2 /
                  3)
            : 220.0;
        final upperW = maxPosterWByHeight.clamp(48.0, 220.0);
        final lowerW = upperW < 96.0 ? upperW : 96.0;
        final posterW = (width * posterCardWidthFactor).clamp(lowerW, upperW);
        final colors = context.firaColors;

        return Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(
              right: FiraSpacing.xl,
              top: FiraSpacing.lg,
              bottom: FiraSpacing.lg,
            ),
            child: SizedBox(
              key: const Key('cinema_stage_poster_card'),
              width: posterW,
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(FiraRadius.card),
                    border: Border.all(
                      color: colors.hairlineBorder,
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: colors.glassShadow,
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(FiraRadius.card),
                    child: _buildImage(
                      context,
                      path,
                      BoxFit.cover,
                      cacheWidth: 440,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyStage(BuildContext context, Color baseBg) {
    final colors = context.firaColors;
    return DecoratedBox(
      key: const Key('cinema_stage_mode_empty'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            colors.accentSoft,
            colors.surfaceElevated,
            baseBg,
          ],
        ),
      ),
    );
  }

  Widget _buildSCurveFeather({
    required Alignment begin,
    required Alignment end,
    required Color color,
    required List<double> alphas,
    required List<double> stops,
  }) {
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: begin,
            end: end,
            stops: stops,
            colors: [for (final a in alphas) color.withValues(alpha: a)],
          ),
        ),
      ),
    );
  }

  Widget _buildImage(
    BuildContext context,
    String path,
    BoxFit fit, {
    required int cacheWidth,
    FilterQuality filterQuality = FilterQuality.medium,
  }) {
    if (imageBuilder != null) {
      return imageBuilder!(context, path, fit);
    }
    final isNetwork =
        path.startsWith('http://') || path.startsWith('https://');
    if (isNetwork) {
      return Image.network(
        path,
        fit: fit,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        filterQuality: filterQuality,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return Image.file(
      File(path),
      fit: fit,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      filterQuality: filterQuality,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}
