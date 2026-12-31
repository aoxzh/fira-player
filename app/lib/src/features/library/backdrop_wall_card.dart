// 16:9 Horizontal Backdrop Wall card & responsive grid sizing (FNTV P2 #13).
//
// Displays backdrop/fanart (with graceful poster fallback), multi-stop cinema
// gradient scrim, title, year/rating, resolution/HDR format badges, watched or
// unwatched episode badge, and watch progress bar, wrapped in [TvFocusableCard]
// for full TV D-Pad and keyboard accessibility.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import '../settings/poster_card_appearance_card.dart';
import 'library_state.dart';

/// Strict 16:9 widescreen aspect ratio for the Library Backdrop Wall.
const double kLibraryBackdropAspectRatio = 16 / 9;

/// Responsive `maxCrossAxisExtent` for the 16:9 Backdrop Wall across screen
/// classes and user density presets:
/// - compact (phone): 1–2 columns;
/// - medium (foldable / small tablet): 2–3 columns;
/// - expanded (tablet): 3–4 columns;
/// - large / extraLarge (desktop / TV): 3–6 columns.
double resolveAdaptiveBackdropGridExtent(
  FiraAdaptiveInfo adaptive,
  LibraryGridDensity density,
) => switch (adaptive.widthClass) {
  WindowWidthClass.compact => switch (density) {
    LibraryGridDensity.compact => 210.0,
    LibraryGridDensity.standard => 320.0,
    LibraryGridDensity.large => 420.0,
  },
  WindowWidthClass.medium => switch (density) {
    LibraryGridDensity.compact => 240.0,
    LibraryGridDensity.standard => 300.0,
    LibraryGridDensity.large => 380.0,
  },
  WindowWidthClass.expanded => switch (density) {
    LibraryGridDensity.compact => 260.0,
    LibraryGridDensity.standard => 320.0,
    LibraryGridDensity.large => 420.0,
  },
  WindowWidthClass.large || WindowWidthClass.extraLarge => switch (density) {
    LibraryGridDensity.compact => 280.0,
    LibraryGridDensity.standard => 350.0,
    LibraryGridDensity.large => 440.0,
  },
};

/// Crisp, TV-DPAD-focusable 16:9 landscape card for Library Backdrop Wall mode.
class LibraryBackdropCard extends StatelessWidget {
  const LibraryBackdropCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onSecondaryTapUp,
    this.onLongPress,
    this.onFocusChange,
    this.autofocus = false,
    this.displayPrefs = PosterCardDisplayPrefs.defaults,
  });

  final FiraMediaItem item;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onSecondaryTapUp;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final bool autofocus;
  final PosterCardDisplayPrefs displayPrefs;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final uiProfile = context.uiProfile;
    final textTheme = Theme.of(context).textTheme;
    final isEpisodic = item.kind == 'series' || item.kind == 'anime';
    final hasProgress = item.progressFraction > 0 && !item.isWatched;

    final formatBadges = displayPrefs.showFormatBadge
        ? <String>[
            if (item.resolutionBadge != null &&
                item.resolutionBadge!.trim().isNotEmpty)
              item.resolutionBadge!.trim(),
            if (item.hdrBadge != null &&
                item.hdrBadge!.trim().isNotEmpty &&
                item.hdrBadge!.trim().toUpperCase() != 'SDR')
              item.hdrBadge!.trim(),
          ]
        : const <String>[];

    final badgeInset = FiraSpacing.sm;
    final concentricBadgeRadius = FiraRadius.concentricBorderRadius(
      FiraRadius.stillCard,
      badgeInset,
    );

    final metaParts = <String>[
      if (item.year != null) '${item.year}',
      if (item.videoCodec != null && item.videoCodec!.trim().isNotEmpty)
        item.videoCodec!.trim().toUpperCase(),
    ];

    final cardVisual = ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.stillCard),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _BackdropArtwork(item: item),
          // Cinema bottom gradient scrim ensuring high-contrast white metadata.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.42, 0.74, 1.0],
                colors: [
                  FiraPalette.oledBackground.withValues(alpha: 0.16),
                  Colors.transparent,
                  FiraPalette.oledBackground.withValues(alpha: 0.56),
                  FiraPalette.oledBackground.withValues(alpha: 0.90),
                ],
              ),
            ),
          ),
          // Top-left watched checkmark or unwatched episode count pill.
          if (displayPrefs.showWatchedBadge && item.isWatched)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: FiraCinemaOverlayBadge(
                key: Key('backdrop_watched_badge_${item.id}'),
                icon: Icons.check_rounded,
                iconSize: 13,
                opacity: 0.80,
                borderRadius: concentricBadgeRadius,
                padding: const EdgeInsets.all(4),
              ),
            )
          else if (displayPrefs.showWatchedBadge &&
              isEpisodic &&
              item.childCount > 0)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: FiraCinemaOverlayBadge(
                key: Key('backdrop_unwatched_pill_${item.id}'),
                label: '${item.childCount}',
                opacity: 0.82,
                borderRadius: concentricBadgeRadius,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.xs + 3,
                  vertical: 2.5,
                ),
              ),
            )
          else if (displayPrefs.showRatingBadge &&
              item.rating != null &&
              item.rating! > 0)
            Positioned(
              top: badgeInset,
              left: badgeInset,
              child: FiraCinemaOverlayBadge(
                key: Key('backdrop_rating_badge_${item.id}'),
                icon: Icons.star_rounded,
                iconSize: 11,
                label: item.rating!.toStringAsFixed(1),
                opacity: 0.84,
                borderRadius: concentricBadgeRadius,
              ),
            ),
          // Top-right resolution & HDR format badges.
          if (formatBadges.isNotEmpty)
            Positioned(
              top: badgeInset,
              right: badgeInset,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < formatBadges.length; i++) ...[
                    if (i > 0) const SizedBox(width: FiraSpacing.xs),
                    FiraCinemaOverlayBadge(
                      key: Key('backdrop_badge_${item.id}_$i'),
                      label: formatBadges[i],
                      opacity: 0.80,
                    ),
                  ],
                ],
              ),
            ),
          // Bottom title, year/rating/codec metadata row.
          if (displayPrefs.showCardTitles)
            Positioned(
            left: FiraSpacing.md,
            right: FiraSpacing.md,
            bottom: hasProgress ? FiraSpacing.sm + 4 : FiraSpacing.sm + 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    color: FiraPalette.cinemaWhiteButton,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    shadows: [
                      Shadow(
                        color: FiraPalette.oledBackground.withValues(
                          alpha: 0.70,
                        ),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
                if (metaParts.isNotEmpty ||
                    (item.rating != null && item.rating! > 0)) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (item.rating != null && item.rating! > 0) ...[
                        Icon(
                          Icons.star_rounded,
                          size: 13,
                          color: colors.flameGold,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          item.rating!.toStringAsFixed(1),
                          style: textTheme.labelSmall?.copyWith(
                            color: FiraPalette.cinemaWhiteButton.withValues(
                              alpha: 0.92,
                            ),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (metaParts.isNotEmpty)
                          Text(
                            ' · ',
                            style: textTheme.labelSmall?.copyWith(
                              color: FiraPalette.cinemaWhiteButton.withValues(
                                alpha: 0.65,
                              ),
                            ),
                          ),
                      ],
                      if (metaParts.isNotEmpty)
                        Expanded(
                          child: Text(
                            metaParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              color: FiraPalette.cinemaWhiteButton.withValues(
                                alpha: 0.80,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          // Bottom-edge watch progress bar.
          if (hasProgress)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                key: Key('backdrop_progress_${item.id}'),
                height: 3.5,
                color: FiraPalette.oledBackground.withValues(alpha: 0.55),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: item.progressFraction,
                  child: ColoredBox(color: colors.accent),
                ),
              ),
            ),
        ],
      ),
    );

    return RepaintBoundary(
      child: CallbackShortcuts(
        bindings: onLongPress != null
            ? <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.contextMenu):
                    onLongPress!,
              }
            : const <ShortcutActivator, VoidCallback>{},
        child: GestureDetector(
          onSecondaryTapUp: onSecondaryTapUp != null
              ? (details) => onSecondaryTapUp!(details.globalPosition)
              : null,
          onLongPress: onLongPress,
          child: TvFocusableCard(
            key: Key('library_backdrop_card_${item.id}'),
            autofocus: autofocus,
            borderRadius: FiraRadius.stillCard,
            focusedScale: uiProfile.focusScale,
            useGoldRing: uiProfile.isTv,
            semanticLabel: item.title,
            onActivate: onTap,
            onFocusChange: onFocusChange,
            child: AspectRatio(
              aspectRatio: kLibraryBackdropAspectRatio,
              child: cardVisual,
            ),
          ),
        ),
      ),
    );
  }
}

class _BackdropArtwork extends StatelessWidget {
  const _BackdropArtwork({required this.item});

  final FiraMediaItem item;

  String? _primaryArtworkPath() {
    final backdrop = item.backdropPath?.trim();
    if (backdrop != null && backdrop.isNotEmpty) return backdrop;
    final poster = item.posterPath?.trim();
    if (poster != null && poster.isNotEmpty) return poster;
    return null;
  }

  String? _fallbackPosterPath() {
    final backdrop = item.backdropPath?.trim();
    final poster = item.posterPath?.trim();
    if (backdrop != null &&
        backdrop.isNotEmpty &&
        poster != null &&
        poster.isNotEmpty &&
        poster != backdrop) {
      return poster;
    }
    return null;
  }

  Widget _buildImage(
    BuildContext context,
    String path, {
    required Widget Function() onError,
  }) {
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final cacheW = isMobile ? 480 : 640;
    final quality = isMobile ? FilterQuality.low : FilterQuality.medium;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Image.network(
        path,
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        gaplessPlayback: true,
        filterQuality: quality,
        errorBuilder: (_, _, _) => onError(),
      );
    }
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: cacheW,
      gaplessPlayback: true,
      filterQuality: quality,
      errorBuilder: (_, _, _) => onError(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final primary = _primaryArtworkPath();
    if (primary == null) return _buildGradientPlaceholder();
    final fallbackPoster = _fallbackPosterPath();
    return _buildImage(
      context,
      primary,
      onError: () {
        if (fallbackPoster != null) {
          return _buildImage(
            context,
            fallbackPoster,
            onError: _buildGradientPlaceholder,
          );
        }
        return _buildGradientPlaceholder();
      },
    );
  }

  Widget _buildGradientPlaceholder() {
    final hash = item.title.hashCode.abs();
    final hueShift = (hash % 36) - 18;
    final top = HSLColor.fromAHSL(
      1,
      (236 + hueShift) % 360,
      0.24,
      0.13,
    ).toColor();
    final bottom = HSLColor.fromAHSL(
      1,
      (20 + (hueShift ~/ 2)) % 360,
      0.40,
      0.19,
    ).toColor();

    return DecoratedBox(
      key: Key('backdrop_placeholder_${item.id}'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
    );
  }
}
