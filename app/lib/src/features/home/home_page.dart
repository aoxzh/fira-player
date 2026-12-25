// 2026 无边框影院首页：全幅 58vh Theatrical Hero + 16:9「继续观看」+ 16:9「下一集 (Next Up)」+ 无边框 2:3「最近添加」海报墙。

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_detail_page.dart';
import '../library/poster_card.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';
import '../sources/local_media_scanner.dart';
import '../sources/open_url_dialog.dart';
import 'home_hero_banner.dart';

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
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final stats = await ref.read(firaCoreProvider).enrichMediaItem(item.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!context.mounted) return;
      final msg = stats.autoApplied > 0
          ? (isZh ? '已自动更新海报与元数据' : 'Metadata & artwork updated')
          : stats.pendingReview > 0
          ? (isZh
                ? '已找到候选匹配，请前往待确认队列查看'
                : 'Matches found — check pending review queue')
          : (isZh ? '未找到更高置信度的匹配' : 'No matching metadata found');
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
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
      if (!context.mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isZh ? '当前媒体暂无可用播放源' : 'Playback source unavailable',
            ),
          ),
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
        SnackBar(
          content: Text(
            isZh ? '无法打开播放源：$e' : 'Failed to open playback: $e',
          ),
        ),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final wide = context.widthClass >= WindowWidthClass.expanded;
    final gutter = wide
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    final cwAsync = initialContinueWatching == null
        ? ref.watch(continueWatchingProvider)
        : AsyncValue.data(initialContinueWatching!);
    final nextUpAsync = initialNextUp == null
        ? ref.watch(nextUpEpisodesProvider)
        : AsyncValue.data(initialNextUp!);
    final recentAsync = initialRecent == null
        ? ref.watch(libraryMediaProvider(null))
        : AsyncValue.data(initialRecent!);

    final cw = cwAsync.value ?? const <FiraMediaItem>[];
    final liveNextUp = nextUpAsync.value ?? const <FiraMediaItem>[];
    final recent = recentAsync.value ?? const <FiraMediaItem>[];
    final nextUp = _deriveNextUp(cw, recent, liveNextUp);
    final isLoading = cwAsync.isLoading && recentAsync.isLoading;

    if (isLoading) {
      return const Center(
        child: FiraMascot(pose: FiraMascotPose.flying, size: 120),
      );
    }

    if (cw.isEmpty && recent.isEmpty && nextUp.isEmpty) {
      return FiraEmptyState(
        pose: FiraMascotPose.happy,
        title: l10n.homeEmptyTitle,
        body: l10n.homeEmptyBody,
        primaryAction: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: colors.cinemaWhiteButton,
            foregroundColor: colors.cinemaWhiteInk,
          ),
          onPressed: onOpenSources,
          icon: const Icon(Icons.add_to_drive_rounded),
          label: Text(l10n.actionAddSource),
        ),
        secondaryAction: Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          alignment: WrapAlignment.center,
          children: [
            if (onOpenAnime != null)
              OutlinedButton.icon(
                onPressed: onOpenAnime,
                icon: const Icon(Icons.live_tv_rounded, size: 18),
                label: Text(l10n.animeHubTitle),
              ),
            if (onOpenIptv != null)
              OutlinedButton.icon(
                onPressed: onOpenIptv,
                icon: const Icon(Icons.tv_rounded, size: 18),
                label: Text(l10n.iptvTitle),
              ),
            OutlinedButton.icon(
              onPressed: () => _openLocalVideo(context),
              icon: const Icon(Icons.video_file_outlined, size: 18),
              label: Text(l10n.actionOpenLocalFile),
            ),
            OutlinedButton.icon(
              key: const Key('home_open_disc_btn'),
              onPressed: () => showOpticalDiscPickerAndOpen(context),
              icon: const Icon(Icons.album_outlined, size: 18),
              label: Text(zh ? '打开光盘 (蓝光 / ISO)' : 'Open Disc (BD / ISO)'),
            ),
            OutlinedButton.icon(
              key: const Key('home_open_url_btn'),
              onPressed: () => showOpenUrlPlaybackDialog(context),
              icon: const Icon(Icons.link_rounded, size: 18),
              label: Text(zh ? '粘贴链接播放' : 'Open URL'),
            ),
            OutlinedButton.icon(
              key: const Key('home_auto_scan_btn'),
              onPressed: () => showAutoLocalScanDialog(context, ref),
              icon: const Icon(Icons.radar_rounded, size: 18),
              label: Text(zh ? '一键扫描本机视频' : 'Auto-Scan Videos'),
            ),
          ],
        ),
      );
    }

    final heroItems = recent.isNotEmpty
        ? recent
        : (cw.isNotEmpty ? cw : nextUp);
    final compactHeroActions = MediaQuery.sizeOf(context).width < 600;

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      slivers: [
        // Edge-to-edge full-bleed theatrical hero stage (no boxy card wrapper!)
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
              trailingTopAction: Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                alignment: WrapAlignment.end,
                children: [
                  _HeroTopActionPill(
                    buttonKey: const Key('home_hero_open_url_btn'),
                    compact: compactHeroActions,
                    icon: Icons.link_rounded,
                    label: zh ? '打开链接' : 'Open URL',
                    onPressed: () => showOpenUrlPlaybackDialog(context),
                  ),
                  _HeroTopActionPill(
                    buttonKey: const Key('home_hero_open_disc_btn'),
                    compact: compactHeroActions,
                    icon: Icons.album_outlined,
                    label: zh ? '打开光盘' : 'Open Disc',
                    onPressed: () => showOpticalDiscPickerAndOpen(context),
                  ),
                  _HeroTopActionPill(
                    compact: compactHeroActions,
                    icon: Icons.folder_open_rounded,
                    label: l10n.actionOpenLocalFile,
                    onPressed: () => _openLocalVideo(context),
                  ),
                ],
              ),
            ),
          ),
        ),

        // 16:9 Widescreen "Continue Watching" Shelf
        if (cw.isNotEmpty) ...[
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
                count: cw.length,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: FiraHorizontalShelf(
              height: 236,
              horizontalPadding: gutter,
              chevronKeyPrefix: 'cw',
              itemCount: cw.length,
              itemBuilder: (context, idx) => FiraEntrance(
                staggerIndex: idx,
                offset: const Offset(0, 12),
                child: FiraPressScale(
                  pressedScale: 0.97,
                  hoverScale: 1.0,
                  borderRadius: BorderRadius.circular(FiraRadius.stillCard),
                  child: ContinueWatchingCard(
                    item: cw[idx],
                    onTap: () => _playItem(context, ref, cw[idx]),
                  ),
                ),
              ),
            ),
          ),
        ],

        // 16:9 Widescreen "Next Up" Shelf (Jellyfin Parity)
        if (nextUp.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              FiraSpacing.md,
              gutter,
              FiraSpacing.md,
            ),
            sliver: SliverToBoxAdapter(
              child: FiraSectionHeader(
                title: zh ? '接下来看 · Next Up' : 'Next Up',
                count: nextUp.length,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: FiraHorizontalShelf(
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
                          : (zh ? '待播剧集' : 'NEXT UP'),
                      subtitleOverride: item.year != null
                          ? '${item.year}${item.childCount > 0 ? ' · ${item.childCount} EP' : ''}'
                          : null,
                      onTap: () => item.kind == 'episode'
                          ? _playItem(context, ref, item)
                          : _openDetail(context, ref, item),
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        // Frameless 2:3 Theatrical Poster Grid ("Recently Added")
        if (recent.isNotEmpty) ...[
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
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xxxl),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 188,
                childAspectRatio: 0.56,
                mainAxisSpacing: FiraSpacing.xl,
                crossAxisSpacing: FiraSpacing.md + 4,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, idx) => FiraEntrance(
                  staggerIndex: idx,
                  offset: const Offset(0, 14),
                  child: FiraPressScale(
                    pressedScale: 0.97,
                    hoverScale: 1.0,
                    borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
                    child: PosterCard(
                      item: recent[idx],
                      onTap: () => _openDetail(context, ref, recent[idx]),
                    ),
                  ),
                ),
                childCount: recent.length,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _HeroTopActionPill extends StatelessWidget {
  const _HeroTopActionPill({
    this.buttonKey,
    required this.compact,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Key? buttonKey;
  final bool compact;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    if (compact) {
      return Tooltip(
        message: label,
        child: FiraPressScale(
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          child: IconButton(
            key: buttonKey,
            onPressed: onPressed,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              backgroundColor: colors.glassSurface,
              foregroundColor: FiraPalette.cinemaWhiteButton,
              side: BorderSide(color: colors.hairlineBorder),
            ),
            icon: Icon(icon, size: 17),
          ),
        ),
      );
    }
    return FiraPressScale(
      borderRadius: BorderRadius.circular(FiraRadius.button),
      child: OutlinedButton.icon(
        key: buttonKey,
        style: OutlinedButton.styleFrom(
          backgroundColor: colors.glassSurface,
          foregroundColor: FiraPalette.cinemaWhiteButton,
          side: BorderSide(color: colors.hairlineBorder),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        label: Text(label),
      ),
    );
  }
}
