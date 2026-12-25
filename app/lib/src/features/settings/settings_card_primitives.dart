// Unified cinema visual primitives for Settings, About, Sources, Plugins & Cast.
// Strictly uses `tokens.dart` (zero hardcoded hex colors) and finite animations
// respecting `MediaQuery.disableAnimationsOf(context)`.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

/// Standard elevated hairline-bordered card surface for Settings sections.
class SettingsCardSurface extends StatelessWidget {
  const SettingsCardSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(FiraSpacing.lg),
    this.margin,
    this.borderColor,
    this.backgroundColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? borderColor;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    Widget surface = Material(
      color: backgroundColor ?? colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.lg),
        side: BorderSide(
          color: borderColor ?? colors.hairlineBorder,
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
    if (margin != null) {
      surface = Padding(padding: margin!, child: surface);
    }
    return surface;
  }
}

/// Rounded icon badge with subtle tinted backdrop for card headers & action rows.
class SettingsIconBadge extends StatelessWidget {
  const SettingsIconBadge({
    super.key,
    required this.icon,
    required this.tint,
    this.size = 36,
    this.iconSize = 18,
  });

  final IconData icon;
  final Color tint;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(FiraRadius.sm + 2),
        border: Border.all(
          color: tint.withValues(alpha: 0.24),
          width: 0.75,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: tint),
    );
  }
}

/// Unified header bar for settings cards (icon badge + title + optional subtitle + trailing).
class SettingsCardHeader extends StatelessWidget {
  const SettingsCardHeader({
    super.key,
    required this.icon,
    required this.tint,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SettingsIconBadge(icon: icon, tint: tint),
            const SizedBox(width: FiraSpacing.md),
            Expanded(
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.xs,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ],
        ),
        if (subtitle != null && subtitle!.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          Text(
            subtitle!,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
          ),
        ],
      ],
    );
  }
}

/// Inset hairline container grouping multiple [SettingsInteractiveRow] items.
class SettingsGroupContainer extends StatelessWidget {
  const SettingsGroupContainer({
    super.key,
    required this.children,
  });

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final visible = children;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? colors.surfaceVariant.withValues(alpha: 0.45)
            : colors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < visible.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.75,
                  thickness: 0.75,
                  indent: 58,
                  color: colors.hairlineBorder,
                ),
              visible[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Tactile interactive list row with hover highlight and subtle finite press scale.
class SettingsInteractiveRow extends StatefulWidget {
  const SettingsInteractiveRow({
    super.key,
    required this.icon,
    required this.tint,
    required this.title,
    this.subtitle,
    this.badge,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final Color tint;
  final String title;
  final String? subtitle;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  State<SettingsInteractiveRow> createState() => _SettingsInteractiveRowState();
}

class _SettingsInteractiveRowState extends State<SettingsInteractiveRow> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnim ? Duration.zero : FiraDurations.fast;
    final active = widget.enabled && widget.onTap != null;

    return MouseRegion(
      cursor: active ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: active ? (_) => setState(() => _hovered = true) : null,
      onExit: active
          ? (_) => setState(() {
                _hovered = false;
                _pressed = false;
              })
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: active ? (_) => setState(() => _pressed = true) : null,
        onTapUp: active ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: active ? () => setState(() => _pressed = false) : null,
        onTap: active ? widget.onTap : null,
        child: AnimatedScale(
          scale: _pressed && !disableAnim ? 0.992 : 1.0,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            color: _hovered
                ? colors.accent.withValues(alpha: 0.06)
                : Colors.transparent,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.md,
            ),
            child: Row(
              children: [
                SettingsIconBadge(
                  icon: widget.icon,
                  tint: active ? widget.tint : colors.onSurfaceVariant,
                  size: 34,
                  iconSize: 17,
                ),
                const SizedBox(width: FiraSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: FiraSpacing.xs + 2,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            widget.title,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: active
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                          if (widget.badge != null) widget.badge!,
                        ],
                      ),
                      if (widget.subtitle != null &&
                          widget.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                widget.trailing ??
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle uppercase/tracked subsection label inside a settings card.
class SettingsSubLabel extends StatelessWidget {
  const SettingsSubLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(
        left: 2,
        bottom: FiraSpacing.xs + 2,
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}
