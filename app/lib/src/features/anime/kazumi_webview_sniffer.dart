// Native Android offscreen WebView video sniffer bridge (`dev.fira.player/sniffer`)
// with clean desktop JS/iframe extraction fallback for Kazumi `useWebview: true` rules.
//
// Compliance: Clean-room MPL-2.0; zero third-party URLs or pirate rules bundled.

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'kazumi_rule_service.dart';

/// MethodChannel shared with `WebViewSniffer.kt` on Android.
const String kKazumiSnifferChannelName = 'dev.fira.player/sniffer';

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
  r'\.(m3u8|mp4|flv|mpd|webm)(\?|$|#)',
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
/// - On Android: invokes hidden offscreen `WebViewSniffer` via `MethodChannel`.
/// - On Desktop (Windows/macOS/Linux): performs bounded multi-hop HTML/iframe/JS
///   extraction (including `player_aaaa`, base64/percent-encoded URLs, nested
///   player iframes) without requiring native desktop WebView toolchains.
class KazumiWebViewSniffer {
  KazumiWebViewSniffer({
    MethodChannel? channel,
    KazumiHttpFetcher? fetcher,
    this.isAndroidOverride,
  }) : _channel = channel ?? const MethodChannel(kKazumiSnifferChannelName),
       _fetcher = fetcher ?? defaultKazumiHttpFetch;

  final MethodChannel _channel;
  final KazumiHttpFetcher _fetcher;
  final bool? isAndroidOverride;

  bool get _useAndroidNative => isAndroidOverride ?? Platform.isAndroid;

  /// Sniffs a direct playable stream URL from [pageUrl] using [rule] headers.
  Future<KazumiSniffResult> sniff({
    required KazumiRuleModel rule,
    required String pageUrl,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final headers = rule.buildRequestHeaders();
    if (!isValidKazumiHttpUrl(pageUrl)) {
      return KazumiSniffResult(
        pageUrl: pageUrl,
        httpHeaders: headers,
        error: 'INVALID_URL',
      );
    }

    if (_useAndroidNative) {
      final nativeResult = await _sniffViaAndroidMethodChannel(
        rule: rule,
        pageUrl: pageUrl,
        headers: headers,
        timeout: timeout,
      );
      if (nativeResult.isPlayable) return nativeResult;
      // Fall through to enhanced HTML/iframe extraction if native channel was
      // unavailable or timed out.
      final fallback = await _sniffDesktopIframeFallback(
        rule: rule,
        pageUrl: pageUrl,
        headers: headers,
      );
      return fallback.isPlayable ? fallback : nativeResult;
    }

    return _sniffDesktopIframeFallback(
      rule: rule,
      pageUrl: pageUrl,
      headers: headers,
    );
  }

  /// Cancels any active native Android WebView sniff session.
  Future<void> cancel() async {
    if (!_useAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('cancelSniff');
    } catch (_) {}
  }

  Future<KazumiSniffResult> _sniffViaAndroidMethodChannel({
    required KazumiRuleModel rule,
    required String pageUrl,
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>(
        'sniffVideoUrl',
        <String, dynamic>{
          'url': pageUrl,
          'userAgent': headers['User-Agent'] ?? '',
          'referer': headers['Referer'] ?? rule.baseURL,
          'adBlocker': rule.adBlocker,
          'timeoutMs': timeout.inMilliseconds,
        },
      );
      final rawUrl = resp?['streamUrl']?.toString().trim();
      final valid = rawUrl != null &&
          isKazumiCandidateMediaUrl(rawUrl, adBlocker: rule.adBlocker);
      return KazumiSniffResult(
        pageUrl: pageUrl,
        httpHeaders: headers,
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
  }) async {
    final visited = <String>{};
    var queue = <String>[pageUrl];

    for (var depth = 0; depth < 3 && queue.isNotEmpty; depth++) {
      final nextQueue = <String>[];
      for (final currentUrl in queue.take(3)) {
        if (!visited.add(currentUrl)) continue;
        if (rule.adBlocker && isKazumiAdOrTrackerUrl(currentUrl)) continue;

        String html;
        try {
          html = await _fetcher(
            currentUrl,
            headers: {...headers, 'Referer': pageUrl},
          );
        } catch (_) {
          continue;
        }

        // 1. Direct extraction via standard Kazumi HTML extractor.
        final direct = extractDirectVideoStreamFromHtml(
          html: html,
          pageUrl: currentUrl,
          headers: headers,
        );
        if (direct.isPlayable &&
            isKazumiCandidateMediaUrl(
              direct.streamUrl!,
              adBlocker: rule.adBlocker,
            )) {
          return KazumiSniffResult(
            pageUrl: pageUrl,
            httpHeaders: headers,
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
          return KazumiSniffResult(
            pageUrl: pageUrl,
            httpHeaders: headers,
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
      error: 'NO_STREAM_FOUND',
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
        final decoded = utf8.decode(base64Decode(raw), allowMalformed: true);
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
