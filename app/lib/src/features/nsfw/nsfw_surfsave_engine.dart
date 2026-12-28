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
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;

import 'nsfw_http_client.dart';
import 'nsfw_online_models.dart';
import 'nsfw_source_diagnostics.dart';
import 'nsfw_surfsave_probe.dart';

export 'nsfw_surfsave_hls.dart';
export 'nsfw_surfsave_probe.dart' hide SurfSaveOriginCookieJar;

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
    this.estimatedSizeBytes,
    this.durationSeconds,
    this.probeCompleted = false,
    this.pageGeneration = 0,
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
  final int? estimatedSizeBytes;
  final double? durationSeconds;
  final bool probeCompleted;
  final int pageGeneration;
  final int detectedAtMs;

  /// Best available video byte size: exact `Content-Length`, explicit
  /// `estimatedSizeBytes`, or `bandwidthBps * durationSeconds / 8`.
  int? get effectiveSizeBytes {
    if (contentLengthBytes != null && contentLengthBytes! > 0) {
      return contentLengthBytes;
    }
    if (estimatedSizeBytes != null && estimatedSizeBytes! > 0) {
      return estimatedSizeBytes;
    }
    if (bandwidthBps != null &&
        bandwidthBps! > 0 &&
        durationSeconds != null &&
        durationSeconds! > 0) {
      final est = ((bandwidthBps! * durationSeconds!) / 8.0).round();
      return est > 0 ? est : null;
    }
    return null;
  }

  /// Whether [effectiveSizeBytes] is an estimate rather than exact `Content-Length`.
  bool get isSizeEstimated =>
      (contentLengthBytes == null || contentLengthBytes! <= 0) &&
      effectiveSizeBytes != null;

  /// True when duration has been confirmed strictly under 10 seconds (typical ad).
  bool get isShortAd =>
      durationSeconds != null &&
      durationSeconds! > 0 &&
      durationSeconds! < kSurfSaveMinDurationSeconds;

  SurfSaveDetectedMedia copyWith({
    String? url,
    String? title,
    SurfSaveMediaKind? kind,
    String? pageUrl,
    String? qualityLabel,
    int? width,
    int? height,
    int? bandwidthBps,
    String? referer,
    String? userAgent,
    String? cookie,
    String? posterUrl,
    int? contentLengthBytes,
    int? estimatedSizeBytes,
    double? durationSeconds,
    bool? probeCompleted,
    int? pageGeneration,
    int? detectedAtMs,
  }) => SurfSaveDetectedMedia(
    url: url ?? this.url,
    title: title ?? this.title,
    kind: kind ?? this.kind,
    pageUrl: pageUrl ?? this.pageUrl,
    qualityLabel: qualityLabel ?? this.qualityLabel,
    width: width ?? this.width,
    height: height ?? this.height,
    bandwidthBps: bandwidthBps ?? this.bandwidthBps,
    referer: referer ?? this.referer,
    userAgent: userAgent ?? this.userAgent,
    cookie: cookie ?? this.cookie,
    posterUrl: posterUrl ?? this.posterUrl,
    contentLengthBytes: contentLengthBytes ?? this.contentLengthBytes,
    estimatedSizeBytes: estimatedSizeBytes ?? this.estimatedSizeBytes,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    probeCompleted: probeCompleted ?? this.probeCompleted,
    pageGeneration: pageGeneration ?? this.pageGeneration,
    detectedAtMs: detectedAtMs ?? this.detectedAtMs,
  );

  Map<String, String> buildPlaybackHeaders() {
    final headers = <String, String>{};
    final ref = (referer?.trim().isNotEmpty ?? false)
        ? referer!.trim()
        : pageUrl.trim();
    if (ref.isNotEmpty) {
      headers['Referer'] = ref;
      final refOrigin = surfSaveOriginKey(Uri.tryParse(ref));
      if (refOrigin != null) headers['Origin'] = refOrigin;
    }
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
    this.failure,
  });

  final String pageUrl;
  final String pageTitle;
  final List<SurfSaveDetectedMedia> candidates;
  final String? posterUrl;
  final bool usedNativeWebView;
  final String? error;
  final NsfwSourceFailure? failure;

  bool get requiresHumanVerification =>
      failure?.code == NsfwSourceFailureCode.cloudflareChallenge;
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
  static final RegExp _titleTagRe = RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false, dotAll: true);
  static final RegExp _iframeSrcRe = RegExp(r'''<iframe\b[^>]*\bsrc\s*=\s*["']([^"']+)["']''', caseSensitive: false);
  static final RegExp _jsonContentUrlRe = RegExp(
    r'''"(?:contentUrl|videoUrl|streamUrl|hlsUrl|file|url|src)"\s*:\s*"(https?:\\?/\\?/[^"]+)"''',
    caseSensitive: false,
  );

  /// Classifies a URL (with optional HTTP `Content-Type` / MIME type hint) as
  /// a sniffable media stream, or returns `null` if non-media/noise.
  static SurfSaveMediaKind? classifyMediaUrl(
    String rawUrl, {
    String? mimeType,
  }) {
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
    if (lower.contains('.mkv')) return SurfSaveMediaKind.other;
    final mime = mimeType?.trim().toLowerCase() ?? '';
    if (mime.isNotEmpty) {
      if (mime.contains('mpegurl') || mime.contains('m3u8')) {
        return SurfSaveMediaKind.hls;
      }
      if (mime.contains('dash+xml')) return SurfSaveMediaKind.dash;
      if (mime.contains('video/mp4') || mime.contains('video/quicktime')) {
        return SurfSaveMediaKind.mp4;
      }
      if (mime.contains('video/webm')) return SurfSaveMediaKind.webm;
      if (mime.startsWith('video/')) return SurfSaveMediaKind.other;
    }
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
    final pageOrigin = surfSaveOriginKey(baseUri);

    void addCandidate(String? rawUrl) {
      if (rawUrl == null || rawUrl.isEmpty) return;
      final normalized = normalizeCandidateUrl(rawUrl, baseUri: baseUri);
      if (normalized == null || !seen.add(normalized)) return;
      final kind = classifyMediaUrl(normalized);
      if (kind == null) return;
      final candOrigin = surfSaveOriginKey(Uri.tryParse(normalized));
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

    out.sort(compareSurfSaveCandidatesBySizeDesc);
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
    final masterOrigin = surfSaveOriginKey(baseUri);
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
      final variantOrigin = surfSaveOriginKey(Uri.tryParse(resolved));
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

    variants.sort(compareSurfSaveCandidatesBySizeDesc);
    return variants;
  }

  /// JavaScript snippet injected into embedded live WebViews (Windows WebView2)
  /// to automatically report `<video>`, `fetch`, `XHR`, and current-page
  /// resource timing streams (plus DOM `<video>.duration` and dimensions)
  /// back to Flutter via `window.chrome.webview.postMessage(...)`.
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

  /// Parses multi-candidate (`List<Map>`) or legacy single-candidate (`Map`)
  /// payloads returned by Android's `WebViewSniffer` MethodChannel.
  static List<SurfSaveDetectedMedia> parseAndroidNativeSniffPayload(
    Object? rawPayload, {
    required String pageUrl,
    required String pageTitle,
    required String fallbackUserAgent,
    String? fallbackCookie,
    String? posterUrl,
    bool allowLan = false,
    int? detectedAtMs,
  }) => parseSurfSaveAndroidNativePayload(
    rawPayload,
    pageUrl: pageUrl,
    pageTitle: pageTitle,
    fallbackUserAgent: fallbackUserAgent,
    fallbackCookie: fallbackCookie,
    posterUrl: posterUrl,
    allowLan: allowLan,
    detectedAtMs: detectedAtMs,
  );

  /// Runs a full zero-rule sniff against [pageUrl] (direct check -> HTTP HTML/iframe/HLS
  /// extraction + native Android WebView JS sniffer when on Android).
  static Future<SurfSaveSniffResult> sniffPage({
    required String pageUrl,
    String? userAgent,
    String? cookie,
    bool adBlocker = true,
    bool allowLan = false,
    Dio? dio,
    bool? useAndroidWebViewFallbackOverride,
    MethodChannel? androidSnifferChannelOverride,
    Future<SurfSaveProbeResult> Function(SurfSaveDetectedMedia candidate)?
    probeCandidateOverride,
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
      var effectivePageUrl = normalized;
      var pageTitle = Uri.parse(normalized).host;
      String? posterUrl;
      var usedNativeWebView = false;
      NsfwSourceFailure? pageFailure;

      void mergeCandidate(SurfSaveDetectedMedia item) {
        if (seenUrls.add(item.url)) candidates.add(item);
      }

      // 2. Fast pure-Dart HTTP HTML + 1-hop iframe extraction with SSRF-guarded redirects.
      try {
        final pageResp = await surfSaveRequestWithValidatedRedirects<String>(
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
        if (NsfwCfDetector.isCloudflareChallenge(
          statusCode: statusCode,
          headers: flatHeaders,
          body: html,
        )) {
          pageFailure = NsfwSourceFailure(
            code: NsfwSourceFailureCode.cloudflareChallenge,
            message:
                'Cloudflare human verification required (HTTP $statusCode) on ${pageResp.finalUri.host}',
            statusCode: statusCode,
            host: pageResp.finalUri.host,
            challengeUrl: finalPageUrl,
          );
        } else if (statusCode >= 400) {
          pageFailure = NsfwHttpClient.classifyHttpStatus(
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
          // Probe up to 2 embedded iframes when no top-level stream found.
          if (candidates.isEmpty && parsed.iframes.isNotEmpty) {
            for (final iframeUrl in parsed.iframes.take(2)) {
              try {
                final iframeUri = NsfwSsrfGuard.parseAndValidate(
                  iframeUrl,
                  allowLan: allowLan,
                );
                final ir = await surfSaveRequestWithValidatedRedirects<String>(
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
            failure: e,
          );
        }
        pageFailure = e;
      } catch (e) {
        pageFailure = NsfwHttpClient.classifyException(
          e,
          host: Uri.tryParse(normalized)?.host,
          url: normalized,
        );
      }

      // 3. On Android, verify HTTP candidates aren't exclusively `< 10s` ads; if
      //    0 surviving non-ad candidates remain, invoke native Chromium
      //    WebViewSniffer (`sniffCandidates`, falling back to `sniffVideoUrl` /
      //    `sniffUrl`) to capture multi-candidate JS streams + origin cookies.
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
                  : await SurfSaveMediaProber.probeCandidate(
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
          final nativeCandidates = parseAndroidNativeSniffPayload(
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

      // 4. Expand first surviving HLS master playlist into selectable quality variants.
      final firstHls = candidates
          .where((c) => c.kind == SurfSaveMediaKind.hls && !c.isShortAd)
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

      candidates.sort(compareSurfSaveCandidatesBySizeDesc);
      final effectiveFailure = candidates.isEmpty ? pageFailure : null;
      return SurfSaveSniffResult(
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
      final resp = await surfSaveRequestWithValidatedRedirects<String>(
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
