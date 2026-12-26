// Modular visual helpers shared by the Private Vault and Online NSFW hub:
// - Discreet blurred poster thumbnail widget (respects blurThumbnails toggle)
// - Local Private Vault poster card and facet pill strip

import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../theme/theme.dart';

/// Reduced Gaussian blur sigma applied to downscaled blurred thumbnails for
/// identical discreet obscurity at a fraction of the GPU fragment cost.
const double kNsfwBlurSigma = 7.0;

/// Downscaled decode width for blurred poster thumbnails (`64–96px`).
const int kNsfwBlurredCacheWidth = 80;

/// Network/file poster thumbnail that cleanly applies discreet `ImageFilter.blur`
/// when [blurThumbnail] is enabled.
class NsfwDiscreetPosterThumb extends StatelessWidget {
  const NsfwDiscreetPosterThumb({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    required this.blurThumbnail,
    this.blurLayerKey,
    this.fallbackLabel,
  });

  final String? url;
  final double width;
  final double height;
  final bool blurThumbnail;
  final Key? blurLayerKey;
  final String? fallbackLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final hasUrl = url != null && url!.trim().isNotEmpty;

    Widget fallback() => ColoredBox(
      color: colors.surfaceVariant,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.xs),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.movie_outlined,
                  color: colors.onSurfaceVariant,
                  size: height < 64 ? 18 : 22,
                ),
                if (height >= 64 &&
                    fallbackLabel != null &&
                    fallbackLabel!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width - 8),
                    child: Text(
                      fallbackLabel!.trim(),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontSize: 9.5,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    Widget image = hasUrl
        ? Image.network(
            url!.trim(),
            width: width,
            height: height,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.low,
            cacheWidth: blurThumbnail
                ? width.round().clamp(64, 96)
                : (width * 2).round().clamp(160, 360),
            errorBuilder: (_, _, _) => fallback(),
          )
        : fallback();

    if (blurThumbnail) {
      image = ImageFiltered(
        key: blurLayerKey,
        imageFilter: ImageFilter.blur(
          sigmaX: kNsfwBlurSigma,
          sigmaY: kNsfwBlurSigma,
        ),
        child: image,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.control),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.control),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            if (blurThumbnail)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: FiraPalette.oledBackground.withValues(alpha: 0.62),
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  child: const Icon(
                    Icons.visibility_off_outlined,
                    size: 16,
                    color: FiraPalette.cinemaWhiteButton,
                  ),
                ),
              ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(color: colors.hairlineBorder, width: 0.75),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal scrollable facet pill strip for Private Vault (Performers / Studios / Series).
class NsfwFacetPillStrip extends StatelessWidget {
  const NsfwFacetPillStrip({
    super.key,
    required this.label,
    required this.entries,
    required this.selectedName,
    required this.pillKeyPrefix,
    required this.onSelect,
  });

  final String label;
  final List<FiraNsfwFacetCount> entries;
  final String? selectedName;
  final String pillKeyPrefix;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(top: FiraSpacing.xs),
      child: Row(
        children: [
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < entries.length; i++) ...[
                    if (i > 0) const SizedBox(width: FiraSpacing.xs),
                    ChoiceChip(
                      key: Key('$pillKeyPrefix${entries[i].name}'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text('${entries[i].name} (${entries[i].count})'),
                      selected: selectedName == entries[i].name,
                      onSelected: (_) => onSelect(entries[i].name),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Local Private Vault poster card with release-code badges, discreet blur, and context actions.
class NsfwVaultPosterCard extends StatelessWidget {
  const NsfwVaultPosterCard({
    super.key,
    required this.entry,
    required this.blurThumbnail,
    required this.onTap,
    required this.onOpenActions,
  });

  final FiraNsfwMediaItem entry;
  final bool blurThumbnail;
  final VoidCallback onTap;
  final VoidCallback onOpenActions;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final item = entry.item;

    final tags = <String>[
      if (entry.releaseCode != null && entry.releaseCode!.trim().isNotEmpty)
        entry.releaseCode!.trim(),
      if (entry.subtitledC) '-C',
      if (entry.uncensoredU) '-U',
      if (entry.subkind.toLowerCase() == 'ova') 'OVA',
    ];

    final subtitleParts = <String>[
      if (entry.studioName != null && entry.studioName!.trim().isNotEmpty)
        entry.studioName!.trim(),
      if (entry.actors.isNotEmpty) entry.actors.first,
      if (item.year != null) '${item.year}',
    ];

    Widget artwork = _VaultPosterArtwork(
      path: item.posterPath ?? item.backdropPath,
      fallbackLabel: entry.releaseCode ?? item.title,
      blurThumbnail: blurThumbnail,
    );

    if (blurThumbnail) {
      artwork = ImageFiltered(
        key: Key('nsfw_vault_blur_layer_${item.id}'),
        imageFilter: ImageFilter.blur(
          sigmaX: kNsfwBlurSigma,
          sigmaY: kNsfwBlurSigma,
        ),
        child: artwork,
      );
    }

    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          onTap();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.contextMenu) {
          onOpenActions();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onOpenActions,
        onSecondaryTapUp: (_) => onOpenActions(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    artwork,
                    if (blurThumbnail)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(FiraSpacing.sm),
                          decoration: BoxDecoration(
                            color: FiraPalette.oledBackground.withValues(
                              alpha: 0.62,
                            ),
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.hairlineBorder),
                          ),
                          child: const Icon(
                            Icons.visibility_off_outlined,
                            size: 18,
                            color: FiraPalette.cinemaWhiteButton,
                          ),
                        ),
                      ),
                    Positioned(
                      top: FiraSpacing.xs,
                      right: FiraSpacing.xs,
                      child: Material(
                        color: FiraPalette.oledBackground.withValues(
                          alpha: 0.72,
                        ),
                        borderRadius: BorderRadius.circular(FiraRadius.tag),
                        child: InkWell(
                          key: Key('nsfw_vault_card_menu_${item.id}'),
                          borderRadius: BorderRadius.circular(FiraRadius.tag),
                          onTap: onOpenActions,
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              Icons.more_horiz_rounded,
                              size: 16,
                              color: FiraPalette.cinemaWhiteButton,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            FiraRadius.posterGrid,
                          ),
                          border: Border.all(
                            color: colors.hairlineBorder,
                            width: 0.75,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs + 2),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final tag in tags.take(3)) FiraMetaTag(label: tag),
                ],
              ),
            ],
            const SizedBox(height: FiraSpacing.xs),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            if (subtitleParts.isNotEmpty)
              Text(
                subtitleParts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _VaultPosterArtwork extends StatelessWidget {
  const _VaultPosterArtwork({
    required this.path,
    required this.fallbackLabel,
    required this.blurThumbnail,
  });

  final String? path;
  final String fallbackLabel;
  final bool blurThumbnail;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final trimmed = path?.trim() ?? '';

    Widget fallback() => ColoredBox(
      color: colors.surfaceVariant,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.movie_outlined,
                size: 28,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(height: FiraSpacing.xs),
              Text(
                fallbackLabel,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (trimmed.isEmpty) return fallback();
    final targetCacheWidth = blurThumbnail ? kNsfwBlurredCacheWidth : 420;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        cacheWidth: targetCacheWidth,
        errorBuilder: (_, _, _) => fallback(),
      );
    }
    return Image.file(
      File(trimmed),
      fit: BoxFit.cover,
      filterQuality: FilterQuality.low,
      cacheWidth: targetCacheWidth,
      errorBuilder: (_, _, _) => fallback(),
    );
  }
}
