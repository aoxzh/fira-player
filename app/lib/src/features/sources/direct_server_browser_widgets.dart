// Extracted card, tab, shelf header, and skeleton widgets for
// `DirectServerBrowserPage`. All scrollable cards strictly avoid
// `BackdropFilter` (`enableDesktopBlur: false` compliance per UI_DESIGN_SPEC).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../theme/theme.dart';

Widget directNetImg(
  String? url,
  Widget fallback, {
  int cacheWidth = 360,
}) => url != null && url.isNotEmpty
    ? Image.network(
        url,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (_, _, _) => fallback,
      )
    : fallback;

Widget directProgressBar(FiraColors colors, double value, double height) =>
    Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: LinearProgressIndicator(
        value: value,
        minHeight: height,
        backgroundColor: colors.scrim,
        valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
      ),
    );

class DirectTabPill extends StatelessWidget {
  const DirectTabPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(FiraRadius.control),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.xs + 2,
          ),
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : colors.surfaceElevated,
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.45)
                  : colors.hairlineBorder,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? colors.accent : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: tt.labelLarge?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? colors.onSurface : colors.onSurfaceVariant,
                ),
              ),
              if (count != null && count! > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: tt.labelSmall?.copyWith(
                    color: selected ? colors.accent : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class DirectShelfHeader extends StatelessWidget {
  const DirectShelfHeader({
    super.key,
    required this.title,
    required this.icon,
    required this.gutter,
  });

  final String title;
  final IconData icon;
  final double gutter;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.sm),
    child: FiraSectionHeader(title: title),
  );
}

class DirectWideCard extends StatelessWidget {
  const DirectWideCard({
    super.key,
    required this.item,
    required this.width,
    required this.onTap,
  });

  final FiraDirectMediaItem item;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final progress = item.progressFraction;
    final sub = item.seriesName?.isNotEmpty ?? false
        ? [
            item.seriesName!,
            if (item.seasonNo != null && item.episodeNo != null)
              'S${item.seasonNo!.toString().padLeft(2, '0')}E${item.episodeNo!.toString().padLeft(2, '0')}',
          ].join(' · ')
        : (item.subtitle ?? (item.year != null ? '${item.year}' : ''));

    return SizedBox(
      width: width,
      child: InkWell(
        key: Key('direct_item_${item.remoteId}'),
        borderRadius: BorderRadius.circular(FiraRadius.stillCard),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.stillCard),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(color: colors.surfaceVariant),
                      child: directNetImg(
                        item.backdropUrl ?? item.posterUrl,
                        Center(
                          child: Icon(
                            Icons.movie_outlined,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        cacheWidth: 540,
                      ),
                    ),
                    if (item.hdrBadge != null || item.resolutionBadge != null)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: FiraMetaTag(
                          label: item.hdrBadge ?? item.resolutionBadge!,
                        ),
                      ),
                    if (progress > 0.01) directProgressBar(colors, progress, 4),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (sub.isNotEmpty)
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tt.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

class DirectPosterCard extends StatelessWidget {
  const DirectPosterCard({
    super.key,
    required this.item,
    required this.onTap,
  });

  final FiraDirectMediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tt = Theme.of(context).textTheme;
    final badge = item.hdrBadge ?? item.resolutionBadge;

    return InkWell(
      key: Key('direct_item_${item.remoteId}'),
      borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [colors.surfaceVariant, colors.surfaceElevated],
                      ),
                    ),
                    child: directNetImg(
                      item.posterUrl,
                      Center(
                        child: Icon(
                          Icons.movie_creation_outlined,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      cacheWidth: 360,
                    ),
                  ),
                  if (item.isWatched)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: FiraPalette.oledBackground.withValues(
                            alpha: 0.78,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  if (badge != null)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: FiraMetaTag(label: badge),
                    ),
                  if (item.progressFraction > 0.02 && !item.isWatched)
                    directProgressBar(colors, item.progressFraction, 3),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodySmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          Text(
            [
              if (item.year != null) '${item.year}',
              if ((item.rating ?? 0) > 0) '★ ${item.rating!.toStringAsFixed(1)}',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.labelSmall?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class DirectHomeSkeleton extends StatelessWidget {
  const DirectHomeSkeleton({super.key, required this.gutter});

  final double gutter;

  @override
  Widget build(BuildContext context) {
    final c = context.firaColors.surfaceVariant.withValues(alpha: 0.7);
    Widget box(double w, double h, double r) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    Widget row(int n, double w, double h, double r) => SizedBox(
      height: h,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: n,
        separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
        itemBuilder: (_, _) => box(w, h, r),
      ),
    );
    return ListView(
      padding: EdgeInsets.all(gutter),
      children: [
        Align(alignment: Alignment.centerLeft, child: box(160, 18, FiraRadius.xs)),
        const SizedBox(height: FiraSpacing.sm),
        row(3, 248, 150, FiraRadius.stillCard),
        const SizedBox(height: FiraSpacing.xl),
        Align(alignment: Alignment.centerLeft, child: box(140, 18, FiraRadius.xs)),
        const SizedBox(height: FiraSpacing.sm),
        row(5, 132, 200, FiraRadius.posterGrid),
      ],
    );
  }
}

class DirectPosterSkeleton extends StatelessWidget {
  const DirectPosterSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.firaColors.surfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
            ),
            child: const SizedBox.expand(),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          height: 12,
          width: 96,
          decoration: BoxDecoration(
            color: c.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(FiraRadius.xs),
          ),
        ),
      ],
    );
  }
}
