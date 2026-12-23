// 海报墙电影/剧集卡片与继续观看横幅剧照卡片。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

/// 2:3 电影与剧集海报卡片。
class PosterCard extends StatelessWidget {
  const PosterCard({super.key, required this.item, required this.onTap});

  final FiraMediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return RepaintBoundary(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _PosterArtwork(item: item),
                  // 顶部技术规格徽章（4K / DV / HDR10）
                  Positioned(
                    top: FiraSpacing.sm,
                    left: FiraSpacing.sm,
                    right: FiraSpacing.sm,
                    child: Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        if (item.resolutionBadge != null)
                          TechBadge(
                            label: item.resolutionBadge!,
                            tone: TechBadgeTone.cyan,
                          ),
                        if (item.hdrBadge != null)
                          TechBadge(
                            label: item.hdrBadge!,
                            tone: TechBadgeTone.gold,
                          ),
                      ],
                    ),
                  ),
                  // 底部观看进度条
                  if (item.progressFraction > 0 && !item.isWatched)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: item.progressFraction,
                        minHeight: 3.5,
                        backgroundColor: Colors.black54,
                        valueColor: AlwaysStoppedAnimation(colors.accent),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            _subtitleOf(item),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
      ),
    );
  }

  String _subtitleOf(FiraMediaItem m) {
    final parts = <String>[];
    if (m.year != null) parts.add('${m.year}');
    if (m.kind == 'series' && m.childCount > 0) {
      parts.add('${m.childCount} EP');
    } else if (m.videoCodec != null && m.videoCodec!.isNotEmpty) {
      parts.add(m.videoCodec!.toUpperCase());
    }
    return parts.isEmpty ? m.kind.toUpperCase() : parts.join(' · ');
  }
}

/// 16:9「继续观看」剧照进度卡片。
class ContinueWatchingCard extends StatelessWidget {
  const ContinueWatchingCard({
    super.key,
    required this.item,
    required this.onTap,
  });

  final FiraMediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return RepaintBoundary(
      child: SizedBox(
        width: FiraSizes.stillCardWidth,
        child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(FiraRadius.stillCard),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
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
                            FiraPalette.oledBackground.withValues(alpha: 0.73),
                          ],
                        ),
                      ),
                    ),
                    Center(
                      child: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: colors.accent.withValues(alpha: 0.9),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: item.progressFraction,
                        minHeight: 4,
                        backgroundColor: Colors.white24,
                        valueColor: AlwaysStoppedAnimation(colors.accent),
                      ),
                    ),
                  ],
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
          ],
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
    if (path != null && path.isNotEmpty) {
      // 严禁在 build() 中同步调用 File.existsSync() 造成滚动掉帧，交由 Image.file 异步解码并兜底占位。
      return Image.file(
        File(path),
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

    // 确定性焰夜渐变海报占位（按片名哈希生成层次感，避免枯燥灰块）
    final hash = item.title.hashCode.abs();
    final hueShift = (hash % 36) - 18;
    final top = HSLColor.fromAHSL(
      1,
      (248 + hueShift) % 360,
      0.34,
      0.14,
    ).toColor();
    final bottom = HSLColor.fromAHSL(
      1,
      (16 + (hueShift ~/ 2)) % 360,
      0.62,
      0.22,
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                item.kind == 'series'
                    ? Icons.live_tv_rounded
                    : Icons.movie_creation_outlined,
                color: Colors.white.withValues(alpha: 0.72),
                size: 32,
              ),
              const SizedBox(height: FiraSpacing.sm),
              Text(
                item.title,
                maxLines: 3,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
