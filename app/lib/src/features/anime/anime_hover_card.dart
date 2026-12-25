// Smooth hover-and-focus card wrapper for online anime search/watchlist cards.
// Respects `MediaQuery.disableAnimationsOf(context)` and uses only `tokens.dart`.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

class AnimeHoverSurfaceCard extends StatefulWidget {
  const AnimeHoverSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(FiraSpacing.sm),
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  State<AnimeHoverSurfaceCard> createState() => _AnimeHoverSurfaceCardState();
}

class _AnimeHoverSurfaceCardState extends State<AnimeHoverSurfaceCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final dur = disableAnim ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = (!isMobile && _hovered) || _focused;

    final card = Focus(
      onFocusChange: (v) {
        if (_focused != v) setState(() => _focused = v);
      },
      child: AnimatedScale(
        scale: disableAnim ? 1.0 : (highlighted ? 1.015 : 1.0),
        duration: dur,
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: dur,
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.card),
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: colors.accent.withValues(alpha: 0.14),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : const [],
          ),
          child: FiraSurfaceCard(
            selected: highlighted,
            padding: widget.padding,
            onTap: widget.onTap,
            child: widget.child,
          ),
        ),
      ),
    );

    if (isMobile) return RepaintBoundary(child: card);
    return RepaintBoundary(
      child: MouseRegion(
        cursor: widget.onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: card,
      ),
    );
  }
}
