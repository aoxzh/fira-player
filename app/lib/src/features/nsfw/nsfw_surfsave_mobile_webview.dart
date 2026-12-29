// Interactive embedded WebView (`webview_flutter`) for SurfSave on
// Android, iOS & macOS, sharing the exact same `SurfSaveCandidateSession`,
// JS sniffer injection (`buildWebViewSnifferJs()`), origin-scoped cookie jar,
// and tab-hide disposal hygiene as Windows WebView2.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' show WebviewController;

import 'nsfw_cf_challenge_sheet.dart'
    show
        decodeWebViewJsString,
        formatMobileWebViewCookies,
        mergeWebViewCookieHeaders;
import 'nsfw_http_client.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar, surfSaveOriginKey;
import 'nsfw_surfsave_store.dart';

/// Parsed payload posted by `SurfSaveMediaSniffer.buildWebViewSnifferJs()` from
/// either Windows WebView2 or mobile `webview_flutter`.
@immutable
class SurfSaveWebMessageEvent {
  const SurfSaveWebMessageEvent({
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
/// [SurfSaveWebMessageEvent], returning `null` for non-media or malformed data.
SurfSaveWebMessageEvent? parseSurfSaveWebMessage(Object? raw) {
  try {
    final parsed = raw is String ? jsonDecode(raw) : raw;
    if (parsed is! Map || parsed['type'] != 'surfsave_media') return null;
    final url = parsed['url']?.toString().trim();
    if (url == null || url.isEmpty) return null;
    final durNum = parsed['duration'];
    final durationSeconds =
        (durNum is num && durNum.isFinite && durNum > 0)
        ? durNum.toDouble()
        : null;
    final wNum = parsed['width'];
    final hNum = parsed['height'];
    return SurfSaveWebMessageEvent(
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
/// iOS, and macOS with JS sniffer injection, navigation tracking, SSRF/ad-block
/// guards, and deterministic teardown when the SurfSave tab is hidden or
/// disposed.
class SurfSaveMobileWebViewBridge {
  SurfSaveMobileWebViewBridge({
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
  final ValueChanged<SurfSaveWebMessageEvent> onWebMessage;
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

  Future<void> ensureInitialized(SurfSaveState prefs) {
    if (!isSupported || _ready || _initFailed) return Future<void>.value();
    return _initFuture ??= _initController(prefs).whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> _initController(SurfSaveState prefs) async {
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
            ? SurfSaveMediaSniffer.desktopUserAgent
            : SurfSaveMediaSniffer.mobileUserAgent,
      );
      await ctrl.addJavaScriptChannel(
        jsChannelName,
        onMessageReceived: (JavaScriptMessage msg) {
          if (epoch != _epoch) return;
          final event = parseSurfSaveWebMessage(msg.message);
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
              NsfwSsrfGuard.parseAndValidate(url);
            } catch (_) {
              return NavigationDecision.prevent;
            }
            if (isAdBlockEnabled() && isBlockedAdUrl(url)) {
              return NavigationDecision.prevent;
            }
            if (SurfSaveMediaSniffer.classifyMediaUrl(url) != null) {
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
        unawaited(ctrl.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
        return;
      }
      _controller = ctrl;
      _ready = true;
    } catch (_) {
      if (ctrl != null) {
        unawaited(ctrl.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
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
      await ctrl.runJavaScript(SurfSaveMediaSniffer.buildWebViewSnifferJs());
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
        surfSaveOriginKey(Uri.tryParse(pageUrl.trim())) ==
            surfSaveOriginKey(uri)) {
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
Future<Map<String, String>> buildLiveSurfSaveMediaHeaders({
  required SurfSaveDetectedMedia media,
  required SurfSaveOriginCookieJar cookieJar,
  WebviewController? winWebView,
  SurfSaveMobileWebViewBridge? mobileWebView,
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
      if (surfSaveOriginKey(Uri.tryParse(media.pageUrl)) ==
          surfSaveOriginKey(Uri.tryParse(media.url))) {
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
