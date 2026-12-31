// Thin NSFW SurfSave tray, inline CF banner, and start surface shims
// delegating to the shared `WebSniffer*` widgets with isolated NSFW copy
// (`NsfwL10n` / `NsfwUxL10n`), `NsfwFailureBanner`, and `nsfw_surfsave_*` keys.

import 'package:material_ui/material_ui.dart';

import '../downloads/downloads_l10n.dart';
import '../downloads/web_sniffer_detected_tray.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_models.dart';
import 'nsfw_online_widgets.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_store.dart';
import 'nsfw_ux_l10n.dart';

/// Builds NSFW-localized [WebSnifferStrings] for SurfSave widgets.
WebSnifferStrings nsfwWebSnifferStrings(BuildContext context) {
  final nl = NsfwL10n.of(context);
  final uxl = NsfwUxL10n.of(context);
  final dl = DownloadsL10n.of(context);
  return WebSnifferStrings(
    urlHint: nl.surfSaveUrlHint,
    goSniff: nl.surfSaveGoSniff,
    goCompact: dl.snifferGoCompact,
    sniffing: nl.surfSaveSniffing,
    detectedCount: nl.surfSaveDetectedCount,
    noMediaYet: nl.surfSaveNoMediaYet,
    playOnline: nl.surfSavePlayOnline,
    saveOffline: nl.surfSaveSaveOffline,
    queuedToast: nl.surfSaveQueuedToast,
    bookmarksTitle: nl.surfSaveBookmarksTitle,
    historyTitle: nl.surfSaveHistoryTitle,
    cookieTitle: nl.surfSaveCookieTitle,
    cookieHint: nl.surfSaveCookieHint,
    adBlock: nl.surfSaveAdBlock,
    desktopUa: nl.surfSaveDesktopUa,
    mobileUa: nl.surfSaveMobileUa,
    clearStreams: nl.surfSaveClearStreams,
    currentPageOnly: nl.surfSaveCurrentPageOnly,
    allPages: nl.surfSaveAllPages,
    shortFiltered: nl.surfSaveShortFiltered,
    probingSize: nl.surfSaveProbingSize,
    retry: nl.retry,
    cfInlineHint: uxl.cfSurfSaveInlineHint,
    cfVerifiedSyncedSnack: uxl.cfVerifiedSyncedSnack,
    cfOpenBrowserBtn: uxl.cfOpenBrowserBtn,
    copyUrlTooltip: uxl.cfCopyUrlBtn,
    pasteTooltip: dl.paste,
    backTooltip: dl.back,
    reloadTooltip: uxl.cfReloadTooltip,
  );
}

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
  Widget build(BuildContext context) => WebSnifferDetectedTray(
    visible: visible,
    hiddenShortCount: hiddenShortCount,
    currentPageOnly: currentPageOnly,
    showScopeToggle: showScopeToggle,
    expanded: expanded,
    strings: nsfwWebSnifferStrings(context),
    keyPrefix: 'nsfw_surfsave',
    onToggleExpanded: onToggleExpanded,
    onToggleCurrentPageOnly: onToggleCurrentPageOnly,
    onClear: onClear,
    onSave: onSave,
    onPlay: onPlay,
  );
}

class NsfwSurfSaveCfInlineBanner extends StatelessWidget {
  const NsfwSurfSaveCfInlineBanner({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => WebSnifferCfInlineBanner(
    onRetry: onRetry,
    strings: nsfwWebSnifferStrings(context),
    keyPrefix: 'nsfw_surfsave',
  );
}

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
  Widget build(BuildContext context) => WebSnifferStartSurface(
    store: store,
    sniffing: sniffing,
    statusError: statusError,
    statusFailure: statusFailure != null
        ? mapNsfwFailureToWeb(statusFailure!)
        : null,
    failureBannerBuilder: (ctx, failure, onOpenBrowser, onRetry) =>
        NsfwFailureBanner(
          key: const Key('nsfw_surfsave_failure_banner'),
          failure: statusFailure ?? mapWebFailureToNsfw(failure),
          onOpenBrowser: onOpenBrowser,
          onRetry: onRetry,
        ),
    onRetryCurrent: onRetryCurrent,
    onOpenBrowserVerify: onOpenBrowserVerify,
    onOpenUrl: onOpenUrl,
    onRemoveBookmark: onRemoveBookmark,
    onClearHistory: onClearHistory,
    strings: nsfwWebSnifferStrings(context),
    keyPrefix: 'nsfw_surfsave',
  );
}
