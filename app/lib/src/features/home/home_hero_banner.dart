// 2026 影院无边框全幅 Hero 舞台（Apple TV+ / Infuse 8 视觉：全宽无缝暗角融入画布、
// 自动轮播（悬停/交互/减少动态效果暂停）、悬停左右玻璃翻页箭头、高对比双色主题适配）。

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import 'home_hero_extras.dart';

/// 根据窗口宽度与高度分级计算影院 Hero 舞台自适应高度。
double resolveHomeHeroHeight(FiraAdaptiveInfo adaptive) {
  final screenH = adaptive.size.height;
  if (adaptive.heightClass == WindowHeightClass.compact) {
    return (screenH * 0.56).clamp(220.0, 280.0);
  }
  return switch (adaptive.widthClass) {
    WindowWidthClass.compact => (screenH * 0.45).clamp(300.0, 380.0),
    WindowWidthClass.medium => (screenH * 0.40).clamp(280.0, 360.0),
    WindowWidthClass.expanded ||
    WindowWidthClass.large ||
    WindowWidthClass.extraLarge => (screenH * 0.52).clamp(340.0, 480.0),
  };
}

/// 首页顶部无边框全幅影院 Hero 轮播舞台。
class HomeHeroBanner extends StatefulWidget {
  const HomeHeroBanner({
    super.key,
    required this.items,
    required this.onPlay,
    required this.onOpenDetail,
    this.onToggleFavorite,
    this.clearlogoPathResolver,
    this.fullBleed = true,
    this.leadingTopAction,
    this.trailingTopAction,
    this.autoAdvanceInterval = const Duration(seconds: 8),
  });

  final List<FiraMediaItem> items;
  final ValueChanged<FiraMediaItem> onPlay;
  final ValueChanged<FiraMediaItem> onOpenDetail;
  final ValueChanged<FiraMediaItem>? onToggleFavorite;
  final String? Function(FiraMediaItem item)? clearlogoPathResolver;
  final bool fullBleed;
  final Widget? leadingTopAction;
  final Widget? trailingTopAction;

  /// 自动轮播间隔（默认 8s；设为 `null` 或非正值、单项或系统减弱动态效果时自动禁用）。
  final Duration? autoAdvanceInterval;

  @override
  State<HomeHeroBanner> createState() => _HomeHeroBannerState();
}

class _HomeHeroBannerState extends State<HomeHeroBanner> {
  int _index = 0;
  late List<FiraMediaItem> _featured;
  Timer? _autoAdvanceTimer;
  bool _hovered = false;
  bool _interacting = false;

  @override
  void initState() {
    super.initState();
    _featured = _pickFeatured(widget.items);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAutoAdvanceTimer();
  }

  @override
  void didUpdateWidget(covariant HomeHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items)) {
      _featured = _pickFeatured(widget.items);
      if (_featured.isNotEmpty) {
        _index = _index % _featured.length;
      } else {
        _index = 0;
      }
    }
    if (!identical(oldWidget.items, widget.items) ||
        oldWidget.autoAdvanceInterval != widget.autoAdvanceInterval) {
      _syncAutoAdvanceTimer();
    }
  }

  void _cancelAutoAdvanceTimer() {
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;
  }

  void _syncAutoAdvanceTimer() {
    _cancelAutoAdvanceTimer();
    if (!mounted) return;
    final interval = widget.autoAdvanceInterval;
    if (interval == null || interval <= Duration.zero) return;
    if (_featured.length <= 1) return;
    if (_hovered || _interacting) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (!TickerMode.valuesOf(context).enabled) return;

    _autoAdvanceTimer = Timer.periodic(interval, (_) {
      if (!mounted || _featured.length <= 1 || _hovered || _interacting) return;
      setState(() => _index = (_index + 1) % _featured.length);
    });
  }

  void _selectIndex(int next) {
    if (_featured.isEmpty) return;
    final normalized = ((next % _featured.length) + _featured.length) % _featured.length;
    if (_index != normalized) {
      setState(() => _index = normalized);
    }
    _syncAutoAdvanceTimer();
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
    _syncAutoAdvanceTimer();
  }

  void _setInteracting(bool value) {
    if (_interacting == value) return;
    _interacting = value;
    _syncAutoAdvanceTimer();
  }

  @override
  void dispose() {
    _cancelAutoAdvanceTimer();
    super.dispose();
  }

  String _heroL10n(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) {
    return switch (locale.languageCode) {
      'ja' => ja,
      'zh' =>
        (locale.scriptCode == 'Hant' ||
                locale.countryCode == 'TW' ||
                locale.countryCode == 'HK')
            ? zhHant
            : zhHans,
      _ => en,
    };
  }

  @override
  Widget build(BuildContext context) {
    final featured = _featured;
    if (featured.isEmpty) return const SizedBox.shrink();
    final currentIdx = _index % featured.length;
    final item = featured[currentIdx];
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDesktop = FiraMotion.isDesktopPlatform(context);
    final colors = context.firaColors;
    final canvasBg = Theme.of(context).scaffoldBackgroundColor;
    final artPath = item.backdropPath ?? item.posterPath;
    final adaptive = FiraAdaptiveInfo.of(context);
    final wide = adaptive.isExpandedOrLarger;
    final narrow = adaptive.size.width < 480;
    final shortHeight = adaptive.heightClass == WindowHeightClass.compact;
    final heroHeight = resolveHomeHeroHeight(adaptive);
    final horizontalPad = adaptive.horizontalGutter;
    final reduce = FiraMotion.reduceMotionOf(context);

    final metaParts = <String>[
      if (item.year != null) '${item.year}',
      if (item.rating != null && item.rating! > 0)
        '★ ${item.rating!.toStringAsFixed(1)}',
      if (item.kind == 'series' && item.childCount > 0)
        _heroL10n(
          locale,
          en: '${item.childCount} Episodes',
          zhHans: '${item.childCount} 集',
          zhHant: '${item.childCount} 集',
          ja: '全 ${item.childCount} 話',
        ),
    ];

    final isResuming = item.positionMs > 0 && !item.isWatched;
    final caption = isResuming
        ? _heroL10n(
            locale,
            en: 'Continue watching',
            zhHans: '继续观看',
            zhHant: '繼續觀看',
            ja: '視聴を再開',
          )
        : _heroL10n(
            locale,
            en: 'Featured',
            zhHans: '精选推荐',
            zhHant: '精選推薦',
            ja: 'おすすめ',
          );
    final backdropDuration = FiraMotion.resolveDuration(
      context,
      FiraDurations.slow,
    );

    final heroInk = colors.onSurface;
    final heroMutedInk = isDark
        ? colors.onSurface.withValues(alpha: 0.76)
        : colors.onSurfaceVariant;
    final detailsBg = isDark
        ? colors.glassSurface
        : colors.surfaceElevated.withValues(alpha: 0.88);
    final showEdgeArrows = isDesktop && featured.length > 1;

    Widget stage = SizedBox(
      key: const Key('home_hero_stage'),
      height: heroHeight,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: backdropDuration,
            switchInCurve: FiraCurves.cinema,
            switchOutCurve: FiraCurves.exit,
            child: SizedBox.expand(
              key: ValueKey('hero_bg_${item.id}_$currentIdx'),
              child: _buildBackdrop(artPath, item.title, isDark: isDark),
            ),
          ),
          // Left theatrical reading vignette (adapts cleanly to Dark/OLED and Warm Ivory Light)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const [0.0, 0.44, 0.78, 1.0],
                colors: isDark
                    ? [
                        canvasBg.withValues(alpha: 0.94),
                        canvasBg.withValues(alpha: 0.64),
                        canvasBg.withValues(alpha: 0.16),
                        Colors.transparent,
                      ]
                    : [
                        canvasBg.withValues(alpha: 0.97),
                        canvasBg.withValues(alpha: 0.86),
                        canvasBg.withValues(alpha: 0.34),
                        Colors.transparent,
                      ],
              ),
            ),
          ),
          // Seamless top-to-bottom vignette melting into canvas background
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.28, 0.74, 1.0],
                colors: isDark
                    ? [
                        canvasBg.withValues(alpha: 0.36),
                        Colors.transparent,
                        canvasBg.withValues(alpha: 0.80),
                        canvasBg,
                      ]
                    : [
                        canvasBg.withValues(alpha: 0.24),
                        Colors.transparent,
                        canvasBg.withValues(alpha: 0.88),
                        canvasBg,
                      ],
              ),
            ),
          ),
          if (widget.leadingTopAction != null || widget.trailingTopAction != null)
            Positioned(
              top: FiraSpacing.md,
              right: horizontalPad,
              left: horizontalPad,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  widget.leadingTopAction ?? const SizedBox.shrink(),
                  widget.trailingTopAction ?? const SizedBox.shrink(),
                ],
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              shortHeight
                  ? FiraSpacing.md
                  : (wide ? FiraSpacing.xl : FiraSpacing.lg),
              horizontalPad,
              shortHeight
                  ? FiraSpacing.md
                  : (wide ? FiraSpacing.xl : FiraSpacing.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                FiraAnimatedSwitch(
                  alignment: Alignment.bottomLeft,
                  duration: FiraDurations.normal,
                  slideOffset: const Offset(0, 0.04),
                  child: Column(
                    key: ValueKey('hero_meta_${item.id}_$currentIdx'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        caption,
                        style: TextStyle(
                          color: heroMutedInk,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      HomeHeroClearlogoTitle(
                        item: item,
                        wide: wide,
                        clearlogoPathOverride:
                            widget.clearlogoPathResolver?.call(item),
                        titleStyle:
                            (wide
                                    ? Theme.of(context).textTheme.displaySmall
                                    : Theme.of(
                                        context,
                                      ).textTheme.headlineMedium)
                                ?.copyWith(
                                  color: heroInk,
                                  fontWeight: FontWeight.w800,
                                  height: 1.08,
                                  shadows: isDark
                                      ? [
                                          Shadow(
                                            color: canvasBg.withValues(
                                              alpha: 0.55,
                                            ),
                                            blurRadius: 18,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : [
                                          Shadow(
                                            color: canvasBg.withValues(
                                              alpha: 0.85,
                                            ),
                                            blurRadius: 12,
                                          ),
                                        ],
                                ),
                      ),
                      const SizedBox(height: FiraSpacing.sm + 2),
                      Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (metaParts.isNotEmpty)
                            Text(
                              metaParts.join(' · '),
                              style: TextStyle(
                                color: heroInk.withValues(alpha: 0.86),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          if (item.resolutionBadge != null)
                            FiraMetaTag(label: item.resolutionBadge!),
                          if (item.hdrBadge != null)
                            FiraMetaTag(label: item.hdrBadge!),
                        ],
                      ),
                      if (isResuming && !shortHeight) ...[
                        SizedBox(height: !wide ? FiraSpacing.xs : FiraSpacing.sm),
                        HomeHeroResumeProgressStrip(
                          item: item,
                          mutedInk: heroMutedInk,
                        ),
                      ],
                      if (!shortHeight &&
                          item.overview != null &&
                          item.overview!.trim().isNotEmpty) ...[
                        SizedBox(
                          height: (!wide && isResuming)
                              ? FiraSpacing.xs + 2
                              : FiraSpacing.sm + 2,
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 540),
                          child: Text(
                            item.overview!.trim(),
                            maxLines: (heroHeight < 300 || (isResuming && !wide))
                                ? 1
                                : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: heroMutedInk,
                              fontSize: 14,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(
                  height: shortHeight || narrow
                      ? FiraSpacing.sm + 2
                      : FiraSpacing.lg,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs + 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          // High-contrast primary Play CTA (white in Dark, obsidian ink in Light)
                          FiraPressScale(
                            pressedScale: 0.97,
                            hoverScale: 1.02,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.control,
                            ),
                            child: FilledButton.icon(
                              key: const Key('hero_play_cta'),
                              style: FilledButton.styleFrom(
                                backgroundColor: colors.cinemaWhiteButton,
                                foregroundColor: colors.cinemaWhiteInk,
                                padding: EdgeInsets.symmetric(
                                  horizontal: narrow ? 16 : 24,
                                  vertical: narrow ? 10 : 12,
                                ),
                              ),
                              onPressed: () => widget.onPlay(item),
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 22,
                              ),
                              label: Text(
                                isResuming ? l10n.actionResume : l10n.actionPlay,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          // Frosted Details action with crisp contrast in both themes
                          FiraPressScale(
                            pressedScale: 0.97,
                            hoverScale: 1.02,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.control,
                            ),
                            child: OutlinedButton.icon(
                              key: const Key('hero_details_cta'),
                              style: OutlinedButton.styleFrom(
                                backgroundColor: detailsBg,
                                foregroundColor: heroInk,
                                side: BorderSide(color: colors.hairlineBorder),
                                padding: EdgeInsets.symmetric(
                                  horizontal: narrow ? 14 : 20,
                                  vertical: narrow ? 10 : 12,
                                ),
                              ),
                              onPressed: () => widget.onOpenDetail(item),
                              icon: const Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                              ),
                              label: Text(
                                _heroL10n(
                                  locale,
                                  en: 'Details',
                                  zhHans: '查看详情',
                                  zhHant: '查看詳情',
                                  ja: '詳細',
                                ),
                              ),
                            ),
                          ),
                          if (widget.onToggleFavorite != null)
                            Tooltip(
                              message: FiraLocaleText.resolve(
                                locale,
                                en: item.isFavorite
                                    ? 'Remove from Favorites'
                                    : 'Add to Favorites',
                                zhHans: item.isFavorite ? '取消收藏' : '加入收藏',
                                zhHant: item.isFavorite ? '取消收藏' : '加入收藏',
                                ja: item.isFavorite ? 'お気に入り解除' : 'お気に入りに追加',
                              ),
                              child: FiraPressScale(
                                pressedScale: 0.94,
                                hoverScale: 1.05,
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.control,
                                ),
                                child: OutlinedButton(
                                  key: const Key('hero_favorite_cta'),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: detailsBg,
                                    foregroundColor: item.isFavorite
                                        ? colors.danger
                                        : heroInk,
                                    side: BorderSide(
                                      color: colors.hairlineBorder,
                                    ),
                                    minimumSize: const Size(42, 42),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 10,
                                    ),
                                  ),
                                  onPressed: () =>
                                      widget.onToggleFavorite!(item),
                                  child: Icon(
                                    item.isFavorite
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    size: 19,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (featured.length > 1) ...[
                      const SizedBox(width: FiraSpacing.sm),
                      _HeroIndicatorBar(
                        count: featured.length,
                        currentIndex: currentIdx,
                        showNavChevrons: wide,
                        onSelect: _selectIndex,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          // Desktop hover left/right glass carousel arrow controls
          if (showEdgeArrows) ...[
            Positioned(
              left: FiraSpacing.md,
              top: 0,
              bottom: 0,
              child: Center(
                child: IgnorePointer(
                  ignoring: !_hovered,
                  child: AnimatedOpacity(
                    opacity: _hovered ? 1.0 : 0.0,
                    duration: reduce ? Duration.zero : FiraDurations.fast,
                    child: _HeroNavButton(
                      key: const Key('hero_stage_prev_btn'),
                      icon: Icons.chevron_left_rounded,
                      size: 38,
                      iconSize: 22,
                      tooltip: _heroL10n(
                        locale,
                        en: 'Previous featured',
                        zhHans: '上一个精选',
                        zhHant: '上一個精選',
                        ja: '前のおすすめ',
                      ),
                      onTap: () => _selectIndex(currentIdx - 1),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: FiraSpacing.md,
              top: 0,
              bottom: 0,
              child: Center(
                child: IgnorePointer(
                  ignoring: !_hovered,
                  child: AnimatedOpacity(
                    opacity: _hovered ? 1.0 : 0.0,
                    duration: reduce ? Duration.zero : FiraDurations.fast,
                    child: _HeroNavButton(
                      key: const Key('hero_stage_next_btn'),
                      icon: Icons.chevron_right_rounded,
                      size: 38,
                      iconSize: 22,
                      tooltip: _heroL10n(
                        locale,
                        en: 'Next featured',
                        zhHans: '下一个精选',
                        zhHant: '下一個精選',
                        ja: '次のおすすめ',
                      ),
                      onTap: () => _selectIndex(currentIdx + 1),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (featured.length > 1) {
      stage = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _setInteracting(true),
        onHorizontalDragCancel: () => _setInteracting(false),
        onHorizontalDragEnd: (details) {
          _setInteracting(false);
          final vx = details.primaryVelocity ?? 0;
          if (vx < -240) {
            _selectIndex(currentIdx + 1);
          } else if (vx > 240) {
            _selectIndex(currentIdx - 1);
          }
        },
        child: stage,
      );
    }

    if (isDesktop) {
      stage = MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: stage,
      );
    }

    if (!widget.fullBleed) {
      stage = ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.xl),
            border: Border.all(color: colors.hairlineBorder, width: 0.75),
          ),
          child: stage,
        ),
      );
    }

    return RepaintBoundary(child: stage);
  }

  Widget _buildBackdrop(String? artPath, String seed, {required bool isDark}) {
    final trimmed = artPath?.trim() ?? '';
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final cacheW = isMobile ? 800 : 1280;
    final quality = isMobile ? FilterQuality.low : FilterQuality.medium;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        gaplessPlayback: true,
        filterQuality: quality,
        errorBuilder: (_, _, _) => _HeroFallbackBg(seed: seed, isDark: isDark),
      );
    }
    if (trimmed.isNotEmpty) {
      return Image.file(
        File(trimmed),
        fit: BoxFit.cover,
        cacheWidth: cacheW,
        gaplessPlayback: true,
        filterQuality: quality,
        errorBuilder: (_, _, _) => _HeroFallbackBg(seed: seed, isDark: isDark),
      );
    }
    return _HeroFallbackBg(seed: seed, isDark: isDark);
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

class _HeroIndicatorBar extends StatelessWidget {
  const _HeroIndicatorBar({
    required this.count,
    required this.currentIndex,
    required this.showNavChevrons,
    required this.onSelect,
  });

  final int count;
  final int currentIndex;
  final bool showNavChevrons;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showNavChevrons) ...[
          _HeroNavButton(
            key: const Key('hero_prev_btn'),
            icon: Icons.chevron_left_rounded,
            onTap: () => onSelect((currentIndex - 1 + count) % count),
          ),
          const SizedBox(width: 6),
        ],
        for (int i = 0; i < count; i++)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: Key('hero_indicator_$i'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
                child: HomeHeroIndicatorPill(
                  active: i == currentIndex,
                  isDark: isDark,
                ),
              ),
            ),
          ),
        if (showNavChevrons) ...[
          const SizedBox(width: 6),
          _HeroNavButton(
            key: const Key('hero_next_btn'),
            icon: Icons.chevron_right_rounded,
            onTap: () => onSelect((currentIndex + 1) % count),
          ),
        ],
      ],
    );
  }
}

class _HeroNavButton extends StatelessWidget {
  const _HeroNavButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 30,
    this.iconSize = 18,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final btn = FiraPressScale(
      onTap: onTap,
      pressedScale: 0.92,
      hoverScale: 1.08,
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: FiraGlassSurface(
        tier: FiraGlassTier.pill,
        enableDesktopBlur: false,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, size: iconSize, color: colors.onSurface),
        ),
      ),
    );
    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

class _HeroFallbackBg extends StatelessWidget {
  const _HeroFallbackBg({required this.seed, required this.isDark});
  final String seed;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final hueShift = (seed.hashCode.abs() % 36) - 18;
    final left = isDark
        ? HSLColor.fromAHSL(1, (236 + hueShift) % 360, 0.24, 0.10).toColor()
        : HSLColor.fromAHSL(1, (36 + (hueShift ~/ 2)) % 360, 0.28, 0.89)
            .toColor();
    final right = isDark
        ? HSLColor.fromAHSL(1, (24 + (hueShift ~/ 2)) % 360, 0.42, 0.14)
            .toColor()
        : HSLColor.fromAHSL(1, (22 + hueShift) % 360, 0.42, 0.78).toColor();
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
