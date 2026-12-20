// 片库海报墙（全部 / 电影 / 剧集与番剧）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../player/video_player_page.dart';
import 'poster_card.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, required this.onOpenSources});

  final VoidCallback onOpenSources;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  String? _selectedKind;

  Future<void> _playItem(FiraMediaItem item) async {
    final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
    if (target == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(target: target)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final itemsAsync = ref.watch(libraryMediaProvider(_selectedKind));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.md,
          ),
          child: Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n.navLibrary,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: FiraSpacing.md),
              SegmentedButton<String?>(
                segments: [
                  ButtonSegment(value: null, label: Text(l10n.libraryAll)),
                  ButtonSegment(value: 'movie', label: Text(l10n.libraryMovies)),
                  ButtonSegment(
                    value: 'series',
                    label: Text(l10n.librarySeries),
                  ),
                ],
                selected: {_selectedKind},
                onSelectionChanged: (set) =>
                    setState(() => _selectedKind = set.first),
              ),
            ],
          ),
        ),
        Expanded(
          child: itemsAsync.when(
            loading: () => const Center(
              child: FiraMascot(pose: FiraMascotPose.flying, size: 112),
            ),
            error: (err, _) => FiraEmptyState(
              pose: FiraMascotPose.shocked,
              title: l10n.navLibrary,
              body: err.toString(),
            ),
            data: (items) {
              if (items.isEmpty) {
                return FiraEmptyState(
                  pose: FiraMascotPose.sad,
                  title: l10n.sourcesEmpty,
                  primaryAction: FilledButton.icon(
                    onPressed: widget.onOpenSources,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(l10n.actionAddSource),
                  ),
                );
              }
              return GridView.builder(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.sm,
                  gutter,
                  FiraSpacing.xxl,
                ),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 196,
                  childAspectRatio: 0.58,
                  mainAxisSpacing: FiraSpacing.lg,
                  crossAxisSpacing: FiraSpacing.md,
                ),
                itemCount: items.length,
                itemBuilder: (context, idx) => PosterCard(
                  item: items[idx],
                  onTap: () => _playItem(items[idx]),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
