// Native Android (`dev.fira.player/sniffer`) & macOS (`dev.fira.player/kazumi_sniffer`)
// offscreen WebView video sniffer bridge with clean desktop JS/iframe extraction
// fallback for Kazumi `useWebview: true` rules.
//
// Compliance: Clean-room MPL-2.0; zero third-party URLs or pirate rules bundled.

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'kazumi_rule_service.dart';
import 'kazumi_windows_webview_sniffer.dart';

export 'kazumi_stream_extractor.dart' show ExtractedWebStream, isDirectPlayableMediaUri;

/// MethodChannel shared with `WebViewSniffer.kt` on Android.
const String kKazumiSnifferChannelName = 'dev.fira.player/sniffer';

/// MethodChannel shared with `MainFlutterWindow.swift` headless WKWebView sniffer on macOS.
const String kKazumiMacOsSnifferChannelName = 'dev.fira.player/kazumi_sniffer';

const List<String> _kAdHostKeywords = [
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
  'pubmatic.com',
  'adsterra.com',
  'clickadu.com',
  'hilltopads.net',
  'trafficjunky.net',
  'admarvel.com',
  'pos.baidu.com',
  'cnzz.com',
  'umeng.com',
];

const List<String> _kAdPathKeywords = [
  '/ads/',
  '/adserver/',
  '/ad_video',
  'preroll',
  'banner_ad',
  'vast.xml',
  'vpaid',
];

final RegExp _kVideoExtPattern = RegExp(
  r'\.(m3u8|mp4|flv|mkv|mpd|webm)(\?|$|#)',
  caseSensitive: false,
);

final RegExp _kNonVideoExtPattern = RegExp(
  r'\.(js|css|png|jpg|jpeg|gif|webp|svg|ico|woff|woff2|ttf|otf|html|htm)(\?|$|#)',
  caseSensitive: false,
);

/// Returns true when [url] matches a known ad/tracker host or ad-video path.
bool isKazumiAdOrTrackerUrl(String url) {
  final lower = url.trim().toLowerCase();
  if (lower.isEmpty) return false;
  for (final host in _kAdHostKeywords) {
    if (lower.contains(host)) return true;
  }
  for (final path in _kAdPathKeywords) {
    if (lower.contains(path)) return true;
  }
  return false;
}

/// Returns true when [url] is a valid http(s) direct video stream and not an ad.
bool isKazumiCandidateMediaUrl(String url, {bool adBlocker = true}) {
  final clean = url.trim();
  if (!isValidKazumiHttpUrl(clean)) return false;
  final lower = clean.toLowerCase();
  if (_kNonVideoExtPattern.hasMatch(lower)) return false;
  if (adBlocker && isKazumiAdOrTrackerUrl(lower)) return false;
  if (lower.endsWith('.ts') || lower.contains('.ts?')) return false;
  return _kVideoExtPattern.hasMatch(lower) ||
      (lower.contains('/hls/') && lower.contains('index'));
}

/// Outcome returned by [KazumiWebViewSniffer.sniff].
@immutable
class KazumiSniffResult {
  const KazumiSniffResult({
    required this.pageUrl,
    required this.httpHeaders,
    this.streamUrl,
    this.usedNativeWebView = false,
    this.error,
  });

  final String pageUrl;
  final Map<String, String> httpHeaders;
  final String? streamUrl;
  final bool usedNativeWebView;
  final String? error;

  bool get isPlayable => streamUrl != null && streamUrl!.isNotEmpty;
}

/// Video stream sniffer for Kazumi `useWebview: true` rules:
/// - Fast-path HTML/JS/iframe extraction resolves direct/player_aaaa pages instantaneously.
/// - On Android: falls back to hidden offscreen `WebViewSniffer` via `dev.fira.player/sniffer`.
/// - On macOS: falls back to hidden offscreen `WKWebView` sniffer via `dev.fira.player/kazumi_sniffer`.
/// - On Windows: falls back to Kazumi's ported `HeadlessWebview` (Edge WebView2) sniffer.
class KazumiWebViewSniffer {
  KazumiWebViewSniffer({
    MethodChannel? channel,
    MethodChannel? macOsChannel,
    KazumiHttpFetcher? fetcher,
    this.isAndroidOverride,
    this.isWindowsOverride,
    this.isMacOSOverride,
  }) : _channel = channel ?? const MethodChannel(kKazumiSnifferChannelName),
       _macOsChannel =
           macOsChannel ??
           channel ??
           const MethodChannel(kKazumiMacOsSnifferChannelName),
       _fetcher = fetcher ?? defaultKazumiHttpFetch;

  final MethodChannel _channel;
  final MethodChannel _macOsChannel;
  final KazumiHttpFetcher _fetcher;
  final bool? isAndroidOverride;
  final bool? isWindowsOverride;
  final bool? isMacOSOverride;

  bool get _useAndroidNative =>
      isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  bool get _useMacOSNative =>
      isMacOSOverride ??
      (!kIsWeb &&
          Platform.isMacOS &&
          !Platform.environment.containsKey('FLUTTER_TEST'));
  bool get _useWindowsWebView =>
      isWindowsOverride ?? (!kIsWeb && Platform.isWindows);

  /// Sniffs a direct playable stream URL from [pageUrl] using [rule] headers
  /// plus any origin-scoped verified session cookies/UA.
  Future<KazumiSniffResult> sniff({
    required KazumiRuleModel rule,
    required String pageUrl,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final headers = KazumiDioClient.instance.headersForOrigin(
      pageUrl,
      baseHeaders: rule.buildRequestHeaders(),
    );
    if (!isValidKazumiHttpUrl(pageUrl)) {
      return KazumiSniffResult(
        pageUrl: pageUrl,
        httpHeaders: headers,
        error: 'INVALID_URL',
      );
    }

    // Fast-path: lightweight HTML/player_aaaa/iframe extraction resolves many
    // rules instantaneously without spinning up a WebView.
    final fastHit = await _sniffDesktopIframeFallback(
      rule: rule,
      pageUrl: pageUrl,
      headers: headers,
      maxDepth: (_useAndroidNative || _useMacOSNative || _useWindowsWebView)
          ? 2
          : 3,
    );
    if (fastHit.isPlayable) return fastHit;

    // If the fast-path already hit an explicit Cloudflare human challenge,
    // surface it directly so the UI can open the visible interactive browser
    // for the user instead of timing out inside a hidden headless WebView.
    if (fastHit.error != null && isCloudflareChallengeError(fastHit.error)) {
      return fastHit;
    }

    if (_useAndroidNative) {
      return _sniffViaNativeMethodChannel(
        channel: _channel,
        rule: rule,
        pageUrl: pageUrl,
        headers: headers,
        timeout: timeout,
      );
    }

    if (_useMacOSNative) {
      return _sniffViaNativeMethodChannel(
        channel: _macOsChannel,
        rule: rule,
        pageUrl: pageUrl,
        headers: headers,
        timeout: timeout,
      );
    }

    if (_useWindowsWebView) {
      final winUrl = await KazumiWindowsWebViewSniffer.instance.sniff(
        pageUrl: pageUrl,
        userAgent: headers['User-Agent'],
        timeout: timeout,
        acceptCandidate: (u) => !rule.adBlocker || !isKazumiAdOrTrackerUrl(u),
      );
      if (winUrl != null && winUrl.isNotEmpty) {
        final streamHeaders = KazumiDioClient.instance.headersForOrigin(
          winUrl,
          baseHeaders: rule.buildRequestHeaders(),
        );
        return KazumiSniffResult(
          pageUrl: pageUrl,
          httpHeaders: streamHeaders,
          streamUrl: winUrl,
          usedNativeWebView: true,
        );
      }
    }

    return fastHit;
  }

  /// Cancels any active native WebView sniff session (Android, macOS, or Windows).
  Future<void> cancel() async {
    if (_useAndroidNative) {
      try {
        await _channel.invokeMethod<bool>('cancelSniff');
      } catch (_) {}
    } else if (_useMacOSNative) {
      try {
        await _macOsChannel.invokeMethod<bool>('cancelSniff');
      } catch (_) {}
    } else if (_useWindowsWebView) {
      await KazumiWindowsWebViewSniffer.instance.cancel();
    }
  }

  Future<KazumiSniffResult> _sniffViaNativeMethodChannel({
    required MethodChannel channel,
    required KazumiRuleModel rule,
    required String pageUrl,
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    try {
      final resp = await channel.invokeMapMethod<String, dynamic>(
        'sniffVideoUrl',
        <String, dynamic>{
          'url': pageUrl,
          'userAgent': headers['User-Agent'] ?? '',
          'referer': headers['Referer'] ?? rule.baseURL,
          'adBlocker': rule.adBlocker,
          'timeoutMs': timeout.inMilliseconds,
        },
      );
      final rawUrl = (resp?['streamUrl'] ?? resp?['url'])?.toString().trim();
      // Trust WebViewSniffer.kt's #EXTM3U BlobParser & MIME-verified stream URLs
      // (which are often extensionless), enforcing only http(s) + adBlock safety.
      final valid = rawUrl != null &&
          isValidKazumiHttpUrl(rawUrl) &&
          !(rule.adBlocker && isKazumiAdOrTrackerUrl(rawUrl));
      final mergedHeaders = Map<String, String>.from(headers);
      final detectedRef = resp?['referer']?.toString().trim();
      final detectedUa = resp?['userAgent']?.toString().trim();
      if (detectedRef != null && isValidKazumiHttpUrl(detectedRef)) {
        mergedHeaders['Referer'] = detectedRef;
      }
      if (detectedUa != null && detectedUa.isNotEmpty) {
        mergedHeaders['User-Agent'] = detectedUa;
      }
      return KazumiSniffResult(
        pageUrl: pageUrl,
        httpHeaders: mergedHeaders,
        streamUrl: valid ? rawUrl : null,
        usedNativeWebView: resp?['usedNativeWebView'] == true,
        error: valid ? null : (resp?['error']?.toString() ?? 'NO_STREAM_FOUND'),
      );
    } on MissingPluginException {
      return KazumiSniffResult(
        pageUrl: pageUrl,
        httpHeaders: headers,
        error: 'CHANNEL_UNAVAILABLE',
      );
    } catch (e) {
      return KazumiSniffResult(
        pageUrl: pageUrl,
        httpHeaders: headers,
        error: '$e',
      );
    }
  }

  Future<KazumiSniffResult> _sniffDesktopIframeFallback({
    required KazumiRuleModel rule,
    required String pageUrl,
    required Map<String, String> headers,
    int maxDepth = 3,
  }) async {
    final visited = <String>{};
    var queue = <String>[pageUrl];
    String? lastError;

    for (var depth = 0; depth < maxDepth && queue.isNotEmpty; depth++) {
      final nextQueue = <String>[];
      for (final currentUrl in queue.take(3)) {
        if (!visited.add(currentUrl)) continue;
        if (rule.adBlocker && isKazumiAdOrTrackerUrl(currentUrl)) continue;

        final hopHeaders = KazumiDioClient.instance.headersForOrigin(
          currentUrl,
          baseHeaders: <String, String>{
            ...rule.buildRequestHeaders(),
            'Referer': depth == 0 ? (headers['Referer'] ?? pageUrl) : pageUrl,
          },
        );
        String html;
        try {
          html = await _fetcher(currentUrl, headers: hopHeaders);
        } catch (e) {
          if (isCloudflareChallengeError(e)) {
            return KazumiSniffResult(
              pageUrl: pageUrl,
              httpHeaders: headers,
              error: e.toString(),
            );
          }
          lastError ??= '$e';
          continue;
        }

        if (isLikelyCloudflareOrBotWall(html)) {
          return KazumiSniffResult(
            pageUrl: pageUrl,
            httpHeaders: headers,
            error: AnimeCloudflareChallengeException(
              url: currentUrl,
              statusCode: 403,
            ).toString(),
          );
        }

        final streamHeaders = <String, String>{
          ...rule.buildRequestHeaders(),
          'Referer': headers['Referer'] ?? currentUrl,
        };

        // 1. Direct extraction via standard Kazumi HTML/player_aaaa extractor.
        final direct = extractDirectVideoStreamFromHtml(
          html: html,
          pageUrl: currentUrl,
          headers: streamHeaders,
        );
        if (direct.isPlayable &&
            isKazumiCandidateMediaUrl(
              direct.streamUrl!,
              adBlocker: rule.adBlocker,
            )) {
          final originHeaders = KazumiDioClient.instance.headersForOrigin(
            direct.streamUrl!,
            baseHeaders: streamHeaders,
          );
          return KazumiSniffResult(
            pageUrl: pageUrl,
            httpHeaders: originHeaders,
            streamUrl: direct.streamUrl,
          );
        }

        // 2. Enhanced JS player config extraction (player_aaaa, base64/URI encoded).
        final extracted = _extractEncodedJsStreamUrl(
          html,
          currentUrl,
          adBlocker: rule.adBlocker,
        );
        if (extracted != null) {
          final originHeaders = KazumiDioClient.instance.headersForOrigin(
            extracted,
            baseHeaders: streamHeaders,
          );
          return KazumiSniffResult(
            pageUrl: pageUrl,
            httpHeaders: originHeaders,
            streamUrl: extracted,
          );
        }

        // 3. Collect nested player <iframe> URLs for next hop.
        final baseUri = Uri.tryParse(currentUrl);
        if (baseUri != null) {
          for (final iframeSrc in _extractIframeUrls(html, baseUri)) {
            if (!visited.contains(iframeSrc) &&
                (!rule.adBlocker || !isKazumiAdOrTrackerUrl(iframeSrc))) {
              nextQueue.add(iframeSrc);
            }
          }
        }
      }
      queue = nextQueue;
    }

    return KazumiSniffResult(
      pageUrl: pageUrl,
      httpHeaders: headers,
      error: lastError ?? 'NO_STREAM_FOUND',
    );
  }

  String? _extractEncodedJsStreamUrl(
    String html,
    String currentUrl, {
    required bool adBlocker,
  }) {
    final baseUri = Uri.tryParse(currentUrl);

    // Match common CMS JS blocks: `"url":"..."`, `url: '...'`, `file: "..."`
    final kvRegex = RegExp(
      r'''["']?(?:url|video_url|play_url|file|src)["']?\s*[:=]\s*["']([^"'<>\s]{8,800})["']''',
      caseSensitive: false,
    );
    for (final m in kvRegex.allMatches(html)) {
      final raw = m.group(1)!.replaceAll(r'\/', '/').trim();
      for (final candidate in _decodeCandidates(raw, baseUri)) {
        if (isKazumiCandidateMediaUrl(candidate, adBlocker: adBlocker)) {
          return candidate;
        }
      }
    }
    return null;
  }

  Iterable<String> _decodeCandidates(String raw, Uri? baseUri) sync* {
    yield _resolveRelative(raw, baseUri);
    if (raw.contains('%')) {
      try {
        yield _resolveRelative(Uri.decodeFull(raw), baseUri);
      } catch (_) {}
    }
    // Attempt base64 decode for common obfuscated player_aaaa payloads.
    if (RegExp(r'^[A-Za-z0-9+/=]{16,}$').hasMatch(raw)) {
      try {
        final decoded = utf8.decode(
          base64Decode(base64.normalize(raw)),
          allowMalformed: true,
        );
        final clean = decoded.trim();
        if (clean.startsWith('http://') || clean.startsWith('https://')) {
          yield clean;
        } else if (clean.contains('%')) {
          yield Uri.decodeFull(clean);
        }
      } catch (_) {}
    }
  }

  String _resolveRelative(String raw, Uri? baseUri) {
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    if (raw.startsWith('//') && baseUri != null) return '${baseUri.scheme}:$raw';
    if (raw.startsWith('/') && baseUri != null) {
      return baseUri.resolve(raw).toString();
    }
    return raw;
  }

  List<String> _extractIframeUrls(String html, Uri baseUri) {
    final out = <String>[];
    final iframeRe = RegExp(
      r'''<iframe\b[^>]*\bsrc\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    );
    for (final m in iframeRe.allMatches(html)) {
      final resolved = _resolveRelative(m.group(1)!.trim(), baseUri);
      if (isValidKazumiHttpUrl(resolved) && !out.contains(resolved)) {
        out.add(resolved);
      }
    }
    return out;
  }
}

final kazumiWebViewSnifferProvider = Provider<KazumiWebViewSniffer>(
  (ref) => KazumiWebViewSniffer(
    fetcher: ref.read(kazumiEngineProvider).fetcher,
  ),
);

/// Reusable public helper for VLC-style "Paste URL / Webpage to Play":
/// - If [pageUrl] is already a direct playable stream (`.m3u8`/`.mp4`/`.mkv`/
///   `.flv`/`.ts`/`rtsp://`/`rtmp://`), returns it immediately with [headers].
/// - Otherwise runs HTML/JS/iframe stream extraction (and on Android falls back
///   to native offscreen `WebViewSniffer`) and returns `{streamUrl, httpHeaders}`
///   ready for `VideoPlayerPage`. Returns `null` if no stream could be extracted.
Future<ExtractedWebStream?> extractPlayableUrlFromWebPage(
  Uri pageUrl, {
  Map<String, String>? headers,
  KazumiWebViewSniffer? sniffer,
  KazumiHttpFetcher? fetcher,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final baseHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
    if (pageUrl.scheme == 'http' || pageUrl.scheme == 'https')
      'Referer': '${pageUrl.origin}/',
    ...?headers,
  };

  if (isDirectPlayableMediaUri(pageUrl)) {
    return ExtractedWebStream(
      streamUrl: pageUrl.toString(),
      httpHeaders: baseHeaders,
      wasDirectUrl: true,
    );
  }

  final scheme = pageUrl.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;

  final syntheticRule = KazumiRuleModel(
    name: pageUrl.host.isNotEmpty ? pageUrl.host : 'WebPage',
    baseURL: pageUrl.origin,
    searchURL: pageUrl.toString(),
    searchList: '//body',
    searchName: './/title',
    searchResult: './/a/@href',
    chapterRoads: '//body',
    chapterResult: './/a/@href',
    useWebview: true,
    adBlocker: true,
    userAgent: baseHeaders['User-Agent'] ?? '',
    referer: baseHeaders['Referer'] ?? '${pageUrl.origin}/',
  );

  final activeSniffer = sniffer ?? KazumiWebViewSniffer(fetcher: fetcher);
  final result = await activeSniffer.sniff(
    rule: syntheticRule,
    pageUrl: pageUrl.toString(),
    timeout: timeout,
  );
  if (!result.isPlayable) return null;

  return ExtractedWebStream(
    streamUrl: result.streamUrl!,
    httpHeaders: {...baseHeaders, ...result.httpHeaders},
    usedNativeWebView: result.usedNativeWebView,
  );
}
