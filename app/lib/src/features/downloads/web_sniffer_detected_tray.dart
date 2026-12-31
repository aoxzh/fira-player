// Reusable detected media candidates tray, inline CF banner, and start surface
// for both general Offline Downloads Web Sniffer and isolated NSFW SurfSave.

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import 'downloads_l10n.dart';
import 'web_sniffer_store.dart';
import 'web_ssrf_guard.dart';
import 'web_video_sniffer_session.dart';

/// Prompts the user to edit an in-memory session Cookie for the current origin.
Future<String?> showWebSnifferCookieDialog(
  BuildContext context, {
  required WebSnifferStrings strings,
  required String initialCookie,
}) async {
  final ctrl = TextEditingController(text: initialCookie);
  final saved = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(strings.cookieTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.cookieHint, style: Theme.of(ctx).textTheme.bodySmall),
          const SizedBox(height: FiraSpacing.sm),
          TextField(
            controller: ctrl,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: 'session=abc; token=xyz',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
          child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return saved;
}

/// Top address bar & controls card for [WebSnifferWorkspace].
class WebSnifferAddressToolbar extends StatelessWidget {
  const WebSnifferAddressToolbar({
    super.key,
    required this.keyPrefix,
    required this.strings,
    required this.urlController,
    required this.hasEmbeddedWebView,
    required this.currentUrl,
    required this.isBookmarked,
    required this.sniffing,
    required this.adBlockEnabled,
    required this.desktopUserAgent,
    required this.hasSessionCookie,
    required this.activeDownloadsCount,
    required this.onGoBack,
    required this.onReload,
    required this.onSubmit,
    required this.onToggleBookmark,
    required this.onToggleAdBlock,
    required this.onToggleUserAgent,
    required this.onEditCookie,
  });

  final String keyPrefix;
  final WebSnifferStrings strings;
  final TextEditingController urlController;
  final bool hasEmbeddedWebView;
  final String currentUrl;
  final bool isBookmarked;
  final bool sniffing;
  final bool adBlockEnabled;
  final bool desktopUserAgent;
  final bool hasSessionCookie;
  final int activeDownloadsCount;
  final VoidCallback onGoBack;
  final VoidCallback onReload;
  final VoidCallback onSubmit;
  final VoidCallback onToggleBookmark;
  final ValueChanged<bool> onToggleAdBlock;
  final VoidCallback onToggleUserAgent;
  final VoidCallback onEditCookie;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final adaptive = FiraAdaptiveInfo.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (hasEmbeddedWebView) ...[
                  IconButton(
                    tooltip: strings.backTooltip,
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    onPressed: onGoBack,
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    tooltip: strings.reloadTooltip,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: onReload,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
                Expanded(
                  child: TextField(
                    key: Key('${keyPrefix}_url_field'),
                    controller: urlController,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => onSubmit(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: strings.urlHint,
                      prefixIcon: const Icon(Icons.language_rounded, size: 18),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: strings.pasteTooltip,
                            icon: const Icon(
                              Icons.content_paste_rounded,
                              size: 16,
                            ),
                            onPressed: () async {
                              final clip = await Clipboard.getData(
                                Clipboard.kTextPlain,
                              );
                              final t = clip?.text?.trim() ?? '';
                              if (t.isNotEmpty && context.mounted) {
                                urlController.text = t;
                              }
                            },
                          ),
                          if (currentUrl.isNotEmpty)
                            IconButton(
                              key: Key('${keyPrefix}_bookmark_btn'),
                              tooltip: strings.bookmarksTitle,
                              icon: Icon(
                                isBookmarked
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_border_rounded,
                                size: 18,
                                color: isBookmarked ? colors.primary : null,
                              ),
                              onPressed: onToggleBookmark,
                            ),
                        ],
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.xs),
                FilledButton.icon(
                  key: Key('${keyPrefix}_go_btn'),
                  onPressed: sniffing ? null : onSubmit,
                  icon: sniffing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.radar_rounded, size: 16),
                  label: Text(
                    adaptive.isCompact ? strings.goCompact : strings.goSniff,
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.shield_outlined, size: 15),
                  label: Text(strings.adBlock),
                  selected: adBlockEnabled,
                  onSelected: onToggleAdBlock,
                ),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    desktopUserAgent
                        ? Icons.desktop_windows_outlined
                        : Icons.smartphone_rounded,
                    size: 15,
                  ),
                  label: Text(
                    desktopUserAgent ? strings.desktopUa : strings.mobileUa,
                  ),
                  onPressed: onToggleUserAgent,
                ),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    hasSessionCookie
                        ? Icons.cookie_rounded
                        : Icons.cookie_outlined,
                    size: 15,
                  ),
                  label: const Text('Cookie'),
                  onPressed: onEditCookie,
                ),
                if (activeDownloadsCount > 0)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.downloading_rounded, size: 15),
                    label: Text('$activeDownloadsCount'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Detected stream candidate picker tray (current-page-only default,
/// size-descending ordering, `< 10s` ad filter badge, 1-tap Save & Play).
class WebSnifferDetectedTray extends StatelessWidget {
  const WebSnifferDetectedTray({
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
    this.strings,
    this.keyPrefix = 'web_sniffer',
  });

  final List<WebDetectedMedia> visible;
  final int hiddenShortCount;
  final bool currentPageOnly;
  final bool showScopeToggle;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final ValueChanged<bool> onToggleCurrentPageOnly;
  final VoidCallback onClear;
  final void Function(WebDetectedMedia media) onSave;
  final void Function(WebDetectedMedia media) onPlay;
  final WebSnifferStrings? strings;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final s = strings ?? WebSnifferStrings.general(context);
    final colors = Theme.of(context).colorScheme;

    return Card(
      key: Key('${keyPrefix}_detected_tray'),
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
                          s.detectedCount(visible.length),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        if (hiddenShortCount > 0)
                          Text(
                            s.shortFiltered(hiddenShortCount),
                            key: Key('${keyPrefix}_short_filtered_badge'),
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
                        key: Key('${keyPrefix}_scope_toggle'),
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          currentPageOnly ? s.currentPageOnly : s.allPages,
                        ),
                        selected: currentPageOnly,
                        onSelected: onToggleCurrentPageOnly,
                      ),
                    ),
                  if (visible.isNotEmpty)
                    TextButton(
                      onPressed: onClear,
                      child: Text(s.clearStreams),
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
                itemBuilder: (ctx, idx) =>
                    _buildRow(ctx, idx, visible[idx], s, colors),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRow(
    BuildContext ctx,
    int idx,
    WebDetectedMedia item,
    WebSnifferStrings s,
    ColorScheme colors,
  ) {
    final sizeBytes = item.effectiveSizeBytes;
    final sizeLabel = sizeBytes != null
        ? formatWebMediaBytes(sizeBytes, estimated: item.isSizeEstimated)
        : (!item.probeCompleted ? s.probingSize : '');
    final durLabel = item.durationSeconds != null
        ? formatWebMediaDuration(item.durationSeconds!)
        : '';
    final metaParts = <String>[
      if (sizeLabel.isNotEmpty) sizeLabel,
      if (durLabel.isNotEmpty) durLabel,
    ];

    return Padding(
      key: Key('${keyPrefix}_row_$idx'),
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
                        key: Key('${keyPrefix}_meta_$idx'),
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
            tooltip: s.copyUrlTooltip,
            icon: const Icon(Icons.copy_rounded, size: 16),
            onPressed: () =>
                unawaited(Clipboard.setData(ClipboardData(text: item.url))),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 4),
          FilledButton.tonalIcon(
            key: Key('${keyPrefix}_save_$idx'),
            onPressed: () => onSave(item),
            icon: const Icon(Icons.download_rounded, size: 16),
            label: Text(s.saveOffline),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            key: Key('${keyPrefix}_play_$idx'),
            onPressed: () => onPlay(item),
            icon: const Icon(Icons.play_arrow_rounded, size: 16),
            label: Text(s.playOnline),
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
/// active embedded WebView so the user can verify manually and retry.
class WebSnifferCfInlineBanner extends StatelessWidget {
  const WebSnifferCfInlineBanner({
    super.key,
    required this.onRetry,
    this.strings,
    this.keyPrefix = 'web_sniffer',
  });

  final VoidCallback onRetry;
  final WebSnifferStrings? strings;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final s = strings ?? WebSnifferStrings.general(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: FiraSurfaceCard(
        key: Key('${keyPrefix}_cf_inline_banner'),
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
                s.cfInlineHint,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            TextButton(onPressed: onRetry, child: Text(s.retry)),
          ],
        ),
      ),
    );
  }
}

/// Start surface shown inside [WebSnifferWorkspace] whenever no embedded WebView
/// is currently active (bookmarks, recent history, sniffing status & errors).
class WebSnifferStartSurface extends StatelessWidget {
  const WebSnifferStartSurface({
    super.key,
    required this.store,
    required this.sniffing,
    required this.statusError,
    this.statusFailure,
    this.failureBannerBuilder,
    this.onRetryCurrent,
    this.onOpenBrowserVerify,
    required this.onOpenUrl,
    required this.onRemoveBookmark,
    required this.onClearHistory,
    this.strings,
    this.keyPrefix = 'web_sniffer',
  });

  final WebSnifferState store;
  final bool sniffing;
  final String? statusError;
  final WebRequestFailure? statusFailure;
  final Widget Function(
    BuildContext context,
    WebRequestFailure failure,
    VoidCallback? onOpenBrowser,
    VoidCallback? onRetry,
  )?
  failureBannerBuilder;
  final VoidCallback? onRetryCurrent;
  final VoidCallback? onOpenBrowserVerify;
  final ValueChanged<String> onOpenUrl;
  final ValueChanged<String> onRemoveBookmark;
  final VoidCallback onClearHistory;
  final WebSnifferStrings? strings;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final s = strings ?? WebSnifferStrings.general(context);
    final colors = Theme.of(context).colorScheme;
    final firaColors = context.firaColors;

    return Card(
      margin: EdgeInsets.zero,
      child: ListView(
        padding: const EdgeInsets.all(FiraSpacing.md),
        children: [
          if (statusFailure != null) ...[
            if (failureBannerBuilder != null)
              failureBannerBuilder!(
                context,
                statusFailure!,
                onOpenBrowserVerify,
                onRetryCurrent,
              )
            else
              _DefaultWebFailureBanner(
                key: Key('${keyPrefix}_failure_banner'),
                failure: statusFailure!,
                strings: s,
                onOpenBrowser: onOpenBrowserVerify,
                onRetry: onRetryCurrent,
                firaColors: firaColors,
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
                Text(s.sniffing),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
          ],
          Text(
            s.noMediaYet,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
          if (store.bookmarks.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Text(
              s.bookmarksTitle,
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
                    s.historyTitle,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextButton(
                  onPressed: onClearHistory,
                  child: Text(s.clearStreams),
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

class _DefaultWebFailureBanner extends StatelessWidget {
  const _DefaultWebFailureBanner({
    super.key,
    required this.failure,
    required this.strings,
    required this.firaColors,
    this.onOpenBrowser,
    this.onRetry,
  });

  final WebRequestFailure failure;
  final WebSnifferStrings strings;
  final FiraColors firaColors;
  final VoidCallback? onOpenBrowser;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final isCf = failure.isCloudflareChallenge;
    final canOpenBrowser =
        onOpenBrowser != null && failure.code != WebFailureCode.ssrfBlocked;

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isCf ? Icons.verified_user_outlined : Icons.error_outline_rounded,
                size: 19,
                color: isCf ? firaColors.accent : firaColors.danger,
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Text(
                  failure.message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: firaColors.onSurface,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
          if (canOpenBrowser || onRetry != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                if (canOpenBrowser)
                  isCf
                      ? FilledButton.icon(
                          onPressed: onOpenBrowser,
                          icon: const Icon(Icons.language_rounded, size: 16),
                          label: Text(strings.cfOpenBrowserBtn),
                        )
                      : OutlinedButton.icon(
                          onPressed: onOpenBrowser,
                          icon: const Icon(Icons.language_rounded, size: 16),
                          label: Text(strings.cfOpenBrowserBtn),
                        ),
                if (onRetry != null)
                  TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(strings.retry),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
