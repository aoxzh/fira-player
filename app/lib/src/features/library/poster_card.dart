// 2026 影院无边框 2:3 电影海报卡片（1.04× 悬停轻浮 + 细微高光描边）与 16:9 宽屏继续观看 / 下一集卡片。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

/// 2:3 无边框影院海报卡片（支持 1.04× 悬停微浮、右上角克制微标签与 2 行干净排版）。
class PosterCard extends StatefulWidget {
  const PosterCard({super.key, required this.item, required this.onTap});

  final FiraMediaItem item;
  final VoidCallback onTap;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    // Keep at most ONE subtle top-right micro-tag (no badge soup!)
    final cornerBadge = item.hdrBadge ?? item.resolutionBadge;

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AnimatedScale(
                  scale: _hovered ? 1.04 : 1.0,
                  duration: FiraDurations.fast,
                  curve: Curves.easeOutCubic,
                  child: AnimatedContainer(
                    duration: FiraDurations.fast,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(
                        FiraRadius.posterGrid,
                      ),
                      boxShadow: _hovered
                          ? [
                              BoxShadow(
                                color: FiraPalette.oledBackground.withValues(
                                  alpha: 0.65,
                                ),
                                blurRadius: 24,
                                offset: const Offset(0, 12),
                              ),
                            ]
                          : [
                              BoxShadow(
                                color: FiraPalette.oledBackground.withValues(
                                  alpha: 0.35,
                                ),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        FiraRadius.posterGrid,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _PosterArtwork(item: item),
                          if (cornerBadge != null)
                            Positioned(
                              top: FiraSpacing.sm,
                              right: FiraSpacing.sm,
                              child: TechBadge(
                                label: cornerBadge,
                                tone: item.hdrBadge != null
                                    ? TechBadgeTone.gold
                                    : TechBadgeTone.neutral,
                              ),
                            ),
                          // Subtle hover play affordance
                          AnimatedOpacity(
                            opacity: _hovered ? 1.0 : 0.0,
                            duration: FiraDurations.fast,
                            child: ColoredBox(
                              color: FiraPalette.oledBackground.withValues(
                                alpha: 0.28,
                              ),
                              child: Center(
                                child: Container(
                                  width: 44,
                                  height: 44,
                                  decoration: const BoxDecoration(
                                    color: FiraPalette.cinemaWhiteButton,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.play_arrow_rounded,
                                    color: FiraPalette.cinemaWhiteInk,
                                    size: 26,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Specular white @ 8% hairline rim
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.posterGrid,
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(
                                    alpha: _hovered ? 0.22 : 0.08,
                                  ),
                                  width: 0.75,
                                ),
                              ),
                            ),
                          ),
                          if (item.progressFraction > 0 && !item.isWatched)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: LinearProgressIndicator(
                                value: item.progressFraction,
                                minHeight: 3,
                                backgroundColor: FiraPalette.oledBackground
                                    .withValues(alpha: 0.6),
                                valueColor: AlwaysStoppedAnimation(
                                  colors.accent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _subtitleOf(item),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _subtitleOf(FiraMediaItem m) {
    final parts = <String>[];
    if (m.year != null) parts.add('${m.year}');
    if (m.rating != null && m.rating! > 0) {
      parts.add('★ ${m.rating!.toStringAsFixed(1)}');
    } else if (m.kind == 'series' && m.childCount > 0) {
      parts.add('${m.childCount} EP');
    } else if (m.videoCodec != null && m.videoCodec!.isNotEmpty) {
      parts.add(m.videoCodec!.toUpperCase());
    }
    return parts.isEmpty ? m.kind.toUpperCase() : parts.join(' · ');
  }
}

/// 16:9 宽屏「继续观看 / 下一集」剧照卡片（Infuse / Apple TV 横幅观影节奏）。
class ContinueWatchingCard extends StatefulWidget {
  const ContinueWatchingCard({
    super.key,
    required this.item,
    required this.onTap,
    this.badgeText,
    this.subtitleOverride,
  });

  final FiraMediaItem item;
  final VoidCallback onTap;
  final String? badgeText;
  final String? subtitleOverride;

  @override
  State<ContinueWatchingCard> createState() => _ContinueWatchingCardState();
}

class _ContinueWatchingCardState extends State<ContinueWatchingCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final epTag =
        widget.badgeText ??
        (item.seasonNo != null && item.episodeNo != null
            ? 'S${item.seasonNo.toString().padLeft(2, '0')}E${item.episodeNo.toString().padLeft(2, '0')}'
            : null);

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          width: FiraSizes.stillCardWidth,
          child: GestureDetector(
            onTap: widget.onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: AnimatedScale(
                    scale: _hovered ? 1.03 : 1.0,
                    duration: FiraDurations.fast,
                    curve: Curves.easeOutCubic,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(FiraRadius.stillCard),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _PosterArtwork(item: item, preferBackdrop: true),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  FiraPalette.oledBackground.withValues(
                                    alpha: 0.72,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (epTag != null)
                            Positioned(
                              top: FiraSpacing.sm,
                              left: FiraSpacing.sm,
                              child: TechBadge(label: epTag),
                            ),
                          Center(
                            child: AnimatedOpacity(
                              opacity: _hovered ? 1.0 : 0.85,
                              duration: FiraDurations.fast,
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: _hovered
                                      ? FiraPalette.cinemaWhiteButton
                                      : FiraPalette.oledBackground.withValues(
                                          alpha: 0.65,
                                        ),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.25),
                                    width: 0.75,
                                  ),
                                ),
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color: _hovered
                                      ? FiraPalette.cinemaWhiteInk
                                      : FiraPalette.cinemaWhiteButton,
                                  size: 26,
                                ),
                              ),
                            ),
                          ),
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.stillCard,
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(
                                    alpha: _hovered ? 0.22 : 0.08,
                                  ),
                                  width: 0.75,
                                ),
                              ),
                            ),
                          ),
                          if (item.progressFraction > 0 && !item.isWatched)
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: LinearProgressIndicator(
                                value: item.progressFraction,
                                minHeight: 3,
                                backgroundColor: Colors.white24,
                                valueColor: AlwaysStoppedAnimation(
                                  colors.accent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.subtitleOverride != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitleOverride!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PosterArtwork extends StatelessWidget {
  const _PosterArtwork({required this.item, this.preferBackdrop = false});

  final FiraMediaItem item;
  final bool preferBackdrop;

  @override
  Widget build(BuildContext context) {
    final path = preferBackdrop
        ? (item.backdropPath ?? item.posterPath)
        : (item.posterPath ?? item.backdropPath);
    final trimmed = path?.trim() ?? '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        cacheWidth: preferBackdrop ? 640 : 400,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildPlaceholder(),
      );
    }
    if (trimmed.isNotEmpty) {
      return Image.file(
        File(trimmed),
        fit: BoxFit.cover,
        cacheWidth: preferBackdrop ? 640 : 400,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildPlaceholder(),
      );
    }
    return _buildPlaceholder();
  }

  Widget _buildPlaceholder() {
    final hash = item.title.hashCode.abs();
    final hueShift = (hash % 36) - 18;
    final top = HSLColor.fromAHSL(
      1,
      (236 + hueShift) % 360,
      0.22,
      0.11,
    ).toColor();
    final bottom = HSLColor.fromAHSL(
      1,
      (20 + (hueShift ~/ 2)) % 360,
      0.38,
      0.16,
    ).toColor();

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.md),
          child: Text(
            item.title,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: FiraPalette.cinemaWhiteButton.withValues(alpha: 0.72),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
