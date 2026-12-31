// Theme-aware layout-matched shimmer skeleton primitives and Library / Media
// Detail loading placeholders (FNTV P2 #14).
//
// Strictly respects `MediaQuery.disableAnimationsOf(context)`: when reduced
// motion is enabled, no `AnimationController` is started or ticked and clean
// static placeholders are rendered instead.

import 'package:material_ui/material_ui.dart';

import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';

export 'fira_loading_switcher.dart';

/// Shared shimmer phase provider so an entire skeleton grid shares a single
/// ticker (or zero tickers when `MediaQuery.disableAnimationsOf(context)` is true).
class FiraShimmerScope extends StatefulWidget {
  const FiraShimmerScope({
    super.key,
    required this.child,
    this.period = const Duration(milliseconds: 1400),
  });

  final Widget child;
  final Duration period;

  static Animation<double>? maybeAnimationOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_FiraShimmerInherited>()
      ?.animation;

  @override
  State<FiraShimmerScope> createState() => _FiraShimmerScopeState();
}

class _FiraShimmerScopeState extends State<FiraShimmerScope>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  void _syncController({required bool disableAnimations}) {
    if (disableAnimations) {
      if (_controller != null) {
        _controller!.stop();
        _controller!.dispose();
        _controller = null;
      }
      return;
    }
    if (_controller == null) {
      _controller = AnimationController(vsync: this, duration: widget.period)
        ..repeat();
    } else if (_controller!.duration != widget.period) {
      _controller!.duration = widget.period;
      if (!_controller!.isAnimating) {
        _controller!.repeat();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController(
      disableAnimations: MediaQuery.disableAnimationsOf(context),
    );
  }

  @override
  void didUpdateWidget(covariant FiraShimmerScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period) {
      _syncController(
        disableAnimations: MediaQuery.disableAnimationsOf(context),
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _FiraShimmerInherited(animation: _controller, child: widget.child);
  }
}

class _FiraShimmerInherited extends InheritedWidget {
  const _FiraShimmerInherited({
    required this.animation,
    required super.child,
  });

  final Animation<double>? animation;

  @override
  bool updateShouldNotify(_FiraShimmerInherited oldWidget) =>
      oldWidget.animation != animation;
}

/// Reusable theme-aware shimmer block that degrades cleanly to a static
/// placeholder when reduced motion is enabled or no [FiraShimmerScope] wraps it.
class FiraShimmerBox extends StatelessWidget {
  const FiraShimmerBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius = FiraRadius.sm,
    this.shape = BoxShape.rectangle,
    this.baseColor,
    this.highlightColor,
  });

  final double? width;
  final double? height;
  final double borderRadius;
  final BoxShape shape;
  final Color? baseColor;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isOled = isDark && theme.scaffoldBackgroundColor == Colors.black;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animation = disableAnimations
        ? null
        : FiraShimmerScope.maybeAnimationOf(context);

    final base =
        baseColor ??
        (isDark
            ? colors.surfaceVariant.withValues(alpha: isOled ? 0.84 : 0.74)
            : colors.surfaceVariant.withValues(alpha: 0.88));
    final highlight =
        highlightColor ??
        (isDark
            ? Color.alphaBlend(
                Colors.white.withValues(alpha: isOled ? 0.095 : 0.085),
                base,
              )
            : theme.colorScheme.surface.withValues(alpha: 0.96));

    final radius = shape == BoxShape.circle
        ? null
        : BorderRadius.circular(borderRadius);

    if (animation == null) {
      return SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: base,
            shape: shape,
            borderRadius: radius,
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final slide = animation.value * 2.6 - 1.3;
          return SizedBox(
            width: width,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: shape,
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment(slide - 0.65, -0.25),
                  end: Alignment(slide + 0.65, 0.25),
                  colors: [base, highlight, base],
                  stops: const [0.0, 0.5, 1.0],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Compact text-line skeleton bar.
class FiraShimmerLine extends StatelessWidget {
  const FiraShimmerLine({
    super.key,
    this.width,
    this.height = 12,
    this.widthFactor,
    this.borderRadius = FiraRadius.tag,
  });

  final double? width;
  final double height;
  final double? widthFactor;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final box = FiraShimmerBox(
      width: width,
      height: height,
      borderRadius: borderRadius,
    );
    if (widthFactor != null) {
      return FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: widthFactor,
        child: box,
      );
    }
    return box;
  }
}

/// Layout variants supported by [LibraryLoadingSkeleton].
enum LibrarySkeletonLayout { posterGrid, backdropWall, list }

/// Layout-matched shimmer skeleton for LibraryPage across Poster Grid,
/// 16:9 Backdrop Wall, and List views.
class LibraryLoadingSkeleton extends StatelessWidget {
  const LibraryLoadingSkeleton({
    super.key,
    required this.layout,
    required this.gutter,
    required this.bottomClearance,
    this.maxCrossAxisExtent = 196,
    this.childAspectRatio = 0.58,
    this.mainAxisSpacing = FiraSpacing.lg,
    this.crossAxisSpacing = FiraSpacing.md,
    this.listItemExtent = 116.0,
    this.itemCount,
  });

  final LibrarySkeletonLayout layout;
  final double gutter;
  final double bottomClearance;
  final double maxCrossAxisExtent;
  final double childAspectRatio;
  final double mainAxisSpacing;
  final double crossAxisSpacing;
  final double listItemExtent;
  final int? itemCount;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading library',
      child: FiraShimmerScope(
        child: switch (layout) {
          LibrarySkeletonLayout.list => _buildList(context),
          LibrarySkeletonLayout.backdropWall => _buildBackdropGrid(context),
          LibrarySkeletonLayout.posterGrid => _buildPosterGrid(context),
        },
      ),
    );
  }

  Widget _buildPosterGrid(BuildContext context) {
    final count = itemCount ?? 12;
    return GridView.builder(
      key: const Key('library_skeleton_grid'),
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.sm,
        gutter,
        bottomClearance,
      ),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxCrossAxisExtent,
        childAspectRatio: childAspectRatio,
        mainAxisSpacing: mainAxisSpacing,
        crossAxisSpacing: crossAxisSpacing,
      ),
      itemCount: count,
      itemBuilder: (context, index) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: FiraShimmerBox(
              width: double.infinity,
              borderRadius: FiraRadius.posterGrid,
            ),
          ),
          SizedBox(height: FiraSpacing.sm),
          FiraShimmerLine(height: 13, widthFactor: 0.82),
          SizedBox(height: 6),
          FiraShimmerLine(height: 10, widthFactor: 0.48),
        ],
      ),
    );
  }

  Widget _buildBackdropGrid(BuildContext context) {
    final count = itemCount ?? 9;
    final colors = context.firaColors;
    return GridView.builder(
      key: const Key('library_skeleton_backdrop'),
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.sm,
        gutter,
        bottomClearance,
      ),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxCrossAxisExtent,
        childAspectRatio: 16 / 9,
        mainAxisSpacing: mainAxisSpacing,
        crossAxisSpacing: crossAxisSpacing,
      ),
      itemCount: count,
      itemBuilder: (context, index) => ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.stillCard),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const FiraShimmerBox(borderRadius: FiraRadius.stillCard),
            Positioned(
              top: FiraSpacing.sm,
              right: FiraSpacing.sm,
              child: FiraShimmerBox(
                width: 44,
                height: 18,
                borderRadius: FiraRadius.tag,
                baseColor: colors.surfaceElevated.withValues(alpha: 0.72),
              ),
            ),
            Positioned(
              left: FiraSpacing.md,
              right: FiraSpacing.md,
              bottom: FiraSpacing.md,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FiraShimmerBox(
                    width: 140,
                    height: 14,
                    borderRadius: FiraRadius.tag,
                    baseColor: colors.surfaceElevated.withValues(alpha: 0.85),
                  ),
                  const SizedBox(height: 6),
                  FiraShimmerBox(
                    width: 84,
                    height: 10,
                    borderRadius: FiraRadius.tag,
                    baseColor: colors.surfaceElevated.withValues(alpha: 0.68),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    final count = itemCount ?? 8;
    final colors = context.firaColors;
    return ListView.builder(
      key: const Key('library_skeleton_list'),
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.sm,
        gutter,
        bottomClearance,
      ),
      itemExtent: listItemExtent,
      itemCount: count,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
        child: Container(
          decoration: BoxDecoration(
            color: colors.surfaceVariant.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(FiraRadius.md),
            border: Border.all(color: colors.hairlineBorder),
          ),
          padding: const EdgeInsets.all(FiraSpacing.sm),
          child: const Row(
            children: [
              FiraShimmerBox(
                width: 62,
                height: 92,
                borderRadius: FiraRadius.posterList,
              ),
              SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FiraShimmerLine(height: 14, widthFactor: 0.56),
                    SizedBox(height: FiraSpacing.xs + 2),
                    Row(
                      children: [
                        FiraShimmerBox(
                          width: 44,
                          height: 16,
                          borderRadius: FiraRadius.tag,
                        ),
                        SizedBox(width: FiraSpacing.xs),
                        FiraShimmerBox(
                          width: 38,
                          height: 16,
                          borderRadius: FiraRadius.tag,
                        ),
                        SizedBox(width: FiraSpacing.xs),
                        FiraShimmerBox(
                          width: 48,
                          height: 16,
                          borderRadius: FiraRadius.tag,
                        ),
                      ],
                    ),
                    SizedBox(height: FiraSpacing.sm),
                    FiraShimmerLine(height: 11, widthFactor: 0.92),
                    SizedBox(height: 5),
                    FiraShimmerLine(height: 11, widthFactor: 0.68),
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

/// Layout-matched shimmer skeleton for MediaDetailPage: hero backdrop,
/// poster + title/meta blocks, action bar, overview, and episode grid.
class MediaDetailLoadingSkeleton extends StatelessWidget {
  const MediaDetailLoadingSkeleton({
    super.key,
    this.isSeries = false,
    this.onBack,
  });

  final bool isSeries;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final colors = context.firaColors;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final gutter = adaptive.horizontalGutter;

    Widget backButton() => Align(
      alignment: Alignment.centerLeft,
      child: IconButton(
        key: const Key('media_detail_skeleton_back_btn'),
        onPressed: onBack,
        icon: Icon(Icons.arrow_back_rounded, color: colors.onSurface),
      ),
    );

    Widget heroMetaCluster({required double posterW}) => Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FiraShimmerBox(
          width: posterW,
          height: posterW * 1.5,
          borderRadius: FiraRadius.posterGrid,
        ),
        const SizedBox(width: FiraSpacing.lg),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              FiraShimmerLine(height: 24, widthFactor: 0.78),
              SizedBox(height: FiraSpacing.sm),
              FiraShimmerLine(height: 14, widthFactor: 0.52),
              SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  FiraShimmerBox(
                    width: 48,
                    height: 22,
                    borderRadius: FiraRadius.tag,
                  ),
                  FiraShimmerBox(
                    width: 56,
                    height: 22,
                    borderRadius: FiraRadius.tag,
                  ),
                  FiraShimmerBox(
                    width: 52,
                    height: 22,
                    borderRadius: FiraRadius.tag,
                  ),
                ],
              ),
              SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  FiraShimmerBox(
                    width: 124,
                    height: FiraSizes.buttonHeight,
                    borderRadius: FiraRadius.control,
                  ),
                  FiraShimmerBox(
                    width: FiraSizes.buttonHeight,
                    height: FiraSizes.buttonHeight,
                    borderRadius: FiraRadius.control,
                  ),
                  FiraShimmerBox(
                    width: FiraSizes.buttonHeight,
                    height: FiraSizes.buttonHeight,
                    borderRadius: FiraRadius.control,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );

    Widget detailSections() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FiraShimmerLine(height: 16, width: 120),
        const SizedBox(height: FiraSpacing.sm),
        const FiraShimmerLine(height: 12, widthFactor: 0.96),
        const SizedBox(height: 6),
        const FiraShimmerLine(height: 12, widthFactor: 0.90),
        const SizedBox(height: 6),
        const FiraShimmerLine(height: 12, widthFactor: 0.65),
        const SizedBox(height: FiraSpacing.xl),
        if (isSeries) ...[
          const Row(
            children: [
              FiraShimmerBox(
                width: 86,
                height: 28,
                borderRadius: FiraRadius.pill,
              ),
              SizedBox(width: FiraSpacing.sm),
              FiraShimmerBox(
                width: 86,
                height: 28,
                borderRadius: FiraRadius.pill,
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 640 ? 2 : 1;
              return GridView.builder(
                key: const Key('media_detail_skeleton_episodes'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: FiraSpacing.md,
                  crossAxisSpacing: FiraSpacing.md,
                  childAspectRatio: 16 / 10,
                ),
                itemCount: 4,
                itemBuilder: (_, _) => const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: FiraShimmerBox(
                        width: double.infinity,
                        borderRadius: FiraRadius.stillCard,
                      ),
                    ),
                    SizedBox(height: FiraSpacing.xs + 2),
                    FiraShimmerLine(height: 13, widthFactor: 0.72),
                    SizedBox(height: 4),
                    FiraShimmerLine(height: 10, widthFactor: 0.46),
                  ],
                ),
              );
            },
          ),
        ] else ...[
          const FiraShimmerLine(height: 16, width: 140),
          const SizedBox(height: FiraSpacing.md),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 5,
              separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
              itemBuilder: (_, _) => const SizedBox(
                width: 76,
                child: Column(
                  children: [
                    FiraShimmerBox(
                      width: 64,
                      height: 64,
                      shape: BoxShape.circle,
                    ),
                    SizedBox(height: FiraSpacing.xs + 2),
                    FiraShimmerLine(height: 11, width: 64),
                    SizedBox(height: 4),
                    FiraShimmerLine(height: 9, width: 48),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );

    return Semantics(
      label: 'Loading media detail',
      child: FiraShimmerScope(
        child: adaptive.shouldUseTwoPane
            ? Row(
                key: const Key('media_detail_skeleton_split'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 4,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        FiraSpacing.xl,
                        topPad + FiraSpacing.sm,
                        FiraSpacing.xl,
                        bottomPad + FiraSpacing.lg,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          backButton(),
                          const SizedBox(height: FiraSpacing.lg),
                          const FiraShimmerBox(
                            width: double.infinity,
                            height: 156,
                            borderRadius: FiraRadius.heroBackdrop,
                          ),
                          const SizedBox(height: FiraSpacing.lg),
                          heroMetaCluster(posterW: 112),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    width: 1,
                    color: colors.hairlineBorder.withValues(alpha: 0.55),
                  ),
                  Expanded(
                    flex: 6,
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        FiraSpacing.xl,
                        topPad + FiraSpacing.xl,
                        FiraSpacing.xl,
                        bottomPad + FiraSpacing.xxl,
                      ),
                      child: detailSections(),
                    ),
                  ),
                ],
              )
            : SingleChildScrollView(
                key: const Key('media_detail_skeleton_vertical'),
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  topPad + FiraSpacing.sm,
                  gutter,
                  bottomPad + FiraSpacing.xxl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    backButton(),
                    const SizedBox(height: FiraSpacing.sm),
                    const AspectRatio(
                      aspectRatio: 16 / 9,
                      child: FiraShimmerBox(
                        width: double.infinity,
                        borderRadius: FiraRadius.heroBackdrop,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.lg),
                    heroMetaCluster(posterW: 108),
                    const SizedBox(height: FiraSpacing.xl),
                    detailSections(),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Reduced-motion-aware shimmer skeleton matching `HomePage` layout
/// (Hero banner + horizontal Continue Watching shelf + Recently Added poster row).
class HomeLoadingSkeleton extends StatelessWidget {
  const HomeLoadingSkeleton({
    super.key,
    required this.adaptive,
    required this.heroHeight,
    required this.cardWidth,
    required this.bottomClearance,
  });

  final FiraAdaptiveInfo adaptive;
  final double heroHeight;
  final double cardWidth;
  final double bottomClearance;

  @override
  Widget build(BuildContext context) {
    final gutter = adaptive.horizontalGutter;
    final colors = context.firaColors;
    final stillWidth = adaptive.isCompact ? 248.0 : FiraSizes.stillCardWidth;
    final posterHeight = cardWidth * 1.5;

    return Semantics(
      label: 'Loading home',
      child: FiraShimmerScope(
        child: SingleChildScrollView(
          key: const Key('home_loading_skeleton'),
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.only(bottom: bottomClearance),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Full-bleed Hero skeleton
              SizedBox(
                height: heroHeight,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const FiraShimmerBox(borderRadius: 0),
                    Positioned(
                      left: gutter,
                      right: gutter,
                      bottom: FiraSpacing.xl,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FiraShimmerBox(
                            width: 96,
                            height: 12,
                            borderRadius: FiraRadius.tag,
                            baseColor: colors.surfaceElevated.withValues(
                              alpha: 0.72,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.sm),
                          FiraShimmerBox(
                            width: adaptive.isCompact ? 220 : 340,
                            height: 28,
                            borderRadius: FiraRadius.sm,
                            baseColor: colors.surfaceElevated.withValues(
                              alpha: 0.85,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.sm),
                          FiraShimmerBox(
                            width: 180,
                            height: 13,
                            borderRadius: FiraRadius.tag,
                            baseColor: colors.surfaceElevated.withValues(
                              alpha: 0.68,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.md),
                          Row(
                            children: [
                              FiraShimmerBox(
                                width: 112,
                                height: FiraSizes.buttonHeight,
                                borderRadius: FiraRadius.control,
                                baseColor: colors.surfaceElevated.withValues(
                                  alpha: 0.90,
                                ),
                              ),
                              const SizedBox(width: FiraSpacing.sm),
                              FiraShimmerBox(
                                width: 96,
                                height: FiraSizes.buttonHeight,
                                borderRadius: FiraRadius.control,
                                baseColor: colors.surfaceElevated.withValues(
                                  alpha: 0.72,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.lg),
              // Continue Watching horizontal still shelf skeleton
              Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: const FiraShimmerLine(width: 160, height: 18),
              ),
              const SizedBox(height: FiraSpacing.md),
              SizedBox(
                height: stillWidth * 9 / 16 + 46,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  itemCount: 4,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: FiraSpacing.md),
                  itemBuilder: (_, _) => SizedBox(
                    width: stillWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FiraShimmerBox(
                          width: stillWidth,
                          height: stillWidth * 9 / 16,
                          borderRadius: FiraRadius.stillCard,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        const FiraShimmerLine(height: 13, widthFactor: 0.72),
                        const SizedBox(height: 6),
                        const FiraShimmerLine(height: 10, widthFactor: 0.42),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.xl),
              // Recently Added poster shelf skeleton
              Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: const FiraShimmerLine(width: 140, height: 18),
              ),
              const SizedBox(height: FiraSpacing.md),
              SizedBox(
                height: posterHeight + 48,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  itemCount: 6,
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: FiraSpacing.md),
                  itemBuilder: (_, _) => SizedBox(
                    width: cardWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FiraShimmerBox(
                          width: cardWidth,
                          height: posterHeight,
                          borderRadius: FiraRadius.posterGrid,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        const FiraShimmerLine(height: 13, widthFactor: 0.80),
                        const SizedBox(height: 6),
                        const FiraShimmerLine(height: 10, widthFactor: 0.48),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
