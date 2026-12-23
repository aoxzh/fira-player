// 首页全幅影院 Hero 轮播横幅（类似 Infuse / Apple TV 顶部推荐舞台）。

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

/// 首页顶部影院推荐 Hero 轮播横幅。
class HomeHeroBanner extends StatefulWidget {
  const HomeHeroBanner({
    super.key,
    required this.items,
    required this.onPlay,
    required this.onOpenDetail,
  });

  final List<FiraMediaItem> items;
  final ValueChanged<FiraMediaItem> onPlay;
  final ValueChanged<FiraMediaItem> onOpenDetail;

  @override
  State<HomeHeroBanner> createState() => _HomeHeroBannerState();
}

class _HomeHeroBannerState extends State<HomeHeroBanner> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final featured = _pickFeatured(widget.items);
    if (featured.isEmpty) return const SizedBox.shrink();
    final currentIdx = _index % featured.length;
    final item = featured[currentIdx];
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final artPath = item.backdropPath ?? item.posterPath;

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        child: SizedBox(
          height: 300,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (artPath != null && artPath.isNotEmpty)
                Image.file(
                  File(artPath),
                  fit: BoxFit.cover,
                  cacheWidth: 1280,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => _HeroFallbackBg(seed: item.title),
                )
              else
                _HeroFallbackBg(seed: item.title),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Color(0xE80A080C),
                      Color(0x990A080C),
                      Color(0x330A080C),
                    ],
                  ),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xDC0A080C)],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(FiraSpacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TechBadge(
                          label: item.kind == 'series'
                              ? (zh ? '精选剧集' : 'FEATURED SERIES')
                              : (zh ? '精选电影' : 'FEATURED MOVIE'),
                          tone: TechBadgeTone.flame,
                        ),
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
                        if (item.rating != null && item.rating! > 0)
                          TechBadge(
                            label: '★ ${item.rating!.toStringAsFixed(1)}',
                            tone: TechBadgeTone.gold,
                          ),
                        if (item.year != null)
                          Text(
                            '${item.year}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (item.overview != null &&
                        item.overview!.trim().isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Text(
                          item.overview!.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13.5,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: FiraSpacing.md),
                    Row(
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: FiraPalette.darkAccent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => widget.onPlay(item),
                          icon: const Icon(Icons.play_arrow_rounded, size: 20),
                          label: Text(
                            item.positionMs > 0 && !item.isWatched
                                ? l10n.actionResume
                                : l10n.actionPlay,
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.35),
                            ),
                          ),
                          onPressed: () => widget.onOpenDetail(item),
                          icon: const Icon(Icons.info_outline_rounded, size: 18),
                          label: Text(zh ? '查看详情' : 'Details'),
                        ),
                        const Spacer(),
                        if (featured.length > 1)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (int i = 0; i < featured.length; i++)
                                GestureDetector(
                                  onTap: () => setState(() => _index = i),
                                  child: Container(
                                    width: i == currentIdx ? 20 : 7,
                                    height: 7,
                                    margin: const EdgeInsets.only(left: 5),
                                    decoration: BoxDecoration(
                                      color: i == currentIdx
                                          ? FiraPalette.darkAccent
                                          : Colors.white38,
                                      borderRadius: BorderRadius.circular(
                                        FiraRadius.pill,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<FiraMediaItem> _pickFeatured(List<FiraMediaItem> all) {
    final ranked = all.toList()
      ..sort((a, b) {
        int score(FiraMediaItem m) {
          var s = 0;
          if (m.backdropPath != null && m.backdropPath!.isNotEmpty) s += 4;
          if (m.overview != null && m.overview!.trim().isNotEmpty) s += 3;
          if (m.hdrBadge != null) s += 2;
          if (m.resolutionBadge == '4K') s += 2;
          if ((m.rating ?? 0) >= 8.0) s += 2;
          return s;
        }

        return score(b).compareTo(score(a));
      });
    return ranked.take(5).toList();
  }
}

class _HeroFallbackBg extends StatelessWidget {
  const _HeroFallbackBg({required this.seed});
  final String seed;

  @override
  Widget build(BuildContext context) {
    final hueShift = (seed.hashCode.abs() % 40) - 20;
    final left = HSLColor.fromAHSL(1, (250 + hueShift) % 360, 0.38, 0.16).toColor();
    final right = HSLColor.fromAHSL(1, (18 + hueShift) % 360, 0.68, 0.24).toColor();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [left, right],
        ),
      ),
    );
  }
}
