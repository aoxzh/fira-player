// Detected media candidates tray for SurfSave (current-page-only default,
// size-descending ordering, `< 10s` ad filter badge, size & duration display).

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_models.dart';
import 'nsfw_online_widgets.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_store.dart';
import 'nsfw_ux_l10n.dart';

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

/// Inline Cloudflare human-verification guidance banner rendered above an
/// active embedded SurfSave WebView so the user can verify manually and retry.
class NsfwSurfSaveCfInlineBanner extends StatelessWidget {
  const NsfwSurfSaveCfInlineBanner({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: FiraSurfaceCard(
        key: const Key('nsfw_surfsave_cf_inline_banner'),
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.sm,
          vertical: FiraSpacing.xs,
        ),
        child: Row(
          children: [
            Icon(Icons.verified_user_outlined, size: 16, color: colors.primary),
            const SizedBox(width: FiraSpacing.xs),
            Expanded(
              child: Text(
                NsfwUxL10n.of(context).cfSurfSaveInlineHint,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            TextButton(
              onPressed: onRetry,
              child: Text(NsfwL10n.of(context).retry),
            ),
          ],
        ),
      ),
    );
  }
}

/// Start surface shown inside [NsfwSurfSaveTab] whenever no embedded WebView is
/// currently active (bookmarks, recent history, sniffing status & errors).
class NsfwSurfSaveStartSurface extends StatelessWidget {
  const NsfwSurfSaveStartSurface({
    super.key,
    required this.store,
    required this.sniffing,
    required this.statusError,
    this.statusFailure,
    this.onRetryCurrent,
    this.onOpenBrowserVerify,
    required this.onOpenUrl,
    required this.onRemoveBookmark,
    required this.onClearHistory,
  });

  final SurfSaveState store;
  final bool sniffing;
  final String? statusError;
  final NsfwSourceFailure? statusFailure;
  final VoidCallback? onRetryCurrent;
  final VoidCallback? onOpenBrowserVerify;
  final ValueChanged<String> onOpenUrl;
  final ValueChanged<String> onRemoveBookmark;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: ListView(
        padding: const EdgeInsets.all(FiraSpacing.md),
        children: [
          if (statusFailure != null) ...[
            NsfwFailureBanner(
              key: const Key('nsfw_surfsave_failure_banner'),
              failure: statusFailure!,
              onOpenBrowser: onOpenBrowserVerify,
              onRetry: onRetryCurrent,
            ),
            const SizedBox(height: FiraSpacing.sm),
          ] else if (statusError != null) ...[
            Container(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(FiraRadius.sm),
              ),
              child: Text(
                statusError!,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
          if (sniffing) ...[
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Text(nl.surfSaveSniffing),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
          ],
          Text(
            nl.surfSaveNoMediaYet,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          if (store.bookmarks.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Text(
              nl.surfSaveBookmarksTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final bm in store.bookmarks)
                  InputChip(
                    avatar: const Icon(Icons.bookmark_rounded, size: 15),
                    label: Text(
                      bm.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => onOpenUrl(bm.url),
                    onDeleted: () => onRemoveBookmark(bm.id),
                  ),
              ],
            ),
          ],
          if (store.history.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Row(
              children: [
                Expanded(
                  child: Text(
                    nl.surfSaveHistoryTitle,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextButton(
                  onPressed: onClearHistory,
                  child: Text(nl.surfSaveClearStreams),
                ),
              ],
            ),
            for (final h in store.history.take(8))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 18),
                title: Text(
                  h.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  h.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: h.detectedCount > 0
                    ? Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${h.detectedCount}'),
                      )
                    : null,
                onTap: () => onOpenUrl(h.url),
              ),
          ],
        ],
      ),
    );
  }
}
