// SurfSave-compatible zero-rule Web Browser, Video Sniffer & Downloader Tab
// inside Fira Player's isolated NSFW Hub (`NsfwOnlineSubTab.surfSave`).
//
// - Windows: embeds a live interactive Edge WebView2 (`webview_windows`) directly
//   in the tab with real-time `.m3u8` / `.mpd` / `.mp4` / `.webm` network + DOM
//   interception (no rules needed).
// - Android / macOS / Linux: runs `SurfSaveMediaSniffer` (native Android WebView
//   JS sniffer + deep HTML/iframe/HLS master-variant parser).
// - Every detected video stream offers 1-tap Online Playback in `VideoPlayerPage`
//   (forwarding exact Referer / UA / Cookie) and 1-tap Private Offline Save via
//   `nsfwDownloadManagerProvider` (supporting both direct MP4 & multi-segment HLS).

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../bridge/fira_core_service.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../player/video_player_page.dart';
import 'nsfw_download_manager.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_models.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_store.dart';

/// Origin-scoped in-memory cookie jar preventing Site A cookies from leaking
/// to Site B or unrelated media origins in SurfSave.
class SurfSaveOriginCookieJar {
  final Map<String, String> _byOrigin = <String, String>{};

  static String? originKeyForUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.trim().isEmpty) {
      return null;
    }
    return uri.origin.toLowerCase();
  }

  String? cookieForUrl(String rawUrl) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return null;
    final value = _byOrigin[origin];
    return (value != null && value.isNotEmpty) ? value : null;
  }

  void setCookieForUrl(String rawUrl, String cookie) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return;
    final trimmed = cookie.trim();
    if (trimmed.isEmpty) {
      _byOrigin.remove(origin);
    } else {
      _byOrigin[origin] = trimmed;
    }
  }

  void clear() => _byOrigin.clear();
}

class NsfwSurfSaveTab extends ConsumerStatefulWidget {
  const NsfwSurfSaveTab({
    super.key,
    required this.gutter,
    this.bottomPadding = FiraSpacing.xxxl,
  });

  final double gutter;
  final double bottomPadding;

  @override
  ConsumerState<NsfwSurfSaveTab> createState() => _NsfwSurfSaveTabState();
}

class _NsfwSurfSaveTabState extends ConsumerState<NsfwSurfSaveTab> {
  final TextEditingController _urlCtrl = TextEditingController();
  final List<StreamSubscription<dynamic>> _wvSubs = [];

  WebviewController? _winWebView;
  bool _winWebViewReady = false;
  bool _winWebViewInitFailed = false;

  String _currentUrl = '';
  String _currentTitle = '';
  final SurfSaveOriginCookieJar _cookieJar = SurfSaveOriginCookieJar();
  bool _sniffing = false;
  bool _candidatesExpanded = true;
  String? _statusError;
  List<SurfSaveDetectedMedia> _detected = const [];

  static bool get _supportsEmbeddedWindowsWebView =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void dispose() {
    _urlCtrl.dispose();
    for (final s in _wvSubs) {
      unawaited(s.cancel());
    }
    _wvSubs.clear();
    final wv = _winWebView;
    _winWebView = null;
    if (wv != null) {
      unawaited(wv.dispose());
    }
    super.dispose();
  }

  Future<void> _ensureWindowsWebView(SurfSaveState prefs) async {
    if (!_supportsEmbeddedWindowsWebView ||
        _winWebViewReady ||
        _winWebViewInitFailed) {
      return;
    }
    final ctrl = WebviewController();
    try {
      await ctrl.initialize();
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await ctrl.setUserAgent(
        prefs.desktopUserAgent
            ? SurfSaveMediaSniffer.desktopUserAgent
            : SurfSaveMediaSniffer.mobileUserAgent,
      );
      _wvSubs.addAll([
        ctrl.url.listen((u) {
          if (!mounted || u.trim().isEmpty) return;
          setState(() {
            _currentUrl = u;
            if (_urlCtrl.text != u) _urlCtrl.text = u;
          });
        }),
        ctrl.title.listen((t) {
          if (!mounted || t.trim().isEmpty) return;
          setState(() => _currentTitle = t.trim());
        }),
        ctrl.loadingState.listen((st) {
          if (st == LoadingState.navigationCompleted) {
            unawaited(
              ctrl
                  .executeScript(SurfSaveMediaSniffer.buildWebViewSnifferJs())
                  .catchError((_) {}),
            );
          }
        }),
        ctrl.onM3USourceLoaded.listen((data) {
          _recordLiveWebViewStream(
            data['url']?.toString(),
            kindOverride: SurfSaveMediaKind.hls,
          );
        }),
        ctrl.onVideoSourceLoaded.listen((data) {
          _recordLiveWebViewStream(data['url']?.toString());
        }),
        ctrl.webMessage.listen((msg) {
          try {
            final parsed = msg is String ? jsonDecode(msg) : msg;
            if (parsed is Map && parsed['type'] == 'surfsave_media') {
              final msgPageUrl = parsed['pageUrl']?.toString().trim();
              final cookieOwnerUrl =
                  (msgPageUrl != null && msgPageUrl.isNotEmpty)
                  ? msgPageUrl
                  : _currentUrl;
              final cookie = parsed['cookie']?.toString();
              if (cookie != null &&
                  cookie.isNotEmpty &&
                  cookieOwnerUrl.isNotEmpty) {
                _cookieJar.setCookieForUrl(cookieOwnerUrl, cookie);
              }
              _recordLiveWebViewStream(
                parsed['url']?.toString(),
                titleOverride: parsed['title']?.toString(),
                pageUrlOverride: msgPageUrl,
              );
            }
          } catch (_) {}
        }),
      ]);
      if (mounted) {
        setState(() {
          _winWebView = ctrl;
          _winWebViewReady = true;
        });
      } else {
        await ctrl.dispose();
      }
    } catch (_) {
      try {
        await ctrl.dispose();
      } catch (_) {}
      if (mounted) setState(() => _winWebViewInitFailed = true);
    }
  }

  void _recordLiveWebViewStream(
    String? rawUrl, {
    SurfSaveMediaKind? kindOverride,
    String? titleOverride,
    String? pageUrlOverride,
  }) {
    if (!mounted || rawUrl == null || rawUrl.trim().isEmpty) return;
    final clean = SurfSaveMediaSniffer.normalizeCandidateUrl(rawUrl);
    if (clean == null) return;
    final kind = kindOverride ?? SurfSaveMediaSniffer.classifyMediaUrl(clean);
    if (kind == null) return;
    if (_detected.any((e) => e.url == clean)) return;

    final prefs = ref.read(surfSaveStoreProvider);
    final pageUrl = (pageUrlOverride?.trim().isNotEmpty ?? false)
        ? pageUrlOverride!.trim()
        : (_currentUrl.isNotEmpty ? _currentUrl : clean);
    final title = (titleOverride?.trim().isNotEmpty ?? false)
        ? titleOverride!.trim()
        : (_currentTitle.isNotEmpty ? _currentTitle : Uri.parse(pageUrl).host);

    final item = SurfSaveDetectedMedia(
      url: clean,
      title: title,
      kind: kind,
      pageUrl: pageUrl,
      qualityLabel: SurfSaveMediaSniffer.inferQualityFromUrl(clean),
      referer: pageUrl,
      userAgent: prefs.desktopUserAgent
          ? SurfSaveMediaSniffer.desktopUserAgent
          : SurfSaveMediaSniffer.mobileUserAgent,
      cookie: _cookieJar.cookieForUrl(clean),
      detectedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    setState(() {
      _detected = [item, ..._detected]
        ..sort((a, b) => b.rankScore.compareTo(a.rankScore));
      _candidatesExpanded = true;
    });
  }

  String _normalizeInputUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  Future<void> _openAndSniff([String? overrideUrl]) async {
    final raw = overrideUrl ?? _urlCtrl.text;
    final targetUrl = _normalizeInputUrl(raw);
    if (targetUrl.isEmpty) return;

    _urlCtrl.text = targetUrl;
    final prefs = ref.read(surfSaveStoreProvider);
    setState(() {
      _currentUrl = targetUrl;
      _statusError = null;
      _sniffing = true;
    });

    // Load live interactive WebView on Windows if available.
    if (_supportsEmbeddedWindowsWebView && !_winWebViewInitFailed) {
      await _ensureWindowsWebView(prefs);
      if (_winWebViewReady && _winWebView != null) {
        try {
          await _winWebView!.loadUrl(targetUrl);
        } catch (_) {}
      }
    }

    // Run zero-rule sniffer (HTTP HTML/iframe/HLS variants + Android WebViewSniffer).
    final res = await SurfSaveMediaSniffer.sniffPage(
      pageUrl: targetUrl,
      userAgent: prefs.desktopUserAgent
          ? SurfSaveMediaSniffer.desktopUserAgent
          : SurfSaveMediaSniffer.mobileUserAgent,
      cookie: _cookieJar.cookieForUrl(targetUrl),
      adBlocker: prefs.adBlockEnabled,
    );
    if (!mounted) return;

    final merged = <String, SurfSaveDetectedMedia>{
      for (final d in _detected) d.url: d,
      for (final d in res.candidates) d.url: d,
    }.values.toList()..sort((a, b) => b.rankScore.compareTo(a.rankScore));

    setState(() {
      _currentTitle = res.pageTitle.isNotEmpty ? res.pageTitle : _currentTitle;
      _detected = merged;
      _statusError = res.error;
      _sniffing = false;
      if (merged.isNotEmpty) _candidatesExpanded = true;
    });

    unawaited(
      ref.read(surfSaveStoreProvider.notifier).recordVisit(
            url: targetUrl,
            title: res.pageTitle,
            detectedCount: res.candidates.length,
          ),
    );
  }

  Future<void> _playDetected(SurfSaveDetectedMedia media) async {
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'surfsave:${media.url.hashCode}',
      title: media.title,
      subtitle: '${media.kind.badge} · ${media.qualityLabel}',
      uri: media.url,
      viaProxy: false,
      container: media.kind.defaultExt,
      sizeBytes: media.contentLengthBytes ?? 0,
      resumePositionMs: 0,
      durationMs: 0,
    );
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          httpHeaders: media.buildPlaybackHeaders(),
        ),
      ),
    );
  }

  Future<void> _saveDetected(SurfSaveDetectedMedia media) async {
    final nl = NsfwL10n.of(context);
    final summary = NsfwVideoSummary(
      sourceId: 'surfsave',
      itemId: 'ss_${media.url.hashCode.abs()}',
      title: media.title,
      coverUrl: media.posterUrl,
      detailUrl: media.pageUrl,
    );
    final stream = NsfwStreamOption(
      label: '${media.kind.badge}_${media.qualityLabel}',
      url: media.url,
      format: media.kind.defaultExt,
      headers: media.buildPlaybackHeaders(),
    );
    try {
      await ref
          .read(nsfwDownloadManagerProvider.notifier)
          .enqueueDownload(summary: summary, stream: stream);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(nl.surfSaveQueuedToast),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString()),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  String get _activeCookieTargetUrl =>
      _currentUrl.isNotEmpty ? _currentUrl : _normalizeInputUrl(_urlCtrl.text);

  Future<void> _toggleUserAgent(bool nextDesktop) async {
    await ref
        .read(surfSaveStoreProvider.notifier)
        .setDesktopUserAgent(nextDesktop);
    final wv = _winWebView;
    if (wv != null) {
      try {
        await wv.setUserAgent(
          nextDesktop
              ? SurfSaveMediaSniffer.desktopUserAgent
              : SurfSaveMediaSniffer.mobileUserAgent,
        );
      } catch (_) {}
    }
  }

  Future<void> _editSessionCookie() async {
    final nl = NsfwL10n.of(context);
    final targetUrl = _activeCookieTargetUrl;
    final ctrl = TextEditingController(
      text: _cookieJar.cookieForUrl(targetUrl) ?? '',
    );
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(nl.surfSaveCookieTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              nl.surfSaveCookieHint,
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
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
    if (saved != null && mounted && targetUrl.isNotEmpty) {
      setState(() => _cookieJar.setCookieForUrl(targetUrl, saved));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final store = ref.watch(surfSaveStoreProvider);
    final downloads = ref.watch(nsfwDownloadManagerProvider);
    final activeDownloads = downloads
        .where(
          (d) =>
              d.status == NsfwDownloadStatus.downloading ||
              d.status == NsfwDownloadStatus.queued,
        )
        .length;
    final colors = Theme.of(context).colorScheme;
    final adaptive = FiraAdaptiveInfo.of(context);
    final isBookmarked =
        _currentUrl.isNotEmpty && store.isBookmarked(_currentUrl);

    return Padding(
      key: const Key('nsfw_surfsave_tab'),
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        0,
        widget.gutter,
        widget.bottomPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Address bar + Browser Controls
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (_winWebViewReady && _winWebView != null) ...[
                        IconButton(
                          tooltip: 'Back',
                          icon: const Icon(Icons.arrow_back_rounded, size: 18),
                          onPressed: () => unawaited(_winWebView!.goBack()),
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          tooltip: 'Reload',
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          onPressed: () => unawaited(_winWebView!.reload()),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                      Expanded(
                        child: TextField(
                          key: const Key('nsfw_surfsave_url_field'),
                          controller: _urlCtrl,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.go,
                          onSubmitted: (_) => unawaited(_openAndSniff()),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: nl.surfSaveUrlHint,
                            prefixIcon: const Icon(
                              Icons.language_rounded,
                              size: 18,
                            ),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Paste',
                                  icon: const Icon(
                                    Icons.content_paste_rounded,
                                    size: 16,
                                  ),
                                  onPressed: () async {
                                    final clip = await Clipboard.getData(
                                      Clipboard.kTextPlain,
                                    );
                                    final t = clip?.text?.trim() ?? '';
                                    if (t.isNotEmpty && mounted) {
                                      _urlCtrl.text = t;
                                    }
                                  },
                                ),
                                if (_currentUrl.isNotEmpty)
                                  IconButton(
                                    key: const Key('nsfw_surfsave_bookmark_btn'),
                                    tooltip: nl.surfSaveBookmarksTitle,
                                    icon: Icon(
                                      isBookmarked
                                          ? Icons.bookmark_rounded
                                          : Icons.bookmark_border_rounded,
                                      size: 18,
                                      color: isBookmarked
                                          ? colors.primary
                                          : null,
                                    ),
                                    onPressed: () => unawaited(
                                      ref
                                          .read(surfSaveStoreProvider.notifier)
                                          .toggleBookmark(
                                            url: _currentUrl,
                                            title: _currentTitle.isNotEmpty
                                                ? _currentTitle
                                                : _currentUrl,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      FilledButton.icon(
                        key: const Key('nsfw_surfsave_go_btn'),
                        onPressed: _sniffing
                            ? null
                            : () => unawaited(_openAndSniff()),
                        icon: _sniffing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.radar_rounded, size: 16),
                        label: Text(
                          adaptive.isCompact ? nl.surfSavePlayOnline : nl.surfSaveGoSniff,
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
                        label: Text(nl.surfSaveAdBlock),
                        selected: store.adBlockEnabled,
                        onSelected: (v) => unawaited(
                          ref
                              .read(surfSaveStoreProvider.notifier)
                              .setAdBlock(v),
                        ),
                      ),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          store.desktopUserAgent
                              ? Icons.desktop_windows_outlined
                              : Icons.smartphone_rounded,
                          size: 15,
                        ),
                        label: Text(
                          store.desktopUserAgent
                              ? nl.surfSaveDesktopUa
                              : nl.surfSaveMobileUa,
                        ),
                        onPressed: () => unawaited(
                          _toggleUserAgent(!store.desktopUserAgent),
                        ),
                      ),
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          _cookieJar.cookieForUrl(_activeCookieTargetUrl) !=
                                  null
                              ? Icons.cookie_rounded
                              : Icons.cookie_outlined,
                          size: 15,
                        ),
                        label: const Text('Cookie'),
                        onPressed: () => unawaited(_editSessionCookie()),
                      ),
                      if (activeDownloads > 0)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.downloading_rounded, size: 15),
                          label: Text('$activeDownloads'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),

          // 2. Main workspace: Embedded WebView (Windows when active) OR Bookmarks/History start surface
          Expanded(
            child: _buildMainViewport(context, nl, store, colors),
          ),

          // 3. Detected Media Candidates Drawer (1-tap Play Online & 1-tap Private Save)
          const SizedBox(height: FiraSpacing.sm),
          _buildDetectedMediaTray(context, nl, colors),
        ],
      ),
    );
  }

  Widget _buildMainViewport(
    BuildContext context,
    NsfwL10n nl,
    SurfSaveState store,
    ColorScheme colors,
  ) {
    if (_winWebViewReady && _winWebView != null && _currentUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(FiraRadius.md),
          ),
          child: Webview(_winWebView!),
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: ListView(
        padding: const EdgeInsets.all(FiraSpacing.md),
        children: [
          if (_statusError != null) ...[
            Container(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(FiraRadius.sm),
              ),
              child: Text(
                _statusError!,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
          if (_sniffing) ...[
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
                    onPressed: () => unawaited(_openAndSniff(bm.url)),
                    onDeleted: () => unawaited(
                      ref
                          .read(surfSaveStoreProvider.notifier)
                          .removeBookmark(bm.id),
                    ),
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
                  onPressed: () => unawaited(
                    ref.read(surfSaveStoreProvider.notifier).clearHistory(),
                  ),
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
                onTap: () => unawaited(_openAndSniff(h.url)),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildDetectedMediaTray(
    BuildContext context,
    NsfwL10n nl,
    ColorScheme colors,
  ) {
    return Card(
      key: const Key('nsfw_surfsave_detected_tray'),
      margin: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () =>
                setState(() => _candidatesExpanded = !_candidatesExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    _detected.isEmpty
                        ? Icons.video_library_outlined
                        : Icons.ondemand_video_rounded,
                    size: 18,
                    color: _detected.isEmpty
                        ? colors.onSurfaceVariant
                        : colors.primary,
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                  Expanded(
                    child: Text(
                      nl.surfSaveDetectedCount(_detected.length),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (_detected.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _detected = const []),
                      child: Text(nl.surfSaveClearStreams),
                    ),
                  Icon(
                    _candidatesExpanded
                        ? Icons.expand_more_rounded
                        : Icons.expand_less_rounded,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
          if (_candidatesExpanded && _detected.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.md,
                  0,
                  FiraSpacing.md,
                  FiraSpacing.sm,
                ),
                itemCount: _detected.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (ctx, idx) {
                  final item = _detected[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: FiraSpacing.xs,
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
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
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.bodyMedium,
                              ),
                              Text(
                                item.url,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy URL',
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          onPressed: () => unawaited(
                            Clipboard.setData(ClipboardData(text: item.url)),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(width: 4),
                        FilledButton.tonalIcon(
                          key: Key('nsfw_surfsave_save_$idx'),
                          onPressed: () => unawaited(_saveDetected(item)),
                          icon: const Icon(Icons.download_rounded, size: 16),
                          label: Text(nl.surfSaveSaveOffline),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton.icon(
                          key: Key('nsfw_surfsave_play_$idx'),
                          onPressed: () => unawaited(_playDetected(item)),
                          icon: const Icon(Icons.play_arrow_rounded, size: 16),
                          label: Text(nl.surfSavePlayOnline),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
