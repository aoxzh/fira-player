// SurfSave-compatible zero-rule web video sniffer, HLS variant parser &
// multi-segment HLS downloader for Fira Player's isolated NSFW Hub.
//
// Zero bundled adult domains/URLs: strictly operates on user-opened webpages,
// validates all outbound URLs with `NsfwSsrfGuard`, and saves downloaded media
// strictly inside `<appSupportDir>/fira_nsfw_online/downloads/`.

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;

import 'nsfw_http_client.dart';
import 'nsfw_online_models.dart';

String? _originKey(Uri? uri) =>
    (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.trim().isEmpty)
    ? null
    : uri.origin.toLowerCase();

const _kRedirectCodes = <int>{301, 302, 303, 307, 308};

Future<({Response<T> response, Uri finalUri, Map<String, String> headers})>
_getWithValidatedRedirects<T>({
  required Dio client,
  required String rawUrl,
  required Map<String, String> headers,
  required ResponseType responseType,
  required bool allowLan,
  CancelToken? cancelToken,
  int maxRedirects = kNsfwMaxRedirects,
  bool requireOkOrPartial = false,
}) async {
  var currentUri = NsfwSsrfGuard.parseAndValidate(rawUrl, allowLan: allowLan);
  var activeHeaders = Map<String, String>.from(headers);

  for (var hop = 0; hop <= maxRedirects; hop++) {
    NsfwSsrfGuard.validateUri(currentUri, allowLan: allowLan);
    final resp = await client.getUri<T>(
      currentUri,
      cancelToken: cancelToken,
      options: Options(
        headers: activeHeaders,
        responseType: responseType,
        followRedirects: false,
        validateStatus: (_) => true,
      ),
    );
    final code = resp.statusCode ?? 0;
    if (_kRedirectCodes.contains(code)) {
      final loc = resp.headers.value(HttpHeaders.locationHeader)?.trim();
      if (loc == null || loc.isEmpty) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.network,
          message: 'Redirect ($code) missing Location header.',
          statusCode: code,
          host: currentUri.host,
        );
      }
      if (hop == maxRedirects) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.network,
          message: 'Too many redirects (>$maxRedirects).',
          statusCode: code,
          host: currentUri.host,
        );
      }
      final nextUri = currentUri.resolve(loc);
      NsfwSsrfGuard.validateUri(nextUri, allowLan: allowLan);
      activeHeaders = NsfwSsrfGuard.sanitizeHeadersForRedirect(
        fromUri: currentUri,
        toUri: nextUri,
        headers: activeHeaders,
      );
      currentUri = nextUri;
      continue;
    }
    final ok = requireOkOrPartial
        ? (code == 200 || code == 206)
        : (code >= 200 && code < 300);
    if (!ok) {
      throw NsfwHttpClient.classifyHttpStatus(code, host: currentUri.host);
    }
    return (response: resp, finalUri: currentUri, headers: activeHeaders);
  }
  throw NsfwSourceFailure(
    code: NsfwSourceFailureCode.network,
    message: 'Exhausted redirect hops.',
    host: currentUri.host,
  );
}

enum SurfSaveMediaKind {
  hls('HLS', 'm3u8'),
  dash('DASH', 'mpd'),
  mp4('MP4', 'mp4'),
  webm('WebM', 'webm'),
  other('Video', 'mp4');

  const SurfSaveMediaKind(this.badge, this.defaultExt);
  final String badge;
  final String defaultExt;
}

/// A single video stream candidate sniffed from a user-opened webpage.
@immutable
class SurfSaveDetectedMedia {
  const SurfSaveDetectedMedia({
    required this.url,
    required this.title,
    required this.kind,
    required this.pageUrl,
    this.qualityLabel = 'Auto',
    this.width,
    this.height,
    this.bandwidthBps,
    this.referer,
    this.userAgent,
    this.cookie,
    this.posterUrl,
    this.contentLengthBytes,
    required this.detectedAtMs,
  });

  final String url;
  final String title;
  final SurfSaveMediaKind kind;
  final String pageUrl;
  final String qualityLabel;
  final int? width;
  final int? height;
  final int? bandwidthBps;
  final String? referer;
  final String? userAgent;
  final String? cookie;
  final String? posterUrl;
  final int? contentLengthBytes;
  final int detectedAtMs;

  Map<String, String> buildPlaybackHeaders() {
    final headers = <String, String>{};
    final ref = (referer?.trim().isNotEmpty ?? false)
        ? referer!.trim()
        : pageUrl.trim();
    if (ref.isNotEmpty) headers['Referer'] = ref;
    if (userAgent != null && userAgent!.trim().isNotEmpty) {
      headers['User-Agent'] = userAgent!.trim();
    }
    if (cookie != null && cookie!.trim().isNotEmpty) {
      headers['Cookie'] = cookie!.trim();
    }
    return headers;
  }

  /// Sorting priority: higher resolution > higher bandwidth > HLS/MP4 > other.
  int get rankScore {
    final res = (height ?? 0) * 10000 + (width ?? 0);
    final bw = (bandwidthBps ?? 0) ~/ 1000;
    final kindBonus = switch (kind) {
      SurfSaveMediaKind.mp4 => 400,
      SurfSaveMediaKind.hls => 350,
      SurfSaveMediaKind.webm => 300,
      SurfSaveMediaKind.dash => 200,
      SurfSaveMediaKind.other => 100,
    };
    return res + bw + kindBonus;
  }
}

@immutable
class SurfSaveSniffResult {
  const SurfSaveSniffResult({
    required this.pageUrl,
    required this.pageTitle,
    required this.candidates,
    this.posterUrl,
    this.usedNativeWebView = false,
    this.error,
  });

  final String pageUrl;
  final String pageTitle;
  final List<SurfSaveDetectedMedia> candidates;
  final String? posterUrl;
  final bool usedNativeWebView;
  final String? error;
}

/// Pure zero-rule web video sniffer (HTML DOM + OpenGraph + JSON-LD + inline JS +
/// iframe 1-hop + HLS master variant expansion + Android native WebView bridge).
class SurfSaveMediaSniffer {
  const SurfSaveMediaSniffer._();

  static const MethodChannel _androidSnifferChannel = MethodChannel('dev.fira.player/sniffer');

  static const String desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';
  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 15; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36';

  static final RegExp _noiseExtRe = RegExp(
    r'\.(css|js|mjs|png|jpe?g|gif|webp|avif|svg|ico|woff2?|ttf|otf|json|vtt|srt|ass)(\?|#|$)',
    caseSensitive: false,
  );
  static final RegExp _urlInTextRe = RegExp(
    r'''https?:\\?/\\?/[^\s"'<>\\)\]]+\.(?:m3u8|mpd|mp4|webm|m4v|mov)(?:[^\s"'<>\\)\]]*)''',
    caseSensitive: false,
  );
  static final RegExp _videoTagSrcRe = RegExp(
    r'''<(?:video|source)\b[^>]*\b(?:src|data-src|data-hls)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _ogVideoRe = RegExp(
    r'''<meta\b[^>]*property\s*=\s*["']og:video(?::secure_url|:url)?["'][^>]*content\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _ogImageRe = RegExp(
    r'''<meta\b[^>]*property\s*=\s*["']og:image["'][^>]*content\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _titleTagRe = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false, dotAll: true);
  static final RegExp _iframeSrcRe = RegExp(r'''<iframe\b[^>]*\bsrc\s*=\s*["']([^"']+)["']''', caseSensitive: false);
  static final RegExp _jsonContentUrlRe = RegExp(
    r'''"(?:contentUrl|videoUrl|streamUrl|hlsUrl|file|url|src)"\s*:\s*"(https?:\\?/\\?/[^"]+)"''',
    caseSensitive: false,
  );

  /// Classifies a URL as a sniffable media stream, or returns `null` if non-media/noise.
  static SurfSaveMediaKind? classifyMediaUrl(String rawUrl) {
    final clean = normalizeCandidateUrl(rawUrl);
    if (clean == null) return null;
    final lower = clean.toLowerCase();
    if (_noiseExtRe.hasMatch(lower) || RegExp(r'\.ts(\?|#|$)').hasMatch(lower)) return null;
    if (lower.contains('.m3u8') || lower.contains('format=m3u8')) return SurfSaveMediaKind.hls;
    if (lower.contains('.mpd') || lower.contains('format=dash')) return SurfSaveMediaKind.dash;
    if (lower.contains('.mp4') ||
        lower.contains('.m4v') ||
        lower.contains('.mov') ||
        lower.contains('mime=video%2fmp4') ||
        lower.contains('mime=video/mp4')) {
      return SurfSaveMediaKind.mp4;
    }
    if (lower.contains('.webm')) return SurfSaveMediaKind.webm;
    return null;
  }

  /// Normalizes JS-escaped URLs (`\/`, `\u002F`, `&amp;`) and validates HTTP(S).
  static String? normalizeCandidateUrl(String raw, {Uri? baseUri}) {
    var s = raw
        .trim()
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll('&amp;', '&');
    if (s.isEmpty || s.startsWith('blob:') || s.startsWith('data:')) return null;
    if (s.startsWith('//')) s = '${baseUri?.scheme ?? 'https'}:$s';
    Uri? parsed = Uri.tryParse(s);
    if (parsed == null) return null;
    if (!parsed.hasScheme && baseUri != null) parsed = baseUri.resolveUri(parsed);
    if ((parsed.scheme != 'http' && parsed.scheme != 'https') || parsed.host.trim().isEmpty) return null;
    return parsed.toString();
  }

  /// Extracts page title, poster image, iframe embeds, and media stream candidates from HTML.
  static ({
    String title,
    String? posterUrl,
    List<SurfSaveDetectedMedia> media,
    List<String> iframes,
  }) extractFromHtml({
    required String html,
    required String pageUrl,
    String? userAgent,
    String? cookie,
  }) {
    final baseUri = Uri.tryParse(pageUrl);
    final titleMatch = _titleTagRe.firstMatch(html);
    final pageTitle = (titleMatch?.group(1) ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final effectiveTitle = pageTitle.isNotEmpty
        ? pageTitle
        : (baseUri?.host ?? 'Web Video');

    final posterRaw = _ogImageRe.firstMatch(html)?.group(1);
    final posterUrl = posterRaw != null
        ? normalizeCandidateUrl(posterRaw, baseUri: baseUri)
        : null;

    final seen = <String>{};
    final out = <SurfSaveDetectedMedia>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final pageOrigin = _originKey(baseUri);

    void addCandidate(String? rawUrl) {
      if (rawUrl == null || rawUrl.isEmpty) return;
      final normalized = normalizeCandidateUrl(rawUrl, baseUri: baseUri);
      if (normalized == null || !seen.add(normalized)) return;
      final kind = classifyMediaUrl(normalized);
      if (kind == null) return;
      final candOrigin = _originKey(Uri.tryParse(normalized));
      final candCookie =
          (cookie != null && pageOrigin != null && candOrigin == pageOrigin)
          ? cookie
          : null;
      out.add(
        SurfSaveDetectedMedia(
          url: normalized,
          title: effectiveTitle,
          kind: kind,
          pageUrl: pageUrl,
          qualityLabel: inferQualityFromUrl(normalized),
          referer: pageUrl,
          userAgent: userAgent,
          cookie: candCookie,
          posterUrl: posterUrl,
          detectedAtMs: now,
        ),
      );
    }

    for (final re in [
      _videoTagSrcRe,
      _ogVideoRe,
      _jsonContentUrlRe,
    ]) {
      for (final m in re.allMatches(html)) {
        addCandidate(m.group(1));
      }
    }
    for (final m in _urlInTextRe.allMatches(html)) {
      addCandidate(m.group(0));
    }

    final iframes = <String>[];
    final seenIframes = <String>{};
    for (final m in _iframeSrcRe.allMatches(html)) {
      final resolved = normalizeCandidateUrl(m.group(1) ?? '', baseUri: baseUri);
      if (resolved != null && resolved != pageUrl && seenIframes.add(resolved)) {
        iframes.add(resolved);
      }
    }

    out.sort((a, b) => b.rankScore.compareTo(a.rankScore));
    return (title: effectiveTitle, posterUrl: posterUrl, media: out, iframes: iframes);
  }

  /// Infers a clean quality badge (e.g. `2160p`, `1080p`, `720p`) from a media URL if present.
  static String inferQualityFromUrl(String url) {
    final m = RegExp(r'(?:^|[^\d])(2160|1440|1080|720|540|480|360)p?(?:[^\d]|$)', caseSensitive: false)
        .firstMatch(url);
    if (m != null) return '${m.group(1)}p';
    final lower = url.toLowerCase();
    if (lower.contains('source') || lower.contains('original')) return 'Source';
    if (lower.contains('master') || lower.contains('index.m3u8')) return 'Auto';
    return 'Auto';
  }

  /// Parses `#EXT-X-STREAM-INF` entries in an HLS master playlist into selectable quality streams.
  static List<SurfSaveDetectedMedia> parseHlsMasterVariants({
    required String m3u8Content,
    required String masterUrl,
    required String title,
    required String pageUrl,
    String? referer,
    String? userAgent,
    String? cookie,
    String? posterUrl,
  }) {
    if (!m3u8Content.contains('#EXT-X-STREAM-INF')) return const [];
    final baseUri = Uri.tryParse(masterUrl);
    final masterOrigin = _originKey(baseUri);
    final lines = m3u8Content.split(RegExp(r'\r?\n'));
    final variants = <SurfSaveDetectedMedia>[];
    final seen = <String>{};
    final now = DateTime.now().millisecondsSinceEpoch;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
      final attrs = line.substring('#EXT-X-STREAM-INF:'.length);
      String? nextUri;
      for (var j = i + 1; j < lines.length; j++) {
        final cand = lines[j].trim();
        if (cand.isEmpty) continue;
        if (cand.startsWith('#')) break;
        nextUri = cand;
        break;
      }
      if (nextUri == null) continue;
      final resolved = normalizeCandidateUrl(nextUri, baseUri: baseUri);
      if (resolved == null || !seen.add(resolved)) continue;

      int? w;
      int? h;
      final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)', caseSensitive: false)
          .firstMatch(attrs);
      if (resMatch != null) {
        w = int.tryParse(resMatch.group(1)!);
        h = int.tryParse(resMatch.group(2)!);
      }
      final bwMatch = RegExp(r'BANDWIDTH=(\d+)', caseSensitive: false)
          .firstMatch(attrs);
      final bw = bwMatch != null ? int.tryParse(bwMatch.group(1)!) : null;
      final label = h != null
          ? '${h}p'
          : (bw != null ? '${(bw / 1000000).toStringAsFixed(1)} Mbps' : 'HLS');
      final variantOrigin = _originKey(Uri.tryParse(resolved));
      final variantCookie =
          (cookie != null &&
              masterOrigin != null &&
              variantOrigin == masterOrigin)
          ? cookie
          : null;

      variants.add(
        SurfSaveDetectedMedia(
          url: resolved,
          title: title,
          kind: SurfSaveMediaKind.hls,
          pageUrl: pageUrl,
          qualityLabel: label,
          width: w,
          height: h,
          bandwidthBps: bw,
          referer: referer ?? pageUrl,
          userAgent: userAgent,
          cookie: variantCookie,
          posterUrl: posterUrl,
          detectedAtMs: now,
        ),
      );
    }

    variants.sort((a, b) => b.rankScore.compareTo(a.rankScore));
    return variants;
  }

  /// JavaScript snippet injected into embedded live WebViews (Windows WebView2)
  /// to automatically report `<video>`, `fetch`, `XHR`, and resource timing streams
  /// back to Flutter via `window.chrome.webview.postMessage(...)`.
  static String buildWebViewSnifferJs() => r'''
(function() {
  if (window.__firaSurfSaveHooked) return;
  window.__firaSurfSaveHooked = true;
  var sent = Object.create(null);
  function report(url) {
    try {
      if (!url || typeof url !== 'string') return;
      var u = url.trim();
      if (!/^https?:\/\//i.test(u)) return;
      if (!/\.(m3u8|mpd|mp4|webm|m4v|mov)(\?|#|$)/i.test(u) && !/mime=video/i.test(u)) return;
      if (sent[u]) return;
      sent[u] = true;
      var msg = JSON.stringify({
        type: 'surfsave_media',
        url: u,
        title: document.title || '',
        pageUrl: location.href || '',
        cookie: document.cookie || ''
      });
      if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(msg);
      }
    } catch (_) {}
  }
  function scanDom() {
    try {
      document.querySelectorAll('video, source').forEach(function(el) {
        report(el.currentSrc || el.src || el.getAttribute('src') || el.getAttribute('data-src'));
      });
      if (window.performance && performance.getEntriesByType) {
        performance.getEntriesByType('resource').forEach(function(e) { report(e.name); });
      }
    } catch (_) {}
  }
  if (window.fetch) {
    var origFetch = window.fetch;
    window.fetch = function(input) {
      try { report(typeof input === 'string' ? input : (input && input.url)); } catch (_) {}
      return origFetch.apply(this, arguments);
    };
  }
  if (window.XMLHttpRequest) {
    var origOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(method, url) {
      try { report(typeof url === 'string' ? url : String(url)); } catch (_) {}
      return origOpen.apply(this, arguments);
    };
  }
  scanDom();
  setInterval(scanDom, 2500);
})();
''';

  /// Runs a full zero-rule sniff against [pageUrl] (direct check -> HTTP HTML/iframe/HLS
  /// extraction + native Android WebView JS sniffer when on Android).
  static Future<SurfSaveSniffResult> sniffPage({
    required String pageUrl,
    String? userAgent,
    String? cookie,
    bool adBlocker = true,
    bool allowLan = false,
    Dio? dio,
  }) async {
    final normalized = normalizeCandidateUrl(pageUrl);
    if (normalized == null) {
      return SurfSaveSniffResult(
        pageUrl: pageUrl,
        pageTitle: pageUrl,
        candidates: const [],
        error: 'Invalid HTTP(S) URL',
      );
    }
    try {
      NsfwSsrfGuard.parseAndValidate(normalized, allowLan: allowLan);
    } catch (e) {
      return SurfSaveSniffResult(
        pageUrl: normalized,
        pageTitle: normalized,
        candidates: const [],
        error: e.toString(),
      );
    }

    final ua = (userAgent?.trim().isNotEmpty ?? false)
        ? userAgent!.trim()
        : desktopUserAgent;
    final now = DateTime.now().millisecondsSinceEpoch;
    final client =
        dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 15),
            followRedirects: false,
            validateStatus: (_) => true,
            responseType: ResponseType.plain,
          ),
        );

    final headers = <String, String>{
      'User-Agent': ua,
      'Referer': normalized,
      if (cookie != null && cookie.trim().isNotEmpty) 'Cookie': cookie.trim(),
    };

    try {
      // 1. Direct media URL pasted straight into SurfSave.
      final directKind = classifyMediaUrl(normalized);
      if (directKind != null) {
        final list = <SurfSaveDetectedMedia>[
          SurfSaveDetectedMedia(
            url: normalized,
            title: Uri.parse(normalized).pathSegments.lastOrNull ?? 'Video',
            kind: directKind,
            pageUrl: normalized,
            qualityLabel: inferQualityFromUrl(normalized),
            referer: normalized,
            userAgent: ua,
            cookie: cookie,
            detectedAtMs: now,
          ),
        ];
        if (directKind == SurfSaveMediaKind.hls) {
          final expanded = await _tryExpandHlsMaster(
            client: client,
            master: list.first,
            headers: headers,
            allowLan: allowLan,
          );
          if (expanded.isNotEmpty) list.insertAll(0, expanded);
        }
        return SurfSaveSniffResult(
          pageUrl: normalized,
          pageTitle: list.first.title,
          candidates: list,
        );
      }

      final candidates = <SurfSaveDetectedMedia>[];
      final seenUrls = <String>{};
      var pageTitle = Uri.parse(normalized).host;
      String? posterUrl;
      var usedNativeWebView = false;

      void mergeCandidate(SurfSaveDetectedMedia item) {
        if (seenUrls.add(item.url)) candidates.add(item);
      }

      // 2. Fast pure-Dart HTTP HTML + 1-hop iframe extraction with SSRF-guarded redirects.
      try {
        final pageResp = await _getWithValidatedRedirects<String>(
          client: client,
          rawUrl: normalized,
          headers: headers,
          responseType: ResponseType.plain,
          allowLan: allowLan,
        );
        final finalPageUrl = pageResp.finalUri.toString();
        final html = pageResp.response.data ?? '';
        if (html.isNotEmpty) {
          final parsed = extractFromHtml(
            html: html,
            pageUrl: finalPageUrl,
            userAgent: ua,
            cookie: pageResp.headers['Cookie'],
          );
          pageTitle = parsed.title;
          posterUrl = parsed.posterUrl;
          for (final m in parsed.media) {
            mergeCandidate(m);
          }
          // Probe up to 2 embedded iframes when no top-level stream found.
          if (candidates.isEmpty && parsed.iframes.isNotEmpty) {
            for (final iframeUrl in parsed.iframes.take(2)) {
              try {
                final iframeUri = NsfwSsrfGuard.parseAndValidate(
                  iframeUrl,
                  allowLan: allowLan,
                );
                final ir = await _getWithValidatedRedirects<String>(
                  client: client,
                  rawUrl: iframeUrl,
                  headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
                    fromUri: pageResp.finalUri,
                    toUri: iframeUri,
                    headers: pageResp.headers,
                  ),
                  responseType: ResponseType.plain,
                  allowLan: allowLan,
                );
                final finalIframeUrl = ir.finalUri.toString();
                final ip = extractFromHtml(
                  html: ir.response.data ?? '',
                  pageUrl: finalIframeUrl,
                  userAgent: ua,
                  cookie: ir.headers['Cookie'],
                );
                for (final m in ip.media) {
                  mergeCandidate(
                    SurfSaveDetectedMedia(
                      url: m.url,
                      title: pageTitle,
                      kind: m.kind,
                      pageUrl: finalPageUrl,
                      qualityLabel: m.qualityLabel,
                      referer: finalIframeUrl,
                      userAgent: ua,
                      cookie: m.cookie,
                      posterUrl: posterUrl ?? ip.posterUrl,
                      detectedAtMs: now,
                    ),
                  );
                }
              } catch (_) {}
            }
          }
        }
      } on NsfwSourceFailure catch (e) {
        if (e.code == NsfwSourceFailureCode.ssrfBlocked) {
          return SurfSaveSniffResult(
            pageUrl: normalized,
            pageTitle: pageTitle,
            candidates: const [],
            error: e.toString(),
          );
        }
      } catch (_) {}

      // 3. On Android, also invoke native Chromium WebViewSniffer to catch JS-only streams.
      if (!kIsWeb && Platform.isAndroid && candidates.isEmpty) {
        try {
          final raw = await _androidSnifferChannel
              .invokeMapMethod<String, dynamic>('sniffVideoUrl', {
                'url': normalized,
                'userAgent': ua,
                'referer': normalized,
                'adBlocker': adBlocker,
                'timeoutMs': 15000,
              });
          final streamUrl = raw?['streamUrl']?.toString().trim();
          if (streamUrl != null && streamUrl.isNotEmpty) {
            usedNativeWebView = true;
            final sameOrigin =
                _originKey(Uri.tryParse(streamUrl)) ==
                _originKey(Uri.tryParse(normalized));
            mergeCandidate(
              SurfSaveDetectedMedia(
                url: streamUrl,
                title: pageTitle,
                kind: classifyMediaUrl(streamUrl) ?? SurfSaveMediaKind.hls,
                pageUrl: normalized,
                qualityLabel: inferQualityFromUrl(streamUrl),
                referer: raw?['referer']?.toString() ?? normalized,
                userAgent: raw?['userAgent']?.toString() ?? ua,
                cookie: sameOrigin ? cookie : null,
                posterUrl: posterUrl,
                detectedAtMs: now,
              ),
            );
          }
        } catch (_) {}
      }

      // 4. Expand first detected HLS master playlist into selectable quality variants.
      final firstHls = candidates
          .where((c) => c.kind == SurfSaveMediaKind.hls)
          .firstOrNull;
      if (firstHls != null) {
        final variants = await _tryExpandHlsMaster(
          client: client,
          master: firstHls,
          headers: headers,
          allowLan: allowLan,
        );
        for (final v in variants) {
          mergeCandidate(v);
        }
      }

      candidates.sort((a, b) => b.rankScore.compareTo(a.rankScore));
      return SurfSaveSniffResult(
        pageUrl: normalized,
        pageTitle: pageTitle,
        candidates: candidates,
        posterUrl: posterUrl,
        usedNativeWebView: usedNativeWebView,
      );
    } finally {
      if (dio == null) client.close();
    }
  }

  static Future<List<SurfSaveDetectedMedia>> _tryExpandHlsMaster({
    required Dio client,
    required SurfSaveDetectedMedia master,
    required Map<String, String> headers,
    required bool allowLan,
  }) async {
    try {
      final masterUri = NsfwSsrfGuard.parseAndValidate(
        master.url,
        allowLan: allowLan,
      );
      final resp = await _getWithValidatedRedirects<String>(
        client: client,
        rawUrl: master.url,
        headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
          fromUri: Uri.tryParse(master.pageUrl) ?? masterUri,
          toUri: masterUri,
          headers: headers,
        ),
        responseType: ResponseType.plain,
        allowLan: allowLan,
      );
      final body = resp.response.data ?? '';
      if (!body.contains('#EXT-X-STREAM-INF')) return const [];
      return parseHlsMasterVariants(
        m3u8Content: body,
        masterUrl: resp.finalUri.toString(),
        title: master.title,
        pageUrl: master.pageUrl,
        referer: master.referer,
        userAgent: master.userAgent,
        cookie: resp.headers['Cookie'],
        posterUrl: master.posterUrl,
      );
    } catch (_) {
      return const [];
    }
  }
}

/// Multi-segment HLS (`.m3u8`) downloader saving segments sequentially into a single
/// local `.ts` media file via atomic `.part` rename (compatible with `NsfwDownloadManager`).
class SurfSaveHlsDownloader {
  const SurfSaveHlsDownloader._();

  static final RegExp _extXMapUriRe = RegExp(
    r'''(?:^|,)\s*URI\s*=\s*(?:"([^"]+)"|'([^']+)'|([^,\s]+))''',
    caseSensitive: false,
  );
  static final RegExp _extXKeyMethodRe = RegExp(
    r'(?:^|,)\s*METHOD\s*=\s*([A-Za-z0-9_-]+)',
    caseSensitive: false,
  );

  /// Returns true when [m3u8Content] declares AES-128 or DRM encryption.
  static bool hasUnsupportedEncryption(String m3u8Content) {
    final lower = m3u8Content.toLowerCase();
    if (lower.contains('com.widevine') || lower.contains('com.apple.fps')) {
      return true;
    }
    for (final rawLine in m3u8Content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (!line.toUpperCase().startsWith('#EXT-X-KEY:')) continue;
      final method = _extXKeyMethodRe
          .firstMatch(line.substring('#EXT-X-KEY:'.length))
          ?.group(1)
          ?.toUpperCase();
      if (method == null || method != 'NONE') return true;
    }
    return false;
  }

  /// Parses `#EXT-X-MAP` fMP4 init URIs and media segment URLs in playback order.
  static List<String> parseSegmentUrls(String m3u8Content, String playlistUrl) {
    final baseUri = Uri.tryParse(playlistUrl);
    final out = <String>[];
    var hasMediaSegment = false;
    for (final rawLine in m3u8Content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.toUpperCase().startsWith('#EXT-X-MAP:')) {
        final m = _extXMapUriRe.firstMatch(line.substring('#EXT-X-MAP:'.length));
        final raw = m?.group(1) ?? m?.group(2) ?? m?.group(3);
        final resolved = raw != null
            ? SurfSaveMediaSniffer.normalizeCandidateUrl(raw, baseUri: baseUri)
            : null;
        if (resolved != null) out.add(resolved);
        continue;
      }
      if (line.startsWith('#')) continue;
      final resolved = SurfSaveMediaSniffer.normalizeCandidateUrl(
        line,
        baseUri: baseUri,
      );
      if (resolved != null) {
        out.add(resolved);
        hasMediaSegment = true;
      }
    }
    return hasMediaSegment ? out : const [];
  }

  /// Downloads an HLS `.m3u8` stream into [partFile] (without renaming; suitable for
  /// `defaultNsfwDownloadTransport` which handles atomic `.part` rename).
  static Future<int> downloadHlsToPartFile({
    required String playlistUrl,
    required File partFile,
    required Map<String, String> headers,
    bool allowLan = false,
    CancelToken? cancelToken,
    void Function(int bytesReceived, int estimatedTotalBytes)? onProgress,
    Dio? dio,
  }) async {
    NsfwSsrfGuard.parseAndValidate(playlistUrl, allowLan: allowLan);
    final client =
        dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
            followRedirects: false,
            validateStatus: (_) => true,
          ),
        );

    try {
      var res = await _getWithValidatedRedirects<String>(
        client: client,
        rawUrl: playlistUrl,
        headers: headers,
        responseType: ResponseType.plain,
        allowLan: allowLan,
        cancelToken: cancelToken,
        requireOkOrPartial: true,
      );
      var currentUri = res.finalUri;
      var currentHeaders = res.headers;
      var body = res.response.data ?? '';

      if (body.contains('#EXT-X-STREAM-INF')) {
        final variants = SurfSaveMediaSniffer.parseHlsMasterVariants(
          m3u8Content: body,
          masterUrl: currentUri.toString(),
          title: 'HLS',
          pageUrl: currentUri.toString(),
        );
        if (variants.isEmpty) throw StateError('Empty HLS master playlist');
        final variantUri = NsfwSsrfGuard.parseAndValidate(
          variants.first.url,
          allowLan: allowLan,
        );
        res = await _getWithValidatedRedirects<String>(
          client: client,
          rawUrl: variants.first.url,
          headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
            fromUri: currentUri,
            toUri: variantUri,
            headers: currentHeaders,
          ),
          responseType: ResponseType.plain,
          allowLan: allowLan,
          cancelToken: cancelToken,
          requireOkOrPartial: true,
        );
        currentUri = res.finalUri;
        currentHeaders = res.headers;
        body = res.response.data ?? '';
      }

      if (hasUnsupportedEncryption(body)) {
        throw UnsupportedError(
          'Encrypted HLS stream (AES-128 / DRM) cannot be downloaded',
        );
      }

      final segments = parseSegmentUrls(body, currentUri.toString());
      if (segments.isEmpty) {
        throw StateError('No playable segments found in HLS playlist');
      }

      await partFile.parent.create(recursive: true);
      final sink = partFile.openWrite(mode: FileMode.writeOnly);
      var totalBytes = 0;
      try {
        for (var i = 0; i < segments.length; i++) {
          if (cancelToken?.isCancelled ?? false) {
            throw DioException.requestCancelled(
              requestOptions: RequestOptions(path: segments[i]),
              reason: 'cancelled',
            );
          }
          final segUri = NsfwSsrfGuard.parseAndValidate(
            segments[i],
            allowLan: allowLan,
          );
          final segResp = await _getWithValidatedRedirects<List<int>>(
            client: client,
            rawUrl: segments[i],
            headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
              fromUri: currentUri,
              toUri: segUri,
              headers: currentHeaders,
            ),
            responseType: ResponseType.bytes,
            allowLan: allowLan,
            cancelToken: cancelToken,
            requireOkOrPartial: true,
          );
          final bytes = segResp.response.data;
          if (bytes != null && bytes.isNotEmpty) {
            sink.add(bytes);
            totalBytes += bytes.length;
          }
          final estTotal = ((totalBytes / (i + 1)) * segments.length).round();
          onProgress?.call(totalBytes, estTotal > totalBytes ? estTotal : totalBytes);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return totalBytes;
    } finally {
      if (dio == null) client.close();
    }
  }

  /// Downloads an HLS `.m3u8` stream into [partPath] and renames atomically to [finalPath].
  static Future<int> downloadHlsToFile({
    required String playlistUrl,
    required String partPath,
    required String finalPath,
    required Map<String, String> headers,
    bool allowLan = false,
    CancelToken? cancelToken,
    void Function(int bytesReceived, int estimatedTotalBytes)? onProgress,
    Dio? dio,
  }) async {
    final partFile = File(partPath);
    final totalBytes = await downloadHlsToPartFile(
      playlistUrl: playlistUrl,
      partFile: partFile,
      headers: headers,
      allowLan: allowLan,
      cancelToken: cancelToken,
      onProgress: onProgress,
      dio: dio,
    );
    final targetFile = File(finalPath);
    if (await targetFile.exists()) await targetFile.delete();
    await partFile.rename(finalPath);
    return totalBytes;
  }
}
