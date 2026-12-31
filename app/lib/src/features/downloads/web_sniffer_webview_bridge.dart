// Shared embedded WebView (`webview_flutter` on Android/iOS/macOS) bridge,
// live session cookie/UA capture helpers, and user-interactive Cloudflare
// verification modal (NEVER automates or bypasses CAPTCHA/Turnstile).

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../theme/theme.dart';
import 'downloads_l10n.dart';
import 'web_sniffer_store.dart';
import 'web_ssrf_guard.dart';
import 'web_video_sniffer_engine.dart';
import 'web_video_sniffer_session.dart';

/// Parsed payload posted by `WebVideoSniffer.buildWebViewSnifferJs()` from
/// Windows WebView2 or mobile `webview_flutter`.
@immutable
class WebSnifferMessageEvent {
  const WebSnifferMessageEvent({
    required this.url,
    this.title,
    this.pageUrl,
    this.cookie,
    this.durationSeconds,
    this.width,
    this.height,
  });

  final String url;
  final String? title;
  final String? pageUrl;
  final String? cookie;
  final double? durationSeconds;
  final int? width;
  final int? height;
}

/// Decodes a raw JS message from `buildWebViewSnifferJs()` into a structured
/// [WebSnifferMessageEvent], returning `null` for non-media or malformed data.
WebSnifferMessageEvent? parseWebSnifferMessage(Object? raw) {
  try {
    final parsed = raw is String ? jsonDecode(raw) : raw;
    if (parsed is! Map || parsed['type'] != 'surfsave_media') return null;
    final url = parsed['url']?.toString().trim();
    if (url == null || url.isEmpty) return null;
    final durNum = parsed['duration'];
    final durationSeconds = (durNum is num && durNum.isFinite && durNum > 0)
        ? durNum.toDouble()
        : null;
    final wNum = parsed['width'];
    final hNum = parsed['height'];
    return WebSnifferMessageEvent(
      url: url,
      title: parsed['title']?.toString(),
      pageUrl: parsed['pageUrl']?.toString().trim(),
      cookie: parsed['cookie']?.toString(),
      durationSeconds: durationSeconds,
      width: (wNum is num && wNum > 0) ? wNum.round() : null,
      height: (hNum is num && hNum > 0) ? hNum.round() : null,
    );
  } catch (_) {
    return null;
  }
}

/// Manages a lazily-created `webview_flutter` [WebViewController] for Android,
/// iOS, and macOS with JS sniffer injection, SSRF/ad-block guards, and teardown.
class WebSnifferMobileWebViewBridge {
  WebSnifferMobileWebViewBridge({
    required this.onPageNavigation,
    required this.onTitleChanged,
    required this.onWebMessage,
    required this.onStreamDetected,
    required this.isAdBlockEnabled,
  });

  static const String jsChannelName = 'FiraSurfSaveBridge';

  static const List<String> _adHostKeywords = <String>[
    'doubleclick.net',
    'googlesyndication.com',
    'google-analytics.com',
    'googletagmanager.com',
    'adservice.google',
    'popads.net',
    'exoclick.com',
    'juicyads.com',
    'propellerads.com',
    'adnxs.com',
    'taboola.com',
    'outbrain.com',
    'mgid.com',
    'criteo.com',
    'adsterra.com',
    'clickadu.com',
    'hilltopads.net',
    'trafficjunky.net',
  ];

  static const List<String> _adPathKeywords = <String>[
    '/ads/',
    '/adserver/',
    '/ad_video',
    'preroll',
    'banner_ad',
    'vast.xml',
    'vpaid',
  ];

  static bool get isSupported =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  static bool isBlockedAdUrl(String rawUrl) {
    final lower = rawUrl.toLowerCase();
    for (final host in _adHostKeywords) {
      if (lower.contains(host)) return true;
    }
    for (final path in _adPathKeywords) {
      if (lower.contains(path)) return true;
    }
    return false;
  }

  final ValueChanged<String> onPageNavigation;
  final ValueChanged<String> onTitleChanged;
  final ValueChanged<WebSnifferMessageEvent> onWebMessage;
  final ValueChanged<String> onStreamDetected;
  final bool Function() isAdBlockEnabled;

  WebViewController? _controller;
  Future<void>? _initFuture;
  int _epoch = 0;
  bool _ready = false;
  bool _initFailed = false;

  bool get isReady => _ready && _controller != null;
  bool get hasInstance => _controller != null || _initFuture != null;
  bool get initFailed => _initFailed;

  Future<void> ensureInitialized(WebSnifferState prefs) {
    if (!isSupported || _ready || _initFailed) return Future<void>.value();
    return _initFuture ??= _initController(prefs).whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> _initController(WebSnifferState prefs) async {
    final epoch = _epoch;
    WebViewController? ctrl;
    try {
      ctrl = WebViewController();
      await ctrl.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!Platform.isMacOS) {
        await ctrl.setBackgroundColor(Colors.black);
      }
      await ctrl.setUserAgent(
        (Platform.isMacOS || prefs.desktopUserAgent)
            ? WebVideoSniffer.desktopUserAgent
            : WebVideoSniffer.mobileUserAgent,
      );
      await ctrl.addJavaScriptChannel(
        jsChannelName,
        onMessageReceived: (JavaScriptMessage msg) {
          if (epoch != _epoch) return;
          final event = parseWebSnifferMessage(msg.message);
          if (event != null) onWebMessage(event);
        },
      );
      await ctrl.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest req) {
            final url = req.url.trim();
            if (url.isEmpty || url.toLowerCase() == 'about:blank') {
              return NavigationDecision.navigate;
            }
            if (!url.startsWith('http://') && !url.startsWith('https://')) {
              return NavigationDecision.prevent;
            }
            try {
              WebSsrfGuard.parseAndValidate(url);
            } catch (_) {
              return NavigationDecision.prevent;
            }
            if (isAdBlockEnabled() && isBlockedAdUrl(url)) {
              return NavigationDecision.prevent;
            }
            if (WebVideoSniffer.classifyMediaUrl(url) != null) {
              onStreamDetected(url);
            }
            return NavigationDecision.navigate;
          },
          onPageStarted: (String url) {
            if (epoch != _epoch) return;
            _handleNavigationUrl(url);
          },
          onUrlChange: (UrlChange change) {
            if (epoch != _epoch) return;
            final url = change.url;
            if (url != null) _handleNavigationUrl(url);
          },
          onPageFinished: (String url) {
            if (epoch != _epoch) return;
            unawaited(_onPageFinished(ctrl!, epoch));
          },
        ),
      );
      if (epoch != _epoch) {
        unawaited(
          ctrl.loadRequest(Uri.parse('about:blank')).catchError((_) {}),
        );
        return;
      }
      _controller = ctrl;
      _ready = true;
    } catch (_) {
      if (ctrl != null) {
        unawaited(
          ctrl.loadRequest(Uri.parse('about:blank')).catchError((_) {}),
        );
      }
      if (epoch == _epoch) _initFailed = true;
    }
  }

  void _handleNavigationUrl(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty || clean.toLowerCase() == 'about:blank') return;
    onPageNavigation(clean);
  }

  Future<void> _onPageFinished(WebViewController ctrl, int epoch) async {
    try {
      final title = await ctrl.getTitle();
      if (epoch == _epoch && title != null && title.trim().isNotEmpty) {
        onTitleChanged(title.trim());
      }
    } catch (_) {}
    if (epoch != _epoch) return;
    try {
      await ctrl.runJavaScript(WebVideoSniffer.buildWebViewSnifferJs());
    } catch (_) {}
  }

  Future<void> loadUrl(String url, {String? cookie}) async {
    final ctrl = _controller;
    if (!_ready || ctrl == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final headers = <String, String>{
      if (cookie != null && cookie.trim().isNotEmpty) 'Cookie': cookie.trim(),
    };
    try {
      await ctrl.loadRequest(uri, headers: headers);
    } catch (_) {}
  }

  Future<void> setUserAgent(String userAgent) async {
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      await ctrl.setUserAgent(userAgent);
    } catch (_) {}
  }

  Future<void> goBack() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      if (await ctrl.canGoBack()) {
        await ctrl.goBack();
      }
    } catch (_) {}
  }

  Future<void> reload() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      await ctrl.reload();
    } catch (_) {}
  }

  Widget? buildView() {
    final ctrl = _controller;
    if (!_ready || ctrl == null) return null;
    return WebViewWidget(controller: ctrl);
  }

  void release() {
    _epoch += 1;
    _initFuture = null;
    final ctrl = _controller;
    _controller = null;
    _ready = false;
    if (ctrl != null) {
      unawaited(ctrl.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
    }
  }

  /// Captures native (including `HttpOnly`) cookies & live `navigator.userAgent`
  /// strictly for [mediaUrl]'s origin from the active mobile WebView.
  Future<({String? cookie, String? userAgent})> captureMediaSession(
    String mediaUrl, {
    String? pageUrl,
  }) async {
    final uri = Uri.tryParse(mediaUrl.trim());
    if (!_ready || _controller == null || uri == null || !uri.hasScheme) {
      return (cookie: null, userAgent: null);
    }
    String? jsCookie;
    if (pageUrl != null &&
        webOriginKey(Uri.tryParse(pageUrl.trim())) == webOriginKey(uri)) {
      final raw = await _controller!
          .runJavaScriptReturningResult('document.cookie')
          .catchError((_) => '');
      jsCookie = decodeWebViewJsString(raw);
    }
    final nativeList = await WebViewCookieManager()
        .getCookies(domain: uri)
        .catchError((_) => const <WebViewCookie>[]);
    final rawUa = await _controller!
        .runJavaScriptReturningResult('navigator.userAgent')
        .catchError((_) => '');
    return (
      cookie: mergeWebViewCookieHeaders([
        jsCookie,
        formatMobileWebViewCookies(nativeList),
      ]),
      userAgent: decodeWebViewJsString(rawUa),
    );
  }
}

/// Captures live native (including `HttpOnly`) cookies and `navigator.userAgent`
/// strictly for [media.url]'s origin from an active Windows WebView2 or mobile
/// WebView, merging them into [media.buildPlaybackHeaders()] and [cookieJar].
Future<Map<String, String>> buildLiveWebMediaHeaders({
  required WebDetectedMedia media,
  required WebOriginCookieJar cookieJar,
  WebviewController? winWebView,
  WebSnifferMobileWebViewBridge? mobileWebView,
}) async {
  final headers = media.buildPlaybackHeaders();
  String? liveCookie;
  String? liveUa;
  try {
    if (winWebView != null) {
      final native = await winWebView
          .getCookies(media.url)
          .catchError((_) => null);
      String? jsCookie;
      if (webOriginKey(Uri.tryParse(media.pageUrl)) ==
          webOriginKey(Uri.tryParse(media.url))) {
        final rawJs = await winWebView
            .executeScript('document.cookie')
            .catchError((_) => null);
        jsCookie = decodeWebViewJsString(rawJs);
      }
      liveCookie = mergeWebViewCookieHeaders([jsCookie, native]);
      final rawUa = await winWebView
          .executeScript('navigator.userAgent')
          .catchError((_) => null);
      liveUa = decodeWebViewJsString(rawUa);
    } else if (mobileWebView != null && mobileWebView.isReady) {
      final cap = await mobileWebView.captureMediaSession(
        media.url,
        pageUrl: media.pageUrl,
      );
      liveCookie = cap.cookie;
      liveUa = cap.userAgent;
    }
  } catch (_) {}

  final mergedCookie = mergeWebViewCookieHeaders([
    cookieJar.cookieForUrl(media.url),
    headers['Cookie'],
    liveCookie,
  ]);
  if (mergedCookie != null && mergedCookie.isNotEmpty) {
    cookieJar.mergeCookieForUrl(media.url, mergedCookie);
    headers['Cookie'] = mergedCookie;
  }
  final effectiveUa = liveUa ?? cookieJar.userAgentForUrl(media.url);
  if (effectiveUa != null && effectiveUa.isNotEmpty) {
    cookieJar.setUserAgentForUrl(media.url, effectiveUa);
    headers['User-Agent'] = effectiveUa;
  }
  return headers;
}

/// Result returned when the user finishes manual verification in [showWebCfChallengeSheet].
@immutable
class WebCfVerificationResult {
  const WebCfVerificationResult({
    required this.completed,
    required this.originUrl,
    this.cookie,
    this.userAgent,
  });

  final bool completed;
  final String originUrl;
  final String? cookie;
  final String? userAgent;

  void applyToCookieJar(WebOriginCookieJar jar) {
    final target = originUrl.trim();
    if (target.isEmpty) return;
    if (cookie != null && cookie!.trim().isNotEmpty) {
      jar.mergeCookieForUrl(target, cookie!.trim());
    }
    if (userAgent != null && userAgent!.trim().isNotEmpty) {
      jar.setUserAgentForUrl(target, userAgent!.trim());
    }
  }
}

/// Opens a visible user-interactive built-in browser modal so the user can
/// manually complete Cloudflare / anti-bot verification and sync cookies.
Future<WebCfVerificationResult?> showWebCfChallengeSheet(
  BuildContext context, {
  required String url,
  bool allowLan = false,
  String? initialUserAgent,
}) async {
  final cleanedUrl = url.trim();
  WebSsrfGuard.parseAndValidate(cleanedUrl, allowLan: allowLan);

  final width = MediaQuery.sizeOf(context).width;
  final height = MediaQuery.sizeOf(context).height;
  final useDialog = width >= 760;

  Widget body() => _WebCfChallengeBody(
    initialUrl: cleanedUrl,
    allowLan: allowLan,
    initialUserAgent: initialUserAgent,
  );

  if (useDialog) {
    return showDialog<WebCfVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(FiraSpacing.lg),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: (width * 0.84).clamp(540.0, 980.0),
          height: (height * 0.84).clamp(480.0, 760.0),
          child: body(),
        ),
      ),
    );
  }
  return showModalBottomSheet<WebCfVerificationResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    builder: (_) => SizedBox(height: height * 0.88, child: body()),
  );
}

class _WebCfChallengeBody extends StatefulWidget {
  const _WebCfChallengeBody({
    required this.initialUrl,
    required this.allowLan,
    this.initialUserAgent,
  });

  final String initialUrl;
  final bool allowLan;
  final String? initialUserAgent;

  @override
  State<_WebCfChallengeBody> createState() => _WebCfChallengeBodyState();
}

class _WebCfChallengeBodyState extends State<_WebCfChallengeBody> {
  final TextEditingController _manualCookieCtrl = TextEditingController();
  final List<StreamSubscription<dynamic>> _winSubs = [];

  WebviewController? _winController;
  bool _winReady = false;
  WebViewController? _mobileController;
  bool _mobileReady = false;
  bool _initializing = false;
  bool _completing = false;
  late String _currentUrl;

  static bool get _isWindowsRuntime =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  static bool get _isEmbeddedMobileOrMac =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  String get _effectiveUa {
    final custom = widget.initialUserAgent?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    return (!kIsWeb && (Platform.isAndroid || Platform.isIOS))
        ? WebVideoSniffer.mobileUserAgent
        : WebVideoSniffer.desktopUserAgent;
  }

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.initialUrl;
    if (_isWindowsRuntime) {
      unawaited(_initWindows());
    } else if (_isEmbeddedMobileOrMac) {
      unawaited(_initMobile());
    }
  }

  @override
  void dispose() {
    _manualCookieCtrl.dispose();
    for (final s in _winSubs) {
      unawaited(s.cancel());
    }
    _winSubs.clear();
    final win = _winController;
    _winController = null;
    if (win != null) unawaited(win.dispose().catchError((_) {}));
    final mobile = _mobileController;
    _mobileController = null;
    if (mobile != null) {
      unawaited(mobile.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
    }
    super.dispose();
  }

  Future<void> _initWindows() async {
    setState(() => _initializing = true);
    try {
      await WebviewController.initializeEnvironment(
        additionalArguments: '--js-flags=--max-old-space-size=256',
      );
    } catch (_) {}
    final ctrl = WebviewController();
    try {
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      await ctrl.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
      await ctrl.setUserAgent(_effectiveUa);
      _winSubs.add(
        ctrl.url.listen((u) {
          final clean = u.trim();
          if (mounted &&
              clean.isNotEmpty &&
              clean.toLowerCase() != 'about:blank') {
            setState(() => _currentUrl = clean);
          }
        }),
      );
      await ctrl.loadUrl(widget.initialUrl);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _winController = ctrl;
        _winReady = true;
        _initializing = false;
      });
    } catch (_) {
      try {
        await ctrl.dispose();
      } catch (_) {}
      if (mounted) setState(() => _initializing = false);
    }
  }

  Future<void> _initMobile() async {
    setState(() => _initializing = true);
    try {
      final ctrl = WebViewController();
      await ctrl.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!Platform.isMacOS) {
        await ctrl.setBackgroundColor(FiraPalette.oledBackground);
      }
      await ctrl.setUserAgent(_effectiveUa);
      await ctrl.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final u = req.url.trim();
            if (u.isEmpty || u.toLowerCase() == 'about:blank') {
              return NavigationDecision.navigate;
            }
            try {
              WebSsrfGuard.parseAndValidate(u, allowLan: widget.allowLan);
              return NavigationDecision.navigate;
            } catch (_) {
              return NavigationDecision.prevent;
            }
          },
          onUrlChange: (c) {
            final clean = c.url?.trim() ?? '';
            if (mounted && clean.isNotEmpty) setState(() => _currentUrl = clean);
          },
        ),
      );
      await ctrl.loadRequest(Uri.parse(widget.initialUrl));
      if (!mounted) return;
      setState(() {
        _mobileController = ctrl;
        _mobileReady = true;
        _initializing = false;
      });
    } catch (_) {
      if (mounted) setState(() => _initializing = false);
    }
  }

  Future<void> _finish() async {
    if (_completing) return;
    setState(() => _completing = true);
    String? cookie;
    String? ua = _effectiveUa;
    final effectiveUrl = _currentUrl.trim().isNotEmpty
        ? _currentUrl.trim()
        : widget.initialUrl.trim();
    try {
      if (_winReady && _winController != null) {
        final jsRaw = await _winController!
            .executeScript('document.cookie')
            .catchError((_) => null);
        final native = await _winController!
            .getCookies(effectiveUrl)
            .catchError((_) => null);
        cookie = mergeWebViewCookieHeaders([
          decodeWebViewJsString(jsRaw),
          native,
        ]);
        final rawUa = await _winController!
            .executeScript('navigator.userAgent')
            .catchError((_) => null);
        ua = decodeWebViewJsString(rawUa) ?? ua;
      } else if (_mobileReady && _mobileController != null) {
        final jsRaw = await _mobileController!
            .runJavaScriptReturningResult('document.cookie')
            .catchError((_) => '');
        final uri = Uri.tryParse(effectiveUrl);
        final list = uri != null && uri.hasScheme
            ? await WebViewCookieManager()
                  .getCookies(domain: uri)
                  .catchError((_) => const <WebViewCookie>[])
            : const <WebViewCookie>[];
        cookie = mergeWebViewCookieHeaders([
          decodeWebViewJsString(jsRaw),
          formatMobileWebViewCookies(list),
        ]);
        final rawUa = await _mobileController!
            .runJavaScriptReturningResult('navigator.userAgent')
            .catchError((_) => '');
        ua = decodeWebViewJsString(rawUa) ?? ua;
      } else {
        final pasted = _manualCookieCtrl.text.trim();
        if (pasted.isNotEmpty) cookie = pasted;
      }
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pop(
      WebCfVerificationResult(
        completed: true,
        originUrl: effectiveUrl,
        cookie: cookie,
        userAgent: ua,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = DownloadsL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      key: const Key('web_cf_challenge_sheet'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.md,
              FiraSpacing.md,
              FiraSpacing.sm,
              FiraSpacing.xs,
            ),
            child: Row(
              children: [
                Icon(Icons.verified_user_outlined, size: 20, color: colors.accent),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.cfSheetTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _currentUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l.close,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 19),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.xs,
            ),
            child: FiraSurfaceCard(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              child: Text(
                l.cfSheetGuidance,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.md,
                FiraSpacing.xs,
                FiraSpacing.md,
                FiraSpacing.sm,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.md),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceElevated,
                    borderRadius: BorderRadius.circular(FiraRadius.md),
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  child: _buildViewport(context, l, colors, textTheme),
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(FiraSpacing.md),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.hairlineBorder)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _completing
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: Text(l.cancel),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton.icon(
                  onPressed: _completing ? null : () => unawaited(_finish()),
                  icon: _completing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: Text(l.cfDoneRetryBtn),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewport(
    BuildContext context,
    DownloadsL10n l,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    if (_initializing) return const Center(child: CircularProgressIndicator());
    if (_winReady && _winController != null) return Webview(_winController!);
    if (_mobileReady && _mobileController != null) {
      return WebViewWidget(controller: _mobileController!);
    }
    return ListView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      children: [
        Icon(Icons.public_outlined, size: 32, color: colors.onSurfaceVariant),
        const SizedBox(height: FiraSpacing.sm),
        Text(
          l.cfFallbackTitle,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: FiraSpacing.xs),
        Text(
          l.cfFallbackBody,
          style: textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                _currentUrl,
                style: textTheme.labelMedium?.copyWith(color: colors.accent),
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            OutlinedButton.icon(
              onPressed: () => unawaited(
                Clipboard.setData(ClipboardData(text: _currentUrl)),
              ),
              icon: const Icon(Icons.copy_rounded, size: 15),
              label: Text(l.copyUrl),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),
        TextField(
          controller: _manualCookieCtrl,
          maxLines: 2,
          decoration: InputDecoration(
            hintText: l.cfManualCookieHint,
            isDense: true,
          ),
        ),
      ],
    );
  }
}
