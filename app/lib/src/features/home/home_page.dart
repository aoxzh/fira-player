// 2026 无边框影院首页：支持自定义栏目排序与开关（Hero / 继续观看 / Next Up / 最近添加 / 收藏 / 未观看 / 高分 / 固定片单）。

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_custom_library_bridge_ext.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../shared/widgets/shimmer_skeleton.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_context_menu.dart';
import '../library/media_detail_page.dart';
import '../library/poster_card.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import '../sources/local_media_scanner.dart';
import '../sources/open_url_dialog.dart';
import 'home_continue_watching_dedup.dart';
import 'home_custom_libraries_shelf.dart';
import 'home_hero_banner.dart';
import 'home_horizontal_shelf.dart';
import 'home_quickstart_hero.dart';
import 'home_shelves_sheet.dart';
import 'tv_spotlight_header.dart';

export 'home_continue_watching_dedup.dart';
export 'home_shelves_sheet.dart';
export 'tv_spotlight_header.dart';

/// 根据自适应窗口分级计算首页横向海报栏卡片宽度（手机 144 / 折叠屏 160 / 平板桌面 172dp）。
double resolveHomePosterCardWidth(FiraAdaptiveInfo adaptive) =>
    switch (adaptive.widthClass) {
      WindowWidthClass.compact => 144.0,
      WindowWidthClass.medium => 160.0,
      WindowWidthClass.expanded ||
      WindowWidthClass.large ||
      WindowWidthClass.extraLarge => 172.0,
    };

class HomePage extends ConsumerStatefulWidget {
  const HomePage({
    super.key,
    required this.onOpenSources,
    this.onOpenAnime,
    this.onOpenIptv,
    this.onOpenCustomLibrary,
    this.leadingTopAction,
    this.initialContinueWatching,
    this.initialNextUp,
    this.initialRecent,
  });

  final VoidCallback onOpenSources;
  final VoidCallback? onOpenAnime;
  final VoidCallback? onOpenIptv;
  final ValueChanged<FiraCustomLibrary>? onOpenCustomLibrary;

  /// Optional leading top-left action overlaid on Hero (e.g. compact mobile profile pill).
  final Widget? leadingTopAction;

  /// 测试中可选注入的数据集（避免依赖真实 FFI 动态库）。
  final List<FiraMediaItem>? initialContinueWatching;
  final List<FiraMediaItem>? initialNextUp;
  final List<FiraMediaItem>? initialRecent;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  FiraMediaItem? _focusedTvItem;

  void _setTvFocusedItem(FiraMediaItem item) {
    if (_focusedTvItem?.id != item.id) {
      setState(() => _focusedTvItem = item);
    }
  }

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
    FiraMediaItem item, {
    bool startFromBeginning = false,
  }) async {
    final l10n = AppLocalizations.of(context);
    try {
      final core = ref.read(firaCoreProvider);
      final resolved = await core.resolvePlayback(item.id);
      if (!context.mounted) return;
      if (resolved == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.mediaPlaybackUnavailable)),
        );
        return;
      }
      var activeProfileId = resolved.profileId ??
          ref.read(activeFamilyProfileProvider).asData?.value.id;
      if (activeProfileId == null) {
        try {
          activeProfileId = (await core.getActiveProfile()).id;
        } catch (_) {}
      }
      final target = activeProfileId != null && resolved.profileId == null
          ? resolved.copyWith(profileId: activeProfileId)
          : resolved;
      if (!context.mounted) return;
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
          builder: (_) => VideoPlayerPage(
            target: target,
            startFromBeginning: startFromBeginning,
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.mediaPlaybackOpenFailed('$e'))),
      );
    }
  }

  Future<void> _removeFromContinueWatching(
    BuildContext context,
    WidgetRef ref,
    List<FiraMediaItem> items,
  ) async {
    final core = ref.read(firaCoreProvider);
    final locale = Localizations.localeOf(context);
    try {
      for (final item in items) {
        if (item.id > 0) {
          await core.clearWatchProgress(item.id);
          ref.invalidate(mediaDetailProvider(item.id));
        }
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(continueWatchingProvider);
      if (!context.mounted) return;
      final msg = switch (locale.languageCode.toLowerCase()) {
        'ja' => '視聴中から削除しました',
        'zh' =>
          (locale.scriptCode == 'Hant' ||
                  locale.countryCode == 'TW' ||
                  locale.countryCode == 'HK')
              ? '已從繼續觀看移除'
              : '已从继续观看移除',
        _ => 'Removed from Continue Watching',
      };
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  List<FiraMediaItem> _deriveNextUp(
    List<FiraMediaItem> cw,
    List<FiraMediaItem> recent,
    List<FiraMediaItem> liveNextUp,
  ) {
    if (widget.initialNextUp != null) return widget.initialNextUp!;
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

  Widget _buildTopActions(
    BuildContext context,
    bool forceCollapsed, {
    bool overBackdrop = true,
  }) => HomeTopActionsCapsule(
    forceCollapsed: forceCollapsed,
    overBackdrop: overBackdrop,
    onOpenUrl: () => showOpenUrlPlaybackDialog(context),
    onOpenDisc: () => showOpticalDiscPickerAndOpen(context),
    onOpenFile: () => _openLocalVideo(context),
    onCustomize: () => _openCustomizeHomeSheet(context),
  );

  void _openCardContextMenu(
    BuildContext context,
    WidgetRef ref,
    FiraMediaItem item, {
    Offset? globalPosition,
    bool showRemoveFromContinueWatching = false,
    VoidCallback? onPlayFromStart,
    Future<void> Function()? onRemoveFromContinueWatching,
  }) {
    if (globalPosition != null) {
      handleMediaCardSecondaryTap(
        context: context,
        ref: ref,
        item: item,
        globalPosition: globalPosition,
        showRemoveFromContinueWatching: showRemoveFromContinueWatching,
        onPlay: () => _playItem(context, ref, item),
        onPlayFromStart: onPlayFromStart,
        onRemoveFromContinueWatching: onRemoveFromContinueWatching,
      );
    } else {
      handleMediaCardLongPress(
        context: context,
        ref: ref,
        item: item,
        showRemoveFromContinueWatching: showRemoveFromContinueWatching,
        onPlay: () => _playItem(context, ref, item),
        onPlayFromStart: onPlayFromStart,
        onRemoveFromContinueWatching: onRemoveFromContinueWatching,
      );
    }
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
        padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.md),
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
              child: TvSpotlightFocusableItem(
                item: item,
                cardKeyPrefix: 'tv_home_$chevronKeyPrefix',
                onActivate: () => _openDetail(context, ref, item),
                onLongPress: () => _openCardContextMenu(context, ref, item),
                onFocused: _setTvFocusedItem,
                child: FiraPressScale(
                  pressedScale: 0.97,
                  hoverScale: 1.0,
                  borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                  child: PosterCard(
                    item: item,
                    onTap: () => _openDetail(context, ref, item),
                    onSecondaryTapUp: (pos) =>
                        _openCardContextMenu(context, ref, item, globalPosition: pos),
                    onLongPress: () => _openCardContextMenu(context, ref, item),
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
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final isTv = context.uiProfile.isTv;
    final gutter = adaptive.horizontalGutter;
    final shelfCardWidth = resolveHomePosterCardWidth(adaptive);
    final recentGridExtent = switch (adaptive.widthClass) {
      WindowWidthClass.compact => 156.0,
      WindowWidthClass.medium => 172.0,
      WindowWidthClass.expanded => 184.0,
      WindowWidthClass.large || WindowWidthClass.extraLarge => 192.0,
    };

    final cwAsync = widget.initialContinueWatching == null
        ? ref.watch(continueWatchingProvider)
        : AsyncValue.data(widget.initialContinueWatching!);
    final nextUpAsync = widget.initialNextUp == null
        ? ref.watch(nextUpEpisodesProvider)
        : AsyncValue.data(widget.initialNextUp!);
    final recentAsync = widget.initialRecent == null
        ? ref.watch(homeRecentMediaProvider)
        : AsyncValue.data(widget.initialRecent!);
    final customLibrariesAsync = ref.watch(customLibrariesProvider);
    final shelves = ref.watch(homeShelvesConfigProvider);

    final cw = cwAsync.value ?? const <FiraMediaItem>[];
    final dedupedCw = deduplicateContinueWatching(cw);
    final dedupedCwItems = [for (final e in dedupedCw) e.primary];
    final liveNextUp = nextUpAsync.value ?? const <FiraMediaItem>[];
    final recent = recentAsync.value ?? const <FiraMediaItem>[];
    final visibleCustomLibraries =
        (customLibrariesAsync.asData?.value ?? const <FiraCustomLibrary>[])
            .where((l) => l.showOnHome)
            .toList(growable: false);
    final nextUp = nextUpAsync.hasError
        ? const <FiraMediaItem>[]
        : _deriveNextUp(dedupedCwItems, recent, liveNextUp);
    final anyCoreError =
        cwAsync.hasError || nextUpAsync.hasError || recentAsync.hasError;
    final isLoading = cwAsync.isLoading && recentAsync.isLoading;

    if (isLoading) {
      return HomeLoadingSkeleton(
        adaptive: adaptive,
        heroHeight: resolveHomeHeroHeight(adaptive),
        cardWidth: shelfCardWidth,
        bottomClearance: adaptive.shellBottomClearanceFor(context),
      );
    }

    if (cw.isEmpty &&
        recent.isEmpty &&
        nextUp.isEmpty &&
        visibleCustomLibraries.isEmpty &&
        !anyCoreError) {
      final quickStart = HomeQuickStartHero(
        onOpenSources: widget.onOpenSources,
        onAutoScanLocal: () => showAutoLocalScanDialog(context, ref),
        onOpenLocalVideo: () => _openLocalVideo(context),
        onOpenDisc: () => showOpticalDiscPickerAndOpen(context),
        onOpenUrl: () => showOpenUrlPlaybackDialog(context),
        onOpenAnime: widget.onOpenAnime,
        onOpenIptv: widget.onOpenIptv,
      );
      if (widget.leadingTopAction == null) return quickStart;
      return Stack(
        children: [
          quickStart,
          Positioned(
            top: FiraSpacing.sm,
            left: gutter,
            child: widget.leadingTopAction!,
          ),
        ],
      );
    }

    final heroItems = recent.isNotEmpty
        ? recent
        : (cw.isNotEmpty ? cw : nextUp);
    final collapsedHeroActions = !adaptive.isExpandedOrLarger;
    final enabledShelves = shelves
        .where((s) => s.enabled)
        .toList(growable: false);
    final heroEnabled = !isTv &&
        heroItems.isNotEmpty &&
        enabledShelves.any((s) => s.kind == HomeShelfKind.heroBanner);
    final activeTvItem = isTv
        ? (_focusedTvItem ?? (heroItems.isNotEmpty ? heroItems.first : null))
        : null;

    final slivers = <Widget>[];
    if (!heroEnabled && !isTv) {
      slivers.add(
        SliverToBoxAdapter(
          child: FiraPageHeader(
            leading: widget.leadingTopAction,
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
          if (isTv || heroItems.isEmpty) break;
          slivers.add(
            SliverToBoxAdapter(
              child: FiraEntrance(
                duration: FiraDurations.normal,
                offset: const Offset(0, 8),
                beginScale: 0.992,
                fadeOpacity: false,
                child: HomeHeroBanner(
                  items: heroItems,
                  fullBleed: true,
                  onPlay: (item) => _playItem(context, ref, item),
                  onOpenDetail: (item) => _openDetail(context, ref, item),
                  leadingTopAction: widget.leadingTopAction,
                  trailingTopAction: _buildTopActions(
                    context,
                    collapsedHeroActions,
                  ),
                ),
              ),
            ),
          );
        case HomeShelfKind.myMediaLibraries:
          slivers.addAll(
            buildHomeCustomLibrariesSlivers(
              context: context,
              ref: ref,
              gutter: gutter,
              title: shelf.displayTitle(l10n),
              libraries: visibleCustomLibraries,
              onOpenLibrary: (library) {
                ref
                    .read(activeCustomLibraryIdProvider.notifier)
                    .setActive(library.id);
                widget.onOpenCustomLibrary?.call(library);
              },
            ),
          );
        case HomeShelfKind.continueWatching:
          if (cwAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: l10n.homeContinueWatching,
                shelfKey: 'continue_watching',
                error: cwAsync.error!,
                onRetry: () => ref.invalidate(continueWatchingProvider),
              ),
            );
            break;
          }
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
                      onPlayCopyFromStart: (copy) => _playItem(
                        context,
                        ref,
                        copy,
                        startFromBeginning: true,
                      ),
                      onRemoveCopyFromContinueWatching: (copy) =>
                          _removeFromContinueWatching(context, ref, [copy]),
                      onRemoveAllCopiesFromContinueWatching: (e) =>
                          _removeFromContinueWatching(context, ref, e.copies),
                      onOpenDetail: (copy) => _openDetail(context, ref, copy),
                    );
                  }
                  void openCwMenu({Offset? pos}) => _openCardContextMenu(
                    context,
                    ref,
                    item,
                    globalPosition: pos,
                    showRemoveFromContinueWatching: true,
                    onPlayFromStart: () =>
                        _playItem(context, ref, item, startFromBeginning: true),
                    onRemoveFromContinueWatching: () =>
                        _removeFromContinueWatching(context, ref, entry.copies),
                  );
                  final onCwLongPress =
                      entry.hasMultipleCopies ? openCopiesSheet : () => openCwMenu();
                  final card = ContinueWatchingCard(
                    item: item,
                    onTap: () => _playItem(context, ref, item),
                    onSecondaryTapUp: (pos) => openCwMenu(pos: pos),
                    onLongPress: onCwLongPress,
                  );
                  return TvSpotlightFocusableItem(
                    item: item,
                    cardKeyPrefix: 'tv_home_cw',
                    borderRadius: FiraRadius.stillCard,
                    onActivate: () => _playItem(context, ref, item),
                    onLongPress: onCwLongPress,
                    onFocused: _setTvFocusedItem,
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
          if (nextUpAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: l10n.homeShelfNextUp,
                shelfKey: 'next_up',
                error: nextUpAsync.error!,
                onRetry: () => ref.invalidate(nextUpEpisodesProvider),
              ),
            );
            break;
          }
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
                  return TvSpotlightFocusableItem(
                    item: item,
                    cardKeyPrefix: 'tv_home_next_up',
                    borderRadius: FiraRadius.stillCard,
                    onActivate: () => item.kind == 'episode'
                        ? _playItem(context, ref, item)
                        : _openDetail(context, ref, item),
                    onLongPress: () => _openCardContextMenu(context, ref, item),
                    onFocused: _setTvFocusedItem,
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
                        onSecondaryTapUp: (pos) =>
                            _openCardContextMenu(context, ref, item, globalPosition: pos),
                        onLongPress: () => _openCardContextMenu(context, ref, item),
                      ),
                    ),
                  );
                },
              ),
            ),
          ]);
        case HomeShelfKind.recentlyAdded:
          if (recentAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: l10n.homeRecentlyAdded,
                shelfKey: 'recently_added',
                error: recentAsync.error!,
                onRetry: () => ref.invalidate(homeRecentMediaProvider),
              ),
            );
            break;
          }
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
                  return TvSpotlightFocusableItem(
                    item: item,
                    cardKeyPrefix: 'tv_home_recent',
                    onActivate: () => _openDetail(context, ref, item),
                    onLongPress: () => _openCardContextMenu(context, ref, item),
                    onFocused: _setTvFocusedItem,
                    child: FiraPressScale(
                      pressedScale: 0.97,
                      hoverScale: 1.0,
                      borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                      child: PosterCard(
                        item: item,
                        onTap: () => _openDetail(context, ref, item),
                        onSecondaryTapUp: (pos) =>
                            _openCardContextMenu(context, ref, item, globalPosition: pos),
                        onLongPress: () => _openCardContextMenu(context, ref, item),
                      ),
                    ),
                  );
                }, childCount: recent.length),
              ),
            ),
          ]);
        case HomeShelfKind.favorites:
          const favFilter = FiraLibraryFilter(favoritesOnly: true, limit: 24);
          final favAsync = widget.initialRecent != null
              ? AsyncValue.data(
                  recent.where((m) => m.isFavorite).toList(growable: false),
                )
              : ref.watch(filteredLibraryMediaProvider(favFilter));
          if (favAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: shelf.displayTitle(l10n),
                shelfKey: 'favorites',
                error: favAsync.error!,
                onRetry: () =>
                    ref.invalidate(filteredLibraryMediaProvider(favFilter)),
              ),
            );
            break;
          }
          final favItems = favAsync.asData?.value ??
              recent.where((m) => m.isFavorite).toList(growable: false);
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
          const unwatchedFilter = FiraLibraryFilter(
            watchedState: 'unwatched',
            limit: 24,
          );
          final unwatchedAsync = widget.initialRecent != null
              ? AsyncValue.data(
                  recent.where((m) => !m.isWatched).toList(growable: false),
                )
              : ref.watch(filteredLibraryMediaProvider(unwatchedFilter));
          if (unwatchedAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: shelf.displayTitle(l10n),
                shelfKey: 'unwatched',
                error: unwatchedAsync.error!,
                onRetry: () => ref.invalidate(
                  filteredLibraryMediaProvider(unwatchedFilter),
                ),
              ),
            );
            break;
          }
          final unwatchedItems = unwatchedAsync.asData?.value ??
              recent.where((m) => !m.isWatched).toList(growable: false);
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
          const topFilter = FiraLibraryFilter(sortBy: 'rating_desc', limit: 24);
          final topAsync = widget.initialRecent != null
              ? AsyncValue.data(
                  recent.where((m) => (m.rating ?? 0) > 0).toList()
                    ..sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0)),
                )
              : ref.watch(filteredLibraryMediaProvider(topFilter));
          if (topAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: shelf.displayTitle(l10n),
                shelfKey: 'top_rated',
                error: topAsync.error!,
                onRetry: () =>
                    ref.invalidate(filteredLibraryMediaProvider(topFilter)),
              ),
            );
            break;
          }
          slivers.addAll(
            _buildPosterHorizontalShelf(
              context: context,
              ref: ref,
              gutter: gutter,
              cardWidth: shelfCardWidth,
              title: shelf.displayTitle(l10n),
              chevronKeyPrefix: 'home_top_rated',
              items: topAsync.asData?.value ?? const <FiraMediaItem>[],
            ),
          );
        case HomeShelfKind.pinnedCollection:
          final colId = shelf.collectionId;
          if (colId == null) break;
          final colAsync = ref.watch(collectionItemsProvider(colId));
          if (colAsync.hasError) {
            slivers.addAll(
              buildHomeErrorShelfSlivers(
                gutter: gutter,
                title: shelf.displayTitle(l10n),
                shelfKey: 'col_$colId',
                error: colAsync.error!,
                onRetry: () => ref.invalidate(collectionItemsProvider(colId)),
              ),
            );
            break;
          }
          slivers.addAll(
            _buildPosterHorizontalShelf(
              context: context,
              ref: ref,
              gutter: gutter,
              cardWidth: shelfCardWidth,
              title: shelf.displayTitle(l10n),
              chevronKeyPrefix: 'home_col_$colId',
              items: colAsync.asData?.value ?? const <FiraMediaItem>[],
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

    final scrollView = CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(250),
      slivers: slivers,
    );

    if (isTv && activeTvItem != null) {
      return Column(
        children: [
          TvSpotlightHeader(
            item: activeTvItem,
            trailingTopAction: _buildTopActions(
              context,
              collapsedHeroActions,
            ),
          ),
          Expanded(child: scrollView),
        ],
      );
    }
    return scrollView;
  }
}
