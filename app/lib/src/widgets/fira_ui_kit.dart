// Obsidian Cinema — Anti-Slop Unified UI Primitives.
// Re-exported by `theme.dart` so every feature uses a single, calm surface,
// header, metadata tag, and grouped list vocabulary.

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Semantic tones for [FiraMetaTag].
///
/// Default is [neutral] (monochrome obsidian/frosted tag). Semantic tones
/// ([accent], [danger], [success]) are reserved for genuine runtime state —
/// never decorative rainbow styling.
enum FiraMetaTagTone { neutral, accent, danger, success }

/// Calm, consistent page header across all top-level and detail screens.
///
/// Renders a clean `headlineMedium` title, optional muted subtitle, optional
/// leading widget, and right-aligned concise actions. Zero eyebrows, zero
/// colored icon boxes, zero count pills.
class FiraPageHeader extends StatelessWidget {
  const FiraPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.leading,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    Widget header = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: FiraSpacing.sm),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: FiraSpacing.xxs),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(width: FiraSpacing.md),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: FiraSpacing.sm),
                actions[i],
              ],
            ],
          ),
        ],
      ],
    );

    if (padding != null) {
      header = Padding(padding: padding!, child: header);
    }
    return header;
  }
}

/// Unified section header for shelves, settings groups, and lists.
///
/// Clean `titleMedium` typography, subtle muted tabular count (never a boxed
/// pill), optional subtitle, and optional trailing action. No decorative
/// vertical accent bar.
class FiraSectionHeader extends StatelessWidget {
  const FiraSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final int? count;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.15,
                  ),
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  '$count',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(width: FiraSpacing.sm),
                Flexible(
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Single unified static content card surface across Obsidian Cinema.
///
/// Uses `FiraRadius.card` (14), `surfaceElevated`, and a calm 1px neutral
/// hairline. Zero specular glass sheen, zero neon glow, zero decorative washes.
class FiraSurfaceCard extends StatelessWidget {
  const FiraSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(FiraSpacing.lg),
    this.margin,
    this.selected = false,
    this.isError = false,
    this.onTap,
    this.backgroundColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final bool selected;
  final bool isError;
  final VoidCallback? onTap;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    final radius = BorderRadius.circular(FiraRadius.card);
    final baseBg = backgroundColor ?? colors.surfaceElevated;
    final resolvedBg = isError
        ? Color.alphaBlend(colors.danger.withValues(alpha: 0.06), baseBg)
        : baseBg;
    final borderColor = isError
        ? colors.danger.withValues(alpha: 0.48)
        : selected
        ? colors.accent.withValues(alpha: isDark ? 0.65 : 0.55)
        : colors.hairlineBorder;
    // Warm Ivory Light Mode lifts white cards gently off #FAF8F5 with a
    // whisper-soft warm shadow; Dark/OLED stays flat and crisp.
    final lightShadows = isDark
        ? null
        : [
            BoxShadow(
              color: colors.glassShadow.withValues(alpha: 0.065),
              blurRadius: 12,
              spreadRadius: -2,
              offset: const Offset(0, 3),
            ),
            BoxShadow(
              color: colors.glassShadow.withValues(alpha: 0.035),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ];

    Widget card;
    if (onTap != null) {
      card = Material(
        color: resolvedBg,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: borderColor, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(padding: padding, child: child),
        ),
      );
      if (lightShadows != null) {
        card = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: lightShadows,
          ),
          child: card,
        );
      }
    } else {
      card = Container(
        padding: padding,
        decoration: BoxDecoration(
          color: resolvedBg,
          borderRadius: radius,
          border: Border.all(color: borderColor, width: 1),
          boxShadow: lightShadows,
        ),
        child: child,
      );
    }

    if (margin != null) {
      card = Padding(padding: margin!, child: card);
    }
    return card;
  }
}

/// Protocol display metadata (label, icon, refined accent color) for media source cards.
(String, IconData, Color) resolveFiraProtocolVisual(
  String rawKind,
  FiraColors colors,
  bool isDark,
) => switch (rawKind.trim().toLowerCase()) {
  'local' => ('Local', Icons.folder_rounded, colors.success),
  'smb' => ('SMB', Icons.storage_rounded, colors.cinemaCyan),
  'webdav' => ('WebDAV', Icons.cloud_queue_rounded, colors.accent),
  'nfs' => ('NFS', Icons.dns_rounded, colors.flameGold),
  'sftp' => ('SFTP', Icons.lock_outline_rounded, colors.cinemaCyan),
  'jellyfin' => (
    'Jellyfin',
    Icons.video_library_rounded,
    colors.jellyfinAccent,
  ),
  'emby' => ('Emby', Icons.video_library_rounded, colors.success),
  'plex' => ('Plex', Icons.video_library_rounded, colors.flameGold),
  'openlist' || 'alist' => ('OpenList', Icons.cloud_done_outlined, colors.accent),
  'dlna' || 'upnp' => ('DLNA', Icons.connected_tv_rounded, colors.cinemaCyan),
  _ => (rawKind.toUpperCase(), Icons.cloud_queue_rounded, colors.onSurfaceVariant),
};

/// Compact protocol accent pill (`Local`, `SMB`, `WebDAV`, `Jellyfin`, etc.).
class FiraProtocolBadge extends StatelessWidget {
  const FiraProtocolBadge({
    super.key,
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.34 : 0.28),
          width: 0.75,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.15,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.35,
          color: color,
        ),
      ),
    );
  }
}

/// Crisp, restrained metadata tag (`4K`, `HDR`, `DV`, `HEVC`, `SMB`, `DIRECT`).
///
/// Defaults to monochrome neutral obsidian (`FiraRadius.tag` = 6, tabular
/// numerals). Use [FiraMetaTagTone.danger] / [FiraMetaTagTone.success] /
/// [FiraMetaTagTone.accent] strictly for real semantic status.
class FiraMetaTag extends StatelessWidget {
  const FiraMetaTag({
    super.key,
    required this.label,
    this.icon,
    this.tone = FiraMetaTagTone.neutral,
  });

  final String label;
  final IconData? icon;
  final FiraMetaTagTone tone;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    final alphaBg = isDark ? 0.14 : 0.10;
    final alphaBorder = isDark ? 0.30 : 0.26;

    final (Color bg, Color border, Color fg) = switch (tone) {
      FiraMetaTagTone.neutral => (
        isDark
            ? colors.surfaceVariant
            : Color.alphaBlend(
                colors.surfaceVariant.withValues(alpha: 0.85),
                colors.surfaceElevated,
              ),
        colors.hairlineBorder,
        isDark
            ? colors.onSurface.withValues(alpha: 0.90)
            : colors.onSurface.withValues(alpha: 0.82),
      ),
      FiraMetaTagTone.accent => (
        colors.accent.withValues(alpha: alphaBg),
        colors.accent.withValues(alpha: alphaBorder),
        colors.accent,
      ),
      FiraMetaTagTone.danger => (
        colors.danger.withValues(alpha: alphaBg),
        colors.danger.withValues(alpha: alphaBorder),
        colors.danger,
      ),
      FiraMetaTagTone.success => (
        colors.success.withValues(alpha: alphaBg),
        colors.success.withValues(alpha: alphaBorder),
        colors.success,
      ),
    };

    final labelWidget = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10.5,
        height: 1.15,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.45,
        color: fg,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(color: border, width: isDark ? 0.75 : 0.9),
      ),
      child: icon == null
          ? labelWidget
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 11.5, color: fg),
                const SizedBox(width: 3.5),
                Flexible(child: labelWidget),
              ],
            ),
    );
  }
}

/// High-contrast, lightweight frosted dark cinema pill exclusively for badges
/// overlaid directly on top of posters, stills, and backdrops.
///
/// Guarantees crisp white-on-obsidian contrast over bright film frames across
/// Obsidian Dark, OLED Pure Black, AND Warm Ivory Light themes without
/// allocating `CustomPaint` or `ClipRRect` layers inside dense scrolling grids.
class FiraCinemaOverlayBadge extends StatelessWidget {
  const FiraCinemaOverlayBadge({
    super.key,
    this.label,
    this.icon,
    this.iconSize = 13,
    this.borderRadius,
    this.padding,
    this.opacity = 0.82,
  }) : assert(label != null || icon != null);

  final String? label;
  final IconData? icon;
  final double iconSize;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final resolvedRadius =
        borderRadius ?? BorderRadius.circular(FiraRadius.tag);
    final resolvedPadding = padding ??
        (label == null
            ? const EdgeInsets.all(3.5)
            : const EdgeInsets.symmetric(horizontal: 6.5, vertical: 3));

    final Widget content;
    if (label != null && icon != null) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: iconSize, color: FiraPalette.cinemaWhiteButton),
          const SizedBox(width: 3.5),
          Flexible(
            child: Text(
              label!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.45,
                color: FiraPalette.cinemaWhiteButton,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      );
    } else if (label != null) {
      content = Text(
        label!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 10.5,
          height: 1.15,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.45,
          color: FiraPalette.cinemaWhiteButton,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      );
    } else {
      content = Icon(
        icon,
        size: iconSize,
        color: FiraPalette.cinemaWhiteButton,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: opacity),
        borderRadius: resolvedRadius,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 0.75,
        ),
      ),
      child: Padding(padding: resolvedPadding, child: content),
    );
  }
}

/// Apple Settings / Infuse style inset grouped list card with subtle dividers.
class FiraGroupedList extends StatelessWidget {
  const FiraGroupedList({
    super.key,
    required this.children,
    this.margin,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final colors = context.firaColors;

    return FiraSurfaceCard(
      padding: EdgeInsets.zero,
      margin: margin,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.card),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 0.75,
                  indent: FiraSpacing.lg,
                  endIndent: FiraSpacing.lg,
                  color: colors.hairlineBorder,
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Single calm row inside a [FiraGroupedList] with a bare monochrome icon
/// (never a colored icon box).
class FiraListRow extends StatelessWidget {
  const FiraListRow({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.badge,
    this.trailing,
    this.onTap,
    this.enabled = true,
    this.destructive = false,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool enabled;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final titleColor = destructive ? colors.danger : colors.onSurface;
    final iconColor = destructive ? colors.danger : colors.onSurfaceVariant;

    Widget rowContent = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: FiraSizes.touchTargetMin),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.lg,
          vertical: FiraSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: FiraSpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: titleColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.xxs),
                    Text(
                      subtitle!,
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
            if (badge != null) ...[
              const SizedBox(width: FiraSpacing.sm),
              badge!,
            ],
            if (trailing != null) ...[
              const SizedBox(width: FiraSpacing.sm),
              trailing!,
            ] else if (onTap != null) ...[
              const SizedBox(width: FiraSpacing.sm),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ],
        ),
      ),
    );

    if (!enabled) {
      rowContent = Opacity(opacity: 0.45, child: rowContent);
    }

    if (onTap == null || !enabled) {
      return rowContent;
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: rowContent,
      ),
    );
  }
}
