// Unified Obsidian Cinema primitives for Settings, About, Sources, Plugins & Cast.
// Delegates directly to `FiraSurfaceCard` and renders bare monochrome icons
// (zero colored square border boxes) while preserving backward-compatible APIs.

import 'package:material_ui/material_ui.dart';

import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';

/// Standard elevated hairline-bordered card surface for Settings sections.
///
/// Delegates directly to [FiraSurfaceCard] (`FiraRadius.card = 14`, calm 1px
/// neutral hairline border, zero specular sheen or decorative color washes).
class SettingsCardSurface extends StatelessWidget {
  const SettingsCardSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(FiraSpacing.lg),
    this.margin,
    this.borderColor,
    this.backgroundColor,
    this.isError = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? borderColor;
  final Color? backgroundColor;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final treatAsError =
        isError ||
        (borderColor != null &&
            borderColor!.r == colors.danger.r &&
            borderColor!.g == colors.danger.g &&
            borderColor!.b == colors.danger.b);
    return FiraSurfaceCard(
      padding: padding,
      margin: margin,
      isError: treatAsError,
      backgroundColor: backgroundColor,
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
  }
}

/// Calm bare monochrome icon for card headers & action rows.
///
/// Strips decorative colored-border tinted square boxes; honors [colors.danger]
/// strictly for destructive/error semantics and keeps all other icons neutral
/// monochrome `onSurfaceVariant`.
class SettingsIconBadge extends StatelessWidget {
  const SettingsIconBadge({
    super.key,
    required this.icon,
    this.tint,
    this.size = 24,
    this.iconSize = 20,
  });

  final IconData icon;
  final Color? tint;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isDanger =
        tint != null &&
        tint!.r == colors.danger.r &&
        tint!.g == colors.danger.g &&
        tint!.b == colors.danger.b;
    final resolvedColor = isDanger ? colors.danger : colors.onSurfaceVariant;
    final boxSide = iconSize + 4;
    return SizedBox(
      width: boxSide,
      height: boxSide,
      child: Center(
        child: Icon(icon, size: iconSize, color: resolvedColor),
      ),
    );
  }
}

/// Unified header bar for settings cards (bare monochrome icon + title +
/// optional subtitle + trailing).
class SettingsCardHeader extends StatelessWidget {
  const SettingsCardHeader({
    super.key,
    required this.icon,
    this.tint,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final Color? tint;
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
            SettingsIconBadge(icon: icon, tint: tint, iconSize: 20),
            const SizedBox(width: FiraSpacing.sm + 2),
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
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.15,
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
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 0.75,
                    thickness: 0.75,
                    indent: 46,
                    color: colors.hairlineBorder,
                  ),
                visible[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tactile interactive list row with calm neutral hover and bare monochrome icon.
class SettingsInteractiveRow extends StatefulWidget {
  const SettingsInteractiveRow({
    super.key,
    required this.icon,
    this.tint,
    required this.title,
    this.subtitle,
    this.badge,
    this.trailing,
    this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final Color? tint;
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
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnim ? Duration.zero : FiraDurations.fast;
    final active = widget.enabled && widget.onTap != null;
    final isTv = context.uiProfile.isTv;
    final radius = BorderRadius.circular(FiraRadius.sm);

    final rowContent = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: FiraSizes.touchTargetMin),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: _focused
              ? colors.accent.withValues(alpha: 0.10)
              : _hovered
              ? colors.onSurface.withValues(alpha: 0.04)
              : Colors.transparent,
          borderRadius: radius,
          border: Border.all(
            color: (!isTv && _focused) ? colors.accent : Colors.transparent,
            width: 1.5,
          ),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.md,
          vertical: FiraSpacing.md,
        ),
        child: Row(
          children: [
            SettingsIconBadge(
              icon: widget.icon,
              tint: active ? widget.tint : null,
              iconSize: 19,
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
                          fontWeight: FontWeight.w500,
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
                  color: colors.onSurfaceVariant.withValues(alpha: 0.75),
                ),
          ],
        ),
      ),
    );

    if (isTv && active) {
      return Semantics(
        button: true,
        enabled: true,
        child: TvFocusableCard(
          onActivate: widget.onTap,
          borderRadius: FiraRadius.sm,
          focusedScale: 1.015,
          semanticLabel: widget.title,
          onFocusChange: (focused) {
            if (mounted && _focused != focused) {
              setState(() => _focused = focused);
            }
          },
          child: rowContent,
        ),
      );
    }

    return Semantics(
      button: true,
      enabled: active,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: active ? widget.onTap : null,
          canRequestFocus: active,
          borderRadius: radius,
          focusColor: colors.accent.withValues(alpha: 0.12),
          hoverColor: colors.onSurface.withValues(alpha: 0.04),
          onHover: active
              ? (hovered) {
                  if (mounted && _hovered != hovered) {
                    setState(() => _hovered = hovered);
                  }
                }
              : null,
          onFocusChange: active
              ? (focused) {
                  if (mounted && _focused != focused) {
                    setState(() => _focused = focused);
                  }
                }
              : null,
          onHighlightChanged: active
              ? (pressed) {
                  if (mounted && _pressed != pressed) {
                    setState(() => _pressed = pressed);
                  }
                }
              : null,
          child: AnimatedScale(
            scale: _pressed && !disableAnim ? 0.992 : 1.0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: rowContent,
          ),
        ),
      ),
    );
  }
}

/// Calm subsection label inside a settings card.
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
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Left Liquid Glass navigation rail item for the two-pane Settings layout.
class SettingsNavRailItem extends StatefulWidget {
  const SettingsNavRailItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.disableAnim,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool disableAnim;
  final VoidCallback onTap;

  @override
  State<SettingsNavRailItem> createState() => _SettingsNavRailItemState();
}

class _SettingsNavRailItemState extends State<SettingsNavRailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final duration = widget.disableAnim ? Duration.zero : FiraDurations.fast;
    final innerRadius = FiraRadius.concentricBorderRadius(
      FiraRadius.panel,
      FiraSpacing.md,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: innerRadius,
          child: AnimatedContainer(
            duration: duration,
            curve: FiraSprings.fastEffectsCurve,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: widget.selected
                  ? colors.accentSoft
                  : _hovered
                  ? colors.surfaceVariant.withValues(alpha: 0.45)
                  : Colors.transparent,
              borderRadius: innerRadius,
              border: Border.all(
                color: widget.selected
                    ? colors.accent.withValues(alpha: 0.42)
                    : Colors.transparent,
                width: 0.85,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: duration,
                  curve: FiraSprings.fastSpatialCurve,
                  width: 3,
                  height: widget.selected ? 16 : 0,
                  margin: const EdgeInsets.only(right: FiraSpacing.sm),
                  decoration: BoxDecoration(
                    color: colors.accent,
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                  ),
                ),
                Icon(
                  widget.icon,
                  size: 18,
                  color: widget.selected
                      ? colors.accent
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm + 2),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: widget.selected
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
