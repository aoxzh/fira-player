// Shared zero-rule Web Browser, Video Sniffer & Downloader Workspace.
//
// Reused identically by:
// - General Offline Downloads (`DownloadsPage` -> Web Sniffer tab, saving to
//   `offlineWebDownloadManagerProvider` with `itemUid: 'webdl:...'`)
// - Isolated NSFW Hub (`NsfwSurfSaveTab`, saving to `nsfwDownloadManagerProvider`
//   with `itemUid: 'surfsave:...'` and isolated cookies/bookmarks/history)
//
// Lifecycle & memory hygiene:
// - Lazily initializes WebView ONLY on explicit navigation (zero initState boot).
// - Guards concurrent WebView2 init via `_winWebViewInitFuture ??=`.
// - Caps V8 heap (`--js-flags=--max-old-space-size=256`).
// - Releases WebView deterministically when hidden (`!TickerMode.valuesOf(context).enabled`),
//   suspends on app pause/hide, and releases on memory pressure & dispose without setState.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../player/video_player_page.dart';
import 'downloads_l10n.dart';
import 'web_sniffer_detected_tray.dart';
import 'web_sniffer_linux_webview_bridge.dart';
import 'web_sniffer_store.dart';
import 'web_sniffer_webview_bridge.dart';
import 'web_ssrf_guard.dart';
import 'web_video_prober.dart';
import 'web_video_sniffer_engine.dart';
import 'web_video_sniffer_session.dart';

typedef WebSniffPageFn = Future<WebSniffResult> Function({
  required String pageUrl,
  String? userAgent,
  String? cookie,
  bool adBlocker,
});

typedef WebProbeCandidateFn = Future<WebProbeResult> Function(
  WebDetectedMedia candidate,
  CancelToken? cancelToken,
);

typedef WebCfVerifyOpener = Future<WebCfVerificationResult?> Function(
  BuildContext context, {
  required String url,
});

typedef WebSnifferSaveCallback = Future<void> Function(
  WebDetectedMedia media,
  Map<String, String> headers,
);

/// Reusable interactive web video sniffer workspace widget.
class WebSnifferWorkspace extends ConsumerStatefulWidget {
  const WebSnifferWorkspace({
    super.key,
    required this.gutter,
    required this.cookieJarProvider,
    required this.storeProvider,
    required this.activeDownloadsCount,
    required this.itemUidPrefix,
    required this.onSaveCandidate,
    this.initialUrl,
    this.bottomPadding = FiraSpacing.xxxl,
    this.keyPrefix = 'web_sniffer',
    this.stringsBuilder,
    this.failureBannerBuilder,
    this.sniffPageOverride,
    this.probeCandidateOverride,
    this.openCfChallengeOverride,
    this.onPlayCandidateOverride,
  });

  final double gutter;
  final double bottomPadding;
  final Provider<WebOriginCookieJar> cookieJarProvider;
  final NotifierProvider<WebSnifferStoreNotifierBase, WebSnifferState>
  storeProvider;
  final int activeDownloadsCount;
  final String itemUidPrefix;
  final WebSnifferSaveCallback onSaveCandidate;
  final String? initialUrl;
  final String keyPrefix;
  final WebSnifferStrings Function(BuildContext context)? stringsBuilder;
  final Widget Function(
    BuildContext context,
    WebRequestFailure failure,
    VoidCallback? onOpenBrowser,
    VoidCallback? onRetry,
  )?
  failureBannerBuilder;
  final WebSniffPageFn? sniffPageOverride;
  final WebProbeCandidateFn? probeCandidateOverride;
  final WebCfVerifyOpener? openCfChallengeOverride;
  final Future<void> Function(
    WebDetectedMedia media,
    FiraPlaybackTarget target,
    Map<String, String> headers,
  )?
  onPlayCandidateOverride;

  @override
  ConsumerState<WebSnifferWorkspace> createState() =>
      _WebSnifferWorkspaceState();
}

class _WebSnifferWorkspaceState extends ConsumerState<WebSnifferWorkspace>
    with WidgetsBindingObserver {
  final TextEditingController _urlCtrl = TextEditingController();
  final List<StreamSubscription<dynamic>> _wvSubs = [];
  final WebCandidateSession _session = WebCandidateSession();
  final Set<String> _probedKeys = <String>{};

  WebviewController? _winWebView;
  Future<void>? _winWebViewInitFuture;
  int _winWebViewEpoch = 0;
  bool _winWebViewReady = false;
  bool _winWebViewInitFailed = false;
  WebSnifferMobileWebViewBridge? _mobileWebView;
  WebSnifferLinuxWebViewBridge? _linuxWebView;
  bool _observerAttached = false;
  bool _initialUrlApplied = false;

  static const String _kWebViewMemoryArgs =
      '--js-flags=--max-old-space-size=256';

  String _currentUrl = '';
  String _currentTitle = '';
  WebOriginCookieJar get _cookieJar => ref.read(widget.cookieJarProvider);
  bool _sniffing = false;
  bool _candidatesExpanded = true;
  String? _statusError;
  WebRequestFailure? _statusFailure;

  static bool get _supportsEmbeddedWindowsWebView =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  bool get _hasActiveEmbeddedWebView =>
      (_winWebViewReady && _winWebView != null) ||
      (_mobileWebView?.isReady ?? false) ||
      (_linuxWebView?.isOpen ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_observerAttached) {
      WidgetsBinding.instance.addObserver(this);
      _observerAttached = true;
    }
    if (!_initialUrlApplied) {
      _initialUrlApplied = true;
      final seed = widget.initialUrl?.trim() ?? '';
      if (seed.isNotEmpty) {
        _urlCtrl.text = seed;
      }
    }
    if (!TickerMode.valuesOf(context).enabled &&
        (_winWebView != null ||
            _winWebViewInitFuture != null ||
            (_mobileWebView?.hasInstance ?? false) ||
            (_linuxWebView?.isOpen ?? false))) {
      _releaseWindowsWebView(notify: false);
      _releaseMobileWebView(notify: false);
      _linuxWebView?.dispose();
    }
  }

  @override
  void didUpdateWidget(covariant WebSnifferWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSeed = widget.initialUrl?.trim() ?? '';
    if (nextSeed.isNotEmpty &&
        nextSeed != (oldWidget.initialUrl?.trim() ?? '') &&
        nextSeed != _urlCtrl.text.trim()) {
      _urlCtrl.text = nextSeed;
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
    if (_mobileWebView?.hasInstance ?? false) {
      _releaseMobileWebView(notify: true);
    }
    if (_linuxWebView?.isOpen ?? false) {
      _linuxWebView?.dispose();
      if (mounted) setState(() {});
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

  void _releaseMobileWebView({bool notify = true}) {
    final wasReady = _mobileWebView?.isReady ?? false;
    _mobileWebView?.release();
    if (notify && wasReady && mounted) {
      setState(() {});
    }
  }

  Future<void> _ensureMobileWebView(WebSnifferState prefs) async {
    if (!WebSnifferMobileWebViewBridge.isSupported) return;
    final bridge = _mobileWebView ??= WebSnifferMobileWebViewBridge(
      onPageNavigation: _handleEmbeddedNavigation,
      onTitleChanged: (t) {
        if (mounted && t.isNotEmpty) setState(() => _currentTitle = t);
      },
      onWebMessage: _handleWebMessageEvent,
      onStreamDetected: (url) => _recordLiveWebViewStream(url),
      isAdBlockEnabled: () => ref.read(widget.storeProvider).adBlockEnabled,
    );
    if (bridge.isReady || bridge.initFailed) return;
    await bridge.ensureInitialized(prefs);
    if (mounted && bridge.isReady) setState(() {});
  }

  void _handleEmbeddedNavigation(String clean) {
    if (!mounted || clean.isEmpty || clean.toLowerCase() == 'about:blank') {
      return;
    }
    final pageChanged = !WebCandidateSession.isSamePageUrl(clean, _currentUrl);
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
  }

  void _handleWebMessageEvent(WebSnifferMessageEvent ev) {
    final msgPageUrl = ev.pageUrl;
    if (msgPageUrl != null &&
        msgPageUrl.isNotEmpty &&
        !_session.matchesActivePage(msgPageUrl)) {
      return;
    }
    final cookieOwnerUrl = (msgPageUrl != null && msgPageUrl.isNotEmpty)
        ? msgPageUrl
        : _currentUrl;
    if (ev.cookie != null &&
        ev.cookie!.isNotEmpty &&
        cookieOwnerUrl.isNotEmpty) {
      _cookieJar.setCookieForUrl(cookieOwnerUrl, ev.cookie!);
    }
    _recordLiveWebViewStream(
      ev.url,
      titleOverride: ev.title,
      pageUrlOverride: msgPageUrl,
      durationSeconds: ev.durationSeconds,
      width: ev.width,
      height: ev.height,
    );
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
    _releaseMobileWebView(notify: false);
    _linuxWebView?.dispose();
    _linuxWebView = null;
    super.dispose();
  }

  Future<void> _ensureWindowsWebView(WebSnifferState prefs) {
    if (!_supportsEmbeddedWindowsWebView ||
        _winWebViewReady ||
        _winWebViewInitFailed) {
      return Future<void>.value();
    }
    return _winWebViewInitFuture ??= _initWindowsWebView(prefs).whenComplete(
      () => _winWebViewInitFuture = null,
    );
  }

  Future<void> _initWindowsWebView(WebSnifferState prefs) async {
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
            ? WebVideoSniffer.desktopUserAgent
            : WebVideoSniffer.mobileUserAgent,
      );
      _wvSubs.addAll([
        ctrl.url.listen((u) => _handleEmbeddedNavigation(u.trim())),
        ctrl.title.listen((t) {
          if (!mounted || t.trim().isEmpty) return;
          setState(() => _currentTitle = t.trim());
        }),
        ctrl.loadingState.listen((st) {
          if (st == LoadingState.navigationCompleted) {
            unawaited(
              ctrl
                  .executeScript(WebVideoSniffer.buildWebViewSnifferJs())
                  .catchError((_) {}),
            );
          }
        }),
        ctrl.onM3USourceLoaded.listen((data) {
          _recordLiveWebViewStream(
            data['url']?.toString(),
            kindOverride: WebMediaKind.hls,
          );
        }),
        ctrl.onVideoSourceLoaded.listen((data) {
          _recordLiveWebViewStream(data['url']?.toString());
        }),
        ctrl.webMessage.listen((msg) {
          final ev = parseWebSnifferMessage(msg);
          if (ev != null) _handleWebMessageEvent(ev);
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
    WebMediaKind? kindOverride,
    String? titleOverride,
    String? pageUrlOverride,
    double? durationSeconds,
    int? width,
    int? height,
  }) {
    if (!mounted || rawUrl == null || rawUrl.trim().isEmpty) return;
    final clean = WebVideoSniffer.normalizeCandidateUrl(rawUrl);
    if (clean == null) return;
    final kind = kindOverride ?? WebVideoSniffer.classifyMediaUrl(clean);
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

    final prefs = ref.read(widget.storeProvider);
    final title = (titleOverride?.trim().isNotEmpty ?? false)
        ? titleOverride!.trim()
        : (_currentTitle.isNotEmpty ? _currentTitle : Uri.parse(pageUrl).host);
    final quality = (height != null && height > 0)
        ? '${height}p'
        : WebVideoSniffer.inferQualityFromUrl(clean);
    final generation = _session.pageGeneration;

    final item = WebDetectedMedia(
      url: clean,
      title: title,
      kind: kind,
      pageUrl: pageUrl,
      qualityLabel: quality,
      width: width,
      height: height,
      referer: pageUrl,
      userAgent: prefs.desktopUserAgent
          ? WebVideoSniffer.desktopUserAgent
          : WebVideoSniffer.mobileUserAgent,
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

  void _scheduleProbes(List<WebDetectedMedia> items, int generation) {
    if (!mounted || generation != _session.pageGeneration || items.isEmpty) {
      return;
    }
    final toProbe = <WebDetectedMedia>[];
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
      WebMediaProber.probeBatch(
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
          if (changed && mounted) setState(() {});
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
    final prefs = ref.read(widget.storeProvider);
    final navGen = _session.beginNavigation(targetUrl, forceReset: true);
    _probedKeys.clear();
    setState(() {
      _currentUrl = targetUrl;
      _currentTitle = '';
      _statusError = null;
      _statusFailure = null;
      _sniffing = true;
    });

    if (_supportsEmbeddedWindowsWebView && !_winWebViewInitFailed) {
      await _ensureWindowsWebView(prefs);
      if (!mounted || navGen != _session.pageGeneration) return;
      if (_winWebViewReady && _winWebView != null) {
        try {
          await _winWebView!.loadUrl(targetUrl);
        } catch (_) {}
      }
    } else if (WebSnifferMobileWebViewBridge.isSupported) {
      await _ensureMobileWebView(prefs);
      if (!mounted || navGen != _session.pageGeneration) return;
      if (_mobileWebView?.isReady ?? false) {
        await _mobileWebView!.loadUrl(
          targetUrl,
          cookie: _cookieJar.cookieForUrl(targetUrl),
        );
      }
    } else if (WebSnifferLinuxWebViewBridge.isSupportedPlatform) {
      final linuxBridge = _linuxWebView ??= WebSnifferLinuxWebViewBridge(
        onPageNavigation: _handleEmbeddedNavigation,
        onTitleChanged: (t) {
          if (mounted && t.isNotEmpty) setState(() => _currentTitle = t);
        },
        onWebMessage: _handleWebMessageEvent,
        onStreamDetected: (url) => _recordLiveWebViewStream(url),
        isAdBlockEnabled: () =>
            mounted && ref.read(widget.storeProvider).adBlockEnabled,
        onWindowClosed: () {
          if (mounted) setState(() {});
        },
      );
      if (!linuxBridge.isUnavailable) {
        final opened = await linuxBridge.openAndLoad(targetUrl, prefs: prefs);
        if (!mounted || navGen != _session.pageGeneration) return;
        if (opened) setState(() {});
      }
    }

    final ua =
        _cookieJar.userAgentForUrl(targetUrl) ??
        (prefs.desktopUserAgent
            ? WebVideoSniffer.desktopUserAgent
            : WebVideoSniffer.mobileUserAgent);
    final cookie = _cookieJar.cookieForUrl(targetUrl);
    final res = widget.sniffPageOverride != null
        ? await widget.sniffPageOverride!(
            pageUrl: targetUrl,
            userAgent: ua,
            cookie: cookie,
            adBlocker: prefs.adBlockEnabled,
          )
        : await WebVideoSniffer.sniffPage(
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

    final accepted = <WebDetectedMedia>[];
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
      _statusFailure = res.failure;
      _sniffing = false;
      if (visible.isNotEmpty) _candidatesExpanded = true;
    });

    _scheduleProbes(accepted, activeGen);

    unawaited(
      ref.read(widget.storeProvider.notifier).recordVisit(
        url: res.pageUrl.trim().isNotEmpty ? res.pageUrl.trim() : targetUrl,
        title: res.pageTitle,
        detectedCount: visible.length,
      ),
    );
  }

  Future<void> _playDetected(WebDetectedMedia media) async {
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: '${widget.itemUidPrefix}${media.url.hashCode.abs()}',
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
    final headers = await buildLiveWebMediaHeaders(
      media: media,
      cookieJar: _cookieJar,
      winWebView: _winWebViewReady ? _winWebView : null,
      mobileWebView: _mobileWebView,
    );
    if (_linuxWebView?.isOpen ?? false) {
      final linuxCookie = await _linuxWebView!.cookiesForUrl(media.url);
      if (linuxCookie != null && linuxCookie.isNotEmpty) {
        final merged = mergeWebViewCookieHeaders([headers['Cookie'], linuxCookie]);
        if (merged != null && merged.isNotEmpty) {
          headers['Cookie'] = merged;
          _cookieJar.mergeCookieForUrl(media.url, merged);
        }
      }
    }
    if (!mounted) return;
    if (widget.onPlayCandidateOverride != null) {
      await widget.onPlayCandidateOverride!(media, target, headers);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(target: target, httpHeaders: headers),
      ),
    );
  }

  Future<void> _saveDetected(WebDetectedMedia media) async {
    final strings =
        widget.stringsBuilder?.call(context) ??
        WebSnifferStrings.general(context);
    final headers = await buildLiveWebMediaHeaders(
      media: media,
      cookieJar: _cookieJar,
      winWebView: _winWebViewReady ? _winWebView : null,
      mobileWebView: _mobileWebView,
    );
    if (_linuxWebView?.isOpen ?? false) {
      final linuxCookie = await _linuxWebView!.cookiesForUrl(media.url);
      if (linuxCookie != null && linuxCookie.isNotEmpty) {
        final merged = mergeWebViewCookieHeaders([headers['Cookie'], linuxCookie]);
        if (merged != null && merged.isNotEmpty) {
          headers['Cookie'] = merged;
          _cookieJar.mergeCookieForUrl(media.url, merged);
        }
      }
    }
    if (!mounted) return;
    try {
      await widget.onSaveCandidate(media, headers);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(strings.queuedToast),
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
        .read(widget.storeProvider.notifier)
        .setDesktopUserAgent(nextDesktop);
    final nextUa = nextDesktop
        ? WebVideoSniffer.desktopUserAgent
        : WebVideoSniffer.mobileUserAgent;
    final wv = _winWebView;
    if (wv != null) {
      try {
        await wv.setUserAgent(nextUa);
      } catch (_) {}
    }
    final mwv = _mobileWebView;
    if (mwv != null && mwv.isReady) {
      await mwv.setUserAgent(nextUa);
    }
  }

  Future<void> _editSessionCookie(WebSnifferStrings strings) async {
    final targetUrl = _activeCookieTargetUrl;
    final saved = await showWebSnifferCookieDialog(
      context,
      strings: strings,
      initialCookie: _cookieJar.cookieForUrl(targetUrl) ?? '',
    );
    if (saved != null && mounted && targetUrl.isNotEmpty) {
      setState(() => _cookieJar.setCookieForUrl(targetUrl, saved));
    }
  }

  Future<void> _openBrowserVerification(WebSnifferStrings strings) async {
    final target = _activeCookieTargetUrl;
    if (target.isEmpty) return;
    final res = widget.openCfChallengeOverride != null
        ? await widget.openCfChallengeOverride!(context, url: target)
        : await showWebCfChallengeSheet(context, url: target);
    if (!mounted || res == null || !res.completed) return;
    res.applyToCookieJar(_cookieJar);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(strings.cfVerifiedSyncedSnack)),
    );
    await _openAndSniff(target);
  }

  @override
  Widget build(BuildContext context) {
    final strings =
        widget.stringsBuilder?.call(context) ??
        WebSnifferStrings.general(context);
    final store = ref.watch(widget.storeProvider);
    final colors = Theme.of(context).colorScheme;
    final isBookmarked =
        _currentUrl.isNotEmpty && store.isBookmarked(_currentUrl);
    final pfx = widget.keyPrefix;

    return Padding(
      key: Key('${pfx}_tab'),
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        0,
        widget.gutter,
        widget.bottomPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WebSnifferAddressToolbar(
            keyPrefix: pfx,
            strings: strings,
            urlController: _urlCtrl,
            hasEmbeddedWebView: _hasActiveEmbeddedWebView,
            currentUrl: _currentUrl,
            isBookmarked: isBookmarked,
            sniffing: _sniffing,
            adBlockEnabled: store.adBlockEnabled,
            desktopUserAgent: store.desktopUserAgent,
            hasSessionCookie:
                _cookieJar.cookieForUrl(_activeCookieTargetUrl) != null,
            activeDownloadsCount: widget.activeDownloadsCount,
            onGoBack: () {
              if (_winWebView != null) {
                unawaited(_winWebView!.goBack());
              } else if (_mobileWebView != null) {
                unawaited(_mobileWebView!.goBack());
              } else if (_linuxWebView?.isOpen ?? false) {
                unawaited(_linuxWebView!.goBack());
              }
            },
            onReload: () {
              if (_currentUrl.isNotEmpty) {
                setState(() {
                  _session.beginNavigation(_currentUrl, forceReset: true);
                  _probedKeys.clear();
                });
              }
              if (_winWebView != null) {
                unawaited(_winWebView!.reload());
              } else if (_mobileWebView != null) {
                unawaited(_mobileWebView!.reload());
              } else if (_linuxWebView?.isOpen ?? false) {
                unawaited(_linuxWebView!.reload());
              }
            },
            onSubmit: () => unawaited(_openAndSniff()),
            onToggleBookmark: () => unawaited(
              ref
                  .read(widget.storeProvider.notifier)
                  .toggleBookmark(
                    url: _currentUrl,
                    title: _currentTitle.isNotEmpty
                        ? _currentTitle
                        : _currentUrl,
                  ),
            ),
            onToggleAdBlock: (v) => unawaited(
              ref.read(widget.storeProvider.notifier).setAdBlock(v),
            ),
            onToggleUserAgent: () =>
                unawaited(_toggleUserAgent(!store.desktopUserAgent)),
            onEditCookie: () => unawaited(_editSessionCookie(strings)),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Expanded(child: _buildMainViewport(context, store, colors, strings)),
          const SizedBox(height: FiraSpacing.sm),
          WebSnifferDetectedTray(
            visible: _session.visibleCandidates,
            hiddenShortCount: _session.hiddenShortAdCount,
            currentPageOnly: _session.currentPageOnly,
            showScopeToggle:
                _session.hasOtherPageCandidates || !_session.currentPageOnly,
            expanded: _candidatesExpanded,
            strings: strings,
            keyPrefix: pfx,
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
    WebSnifferState store,
    ColorScheme colors,
    WebSnifferStrings strings,
  ) {
    Widget? embedded;
    if (_winWebViewReady && _winWebView != null && _currentUrl.isNotEmpty) {
      embedded = Webview(_winWebView!);
    } else if (_currentUrl.isNotEmpty) {
      embedded = _mobileWebView?.buildView();
    }
    if (embedded != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_statusFailure?.isCloudflareChallenge == true)
            WebSnifferCfInlineBanner(
              strings: strings,
              keyPrefix: widget.keyPrefix,
              onRetry: () => unawaited(_openAndSniff(_currentUrl)),
            ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.md),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(FiraRadius.md),
                ),
                child: embedded,
              ),
            ),
          ),
        ],
      );
    }

    return WebSnifferStartSurface(
      store: store,
      sniffing: _sniffing,
      statusError: _statusError,
      statusFailure: _statusFailure,
      failureBannerBuilder: widget.failureBannerBuilder,
      strings: strings,
      keyPrefix: widget.keyPrefix,
      onRetryCurrent: _activeCookieTargetUrl.isNotEmpty
          ? () => unawaited(_openAndSniff(_activeCookieTargetUrl))
          : null,
      onOpenBrowserVerify: _activeCookieTargetUrl.isNotEmpty
          ? () => unawaited(_openBrowserVerification(strings))
          : null,
      onOpenUrl: (url) => unawaited(_openAndSniff(url)),
      onRemoveBookmark: (id) =>
          unawaited(ref.read(widget.storeProvider.notifier).removeBookmark(id)),
      onClearHistory: () =>
          unawaited(ref.read(widget.storeProvider.notifier).clearHistory()),
    );
  }
}
