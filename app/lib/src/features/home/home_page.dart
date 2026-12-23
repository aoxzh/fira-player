// 首页海报墙：问候头 + 继续观看 + 最近添加 + 空库烈焰狮引导与快捷本地视频播控。

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../library/media_detail_page.dart';
import '../library/poster_card.dart';
import '../player/video_player_page.dart';
import 'home_hero_banner.dart';

class HomePage extends ConsumerWidget {
  const HomePage({
    super.key,
    required this.onOpenSources,
    this.onOpenAnime,
    this.onOpenIptv,
  });

  final VoidCallback onOpenSources;
  final VoidCallback? onOpenAnime;
  final VoidCallback? onOpenIptv;

  Future<void> _openLocalVideo(BuildContext context) async {
    final picked = await FilePicker.pickFiles(type: FileType.video);
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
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
      MaterialPageRoute<void>(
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
    final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
    if (target == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(target: target)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    final cwAsync = ref.watch(continueWatchingProvider);
    final recentAsync = ref.watch(libraryMediaProvider(null));

    final cw = cwAsync.value ?? const <FiraMediaItem>[];
    final recent = recentAsync.value ?? const <FiraMediaItem>[];
    final isLoading = cwAsync.isLoading && recentAsync.isLoading;

    if (isLoading) {
      return const Center(
        child: FiraMascot(pose: FiraMascotPose.flying, size: 120),
      );
    }

    if (cw.isEmpty && recent.isEmpty) {
      return FiraEmptyState(
        pose: FiraMascotPose.happy,
        title: l10n.homeEmptyTitle,
        body: l10n.homeEmptyBody,
        primaryAction: FilledButton.icon(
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
              FilledButton.tonalIcon(
                onPressed: onOpenAnime,
                icon: const Icon(Icons.live_tv_rounded),
                label: Text(l10n.animeHubTitle),
              ),
            if (onOpenIptv != null)
              FilledButton.tonalIcon(
                onPressed: onOpenIptv,
                icon: const Icon(Icons.tv_rounded),
                label: Text(l10n.iptvTitle),
              ),
            OutlinedButton.icon(
              onPressed: () => _openLocalVideo(context),
              icon: const Icon(Icons.video_file_outlined),
              label: Text(l10n.actionOpenLocalFile),
            ),
          ],
        ),
      );
    }

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.md,
          ),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.homeGreeting,
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.appSubtitle,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.firaColors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openLocalVideo(context),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(l10n.actionOpenLocalFile),
                ),
              ],
            ),
          ),
        ),
        if (recent.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: HomeHeroBanner(
                items: recent,
                onPlay: (item) => _playItem(context, ref, item),
                onOpenDetail: (item) => _openDetail(context, ref, item),
              ),
            ),
          ),
        if (cw.isNotEmpty) ...[
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            sliver: SliverToBoxAdapter(
              child: Text(
                l10n.homeContinueWatching,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 204,
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.md,
                  gutter,
                  FiraSpacing.lg,
                ),
                scrollDirection: Axis.horizontal,
                itemCount: cw.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: FiraSpacing.md),
                itemBuilder: (context, idx) => ContinueWatchingCard(
                  item: cw[idx],
                  onTap: () => _playItem(context, ref, cw[idx]),
                ),
              ),
            ),
          ),
        ],
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.sm,
            gutter,
            FiraSpacing.md,
          ),
          sliver: SliverToBoxAdapter(
            child: Text(
              l10n.homeRecentlyAdded,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xxl),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 196,
              childAspectRatio: 0.58,
              mainAxisSpacing: FiraSpacing.lg,
              crossAxisSpacing: FiraSpacing.md,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, idx) => PosterCard(
                item: recent[idx],
                onTap: () => _openDetail(context, ref, recent[idx]),
              ),
              childCount: recent.length,
            ),
          ),
        ),
      ],
    );
  }
}
