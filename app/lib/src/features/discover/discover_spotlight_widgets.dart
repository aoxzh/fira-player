// Cinematic Hero Spotlight carousel and Quick Genre ChoiceChip filter bar
// for Cinema Discovery & Trailers Hub (`DiscoverPage`).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../layout/adaptive_layout.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';

/// Quick genre filter chips covering TMDB movie & TV genre IDs.
enum DiscoverGenreFilter {
  all(id: 'all', genreIds: <int>{}),
  action(id: 'action', genreIds: <int>{28, 10759}),
  scifi(id: 'scifi', genreIds: <int>{878, 10765}),
  drama(id: 'drama', genreIds: <int>{18}),
  animation(id: 'animation', genreIds: <int>{16}),
  comedy(id: 'comedy', genreIds: <int>{35}),
  thriller(id: 'thriller', genreIds: <int>{53, 9648}),
  horror(id: 'horror', genreIds: <int>{27}),
  documentary(id: 'documentary', genreIds: <int>{99});

  const DiscoverGenreFilter({required this.id, required this.genreIds});

  final String id;
  final Set<int> genreIds;

  /// Resolves the localized 4-locale label (`en`, `zh-Hans`, `zh-Hant`, `ja`).
  String label(BuildContext context) => switch (this) {
    DiscoverGenreFilter.all => FiraLocaleText.of(
      context,
      en: 'All',
      zhHans: '全部',
      zhHant: '全部',
      ja: 'すべて',
    ),
    DiscoverGenreFilter.action => FiraLocaleText.of(
      context,
      en: 'Action',
      zhHans: '动作',
      zhHant: '動作',
      ja: 'アクション',
    ),
    DiscoverGenreFilter.scifi => FiraLocaleText.of(
      context,
      en: 'Sci-Fi',
      zhHans: '科幻',
      zhHant: '科幻',
      ja: 'SF',
    ),
    DiscoverGenreFilter.drama => FiraLocaleText.of(
      context,
      en: 'Drama',
      zhHans: '剧情',
      zhHant: '劇情',
      ja: 'ドラマ',
    ),
    DiscoverGenreFilter.animation => FiraLocaleText.of(
      context,
      en: 'Animation',
      zhHans: '动画',
      zhHant: '動畫',
      ja: 'アニメ',
    ),
    DiscoverGenreFilter.comedy => FiraLocaleText.of(
      context,
      en: 'Comedy',
      zhHans: '喜剧',
      zhHant: '喜劇',
      ja: 'コメディ',
    ),
    DiscoverGenreFilter.thriller => FiraLocaleText.of(
      context,
      en: 'Thriller',
      zhHans: '惊悚',
      zhHant: '驚悚',
      ja: 'スリラー',
    ),
    DiscoverGenreFilter.horror => FiraLocaleText.of(
      context,
      en: 'Horror',
      zhHans: '恐怖',
      zhHant: '恐怖',
      ja: 'ホラー',
    ),
    DiscoverGenreFilter.documentary => FiraLocaleText.of(
      context,
      en: 'Documentary',
      zhHans: '纪录片',
      zhHant: '紀錄片',
      ja: 'ドキュメンタリー',
    ),
  };
}

/// Returns true if [card] matches [genre].
bool matchesDiscoverGenre(FiraDiscoverMediaCard card, DiscoverGenreFilter genre) {
  if (genre == DiscoverGenreFilter.all) return true;
  if (card.genreIds.isEmpty) return false;
  return card.genreIds.any(genre.genreIds.contains);
}

/// Filters [items] by [genre], returning all items when [genre] is `all`.
List<FiraDiscoverMediaCard> filterDiscoverByGenre(
  List<FiraDiscoverMediaCard> items,
  DiscoverGenreFilter genre,
) {
  if (genre == DiscoverGenreFilter.all) return items;
  return items
      .where((card) => matchesDiscoverGenre(card, genre))
      .toList(growable: false);
}

/// Selects up to [maxItems] items that have a non-empty backdrop image URL.
List<FiraDiscoverMediaCard> selectDiscoverSpotlightItems(
  List<FiraDiscoverMediaCard> items, {
  int maxItems = 5,
}) {
  final out = <FiraDiscoverMediaCard>[];
  for (final card in items) {
    final backdrop = card.backdropUrl?.trim() ?? '';
    if (backdrop.isEmpty) continue;
    out.add(card);
    if (out.length >= maxItems) break;
  }
  return out;
}

/// Horizontal scrollable `ChoiceChip` bar for quick Discover genre filtering.
class DiscoverGenreFilterBar extends StatelessWidget {
  const DiscoverGenreFilterBar({
    super.key,
    required this.selectedGenre,
    required this.onSelected,
    required this.gutter,
  });

  final DiscoverGenreFilter selectedGenre;
  final ValueChanged<DiscoverGenreFilter> onSelected;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: const Key('discover_genre_filter_bar'),
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: gutter),
      child: Row(
        children: [
          for (final (idx, genre) in DiscoverGenreFilter.values.indexed) ...[
            if (idx > 0) const SizedBox(width: FiraSpacing.xs + 2),
            ChoiceChip(
              key: Key('discover_genre_chip_${genre.id}'),
              label: Text(genre.label(context)),
              selected: selectedGenre == genre,
              onSelected: (_) => onSelected(genre),
            ),
          ],
        ],
      ),
    );
  }
}

/// Empty state displayed when a selected quick genre yields zero matching cards.
class DiscoverGenreEmptyState extends StatelessWidget {
  const DiscoverGenreEmptyState({
    super.key,
    required this.genre,
    required this.onReset,
    required this.gutter,
  });

  final DiscoverGenreFilter genre;
  final VoidCallback onReset;
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final genreName = genre.label(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.all(gutter),
        child: FiraEmptyState(
          key: const Key('discover_genre_empty_state'),
          pose: FiraMascotPose.thinking,
          mascotSize: 96,
          title: FiraLocaleText.of(
            context,
            en: 'No $genreName titles found',
            zhHans: '当前列表暂无$genreName影片',
            zhHant: '目前清單暫無$genreName影片',
            ja: '$genreNameに該当する作品がありません',
          ),
          body: FiraLocaleText.of(
            context,
            en: 'Reset the genre filter to view all discovery titles.',
            zhHans: '重置类型筛选即可查看全部发现影片。',
            zhHant: '重設類型篩選即可檢視全部探索影片。',
            ja: 'ジャンルフィルターをリセットするとすべての作品が表示されます。',
          ),
          primaryAction: ActionChip(
            key: const Key('discover_genre_reset_chip'),
            avatar: const Icon(Icons.filter_alt_off_rounded, size: 16),
            label: Text(
              FiraLocaleText.of(
                context,
                en: 'Show All Genres',
                zhHans: '显示全部类型',
                zhHant: '顯示全部類型',
                ja: 'すべてのジャンルを表示',
              ),
            ),
            onPressed: onReset,
          ),
        ),
      ),
    );
  }
}

/// Cinematic Hero Spotlight carousel featuring up to 5 discover items with backdrops.
class DiscoverHeroSpotlight extends StatefulWidget {
  const DiscoverHeroSpotlight({
    super.key,
    required this.items,
    required this.onTapCard,
    required this.gutter,
  });

  final List<FiraDiscoverMediaCard> items;
  final ValueChanged<FiraDiscoverMediaCard> onTapCard;
  final double gutter;

  @override
  State<DiscoverHeroSpotlight> createState() => _DiscoverHeroSpotlightState();
}

class _DiscoverHeroSpotlightState extends State<DiscoverHeroSpotlight> {
  late final PageController _pageController;
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  static bool _sameSequence(
    List<FiraDiscoverMediaCard> a,
    List<FiraDiscoverMediaCard> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].watchlistKey != b[i].watchlistKey) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant DiscoverHeroSpotlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.isEmpty) {
      _currentIndex = 0;
      return;
    }
    final changed = !_sameSequence(oldWidget.items, widget.items);
    if (changed || _currentIndex >= widget.items.length) {
      _currentIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(0);
        }
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int target) {
    if (widget.items.isEmpty || !_pageController.hasClients) return;
    final count = widget.items.length;
    final wrapped = ((target % count) + count) % count;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    if (disableAnim) {
      _pageController.jumpToPage(wrapped);
    } else {
      _pageController.animateToPage(
        wrapped,
        duration: FiraDurations.normal,
        curve: FiraCurves.cinema,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();

    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final isCompact = adaptive.isCompact;
    final heroHeight = isCompact
        ? 182.0
        : (adaptive.widthClass == WindowWidthClass.medium ? 218.0 : 256.0);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final animDur = disableAnim ? Duration.zero : FiraDurations.fast;
    final showDesktopArrows = !isCompact && items.length > 1;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        FiraSpacing.xs,
        widget.gutter,
        FiraSpacing.md,
      ),
      child: SizedBox(
        key: const Key('discover_hero_spotlight'),
        height: heroHeight,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(FiraRadius.heroBackdrop),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceElevated,
              borderRadius: BorderRadius.circular(FiraRadius.heroBackdrop),
              border: Border.all(color: colors.hairlineBorder, width: 0.75),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  key: const Key('discover_spotlight_pageview'),
                  controller: _pageController,
                  itemCount: items.length,
                  onPageChanged: (idx) {
                    if (mounted) setState(() => _currentIndex = idx);
                  },
                  itemBuilder: (context, idx) => _SpotlightSlide(
                    card: items[idx],
                    isCompact: isCompact,
                    hasDesktopArrows: showDesktopArrows,
                    onTap: () => widget.onTapCard(items[idx]),
                  ),
                ),
                if (showDesktopArrows) ...[
                  PositionedDirectional(
                    start: FiraSpacing.sm,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _SpotlightArrowButton(
                        key: const Key('discover_spotlight_prev_btn'),
                        icon: Icons.chevron_left_rounded,
                        tooltip: FiraLocaleText.of(
                          context,
                          en: 'Previous Spotlight',
                          zhHans: '上一个精选',
                          zhHant: '上一個精選',
                          ja: '前のスポットライト',
                        ),
                        onPressed: () => _goToPage(_currentIndex - 1),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    end: FiraSpacing.sm,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: _SpotlightArrowButton(
                        key: const Key('discover_spotlight_next_btn'),
                        icon: Icons.chevron_right_rounded,
                        tooltip: FiraLocaleText.of(
                          context,
                          en: 'Next Spotlight',
                          zhHans: '下一个精选',
                          zhHant: '下一個精選',
                          ja: '次のスポットライト',
                        ),
                        onPressed: () => _goToPage(_currentIndex + 1),
                      ),
                    ),
                  ),
                ],
                if (items.length > 1)
                  PositionedDirectional(
                    end: FiraSpacing.md,
                    top: FiraSpacing.md,
                    child: Container(
                      key: const Key('discover_spotlight_dots'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.xs + 2,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: FiraPalette.darkBackground.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < items.length; i++)
                            GestureDetector(
                              key: Key('discover_spotlight_dot_$i'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _goToPage(i),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                  vertical: 4,
                                ),
                                child: AnimatedContainer(
                                  duration: animDur,
                                  curve: FiraCurves.expressive,
                                  width: i == _currentIndex ? 18 : 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(
                                      FiraRadius.pill,
                                    ),
                                    color: i == _currentIndex
                                        ? FiraPalette.darkOnSurface
                                        : FiraPalette.darkOnSurface.withValues(
                                            alpha: 0.45,
                                          ),
                                  ),
                                ),
                              ),
                            ),
                        ],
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

class _SpotlightSlide extends StatelessWidget {
  const _SpotlightSlide({
    required this.card,
    required this.isCompact,
    required this.hasDesktopArrows,
    required this.onTap,
  });

  final FiraDiscoverMediaCard card;
  final bool isCompact;
  final bool hasDesktopArrows;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final metaParts = <String>[
      card.mediaType == 'tv' ? 'TV' : 'Movie',
      if (card.year != null) '${card.year}',
    ];
    final overview = card.overview?.trim() ?? '';
    final backdrop = card.backdropUrl?.trim() ?? '';
    final sidePadding = hasDesktopArrows
        ? FiraSpacing.xxl + 32
        : (isCompact ? FiraSpacing.md : FiraSpacing.xl);

    return Semantics(
      button: true,
      label: card.title,
      child: GestureDetector(
        key: Key('discover_spotlight_card_${card.tmdbId}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: colors.surfaceElevated,
              child: backdrop.isNotEmpty
                  ? Image.network(
                      backdrop,
                      fit: BoxFit.cover,
                      cacheWidth: 1080,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(
                          Icons.movie_outlined,
                          size: 40,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : Center(
                      child: Icon(
                        Icons.movie_outlined,
                        size: 40,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    FiraPalette.darkBackground.withValues(alpha: 0.08),
                    FiraPalette.darkBackground.withValues(alpha: 0.45),
                    FiraPalette.darkBackground.withValues(alpha: 0.88),
                  ],
                  stops: const [0.0, 0.48, 1.0],
                ),
              ),
            ),
            PositionedDirectional(
              start: sidePadding,
              end: sidePadding,
              bottom: FiraSpacing.md,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Wrap(
                    spacing: FiraSpacing.xs + 2,
                    runSpacing: FiraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (card.rating != null && card.rating! > 0)
                        FiraCinemaOverlayBadge(
                          label: '★ ${card.rating!.toStringAsFixed(1)}',
                        ),
                      if (card.isInLibrary)
                        FiraCinemaOverlayBadge(
                          key: Key(
                            'discover_spotlight_in_library_${card.tmdbId}',
                          ),
                          icon: Icons.check_circle_rounded,
                          label: FiraLocaleText.of(
                            context,
                            en: 'In Library',
                            zhHans: '片库已有',
                            zhHant: '片庫已有',
                            ja: 'ライブラリ済',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.xs + 2),
                  Text(
                    card.title,
                    maxLines: isCompact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: (isCompact
                            ? textTheme.titleMedium
                            : textTheme.headlineSmall)
                        ?.copyWith(
                          color: FiraPalette.darkOnSurface,
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: FiraPalette.darkOnSurface.withValues(alpha: 0.84),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (overview.isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      overview,
                      maxLines: isCompact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: FiraPalette.darkOnSurface.withValues(alpha: 0.88),
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpotlightArrowButton extends StatelessWidget {
  const _SpotlightArrowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: FiraPalette.darkBackground.withValues(alpha: 0.62),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, color: FiraPalette.darkOnSurface),
      ),
    );
  }
}
