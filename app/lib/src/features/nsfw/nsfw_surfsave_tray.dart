// Detected media candidates tray for SurfSave (current-page-only default,
// size-descending ordering, `< 10s` ad filter badge, size & duration display).

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'nsfw_l10n.dart';
import 'nsfw_surfsave_engine.dart';

class NsfwSurfSaveDetectedTray extends StatelessWidget {
  const NsfwSurfSaveDetectedTray({
    super.key,
    required this.visible,
    required this.hiddenShortCount,
    required this.currentPageOnly,
    required this.showScopeToggle,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onToggleCurrentPageOnly,
    required this.onClear,
    required this.onSave,
    required this.onPlay,
  });

  final List<SurfSaveDetectedMedia> visible;
  final int hiddenShortCount;
  final bool currentPageOnly;
  final bool showScopeToggle;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final ValueChanged<bool> onToggleCurrentPageOnly;
  final VoidCallback onClear;
  final void Function(SurfSaveDetectedMedia media) onSave;
  final void Function(SurfSaveDetectedMedia media) onPlay;

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = Theme.of(context).colorScheme;

    return Card(
      key: const Key('nsfw_surfsave_detected_tray'),
      margin: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onToggleExpanded,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    visible.isEmpty
                        ? Icons.video_library_outlined
                        : Icons.ondemand_video_rounded,
                    size: 18,
                    color: visible.isEmpty
                        ? colors.onSurfaceVariant
                        : colors.primary,
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                  Expanded(
                    child: Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          nl.surfSaveDetectedCount(visible.length),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (hiddenShortCount > 0)
                          Text(
                            nl.surfSaveShortFiltered(hiddenShortCount),
                            key: const Key('nsfw_surfsave_short_filtered_badge'),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  if (showScopeToggle)
                    Padding(
                      padding: const EdgeInsets.only(right: FiraSpacing.xs),
                      child: FilterChip(
                        key: const Key('nsfw_surfsave_scope_toggle'),
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          currentPageOnly
                              ? nl.surfSaveCurrentPageOnly
                              : nl.surfSaveAllPages,
                        ),
                        selected: currentPageOnly,
                        onSelected: onToggleCurrentPageOnly,
                      ),
                    ),
                  if (visible.isNotEmpty)
                    TextButton(
                      onPressed: onClear,
                      child: Text(nl.surfSaveClearStreams),
                    ),
                  Icon(
                    expanded
                        ? Icons.expand_more_rounded
                        : Icons.expand_less_rounded,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
          if (expanded && visible.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.md,
                  0,
                  FiraSpacing.md,
                  FiraSpacing.sm,
                ),
                itemCount: visible.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, idx) => _buildRow(ctx, idx, visible[idx], nl, colors),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRow(
    BuildContext ctx,
    int idx,
    SurfSaveDetectedMedia item,
    NsfwL10n nl,
    ColorScheme colors,
  ) {
    final sizeBytes = item.effectiveSizeBytes;
    final sizeLabel = sizeBytes != null
        ? formatSurfSaveBytes(sizeBytes, estimated: item.isSizeEstimated)
        : (!item.probeCompleted ? nl.surfSaveProbingSize : '');
    final durLabel = item.durationSeconds != null
        ? formatSurfSaveDuration(item.durationSeconds!)
        : '';
    final metaParts = <String>[
      if (sizeLabel.isNotEmpty) sizeLabel,
      if (durLabel.isNotEmpty) durLabel,
    ];

    return Padding(
      key: Key('nsfw_surfsave_row_$idx'),
      padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(FiraRadius.xs),
            ),
            child: Text(
              '${item.kind.badge} · ${item.qualityLabel}',
              style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                color: colors.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.bodyMedium,
                      ),
                    ),
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(width: FiraSpacing.xs),
                      Text(
                        metaParts.join(' · '),
                        key: Key('nsfw_surfsave_meta_$idx'),
                        style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  item.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy URL',
            icon: const Icon(Icons.copy_rounded, size: 16),
            onPressed: () =>
                unawaited(Clipboard.setData(ClipboardData(text: item.url))),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 4),
          FilledButton.tonalIcon(
            key: Key('nsfw_surfsave_save_$idx'),
            onPressed: () => onSave(item),
            icon: const Icon(Icons.download_rounded, size: 16),
            label: Text(nl.surfSaveSaveOffline),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            key: Key('nsfw_surfsave_play_$idx'),
            onPressed: () => onPlay(item),
            icon: const Icon(Icons.play_arrow_rounded, size: 16),
            label: Text(nl.surfSavePlayOnline),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
    );
  }
}
