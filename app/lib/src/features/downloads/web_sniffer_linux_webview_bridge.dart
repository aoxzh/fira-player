// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Linux WebKitGTK child-window WebView bridge for the Web Sniffer using
// `desktop_webview_window`. Strictly gated to `Platform.isLinux` so Windows
// continues using `webview_windows` exclusively and macOS/mobile keep
// `webview_flutter`.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter/foundation.dart';

import 'web_sniffer_store.dart';
import 'web_sniffer_webview_bridge.dart';
import 'web_ssrf_guard.dart';
import 'web_video_sniffer_engine.dart';

/// JS bridge shim forwarding `FiraSurfSaveBridge.postMessage(...)` calls from
/// `WebVideoSniffer.buildWebViewSnifferJs()` into `desktop_webview_window`'s
/// `window.desktopWebview.postMessage('surfsave_media', ...)`.
const String kLinuxWebviewSnifferShimJs = r'''
(function() {
  if (!window.FiraSurfSaveBridge) {
    window.FiraSurfSaveBridge = {
      postMessage: function(msg) {
        try {
          if (window.desktopWebview && window.desktopWebview.postMessage) {
            window.desktopWebview.postMessage('surfsave_media', msg);
          }
        } catch (_) {}
      }
    };
  }
})();
''';

/// Thin testable abstraction over `desktop_webview_window`'s [Webview].
abstract interface class LinuxWebviewWindowHandle {
  Future<void> get onClose;
  ValueListenable<WebviewNavigationState> get navigationState;
  void addJavaScriptMessageHandler(
    String name,
    JavaScriptMessageListener handler,
  );
  Future<void> addScriptToExecuteOnDocumentCreated(String javaScript);
  Future<void> setApplicationNameForUserAgent(String applicationName);
  Future<void> setOnUrlRequestCallback(OnUrlRequestCallback? callback);
  Future<void> launch(String url, {bool triggerOnUrlRequestEvent = true});
  Future<void> back();
  Future<void> reload();
  Future<void> close();
  Future<List<WebviewCookie>> getAllCookies();
}

class _NativeLinuxWebviewHandle implements LinuxWebviewWindowHandle {
  _NativeLinuxWebviewHandle(this._webview);

  final Webview _webview;

  @override
  Future<void> get onClose => _webview.onClose;

  @override
  ValueListenable<WebviewNavigationState> get navigationState =>
      _webview.navigationState;

  @override
  void addJavaScriptMessageHandler(
    String name,
    JavaScriptMessageListener handler,
  ) => _webview.addJavaScriptMessageHandler(name, handler);

  @override
  Future<void> addScriptToExecuteOnDocumentCreated(String javaScript) =>
      _webview.addScriptToExecuteOnDocumentCreated(javaScript);

  @override
  Future<void> setApplicationNameForUserAgent(String applicationName) =>
      _webview.setApplicationNameForUserAgent(applicationName);

  @override
  Future<void> setOnUrlRequestCallback(OnUrlRequestCallback? callback) =>
      _webview.setOnUrlRequestCallback(callback);

  @override
  Future<void> launch(String url, {bool triggerOnUrlRequestEvent = true}) =>
      _webview.launch(url, triggerOnUrlRequestEvent: triggerOnUrlRequestEvent);

  @override
  Future<void> back() => _webview.back();

  @override
  Future<void> reload() => _webview.reload();

  @override
  Future<void> close() => _webview.close();

  @override
  Future<List<WebviewCookie>> getAllCookies() => _webview.getAllCookies();
}

/// Validates a top-level URL navigation or request inside the Linux WebKitGTK
/// sniffer window using the shared scheme, SSRF, and ad-block guards.
bool validateLinuxWebviewRequestUrl(
  String rawUrl, {
  bool adBlockEnabled = true,
  bool allowLan = false,
}) {
  final url = rawUrl.trim();
  if (url.isEmpty || url.toLowerCase() == 'about:blank') return true;
  if (!url.startsWith('http://') && !url.startsWith('https://')) return false;
  try {
    WebSsrfGuard.parseAndValidate(url, allowLan: allowLan);
  } catch (_) {
    return false;
  }
  if (adBlockEnabled && WebSnifferMobileWebViewBridge.isBlockedAdUrl(url)) {
    return false;
  }
  return true;
}

/// Formats matching-origin cookies returned by `desktop_webview_window` into a
/// single HTTP `Cookie` header string.
String? formatLinuxWebviewCookies(
  List<WebviewCookie> cookies,
  Uri targetUri,
) {
  final host = targetUri.host.toLowerCase();
  if (host.isEmpty || cookies.isEmpty) return null;
  final parts = <String>[];
  for (final c in cookies) {
    final domain = c.domain.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (domain.isEmpty) continue;
    final matchesHost = host == domain || host.endsWith('.$domain');
    if (!matchesHost || c.name.isEmpty) continue;
    parts.add('${c.name}=${c.value}');
  }
  return parts.isEmpty ? null : parts.join('; ');
}

/// Manages a lazily opened WebKitGTK child window on Linux desktop for
/// interactive web video sniffing with automatic cleanup and safe fallback.
class WebSnifferLinuxWebViewBridge {
  WebSnifferLinuxWebViewBridge({
    required this.onPageNavigation,
    required this.onTitleChanged,
    required this.onWebMessage,
    required this.onStreamDetected,
    required this.isAdBlockEnabled,
    this.onWindowClosed,
    this.isSupportedOverride,
    this.isAvailableOverride,
    this.createWindowOverride,
  });

  static const String jsMessageName = 'surfsave_media';

  final ValueChanged<String> onPageNavigation;
  final ValueChanged<String> onTitleChanged;
  final ValueChanged<WebSnifferMessageEvent> onWebMessage;
  final ValueChanged<String> onStreamDetected;
  final bool Function() isAdBlockEnabled;
  final VoidCallback? onWindowClosed;

  @visibleForTesting
  final bool? isSupportedOverride;

  @visibleForTesting
  final Future<bool> Function()? isAvailableOverride;

  @visibleForTesting
  final Future<LinuxWebviewWindowHandle> Function(CreateConfiguration config)?
  createWindowOverride;

  LinuxWebviewWindowHandle? _window;
  Future<bool>? _openingFuture;
  VoidCallback? _navListener;
  int _epoch = 0;
  bool _unavailable = false;
  String? _lastUrl;
  String? _lastTitle;

  static bool get isSupportedPlatform =>
      !kIsWeb &&
      Platform.isLinux &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  bool get isSupported => isSupportedOverride ?? isSupportedPlatform;
  bool get isOpen => _window != null;
  bool get isUnavailable => _unavailable;

  /// Ensures the Linux WebKitGTK child window is open and navigates to [url].
  /// Returns `false` if unavailable, rejected by SSRF guard, or failed.
  Future<bool> openAndLoad(
    String url, {
    required WebSnifferState prefs,
    String? title,
  }) async {
    if (!isSupported || _unavailable) return false;
    final cleanUrl = url.trim();
    if (!validateLinuxWebviewRequestUrl(cleanUrl, adBlockEnabled: false)) {
      return false;
    }

    final existing = _window;
    if (existing != null) {
      try {
        await existing.launch(cleanUrl, triggerOnUrlRequestEvent: false);
        return true;
      } catch (_) {
        _detachWindow();
      }
    }

    final opened = await (_openingFuture ??= _createWindow(
      prefs: prefs,
      title: title,
    ).whenComplete(() => _openingFuture = null));
    if (!opened) return false;

    final win = _window;
    if (win == null) return false;
    try {
      await win.launch(cleanUrl, triggerOnUrlRequestEvent: false);
      return true;
    } catch (error) {
      debugPrint('linux webview sniffer launch failed: $error');
      _detachWindow();
      return false;
    }
  }

  Future<bool> _createWindow({
    required WebSnifferState prefs,
    String? title,
  }) async {
    final epoch = _epoch;
    try {
      final available = isAvailableOverride != null
          ? await isAvailableOverride!()
          : await WebviewWindow.isWebviewAvailable();
      if (!available) {
        _unavailable = true;
        return false;
      }

      final config = CreateConfiguration(
        title: (title != null && title.trim().isNotEmpty)
            ? title.trim()
            : 'Fira Player · Web Sniffer',
        windowWidth: 1024,
        windowHeight: 680,
        titleBar: const TitleBarOptions(
          showNavigation: true,
          showReload: true,
          showTitle: true,
          showHost: true,
        ),
      );
      final win = createWindowOverride != null
          ? await createWindowOverride!(config)
          : _NativeLinuxWebviewHandle(
              await WebviewWindow.create(configuration: config),
            );

      if (epoch != _epoch) {
        unawaited(win.close().catchError((_) {}));
        return false;
      }

      _window = win;
      _lastUrl = null;
      _lastTitle = null;

      void onNavChanged() {
        if (epoch != _epoch) return;
        final state = win.navigationState.value;
        final navUrl = state.url?.trim();
        if (navUrl != null &&
            navUrl.isNotEmpty &&
            navUrl != _lastUrl &&
            navUrl.toLowerCase() != 'about:blank') {
          _lastUrl = navUrl;
          onPageNavigation(navUrl);
          if (WebVideoSniffer.classifyMediaUrl(navUrl) != null) {
            onStreamDetected(navUrl);
          }
        }
        final navTitle = state.title?.trim();
        if (navTitle != null && navTitle.isNotEmpty && navTitle != _lastTitle) {
          _lastTitle = navTitle;
          onTitleChanged(navTitle);
        }
      }

      _navListener = onNavChanged;
      win.navigationState.addListener(onNavChanged);

      win.addJavaScriptMessageHandler(jsMessageName, (JavaScriptMessage msg) {
        if (epoch != _epoch) return;
        final parsed = parseWebSnifferMessage(msg.data);
        if (parsed == null) return;
        if (!validateLinuxWebviewRequestUrl(
          parsed.url,
          adBlockEnabled: isAdBlockEnabled(),
        )) {
          return;
        }
        onWebMessage(parsed);
      });

      await win.setOnUrlRequestCallback((targetUrl) {
        if (epoch != _epoch) return false;
        final allowed = validateLinuxWebviewRequestUrl(
          targetUrl,
          adBlockEnabled: isAdBlockEnabled(),
        );
        if (allowed && WebVideoSniffer.classifyMediaUrl(targetUrl) != null) {
          onStreamDetected(targetUrl);
        }
        return allowed;
      });
      if (epoch != _epoch) {
        unawaited(win.close().catchError((_) {}));
        return false;
      }

      final script =
          '$kLinuxWebviewSnifferShimJs\n${WebVideoSniffer.buildWebViewSnifferJs()}';
      await win.addScriptToExecuteOnDocumentCreated(script);
      if (epoch != _epoch) {
        unawaited(win.close().catchError((_) {}));
        return false;
      }
      await win.setApplicationNameForUserAgent(
        prefs.desktopUserAgent
            ? 'FiraPlayer/Desktop'
            : 'FiraPlayer/Mobile',
      );
      if (epoch != _epoch) {
        unawaited(win.close().catchError((_) {}));
        return false;
      }

      unawaited(
        win.onClose.then((_) {
          if (identical(_window, win)) {
            _detachWindow();
            onWindowClosed?.call();
          }
        }),
      );
      return true;
    } catch (error) {
      debugPrint('linux webview sniffer unavailable: $error');
      final created = _window;
      _detachWindow();
      if (created != null) {
        unawaited(created.close().catchError((_) {}));
      }
      if (epoch != _epoch) return false;
      _unavailable = true;
      return false;
    }
  }

  /// Fetches cookies matching [mediaUrl]'s host from the open WebKitGTK window.
  Future<String?> cookiesForUrl(String mediaUrl) async {
    final win = _window;
    final uri = Uri.tryParse(mediaUrl.trim());
    if (win == null || uri == null || !uri.hasScheme) return null;
    try {
      final all = await win.getAllCookies();
      return formatLinuxWebviewCookies(all, uri);
    } catch (_) {
      return null;
    }
  }

  Future<void> goBack() async {
    final win = _window;
    if (win == null) return;
    try {
      await win.back();
    } catch (_) {}
  }

  Future<void> reload() async {
    final win = _window;
    if (win == null) return;
    try {
      await win.reload();
    } catch (_) {}
  }

  void _detachWindow() {
    _epoch += 1;
    final win = _window;
    final listener = _navListener;
    _window = null;
    _navListener = null;
    if (win != null && listener != null) {
      try {
        win.navigationState.removeListener(listener);
      } catch (_) {}
    }
  }

  /// Closes the child WebKitGTK window and detaches all listeners cleanly.
  Future<void> close() async {
    final win = _window;
    _detachWindow();
    if (win != null) {
      try {
        await win.close();
      } catch (_) {}
    }
  }

  /// Synchronous teardown helper for `State.dispose()` / memory pressure.
  void dispose() {
    final win = _window;
    _detachWindow();
    if (win != null) {
      unawaited(win.close().catchError((_) {}));
    }
  }
}
