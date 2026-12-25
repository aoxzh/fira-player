// 2026 无边框影院首页：支持自定义栏目排序与开关（Hero / 继续观看 / Next Up / 最近添加 / 收藏 / 未观看 / 高分 / 固定片单）。

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_context_menu.dart';
import '../library/media_detail_page.dart';
import '../library/poster_card.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import '../sources/local_media_scanner.dart';
import '../sources/open_url_dialog.dart';
import 'home_continue_watching_dedup.dart';
import 'home_hero_banner.dart';
import 'home_horizontal_shelf.dart';
import 'home_quickstart_hero.dart';
import 'home_shelves_sheet.dart';

export 'home_continue_watching_dedup.dart';
export 'home_shelves_sheet.dart';

/// 根据自适应窗口分级计算首页横向海报栏卡片宽度（手机 144 / 折叠屏 160 / 平板桌面 172dp）。
double resolveHomePosterCardWidth(FiraAdaptiveInfo adaptive) =>
    switch (adaptive.widthClass) {
      WindowWidthClass.compact => 144.0,
      WindowWidthClass.medium => 160.0,
      WindowWidthClass.expanded ||
      WindowWidthClass.large ||
      WindowWidthClass.extraLarge => 172.0,
    };

class HomePage extends ConsumerWidget {
  const HomePage({
    super.key,
    required this.onOpenSources,
    this.onOpenAnime,
    this.onOpenIptv,
    this.initialContinueWatching,
    this.initialNextUp,
    this.initialRecent,
  });

  final VoidCallback onOpenSources;
  final VoidCallback? onOpenAnime;
  final VoidCallback? onOpenIptv;

  /// 测试中可选注入的数据集（避免依赖真实 FFI 动态库）。
  final List<FiraMediaItem>? initialContinueWatching;
  final List<FiraMediaItem>? initialNextUp;
  final List<FiraMediaItem>? initialRecent;

  Future<void> _openLocalVideo(BuildContext context) async {
    final picked = await FilePicker.pickFiles(type: FileType.video);
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !context.mounted) return;
    if (detectLocalOpticalDisc(path) != null) {
      await openLocalOpticalDisc(context, path);
      return;
    }
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) =>
            VideoPlayerPage(target: FiraPlaybackTarget.directFile(path)),
      ),
    );
  }

  Future<void> _openDetail(
    BuildContext context,
    WidgetRef ref,
    FiraMediaItem item,
  ) async {
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => MediaDetailPage(
          initialItem: item,
          onEnrichTap: () => _enrichSingle(context, ref, item),
        ),
      ),
    );
  }

  Future<void> _enrichSingle(
    BuildContext context,
    WidgetRef ref,
    FiraMediaItem item,
  ) async {
    final l10n = AppLocalizations.of(context);
    try {
      final stats = await ref.read(firaCoreProvider).enrichMediaItem(item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!context.mounted) return;
      final msg = stats.autoApplied > 0
          ? l10n.mediaMetadataUpdated
          : stats.pendingReview > 0
          ? l10n.mediaMatchesFoundReview
          : l10n.mediaNoMatchingMetadata;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _playItem(
    BuildContext context,
    WidgetRef ref,
    FiraMediaItem item,
  ) async {
    final l10n = AppLocalizations.of(context);
    try {
      final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
      if (!context.mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.mediaPlaybackUnavailable)),
        );
        return;
      }
      if (await tryOpenLocalOpticalDiscForTarget(
        context,
        target: target,
        ref: ref,
        mediaItemId: item.id,
      )) {
        return;
      }
      if (!context.mounted) return;
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: target),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.mediaPlaybackOpenFailed('$e'))),
      );
    }
  }

  List<FiraMediaItem> _deriveNextUp(
    List<FiraMediaItem> cw,
    List<FiraMediaItem> recent,
    List<FiraMediaItem> liveNextUp,
  ) {
    if (initialNextUp != null) return initialNextUp!;
    if (liveNextUp.isNotEmpty) return liveNextUp;
    final cwIds = {for (final item in cw) item.id};
    return recent
        .where(
          (m) =>
              (m.kind == 'series' || m.kind == 'episode') &&
              !m.isWatched &&
              !cwIds.contains(m.id),
        )
        .take(10)
        .toList(growable: false);
  }

  Future<void> _openCustomizeHomeSheet(BuildContext context) {
    return showFiraAdaptiveSheet<void>(
      context: context,
      builder: (_) => const HomeShelvesSheet(),
    );
  }

  String _homeLocalized(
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

  Widget _buildTopActions(
    BuildContext context,
    AppLocalizations l10n,
    bool forceCollapsed, {
    bool overBackdrop = true,
  }) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final actionForeground = colors.onSurface;
    final quickPlayLabel = _homeLocalized(
      locale,
      en: 'Quick Play',
      zhHans: '快速播放',
      zhHant: '快速播放',
      ja: 'クイック再生',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final collapsed = forceCollapsed || constraints.maxWidth < 740;
        return FiraGlassSurface(
          key: const Key('home_top_actions_capsule'),
          tier: FiraGlassTier.pill,
          enableDesktopBlur: true,
          showShadow: overBackdrop,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          padding: EdgeInsets.symmetric(
            horizontal: collapsed ? FiraSpacing.xs : FiraSpacing.sm,
            vertical: FiraSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopupMenuButton<String>(
                key: const Key('home_quick_play_btn'),
                tooltip: quickPlayLabel,
                onSelected: (action) {
                  switch (action) {
                    case 'open_url':
                      showOpenUrlPlaybackDialog(context);
                    case 'open_disc':
                      showOpticalDiscPickerAndOpen(context);
                    case 'open_file':
                      _openLocalVideo(context);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem<String>(
                    key: const Key('home_hero_open_url_btn'),
                    value: 'open_url',
                    child: Row(
                      children: [
                        const Icon(Icons.link_rounded, size: 18),
                        const SizedBox(width: FiraSpacing.sm),
                        Flexible(
                          child: Text(
                            l10n.homeOpenUrlShort,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    key: const Key('home_hero_open_disc_btn'),
                    value: 'open_disc',
                    child: Row(
                      children: [
                        const Icon(Icons.album_outlined, size: 18),
                        const SizedBox(width: FiraSpacing.sm),
                        Flexible(
                          child: Text(
                            l10n.homeOpenDiscShort,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    key: const Key('home_hero_open_file_btn'),
                    value: 'open_file',
                    child: Row(
                      children: [
                        const Icon(Icons.folder_open_rounded, size: 18),
                        const SizedBox(width: FiraSpacing.sm),
                        Flexible(
                          child: Text(
                            l10n.actionOpenLocalFile,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                child: collapsed
                    ? SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          Icons.add_circle_outline_rounded,
                          size: 18,
                          color: actionForeground,
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_circle_outline_rounded,
                              size: 16,
                              color: actionForeground,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              quickPlayLabel,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: actionForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              Container(
                width: 1,
                height: 18,
                margin: const EdgeInsets.symmetric(horizontal: FiraSpacing.xs),
                color: colors.hairlineBorder,
              ),
              _HeroTopActionPill(
                buttonKey: const Key('home_customize_shelves_btn'),
                compact: collapsed,
                icon: Icons.tune_rounded,
                label: l10n.homeCustomize,
                foregroundColor: actionForeground,
                onPressed: () => _openCustomizeHomeSheet(context),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildPosterHorizontalShelf({
    required BuildContext context,
    required WidgetRef ref,
    required double gutter,
    required double cardWidth,
    required String title,
    required String chevronKeyPrefix,
    required List<FiraMediaItem> items,
  }) {
    if (items.isEmpty) return const [];
    final shelfHeight = cardWidth * 1.5 + 54;
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          FiraSpacing.lg,
          gutter,
          FiraSpacing.md,
        ),
        sliver: SliverToBoxAdapter(
          child: FiraSectionHeader(
            title: title,
            count: items.length,
            trailing: items.length > 6
                ? HomeShelfSeeAllButton(
                    key: Key('${chevronKeyPrefix}_see_all_btn'),
                    onPressed: () => showHomeShelfSeeAllSheet(
                      context: context,
                      title: title,
                      items: items,
                      onSelectItem: (item) => _openDetail(context, ref, item),
                    ),
                  )
                : null,
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: HomeHorizontalShelf(
          height: shelfHeight,
          horizontalPadding: gutter,
          chevronKeyPrefix: chevronKeyPrefix,
          itemCount: items.length,
          itemBuilder: (context, idx) {
            final item = items[idx];
            return SizedBox(
              width: cardWidth,
              child: FiraEntrance(
                staggerIndex: idx,
                offset: const Offset(0, 12),
                child: FiraPressScale(
                  pressedScale: 0.97,
                  hoverScale: 1.0,
                  borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                  child: PosterCard(
                    item: item,
                    onTap: () => _openDetail(context, ref, item),
                    onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
                      context: context,
                      ref: ref,
                      item: item,
                      globalPosition: pos,
                      onPlay: () => _playItem(context, ref, item),
                    ),
                    onLongPress: () => handleMediaCardLongPress(
                      context: context,
                      ref: ref,
                      item: item,
                      onPlay: () => _playItem(context, ref, item),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final shelfCardWidth = resolveHomePosterCardWidth(adaptive);
    final recentGridExtent = switch (adaptive.widthClass) {
      WindowWidthClass.compact => 156.0,
      WindowWidthClass.medium => 172.0,
      WindowWidthClass.expanded => 184.0,
      WindowWidthClass.large || WindowWidthClass.extraLarge => 192.0,
    };

    final cwAsync = initialContinueWatching == null
        ? ref.watch(continueWatchingProvider)
        : AsyncValue.data(initialContinueWatching!);
    final nextUpAsync = initialNextUp == null
        ? ref.watch(nextUpEpisodesProvider)
        : AsyncValue.data(initialNextUp!);
    final recentAsync = initialRecent == null
        ? ref.watch(libraryMediaProvider(null))
        : AsyncValue.data(initialRecent!);
    final shelves = ref.watch(homeShelvesConfigProvider);

    final cw = cwAsync.value ?? const <FiraMediaItem>[];
    final dedupedCw = deduplicateContinueWatching(cw);
    final dedupedCwItems = [for (final e in dedupedCw) e.primary];
    final liveNextUp = nextUpAsync.value ?? const <FiraMediaItem>[];
    final recent = recentAsync.value ?? const <FiraMediaItem>[];
    final nextUp = _deriveNextUp(dedupedCwItems, recent, liveNextUp);
    final isLoading = cwAsync.isLoading && recentAsync.isLoading;

    if (isLoading) {
      return const Center(
        child: FiraMascot(pose: FiraMascotPose.flying, size: 120),
      );
    }

    if (cw.isEmpty && recent.isEmpty && nextUp.isEmpty) {
      return HomeQuickStartHero(
        onOpenSources: onOpenSources,
        onAutoScanLocal: () => showAutoLocalScanDialog(context, ref),
        onOpenLocalVideo: () => _openLocalVideo(context),
        onOpenDisc: () => showOpticalDiscPickerAndOpen(context),
        onOpenUrl: () => showOpenUrlPlaybackDialog(context),
        onOpenAnime: onOpenAnime,
        onOpenIptv: onOpenIptv,
      );
    }

    final heroItems = recent.isNotEmpty
        ? recent
        : (cw.isNotEmpty ? cw : nextUp);
    final collapsedHeroActions = !adaptive.isExpandedOrLarger;
    final enabledShelves = shelves
        .where((s) => s.enabled)
        .toList(growable: false);
    final heroEnabled = enabledShelves.any(
      (s) => s.kind == HomeShelfKind.heroBanner,
    );

    final slivers = <Widget>[];
    if (!heroEnabled) {
      slivers.add(
        SliverToBoxAdapter(
          child: FiraPageHeader(
            title: l10n.navHome,
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.lg,
              gutter,
              FiraSpacing.sm,
            ),
            actions: [
              _buildTopActions(
                context,
                l10n,
                collapsedHeroActions,
                overBackdrop: false,
              ),
            ],
          ),
        ),
      );
    }

    for (final shelf in enabledShelves) {
      switch (shelf.kind) {
        case HomeShelfKind.heroBanner:
          slivers.add(
            SliverToBoxAdapter(
              child: FiraEntrance(
                duration: FiraDurations.normal,
                offset: const Offset(0, 8),
                beginScale: 0.992,
                child: HomeHeroBanner(
                  items: heroItems,
                  fullBleed: true,
                  onPlay: (item) => _playItem(context, ref, item),
                  onOpenDetail: (item) => _openDetail(context, ref, item),
                  trailingTopAction: _buildTopActions(
                    context,
                    l10n,
                    collapsedHeroActions,
                  ),
                ),
              ),
            ),
          );
        case HomeShelfKind.continueWatching:
          if (dedupedCw.isEmpty) break;
          final locale = Localizations.localeOf(context);
          slivers.addAll([
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.md,
              ),
              sliver: SliverToBoxAdapter(
                child: FiraSectionHeader(
                  title: l10n.homeContinueWatching,
                  count: dedupedCw.length,
                  trailing: dedupedCw.length > 6
                      ? HomeShelfSeeAllButton(
                          key: const Key('cw_see_all_btn'),
                          onPressed: () => showHomeShelfSeeAllSheet(
                            context: context,
                            title: l10n.homeContinueWatching,
                            items: dedupedCwItems,
                            onSelectItem: (item) => _playItem(context, ref, item),
                          ),
                        )
                      : null,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: HomeHorizontalShelf(
                height: 236,
                horizontalPadding: gutter,
                chevronKeyPrefix: 'cw',
                itemCount: dedupedCw.length,
                itemBuilder: (context, idx) {
                  final entry = dedupedCw[idx];
                  final item = entry.primary;
                  void openCopiesSheet() {
                    showContinueWatchingCopiesSheet(
                      context: context,
                      entry: entry,
                      onPlayCopy: (copy) => _playItem(context, ref, copy),
                      onOpenDetail: (copy) => _openDetail(context, ref, copy),
                    );
                  }
                  final card = ContinueWatchingCard(
                    item: item,
                    onTap: () => _playItem(context, ref, item),
                    onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
                      context: context,
                      ref: ref,
                      item: item,
                      globalPosition: pos,
                      onPlay: () => _playItem(context, ref, item),
                    ),
                    onLongPress: entry.hasMultipleCopies
                        ? openCopiesSheet
                        : () => handleMediaCardLongPress(
                            context: context,
                            ref: ref,
                            item: item,
                            onPlay: () => _playItem(context, ref, item),
                          ),
                  );
                  return FiraEntrance(
                    staggerIndex: idx,
                    offset: const Offset(0, 12),
                    child: FiraPressScale(
                      pressedScale: 0.97,
                      hoverScale: 1.0,
                      borderRadius: BorderRadius.circular(FiraRadius.stillCard),
                      child: entry.hasMultipleCopies
                          ? Stack(
                              children: [
                                card,
                                Positioned(
                                  top: FiraSpacing.xs + 2,
                                  right: FiraSpacing.xs + 2,
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      key: Key('cw_copies_pill_${item.id}'),
                                      borderRadius: BorderRadius.circular(
                                        FiraRadius.tag,
                                      ),
                                      onTap: openCopiesSheet,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: FiraPalette.oledBackground
                                              .withValues(alpha: 0.80),
                                          borderRadius: BorderRadius.circular(
                                            FiraRadius.tag,
                                          ),
                                        ),
                                        child: FiraMetaTag(
                                          label:
                                              formatContinueWatchingCopiesLabel(
                                                locale,
                                                entry.copyCount,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : card,
                    ),
                  );
                },
              ),
            ),
          ]);
        case HomeShelfKind.nextUp:
          if (nextUp.isEmpty) break;
          slivers.addAll([
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.md,
              ),
              sliver: SliverToBoxAdapter(
                child: FiraSectionHeader(
                  title: l10n.homeShelfNextUp,
                  count: nextUp.length,
                  trailing: nextUp.length > 6
                      ? HomeShelfSeeAllButton(
                          key: const Key('next_up_see_all_btn'),
                          onPressed: () => showHomeShelfSeeAllSheet(
                            context: context,
                            title: l10n.homeShelfNextUp,
                            items: nextUp,
                            onSelectItem: (item) => item.kind == 'episode'
                                ? _playItem(context, ref, item)
                                : _openDetail(context, ref, item),
                          ),
                        )
                      : null,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: HomeHorizontalShelf(
                height: 252,
                horizontalPadding: gutter,
                chevronKeyPrefix: 'next_up',
                itemCount: nextUp.length,
                itemBuilder: (context, idx) {
                  final item = nextUp[idx];
                  return FiraEntrance(
                    staggerIndex: idx,
                    offset: const Offset(0, 12),
                    child: FiraPressScale(
                      pressedScale: 0.97,
                      hoverScale: 1.0,
                      borderRadius: BorderRadius.circular(FiraRadius.stillCard),
                      child: ContinueWatchingCard(
                        item: item,
                        badgeText: item.episodeNo != null
                            ? 'S${(item.seasonNo ?? 1).toString().padLeft(2, '0')}E${item.episodeNo.toString().padLeft(2, '0')}'
                            : l10n.homeNextUpBadge,
                        subtitleOverride: item.year != null
                            ? '${item.year}${item.childCount > 0 ? ' · ${item.childCount} EP' : ''}'
                            : null,
                        onTap: () => item.kind == 'episode'
                            ? _playItem(context, ref, item)
                            : _openDetail(context, ref, item),
                        onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
                          context: context,
                          ref: ref,
                          item: item,
                          globalPosition: pos,
                          onPlay: () => _playItem(context, ref, item),
                        ),
                        onLongPress: () => handleMediaCardLongPress(
                          context: context,
                          ref: ref,
                          item: item,
                          onPlay: () => _playItem(context, ref, item),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ]);
        case HomeShelfKind.recentlyAdded:
          if (recent.isEmpty) break;
          slivers.addAll([
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.md,
              ),
              sliver: SliverToBoxAdapter(
                child: FiraSectionHeader(
                  title: l10n.homeRecentlyAdded,
                  count: recent.length,
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: recentGridExtent,
                  childAspectRatio: 0.56,
                  mainAxisSpacing: FiraSpacing.xl,
                  crossAxisSpacing: FiraSpacing.md + 4,
                ),
                delegate: SliverChildBuilderDelegate((context, idx) {
                  final item = recent[idx];
                  return FiraEntrance(
                    staggerIndex: idx,
                    offset: const Offset(0, 14),
                    child: FiraPressScale(
                      pressedScale: 0.97,
                      hoverScale: 1.0,
                      borderRadius: BorderRadius.circular(
                        FiraRadius.posterGrid,
                      ),
                      child: PosterCard(
                        item: item,
                        onTap: () => _openDetail(context, ref, item),
                        onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
                          context: context,
                          ref: ref,
                          item: item,
                          globalPosition: pos,
                          onPlay: () => _playItem(context, ref, item),
                        ),
                        onLongPress: () => handleMediaCardLongPress(
                          context: context,
                          ref: ref,
                          item: item,
                          onPlay: () => _playItem(context, ref, item),
                        ),
                      ),
                    ),
                  );
                }, childCount: recent.length),
              ),
            ),
          ]);
        case HomeShelfKind.favorites:
          final favItems = initialRecent != null
              ? recent.where((m) => m.isFavorite).toList(growable: false)
              : (ref
                        .watch(
                          filteredLibraryMediaProvider(
                            const FiraLibraryFilter(
                              favoritesOnly: true,
                              limit: 24,
                            ),
                          ),
                        )
                        .asData
                        ?.value ??
                    recent.where((m) => m.isFavorite).toList(growable: false));
          slivers.addAll(
            _buildPosterHorizontalShelf(
              context: context,
              ref: ref,
              gutter: gutter,
              cardWidth: shelfCardWidth,
              title: shelf.displayTitle(l10n),
              chevronKeyPrefix: 'home_favorites',
              items: favItems,
            ),
          );
        case HomeShelfKind.unwatched:
          final unwatchedItems = initialRecent != null
              ? recent.where((m) => !m.isWatched).toList(growable: false)
              : (ref
                        .watch(
                          filteredLibraryMediaProvider(
                            const FiraLibraryFilter(
                              watchedState: 'unwatched',
                              limit: 24,
                            ),
                          ),
                        )
                        .asData
                        ?.value ??
                    recent.where((m) => !m.isWatched).toList(growable: false));
          slivers.addAll(
            _buildPosterHorizontalShelf(
              context: context,
              ref: ref,
              gutter: gutter,
              cardWidth: shelfCardWidth,
              title: shelf.displayTitle(l10n),
              chevronKeyPrefix: 'home_unwatched',
              items: unwatchedItems,
            ),
          );
        case HomeShelfKind.topRated:
          final topRatedItems = initialRecent != null
              ? (recent.where((m) => (m.rating ?? 0) > 0).toList()
                  ..sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0)))
              : (ref
                        .watch(
                          filteredLibraryMediaProvider(
                            const FiraLibraryFilter(
                              sortBy: 'rating_desc',
                              limit: 24,
                            ),
                          ),
                        )
                        .asData
                        ?.value ??
                    const <FiraMediaItem>[]);
          slivers.addAll(
            _buildPosterHorizontalShelf(
              context: context,
              ref: ref,
              gutter: gutter,
              cardWidth: shelfCardWidth,
              title: shelf.displayTitle(l10n),
              chevronKeyPrefix: 'home_top_rated',
              items: topRatedItems,
            ),
          );
        case HomeShelfKind.pinnedCollection:
          final colId = shelf.collectionId;
          if (colId == null) break;
          final colItems =
              ref.watch(collectionItemsProvider(colId)).asData?.value ??
              const <FiraMediaItem>[];
          slivers.addAll(
            _buildPosterHorizontalShelf(
              context: context,
              ref: ref,
              gutter: gutter,
              cardWidth: shelfCardWidth,
              title: shelf.displayTitle(l10n),
              chevronKeyPrefix: 'home_col_$colId',
              items: colItems,
            ),
          );
      }
    }

    final bottomClearance = adaptive.shellBottomClearanceFor(context);
    slivers.add(
      SliverToBoxAdapter(
        key: const Key('home_bottom_nav_clearance'),
        child: SizedBox(height: bottomClearance),
      ),
    );

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      slivers: slivers,
    );
  }
}

class _HeroTopActionPill extends StatelessWidget {
  const _HeroTopActionPill({
    this.buttonKey,
    required this.compact,
    required this.icon,
    required this.label,
    required this.foregroundColor,
    required this.onPressed,
  });

  final Key? buttonKey;
  final bool compact;
  final IconData icon;
  final String label;
  final Color foregroundColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Tooltip(
        message: label,
        child: FiraPressScale(
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          child: IconButton(
            key: buttonKey,
            onPressed: onPressed,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            padding: const EdgeInsets.all(6),
            style: IconButton.styleFrom(
              foregroundColor: foregroundColor,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: Icon(icon, size: 17),
          ),
        ),
      );
    }
    return FiraPressScale(
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: TextButton.icon(
        key: buttonKey,
        style: TextButton.styleFrom(
          foregroundColor: foregroundColor,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
