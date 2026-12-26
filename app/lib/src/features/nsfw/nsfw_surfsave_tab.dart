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

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard;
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
import 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar;
import 'nsfw_surfsave_store.dart';
import 'nsfw_surfsave_tray.dart';

export 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar;

typedef SurfSaveSniffPageFn = Future<SurfSaveSniffResult> Function({
  required String pageUrl,
  String? userAgent,
  String? cookie,
  bool adBlocker,
});

typedef SurfSaveProbeCandidateFn = Future<SurfSaveProbeResult> Function(
  SurfSaveDetectedMedia candidate,
  CancelToken? cancelToken,
);

class NsfwSurfSaveTab extends ConsumerStatefulWidget {
  const NsfwSurfSaveTab({
    super.key,
    required this.gutter,
    this.bottomPadding = FiraSpacing.xxxl,
    this.sniffPageOverride,
    this.probeCandidateOverride,
  });

  final double gutter;
  final double bottomPadding;
  final SurfSaveSniffPageFn? sniffPageOverride;
  final SurfSaveProbeCandidateFn? probeCandidateOverride;

  @override
  ConsumerState<NsfwSurfSaveTab> createState() => _NsfwSurfSaveTabState();
}

class _NsfwSurfSaveTabState extends ConsumerState<NsfwSurfSaveTab>
    with WidgetsBindingObserver {
  final TextEditingController _urlCtrl = TextEditingController();
  final List<StreamSubscription<dynamic>> _wvSubs = [];
  final SurfSaveCandidateSession _session = SurfSaveCandidateSession();
  final Set<String> _probedKeys = <String>{};

  WebviewController? _winWebView;
  Future<void>? _winWebViewInitFuture;
  int _winWebViewEpoch = 0;
  bool _winWebViewReady = false;
  bool _winWebViewInitFailed = false;
  bool _observerAttached = false;

  static const String _kWebViewMemoryArgs =
      '--js-flags=--max-old-space-size=256';

  String _currentUrl = '';
  String _currentTitle = '';
  final SurfSaveOriginCookieJar _cookieJar = SurfSaveOriginCookieJar();
  bool _sniffing = false;
  bool _candidatesExpanded = true;
  String? _statusError;

  static bool get _supportsEmbeddedWindowsWebView =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_observerAttached) {
      WidgetsBinding.instance.addObserver(this);
      _observerAttached = true;
    }
    if (!TickerMode.valuesOf(context).enabled &&
        (_winWebView != null || _winWebViewInitFuture != null)) {
      _releaseWindowsWebView(notify: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wv = _winWebView;
    if (wv == null) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      unawaited(wv.suspend().catchError((_) {}));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(wv.resume().catchError((_) {}));
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (_winWebView != null || _winWebViewInitFuture != null) {
      _releaseWindowsWebView(notify: true);
    }
  }

  void _releaseWindowsWebView({bool notify = true}) {
    _winWebViewEpoch += 1;
    for (final s in _wvSubs) {
      unawaited(s.cancel());
    }
    _wvSubs.clear();
    final wv = _winWebView;
    _winWebView = null;
    if (wv != null) {
      unawaited(wv.dispose().catchError((_) {}));
    }
    if (notify && _winWebViewReady && mounted) {
      setState(() => _winWebViewReady = false);
    } else {
      _winWebViewReady = false;
    }
  }

  @override
  void dispose() {
    if (_observerAttached) {
      WidgetsBinding.instance.removeObserver(this);
      _observerAttached = false;
    }
    _session.dispose();
    _urlCtrl.dispose();
    _releaseWindowsWebView(notify: false);
    super.dispose();
  }

  Future<void> _ensureWindowsWebView(SurfSaveState prefs) {
    if (!_supportsEmbeddedWindowsWebView ||
        _winWebViewReady ||
        _winWebViewInitFailed) {
      return Future<void>.value();
    }
    return _winWebViewInitFuture ??= _initWindowsWebView(prefs).whenComplete(
      () => _winWebViewInitFuture = null,
    );
  }

  Future<void> _initWindowsWebView(SurfSaveState prefs) async {
    final epoch = _winWebViewEpoch;
    try {
      await WebviewController.initializeEnvironment(
        additionalArguments: _kWebViewMemoryArgs,
      );
    } catch (_) {}
    final ctrl = WebviewController();
    try {
      await ctrl.initialize();
      if (!mounted || epoch != _winWebViewEpoch) {
        await ctrl.dispose();
        return;
      }
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await ctrl.setUserAgent(
        prefs.desktopUserAgent
            ? SurfSaveMediaSniffer.desktopUserAgent
            : SurfSaveMediaSniffer.mobileUserAgent,
      );
      _wvSubs.addAll([
        ctrl.url.listen((u) {
          final clean = u.trim();
          if (!mounted ||
              clean.isEmpty ||
              clean.toLowerCase() == 'about:blank') {
            return;
          }
          final pageChanged =
              !SurfSaveCandidateSession.isSamePageUrl(clean, _currentUrl);
          setState(() {
            if (pageChanged) {
              _session.beginNavigation(clean);
              _probedKeys.clear();
              _currentTitle = '';
              _statusError = null;
            }
            _currentUrl = clean;
            if (_urlCtrl.text != clean) _urlCtrl.text = clean;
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
              if (msgPageUrl != null &&
                  msgPageUrl.isNotEmpty &&
                  !_session.matchesActivePage(msgPageUrl)) {
                return;
              }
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
              final durNum = parsed['duration'];
              final durationSeconds =
                  (durNum is num && durNum.isFinite && durNum > 0)
                  ? durNum.toDouble()
                  : null;
              final wNum = parsed['width'];
              final hNum = parsed['height'];
              _recordLiveWebViewStream(
                parsed['url']?.toString(),
                titleOverride: parsed['title']?.toString(),
                pageUrlOverride: msgPageUrl,
                durationSeconds: durationSeconds,
                width: (wNum is num && wNum > 0) ? wNum.round() : null,
                height: (hNum is num && hNum > 0) ? hNum.round() : null,
              );
            }
          } catch (_) {}
        }),
      ]);
      if (mounted && epoch == _winWebViewEpoch) {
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
    double? durationSeconds,
    int? width,
    int? height,
  }) {
    if (!mounted || rawUrl == null || rawUrl.trim().isEmpty) return;
    final clean = SurfSaveMediaSniffer.normalizeCandidateUrl(rawUrl);
    if (clean == null) return;
    final kind = kindOverride ?? SurfSaveMediaSniffer.classifyMediaUrl(clean);
    if (kind == null) return;

    final pageUrl = (pageUrlOverride?.trim().isNotEmpty ?? false)
        ? pageUrlOverride!.trim()
        : (_currentUrl.isNotEmpty ? _currentUrl : clean);

    if (_session.pageGeneration == 0) {
      _session.beginNavigation(pageUrl);
    }
    if (pageUrlOverride != null &&
        pageUrlOverride.trim().isNotEmpty &&
        !_session.matchesActivePage(pageUrlOverride)) {
      return;
    }

    final prefs = ref.read(surfSaveStoreProvider);
    final title = (titleOverride?.trim().isNotEmpty ?? false)
        ? titleOverride!.trim()
        : (_currentTitle.isNotEmpty ? _currentTitle : Uri.parse(pageUrl).host);
    final quality = (height != null && height > 0)
        ? '${height}p'
        : SurfSaveMediaSniffer.inferQualityFromUrl(clean);
    final generation = _session.pageGeneration;

    final item = SurfSaveDetectedMedia(
      url: clean,
      title: title,
      kind: kind,
      pageUrl: pageUrl,
      qualityLabel: quality,
      width: width,
      height: height,
      referer: pageUrl,
      userAgent: prefs.desktopUserAgent
          ? SurfSaveMediaSniffer.desktopUserAgent
          : SurfSaveMediaSniffer.mobileUserAgent,
      cookie: _cookieJar.cookieForUrl(clean),
      durationSeconds: durationSeconds,
      pageGeneration: generation,
      detectedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final merged = _session.upsertCandidate(
      item,
      generation: generation,
      reportedPageUrl: pageUrlOverride,
    );
    if (merged == null) return;

    setState(() {
      if (!merged.isShortAd) _candidatesExpanded = true;
    });
    if (!merged.isShortAd) {
      _scheduleProbes([merged], generation);
    }
  }

  void _scheduleProbes(List<SurfSaveDetectedMedia> items, int generation) {
    if (!mounted || generation != _session.pageGeneration || items.isEmpty) {
      return;
    }
    final toProbe = <SurfSaveDetectedMedia>[];
    for (final c in items) {
      if (c.isShortAd) continue;
      if (c.probeCompleted &&
          c.effectiveSizeBytes != null &&
          c.durationSeconds != null) {
        continue;
      }
      final key = '$generation:${c.url}';
      if (_probedKeys.add(key)) {
        toProbe.add(c);
      }
    }
    if (toProbe.isEmpty) return;

    final cancelToken = _session.probeCancelToken;
    unawaited(
      SurfSaveMediaProber.probeBatch(
        candidates: toProbe,
        cancelToken: cancelToken,
        probeOverride: widget.probeCandidateOverride,
        onCandidateProbed: (candidate, result) {
          if (!mounted || generation != _session.pageGeneration) return;
          final changed = _session.applyProbeResult(
            generation: generation,
            mediaUrl: candidate.url,
            probe: result,
          );
          if (changed && mounted) {
            setState(() {});
          }
        },
      ),
    );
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
    final navGen = _session.beginNavigation(targetUrl, forceReset: true);
    _probedKeys.clear();
    setState(() {
      _currentUrl = targetUrl;
      _currentTitle = '';
      _statusError = null;
      _sniffing = true;
    });

    // Load live interactive WebView on Windows lazily when user opens a page.
    if (_supportsEmbeddedWindowsWebView && !_winWebViewInitFailed) {
      await _ensureWindowsWebView(prefs);
      if (!mounted || navGen != _session.pageGeneration) return;
      if (_winWebViewReady && _winWebView != null) {
        try {
          await _winWebView!.loadUrl(targetUrl);
        } catch (_) {}
      }
    }

    // Run zero-rule sniffer (HTTP HTML/iframe/HLS variants + Android WebViewSniffer).
    final ua = prefs.desktopUserAgent
        ? SurfSaveMediaSniffer.desktopUserAgent
        : SurfSaveMediaSniffer.mobileUserAgent;
    final cookie = _cookieJar.cookieForUrl(targetUrl);
    final res = widget.sniffPageOverride != null
        ? await widget.sniffPageOverride!(
            pageUrl: targetUrl,
            userAgent: ua,
            cookie: cookie,
            adBlocker: prefs.adBlockEnabled,
          )
        : await SurfSaveMediaSniffer.sniffPage(
            pageUrl: targetUrl,
            userAgent: ua,
            cookie: cookie,
            adBlocker: prefs.adBlockEnabled,
          );
    if (!mounted) return;
    if (!_session.canAcceptSniffResult(
      generation: navGen,
      resultPageUrl: res.pageUrl,
    )) {
      return;
    }

    final activeGen = _session.pageGeneration;
    if (res.pageUrl.trim().isNotEmpty) {
      _session.acceptRedirectedPageUrl(
        generation: activeGen,
        finalPageUrl: res.pageUrl,
      );
    }

    final accepted = <SurfSaveDetectedMedia>[];
    for (final d in res.candidates) {
      final merged = _session.upsertCandidate(
        d,
        generation: navGen,
        reportedPageUrl: res.pageUrl,
        allowRedirectMatch: true,
      );
      if (merged != null) accepted.add(merged);
    }

    final visible = _session.visibleCandidates;
    setState(() {
      if (res.pageUrl.trim().isNotEmpty) {
        _currentUrl = res.pageUrl.trim();
        if (_urlCtrl.text != _currentUrl) _urlCtrl.text = _currentUrl;
      }
      _currentTitle = res.pageTitle.isNotEmpty ? res.pageTitle : _currentTitle;
      _statusError = res.error;
      _sniffing = false;
      if (visible.isNotEmpty) _candidatesExpanded = true;
    });

    _scheduleProbes(accepted, activeGen);

    unawaited(
      ref.read(surfSaveStoreProvider.notifier).recordVisit(
            url: res.pageUrl.trim().isNotEmpty ? res.pageUrl.trim() : targetUrl,
            title: res.pageTitle,
            detectedCount: visible.length,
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
      sizeBytes: media.effectiveSizeBytes ?? 0,
      resumePositionMs: 0,
      durationMs: media.durationSeconds != null
          ? (media.durationSeconds! * 1000).round()
          : 0,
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
                          onPressed: () {
                            if (_currentUrl.isNotEmpty) {
                              setState(() {
                                _session.beginNavigation(
                                  _currentUrl,
                                  forceReset: true,
                                );
                                _probedKeys.clear();
                              });
                            }
                            unawaited(_winWebView!.reload());
                          },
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
          NsfwSurfSaveDetectedTray(
            visible: _session.visibleCandidates,
            hiddenShortCount: _session.hiddenShortAdCount,
            currentPageOnly: _session.currentPageOnly,
            showScopeToggle:
                _session.hasOtherPageCandidates || !_session.currentPageOnly,
            expanded: _candidatesExpanded,
            onToggleExpanded: () =>
                setState(() => _candidatesExpanded = !_candidatesExpanded),
            onToggleCurrentPageOnly: (v) =>
                setState(() => _session.setCurrentPageOnly(v)),
            onClear: () => setState(() {
              _session.clear();
              _probedKeys.clear();
            }),
            onSave: (item) => unawaited(_saveDetected(item)),
            onPlay: (item) => unawaited(_playDetected(item)),
          ),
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
}
