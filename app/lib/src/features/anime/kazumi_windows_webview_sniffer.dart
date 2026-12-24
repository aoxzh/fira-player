// Direct port of Predidit/Kazumi's Windows WebView2 headless video sniffer
// (`lib/webview/video/impl/video_webview_windows_impl.dart`), powered by
// `Predidit/flutter-webview-windows` (`HeadlessWebview` + `onM3USourceLoaded`
// + `onVideoSourceLoaded`).

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:webview_windows/webview_windows.dart';

import 'kazumi_models.dart';

/// Singleton headless WebView2 sniffer for Windows (reuses a single warm
/// `HeadlessWebview` and navigates to `about:blank` between sniff requests,
/// matching Kazumi's leak-free lifecycle).
class KazumiWindowsWebViewSniffer {
  KazumiWindowsWebViewSniffer._();

  static final KazumiWindowsWebViewSniffer instance =
      KazumiWindowsWebViewSniffer._();

  HeadlessWebview? _headless;
  bool _initialized = false;
  Future<void>? _initFuture;
  Completer<String?>? _activeCompleter;

  static bool get isSupported =>
      !kIsWeb &&
      Platform.isWindows &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  Future<bool> _ensureInitialized() async {
    if (!isSupported) return false;
    if (_initialized && _headless != null) return true;
    _initFuture ??= () async {
      final wv = HeadlessWebview();
      try {
        await wv.run();
        await wv.setPopupWindowPolicy(WebviewPopupWindowPolicy.deny);
        _headless = wv;
        _initialized = true;
      } catch (_) {
        try {
          await wv.dispose();
        } catch (_) {}
        rethrow;
      }
    }();
    try {
      await _initFuture;
      return _initialized && _headless != null;
    } catch (_) {
      _initFuture = null;
      _initialized = false;
      return false;
    }
  }

  /// Sniffs a playable HLS (`.m3u8`) or direct video stream URL from [pageUrl]
  /// using headless Edge WebView2 on Windows.
  Future<String?> sniff({
    required String pageUrl,
    String? userAgent,
    Duration timeout = const Duration(seconds: 15),
    bool Function(String url)? acceptCandidate,
  }) async {
    if (!isSupported || !isValidKazumiHttpUrl(pageUrl)) return null;
    if (!await _ensureInitialized()) return null;

    await cancel();
    final wv = _headless;
    if (wv == null) return null;

    if (userAgent != null && userAgent.trim().isNotEmpty) {
      try {
        await wv.setUserAgent(userAgent.trim());
      } catch (_) {}
    }

    final completer = Completer<String?>();
    _activeCompleter = completer;
    final localSubs = <StreamSubscription<dynamic>>[];

    void resolve(String? rawUrl, {required bool isM3u}) {
      if (completer.isCompleted || !identical(_activeCompleter, completer)) {
        return;
      }
      final clean = rawUrl?.trim() ?? '';
      if (clean.isEmpty || !isValidKazumiHttpUrl(clean)) return;
      final lower = clean.toLowerCase();
      if (!isM3u && (lower.endsWith('.ts') || lower.contains('.ts?'))) return;
      if (acceptCandidate != null && !acceptCandidate(clean)) return;
      completer.complete(clean);
    }

    localSubs.add(
      wv.onM3USourceLoaded.listen((data) {
        resolve(data['url']?.toString(), isM3u: true);
      }),
    );
    localSubs.add(
      wv.onVideoSourceLoaded.listen((data) {
        resolve(data['url']?.toString(), isM3u: false);
      }),
    );

    try {
      await wv.loadUrl(pageUrl);
    } catch (_) {
      if (!completer.isCompleted) completer.complete(null);
    }

    String? result;
    try {
      result = await completer.future.timeout(
        timeout,
        onTimeout: () => null,
      );
    } finally {
      for (final s in localSubs) {
        try {
          await s.cancel();
        } catch (_) {}
      }
      localSubs.clear();
      if (identical(_activeCompleter, completer)) {
        _activeCompleter = null;
        await _unloadPage();
      }
    }
    return result;
  }

  Future<void> cancel() async {
    final pending = _activeCompleter;
    _activeCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(null);
    }
    await _unloadPage();
  }

  Future<void> _unloadPage() async {
    final wv = _headless;
    if (wv == null) return;
    try {
      await wv.stop();
    } catch (_) {}
    try {
      await wv.executeScript("window.location.href = 'about:blank';");
    } catch (_) {}
  }

  Future<void> dispose() async {
    await cancel();
    final wv = _headless;
    _headless = null;
    _initialized = false;
    _initFuture = null;
    try {
      await wv?.dispose();
    } catch (_) {}
  }
}
