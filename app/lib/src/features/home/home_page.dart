// 首页海报墙：问候头 + 继续观看 + 最近添加 + 空库烈焰狮引导与快捷本地视频播控。

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../library/poster_card.dart';
import '../player/video_player_page.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key, required this.onOpenSources});

  final VoidCallback onOpenSources;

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
        secondaryAction: OutlinedButton.icon(
          onPressed: () => _openLocalVideo(context),
          icon: const Icon(Icons.video_file_outlined),
          label: Text(l10n.actionOpenLocalFile),
        ),
      );
    }

    return CustomScrollView(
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
                onTap: () => _playItem(context, ref, recent[idx]),
              ),
              childCount: recent.length,
            ),
          ),
        ),
      ],
    );
  }
}
