// Compatibility shim re-exporting shared embedded WebView bridge utilities
// (`WebSnifferMessageEvent`, `WebSnifferMobileWebViewBridge`, live headers)
// under the existing SurfSave symbol names.

import 'package:webview_windows/webview_windows.dart' show WebviewController;

import '../downloads/web_sniffer_webview_bridge.dart';
import 'nsfw_surfsave_engine.dart';
import 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar;

typedef SurfSaveWebMessageEvent = WebSnifferMessageEvent;
typedef SurfSaveMobileWebViewBridge = WebSnifferMobileWebViewBridge;

SurfSaveWebMessageEvent? parseSurfSaveWebMessage(Object? raw) =>
    parseWebSnifferMessage(raw);

Future<Map<String, String>> buildLiveSurfSaveMediaHeaders({
  required SurfSaveDetectedMedia media,
  required SurfSaveOriginCookieJar cookieJar,
  WebviewController? winWebView,
  SurfSaveMobileWebViewBridge? mobileWebView,
}) => buildLiveWebMediaHeaders(
  media: media,
  cookieJar: cookieJar,
  winWebView: winWebView,
  mobileWebView: mobileWebView,
);
