// Shared zero-rule web video sniffer (HTML DOM + OpenGraph + JSON-LD +
// inline JS + iframe 1-hop + HLS master variant expansion + Android native
// WebView bridge + WebView2/webview_flutter JS sniffer hook).
//
// Reused by BOTH general Offline Downloads Web Sniffer and isolated NSFW SurfSave.

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;

import 'web_ssrf_guard.dart';
import 'web_video_prober.dart';
import 'web_video_sniffer_session.dart';

/// Pure zero-rule web video sniffer.
class WebVideoSniffer {
  const WebVideoSniffer._();

  static const MethodChannel _androidSnifferChannel = MethodChannel(
    'dev.fira.player/sniffer',
  );

  static const String desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';
  static const String mobileUserAgent =
      'Mozilla/5.0 (Linux; Android 15; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36';

  static final RegExp _urlInTextRe = RegExp(
    r'''https?:\\?/\\?/[^\s"'<>\\)\]]+\.(?:m3u8|mpd|mp4|webm|m4v|mov|mkv)(?:[^\s"'<>\\)\]]*)''',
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
  static final RegExp _titleTagRe = RegExp(
    r'<title[^>]*>([^<]+)</title>',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _iframeSrcRe = RegExp(
    r'''<iframe\b[^>]*\bsrc\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _jsonContentUrlRe = RegExp(
    r'''"(?:contentUrl|videoUrl|streamUrl|hlsUrl|file|url|src)"\s*:\s*"(https?:\\?/\\?/[^"]+)"''',
    caseSensitive: false,
  );

  static WebMediaKind? classifyMediaUrl(String rawUrl, {String? mimeType}) =>
      classifyWebMediaUrl(rawUrl, mimeType: mimeType);

  static String? normalizeCandidateUrl(String raw, {Uri? baseUri}) =>
      normalizeWebCandidateUrl(raw, baseUri: baseUri);

  static String inferQualityFromUrl(String url) => inferWebQualityFromUrl(url);

  /// Extracts page title, poster image, iframe embeds, and media stream candidates from HTML.
  static ({
    String title,
    String? posterUrl,
    List<WebDetectedMedia> media,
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
        ? normalizeWebCandidateUrl(posterRaw, baseUri: baseUri)
        : null;

    final seen = <String>{};
    final out = <WebDetectedMedia>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final pageOrigin = webOriginKey(baseUri);

    void addCandidate(String? rawUrl) {
      if (rawUrl == null || rawUrl.isEmpty) return;
      final normalized = normalizeWebCandidateUrl(rawUrl, baseUri: baseUri);
      if (normalized == null || !seen.add(normalized)) return;
      final kind = classifyWebMediaUrl(normalized);
      if (kind == null) return;
      final candOrigin = webOriginKey(Uri.tryParse(normalized));
      final candCookie =
          (cookie != null && pageOrigin != null && candOrigin == pageOrigin)
          ? cookie
          : null;
      out.add(
        WebDetectedMedia(
          url: normalized,
          title: effectiveTitle,
          kind: kind,
          pageUrl: pageUrl,
          qualityLabel: inferWebQualityFromUrl(normalized),
          referer: pageUrl,
          userAgent: userAgent,
          cookie: candCookie,
          posterUrl: posterUrl,
          detectedAtMs: now,
        ),
      );
    }

    for (final re in [_videoTagSrcRe, _ogVideoRe, _jsonContentUrlRe]) {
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
      final resolved = normalizeWebCandidateUrl(
        m.group(1) ?? '',
        baseUri: baseUri,
      );
      if (resolved != null && resolved != pageUrl && seenIframes.add(resolved)) {
        iframes.add(resolved);
      }
    }

    out.sort(compareWebCandidatesBySizeDesc);
    return (
      title: effectiveTitle,
      posterUrl: posterUrl,
      media: out,
      iframes: iframes,
    );
  }

  /// Parses `#EXT-X-STREAM-INF` entries in an HLS master playlist into selectable streams.
  static List<WebDetectedMedia> parseHlsMasterVariants({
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
    final masterOrigin = webOriginKey(baseUri);
    final lines = m3u8Content.split(RegExp(r'\r?\n'));
    final variants = <WebDetectedMedia>[];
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
      final resolved = normalizeWebCandidateUrl(nextUri, baseUri: baseUri);
      if (resolved == null || !seen.add(resolved)) continue;

      int? w;
      int? h;
      final resMatch = RegExp(
        r'RESOLUTION=(\d+)x(\d+)',
        caseSensitive: false,
      ).firstMatch(attrs);
      if (resMatch != null) {
        w = int.tryParse(resMatch.group(1)!);
        h = int.tryParse(resMatch.group(2)!);
      }
      final bwMatch = RegExp(
        r'BANDWIDTH=(\d+)',
        caseSensitive: false,
      ).firstMatch(attrs);
      final bw = bwMatch != null ? int.tryParse(bwMatch.group(1)!) : null;
      final label = h != null
          ? '${h}p'
          : (bw != null ? '${(bw / 1000000).toStringAsFixed(1)} Mbps' : 'HLS');
      final variantOrigin = webOriginKey(Uri.tryParse(resolved));
      final variantCookie =
          (cookie != null &&
              masterOrigin != null &&
              variantOrigin == masterOrigin)
          ? cookie
          : null;

      variants.add(
        WebDetectedMedia(
          url: resolved,
          title: title,
          kind: WebMediaKind.hls,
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

    variants.sort(compareWebCandidatesBySizeDesc);
    return variants;
  }

  /// JavaScript snippet injected into embedded WebViews (Windows WebView2 and
  /// Android/iOS/macOS `webview_flutter`) to report `<video>`, `fetch`, `XHR`,
  /// and current-page resource timing streams back to Flutter.
  static String buildWebViewSnifferJs() => r'''
(function() {
  if (window.__firaSurfSaveHooked) return;
  window.__firaSurfSaveHooked = true;
  function canonicalHref(href) {
    try {
      var u = new URL(href || location.href);
      u.hash = '';
      return u.toString();
    } catch (_) { return String(href || location.href || ''); }
  }
  var lastPageKey = canonicalHref(location.href);
  var perfStartIndex = 0;
  var sent = Object.create(null);
  function resetIfPageChanged() {
    var cur = canonicalHref(location.href);
    if (cur !== lastPageKey) {
      lastPageKey = cur;
      sent = Object.create(null);
      try {
        if (window.performance && performance.getEntriesByType) {
          perfStartIndex = performance.getEntriesByType('resource').length;
        }
      } catch (_) {}
    }
  }
  function report(url, meta) {
    try {
      resetIfPageChanged();
      if (!url || typeof url !== 'string') return;
      var u = url.trim();
      if (!/^https?:\/\//i.test(u)) return;
      if (!/\.(m3u8|mpd|mp4|webm|m4v|mov|mkv)(\?|#|$)/i.test(u) && !/mime=video/i.test(u)) return;
      var dur = (meta && typeof meta.duration === 'number' && isFinite(meta.duration) && meta.duration > 0) ? meta.duration : null;
      var w = (meta && typeof meta.width === 'number' && meta.width > 0) ? Math.round(meta.width) : null;
      var h = (meta && typeof meta.height === 'number' && meta.height > 0) ? Math.round(meta.height) : null;
      var prev = sent[u];
      if (prev && (dur === null || prev.hasDur) && ((w === null && h === null) || prev.hasDims)) return;
      sent[u] = { hasDur: (prev && prev.hasDur) || dur !== null, hasDims: (prev && prev.hasDims) || (w !== null || h !== null) };
      var msg = JSON.stringify({
        type: 'surfsave_media',
        url: u,
        title: document.title || '',
        pageUrl: location.href || '',
        isTopFrame: window === window.top,
        cookie: document.cookie || '',
        duration: dur,
        width: w,
        height: h
      });
      if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
        window.chrome.webview.postMessage(msg);
      } else if (window.FiraSurfSaveBridge && window.FiraSurfSaveBridge.postMessage) {
        window.FiraSurfSaveBridge.postMessage(msg);
      }
    } catch (_) {}
  }
  function reportVideoEl(v) {
    if (!v) return;
    var meta = { duration: v.duration, width: v.videoWidth, height: v.videoHeight };
    report(v.currentSrc || v.src || v.getAttribute('src') || v.getAttribute('data-src'), meta);
    v.querySelectorAll('source').forEach(function(s) {
      report(s.src || s.getAttribute('src') || s.getAttribute('data-src'), meta);
    });
  }
  function scanDom() {
    try {
      resetIfPageChanged();
      document.querySelectorAll('video').forEach(function(v) {
        if (!v.__firaSurfSaveBound) {
          v.__firaSurfSaveBound = true;
          v.addEventListener('loadedmetadata', function() { reportVideoEl(v); });
          v.addEventListener('durationchange', function() { reportVideoEl(v); });
        }
        reportVideoEl(v);
      });
      document.querySelectorAll('source').forEach(function(s) {
        if (!s.closest('video')) {
          report(s.src || s.getAttribute('src') || s.getAttribute('data-src'), null);
        }
      });
      if (window.performance && performance.getEntriesByType) {
        var entries = performance.getEntriesByType('resource');
        for (var i = perfStartIndex; i < entries.length; i++) {
          report(entries[i] && entries[i].name, null);
        }
      }
    } catch (_) {}
  }
  if (window.fetch) {
    var origFetch = window.fetch;
    window.fetch = function(input) {
      try { report(typeof input === 'string' ? input : (input && input.url), null); } catch (_) {}
      return origFetch.apply(this, arguments);
    };
  }
  if (window.XMLHttpRequest) {
    var origOpen = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function(method, url) {
      try { report(typeof url === 'string' ? url : String(url), null); } catch (_) {}
      return origOpen.apply(this, arguments);
    };
  }
  scanDom();
  setInterval(scanDom, 2500);
})();
''';

  static List<WebDetectedMedia> parseAndroidNativeSniffPayload(
    Object? rawPayload, {
    required String pageUrl,
    required String pageTitle,
    required String fallbackUserAgent,
    String? fallbackCookie,
    String? posterUrl,
    bool allowLan = false,
    int? detectedAtMs,
  }) => parseWebAndroidNativePayload(
    rawPayload,
    pageUrl: pageUrl,
    pageTitle: pageTitle,
    fallbackUserAgent: fallbackUserAgent,
    fallbackCookie: fallbackCookie,
    posterUrl: posterUrl,
    allowLan: allowLan,
    detectedAtMs: detectedAtMs,
  );

  /// Runs a full zero-rule sniff against [pageUrl] (direct check -> HTTP
  /// HTML/iframe/HLS extraction + Android native WebView JS sniffer fallback).
  static Future<WebSniffResult> sniffPage({
    required String pageUrl,
    String? userAgent,
    String? cookie,
    bool adBlocker = true,
    bool allowLan = false,
    Dio? dio,
    bool? useAndroidWebViewFallbackOverride,
    MethodChannel? androidSnifferChannelOverride,
    Future<WebProbeResult> Function(WebDetectedMedia candidate)?
    probeCandidateOverride,
  }) async {
    final normalized = normalizeWebCandidateUrl(pageUrl);
    if (normalized == null) {
      return WebSniffResult(
        pageUrl: pageUrl,
        pageTitle: pageUrl,
        candidates: const [],
        error: 'Invalid HTTP(S) URL',
      );
    }
    try {
      WebSsrfGuard.parseAndValidate(normalized, allowLan: allowLan);
    } catch (e) {
      return WebSniffResult(
        pageUrl: normalized,
        pageTitle: normalized,
        candidates: const [],
        error: e.toString(),
        failure: e is WebRequestFailure ? e : null,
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
      final directKind = classifyWebMediaUrl(normalized);
      if (directKind != null) {
        final list = <WebDetectedMedia>[
          WebDetectedMedia(
            url: normalized,
            title: Uri.parse(normalized).pathSegments.lastOrNull ?? 'Video',
            kind: directKind,
            pageUrl: normalized,
            qualityLabel: inferWebQualityFromUrl(normalized),
            referer: normalized,
            userAgent: ua,
            cookie: cookie,
            detectedAtMs: now,
          ),
        ];
        if (directKind == WebMediaKind.hls) {
          final expanded = await _tryExpandHlsMaster(
            client: client,
            master: list.first,
            headers: headers,
            allowLan: allowLan,
          );
          if (expanded.isNotEmpty) list.insertAll(0, expanded);
        }
        return WebSniffResult(
          pageUrl: normalized,
          pageTitle: list.first.title,
          candidates: list,
        );
      }

      final candidates = <WebDetectedMedia>[];
      final seenUrls = <String>{};
      var effectivePageUrl = normalized;
      var pageTitle = Uri.parse(normalized).host;
      String? posterUrl;
      var usedNativeWebView = false;
      WebRequestFailure? pageFailure;

      void mergeCandidate(WebDetectedMedia item) {
        if (seenUrls.add(item.url)) candidates.add(item);
      }

      try {
        final pageResp = await webRequestWithValidatedRedirects<String>(
          client: client,
          rawUrl: normalized,
          headers: headers,
          responseType: ResponseType.plain,
          allowLan: allowLan,
          acceptNon2xx: true,
        );
        final finalPageUrl = pageResp.finalUri.toString();
        effectivePageUrl = finalPageUrl;
        final statusCode = pageResp.response.statusCode ?? 0;
        final flatHeaders = <String, String>{};
        pageResp.response.headers.forEach((name, values) {
          if (values.isNotEmpty) flatHeaders[name] = values.join(', ');
        });
        final html = pageResp.response.data ?? '';
        if (WebCfDetector.isCloudflareChallenge(
          statusCode: statusCode,
          headers: flatHeaders,
          body: html,
        )) {
          pageFailure = WebRequestFailure(
            code: WebFailureCode.cloudflareChallenge,
            message:
                'Cloudflare human verification required (HTTP $statusCode) on ${pageResp.finalUri.host}',
            statusCode: statusCode,
            host: pageResp.finalUri.host,
            challengeUrl: finalPageUrl,
          );
        } else if (statusCode >= 400) {
          pageFailure = classifyWebHttpStatus(
            statusCode,
            host: pageResp.finalUri.host,
            headers: flatHeaders,
            body: html,
            url: finalPageUrl,
          );
        } else if (html.isNotEmpty) {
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
          if (candidates.isEmpty && parsed.iframes.isNotEmpty) {
            for (final iframeUrl in parsed.iframes.take(2)) {
              try {
                final iframeUri = WebSsrfGuard.parseAndValidate(
                  iframeUrl,
                  allowLan: allowLan,
                );
                final ir = await webRequestWithValidatedRedirects<String>(
                  client: client,
                  rawUrl: iframeUrl,
                  headers: WebSsrfGuard.sanitizeHeadersForRedirect(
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
                    WebDetectedMedia(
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
      } on WebRequestFailure catch (e) {
        if (e.code == WebFailureCode.ssrfBlocked) {
          return WebSniffResult(
            pageUrl: normalized,
            pageTitle: pageTitle,
            candidates: const [],
            error: e.toString(),
            failure: e,
          );
        }
        pageFailure = e;
      } catch (e) {
        pageFailure = classifyWebException(
          e,
          host: Uri.tryParse(normalized)?.host,
          url: normalized,
        );
      }

      final useAndroidFallback =
          useAndroidWebViewFallbackOverride ?? (!kIsWeb && Platform.isAndroid);
      if (useAndroidFallback) {
        if (candidates.isNotEmpty &&
            !candidates.any((c) => c.durationSeconds != null && !c.isShortAd)) {
          for (var i = 0; i < candidates.length && i < 3; i++) {
            final current = candidates[i];
            if (current.durationSeconds != null) continue;
            try {
              final probe = probeCandidateOverride != null
                  ? await probeCandidateOverride(current)
                  : await WebMediaProber.probeCandidate(
                      candidate: current,
                      allowLan: allowLan,
                      dio: client,
                    );
              candidates[i] = current.copyWith(
                contentLengthBytes:
                    probe.contentLengthBytes ?? current.contentLengthBytes,
                estimatedSizeBytes:
                    probe.estimatedSizeBytes ?? current.estimatedSizeBytes,
                durationSeconds:
                    probe.durationSeconds ?? current.durationSeconds,
                width: probe.width ?? current.width,
                height: probe.height ?? current.height,
                bandwidthBps: probe.bandwidthBps ?? current.bandwidthBps,
                probeCompleted: true,
              );
            } catch (_) {}
          }
        }

        final hasSurvivingCandidate = candidates.any((c) => !c.isShortAd);
        if (!hasSurvivingCandidate) {
          final snifferChannel =
              androidSnifferChannelOverride ?? _androidSnifferChannel;
          final args = <String, Object>{
            'url': normalized,
            'userAgent': ua,
            'referer': normalized,
            'adBlocker': adBlocker,
            'timeoutMs': 15000,
          };
          Object? rawNative;
          for (final method in const [
            'sniffCandidates',
            'sniffVideoUrl',
            'sniffUrl',
          ]) {
            try {
              rawNative = await snifferChannel.invokeMethod<Object?>(
                method,
                args,
              );
              break;
            } on MissingPluginException {
              continue;
            } catch (_) {
              break;
            }
          }
          final nativeCandidates = parseWebAndroidNativePayload(
            rawNative,
            pageUrl: effectivePageUrl,
            pageTitle: pageTitle,
            fallbackUserAgent: ua,
            fallbackCookie: cookie,
            posterUrl: posterUrl,
            allowLan: allowLan,
            detectedAtMs: now,
          );
          if (nativeCandidates.isNotEmpty) {
            usedNativeWebView = true;
            for (final item in nativeCandidates) {
              mergeCandidate(item);
            }
          }
        }
      }

      final firstHls = candidates
          .where((c) => c.kind == WebMediaKind.hls && !c.isShortAd)
          .firstOrNull;
      if (firstHls != null) {
        final variants = await _tryExpandHlsMaster(
          client: client,
          master: firstHls,
          headers: firstHls.buildPlaybackHeaders(),
          allowLan: allowLan,
        );
        for (final v in variants) {
          mergeCandidate(v);
        }
      }

      candidates.sort(compareWebCandidatesBySizeDesc);
      final effectiveFailure = candidates.isEmpty ? pageFailure : null;
      return WebSniffResult(
        pageUrl: effectivePageUrl,
        pageTitle: pageTitle,
        candidates: candidates,
        posterUrl: posterUrl,
        usedNativeWebView: usedNativeWebView,
        error: effectiveFailure?.message,
        failure: effectiveFailure,
      );
    } finally {
      if (dio == null) client.close();
    }
  }

  static Future<List<WebDetectedMedia>> _tryExpandHlsMaster({
    required Dio client,
    required WebDetectedMedia master,
    required Map<String, String> headers,
    required bool allowLan,
  }) async {
    try {
      final masterUri = WebSsrfGuard.parseAndValidate(
        master.url,
        allowLan: allowLan,
      );
      final resp = await webRequestWithValidatedRedirects<String>(
        client: client,
        rawUrl: master.url,
        headers: WebSsrfGuard.sanitizeHeadersForRedirect(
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
