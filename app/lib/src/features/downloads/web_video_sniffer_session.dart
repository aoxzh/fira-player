// Shared models, page-scoped candidate session, origin-scoped cookie jar,
// URL classification/normalization, size-descending sorting, `< 10s` short-ad
// filtering, and Android native sniffer payload parsing.
//
// Reused by BOTH general Offline Downloads Web Sniffer and isolated NSFW SurfSave.

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show immutable;

import 'web_ssrf_guard.dart';

/// Candidates with a confirmed duration strictly shorter than 10 seconds are
/// treated as short ads/previews and hidden from the detected candidate list.
const double kWebSnifferMinDurationSeconds = 10.0;

/// Maximum candidates retained per page navigation so long browsing sessions
/// never grow memory unbounded.
const int kWebSnifferMaxCandidatesPerPage = 100;

/// Maximum recent page generations kept in memory for optional "All pages" view.
const int kWebSnifferMaxGenerationsRetained = 8;

final RegExp _kWebNoiseExtRe = RegExp(
  r'\.(css|js|mjs|png|jpe?g|gif|webp|avif|svg|ico|woff2?|ttf|otf|json|vtt|srt|ass)(\?|#|$)',
  caseSensitive: false,
);

/// Detected media stream format classification.
enum WebMediaKind {
  hls('HLS', 'm3u8'),
  dash('DASH', 'mpd'),
  mp4('MP4', 'mp4'),
  webm('WebM', 'webm'),
  other('Video', 'mp4');

  const WebMediaKind(this.badge, this.defaultExt);
  final String badge;
  final String defaultExt;
}

/// Normalizes JS-escaped URLs (`\/`, `\u002F`, `&amp;`) and validates HTTP(S).
String? normalizeWebCandidateUrl(String raw, {Uri? baseUri}) {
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
  if ((parsed.scheme != 'http' && parsed.scheme != 'https') ||
      parsed.host.trim().isEmpty) {
    return null;
  }
  return parsed.toString();
}

/// Classifies a URL (with optional HTTP `Content-Type` / MIME hint) as a
/// sniffable media stream, or returns `null` if non-media/noise.
WebMediaKind? classifyWebMediaUrl(String rawUrl, {String? mimeType}) {
  final clean = normalizeWebCandidateUrl(rawUrl);
  if (clean == null) return null;
  final lower = clean.toLowerCase();
  if (_kWebNoiseExtRe.hasMatch(lower) ||
      RegExp(r'\.ts(\?|#|$)').hasMatch(lower)) {
    return null;
  }
  if (lower.contains('.m3u8') || lower.contains('format=m3u8')) {
    return WebMediaKind.hls;
  }
  if (lower.contains('.mpd') || lower.contains('format=dash')) {
    return WebMediaKind.dash;
  }
  if (lower.contains('.mp4') ||
      lower.contains('.m4v') ||
      lower.contains('.mov') ||
      lower.contains('mime=video%2fmp4') ||
      lower.contains('mime=video/mp4')) {
    return WebMediaKind.mp4;
  }
  if (lower.contains('.webm')) return WebMediaKind.webm;
  if (lower.contains('.mkv')) return WebMediaKind.other;
  final mime = mimeType?.trim().toLowerCase() ?? '';
  if (mime.isNotEmpty) {
    if (mime.contains('mpegurl') || mime.contains('m3u8')) {
      return WebMediaKind.hls;
    }
    if (mime.contains('dash+xml')) return WebMediaKind.dash;
    if (mime.contains('video/mp4') || mime.contains('video/quicktime')) {
      return WebMediaKind.mp4;
    }
    if (mime.contains('video/webm')) return WebMediaKind.webm;
    if (mime.startsWith('video/')) return WebMediaKind.other;
  }
  return null;
}

/// Infers a clean quality badge (e.g. `2160p`, `1080p`, `720p`) from a media URL.
String inferWebQualityFromUrl(String url) {
  final m = RegExp(
    r'(?:^|[^\d])(2160|1440|1080|720|540|480|360)p?(?:[^\d]|$)',
    caseSensitive: false,
  ).firstMatch(url);
  if (m != null) return '${m.group(1)}p';
  final lower = url.toLowerCase();
  if (lower.contains('source') || lower.contains('original')) return 'Source';
  if (lower.contains('master') || lower.contains('index.m3u8')) return 'Auto';
  return 'Auto';
}

/// Canonical origin key (`scheme://host[:port]`) for strict cookie scoping.
String? webOriginKey(Uri? uri) =>
    (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.trim().isEmpty)
    ? null
    : uri.origin.toLowerCase();

/// A single video stream candidate sniffed from a user-opened webpage.
@immutable
class WebDetectedMedia {
  const WebDetectedMedia({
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
  final WebMediaKind kind;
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
      durationSeconds! < kWebSnifferMinDurationSeconds;

  WebDetectedMedia copyWith({
    String? url,
    String? title,
    WebMediaKind? kind,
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
  }) => WebDetectedMedia(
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
      final refOrigin = webOriginKey(Uri.tryParse(ref));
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

  /// Sorting tie-breaker priority: higher resolution > higher bandwidth > MP4/HLS > other.
  int get rankScore {
    final res = (height ?? 0) * 10000 + (width ?? 0);
    final bw = (bandwidthBps ?? 0) ~/ 1000;
    final kindBonus = switch (kind) {
      WebMediaKind.mp4 => 400,
      WebMediaKind.hls => 350,
      WebMediaKind.webm => 300,
      WebMediaKind.dash => 200,
      WebMediaKind.other => 100,
    };
    return res + bw + kindBonus;
  }
}

/// Result returned by `WebVideoSniffer.sniffPage`.
@immutable
class WebSniffResult {
  const WebSniffResult({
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
  final List<WebDetectedMedia> candidates;
  final String? posterUrl;
  final bool usedNativeWebView;
  final String? error;
  final WebRequestFailure? failure;

  bool get requiresHumanVerification =>
      failure?.code == WebFailureCode.cloudflareChallenge;
}

/// Origin-scoped in-memory cookie & User-Agent jar preventing cross-site leaks.
class WebOriginCookieJar {
  final Map<String, String> _byOrigin = <String, String>{};
  final Map<String, String> _uaByOrigin = <String, String>{};

  static String? originKeyForUrl(String rawUrl) =>
      webOriginKey(Uri.tryParse(rawUrl.trim()));

  String? cookieForUrl(String rawUrl) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return null;
    final value = _byOrigin[origin];
    return (value != null && value.isNotEmpty) ? value : null;
  }

  void setCookieForUrl(String rawUrl, String cookie) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return;
    final trimmed = cookie.trim();
    if (trimmed.isEmpty) {
      _byOrigin.remove(origin);
    } else {
      _byOrigin[origin] = trimmed;
    }
  }

  /// Merges `name=value` cookie pairs into the existing origin cookie string.
  void mergeCookieForUrl(String rawUrl, String incomingCookie) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return;
    final trimmed = incomingCookie.trim();
    if (trimmed.isEmpty) return;
    final existing = _byOrigin[origin];
    if (existing == null || existing.isEmpty) {
      _byOrigin[origin] = trimmed;
      return;
    }
    final merged = <String, String>{};
    for (final raw in [existing, trimmed]) {
      for (final part in raw.split(';')) {
        final pair = part.trim();
        if (pair.isEmpty) continue;
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final key = pair.substring(0, eq).trim();
        final val = pair.substring(eq + 1).trim();
        if (key.isNotEmpty) merged[key] = val;
      }
    }
    if (merged.isNotEmpty) {
      _byOrigin[origin] = merged.entries
          .map((e) => '${e.key}=${e.value}')
          .join('; ');
    }
  }

  String? userAgentForUrl(String rawUrl) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return null;
    final value = _uaByOrigin[origin];
    return (value != null && value.isNotEmpty) ? value : null;
  }

  void setUserAgentForUrl(String rawUrl, String? userAgent) {
    final origin = originKeyForUrl(rawUrl);
    if (origin == null) return;
    final trimmed = userAgent?.trim() ?? '';
    if (trimmed.isEmpty) {
      _uaByOrigin.remove(origin);
    } else {
      _uaByOrigin[origin] = trimmed;
    }
  }

  void clear() {
    _byOrigin.clear();
    _uaByOrigin.clear();
  }
}

/// Normalizes a webpage URL into a stable page-scope key (strips `#fragment`,
/// lowercases scheme & host, strips default ports and redundant trailing `/`).
String normalizeWebPageScopeUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || uri.host.trim().isEmpty) {
    return trimmed.toLowerCase();
  }
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final hasDefaultPort =
      !uri.hasPort ||
      (scheme == 'http' && uri.port == 80) ||
      (scheme == 'https' && uri.port == 443);
  var path = uri.path;
  if (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  } else if (path.isEmpty) {
    path = '/';
  }
  final query = uri.hasQuery ? '?${uri.query}' : '';
  final authority = hasDefaultPort ? host : '$host:${uri.port}';
  return '$scheme://$authority$path$query';
}

int _effectiveResolutionScore(WebDetectedMedia m) {
  var h = m.height ?? 0;
  final w = m.width ?? 0;
  if (h <= 0) {
    final match = RegExp(
      r'^(\d{3,4})p$',
      caseSensitive: false,
    ).firstMatch(m.qualityLabel.trim());
    if (match != null) {
      h = int.tryParse(match.group(1)!) ?? 0;
    }
  }
  return h * 10000 + w;
}

/// Comparator sorting candidates strictly by detected video size descending
/// (known size above unknown size), tie-breaking by resolution, bandwidth,
/// duration, recency, and media kind.
int compareWebCandidatesBySizeDesc(WebDetectedMedia a, WebDetectedMedia b) {
  final aSize = a.effectiveSizeBytes;
  final bSize = b.effectiveSizeBytes;
  if (aSize != null && bSize != null) {
    final cmp = bSize.compareTo(aSize);
    if (cmp != 0) return cmp;
  } else if (aSize != null) {
    return -1;
  } else if (bSize != null) {
    return 1;
  }

  final resCmp = _effectiveResolutionScore(
    b,
  ).compareTo(_effectiveResolutionScore(a));
  if (resCmp != 0) return resCmp;

  final bwCmp = (b.bandwidthBps ?? 0).compareTo(a.bandwidthBps ?? 0);
  if (bwCmp != 0) return bwCmp;

  final durCmp = (b.durationSeconds ?? 0.0).compareTo(a.durationSeconds ?? 0.0);
  if (durCmp != 0) return durCmp;

  final timeCmp = b.detectedAtMs.compareTo(a.detectedAtMs);
  if (timeCmp != 0) return timeCmp;

  return b.rankScore.compareTo(a.rankScore);
}

/// Formats a byte count cleanly for sniffer rows (e.g. `128.4 MB` or `~84.2 MB`).
String formatWebMediaBytes(int bytes, {bool estimated = false}) {
  if (bytes <= 0) return '';
  final prefix = estimated ? '~' : '';
  const kb = 1024.0;
  const mb = 1024.0 * 1024.0;
  const gb = 1024.0 * 1024.0 * 1024.0;
  if (bytes >= gb) {
    return '$prefix${(bytes / gb).toStringAsFixed(2)} GB';
  }
  if (bytes >= mb) {
    return '$prefix${(bytes / mb).toStringAsFixed(1)} MB';
  }
  if (bytes >= kb) {
    return '$prefix${(bytes / kb).toStringAsFixed(0)} KB';
  }
  return '$prefix$bytes B';
}

/// Formats a duration in seconds as `MM:SS` or `H:MM:SS`.
String formatWebMediaDuration(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '';
  final total = seconds.round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// Result returned by `WebMediaProber.probeCandidate`.
@immutable
class WebProbeResult {
  const WebProbeResult({
    this.contentLengthBytes,
    this.estimatedSizeBytes,
    this.durationSeconds,
    this.width,
    this.height,
    this.bandwidthBps,
  });

  final int? contentLengthBytes;
  final int? estimatedSizeBytes;
  final double? durationSeconds;
  final int? width;
  final int? height;
  final int? bandwidthBps;
}

/// Manages current-page-only candidate scoping, page navigation generations,
/// stale async filtering, `< 10s` ad hiding, and size-descending sorting.
class WebCandidateSession {
  int _pageGeneration = 0;
  String _activePageUrl = '';
  String _activePageScopeKey = '';
  bool _currentPageOnly = true;
  CancelToken _probeCancelToken = CancelToken();

  final Map<int, Map<String, WebDetectedMedia>> _byGeneration = {};

  int get pageGeneration => _pageGeneration;
  String get activePageUrl => _activePageUrl;
  bool get currentPageOnly => _currentPageOnly;
  CancelToken get probeCancelToken => _probeCancelToken;

  void setCurrentPageOnly(bool value) {
    _currentPageOnly = value;
  }

  /// Returns true when [urlA] and [urlB] refer to the same top-level page.
  static bool isSamePageUrl(String urlA, String urlB) {
    final a = normalizeWebPageScopeUrl(urlA);
    final b = normalizeWebPageScopeUrl(urlB);
    return a.isNotEmpty && a == b;
  }

  /// Checks whether a reported [pageUrl] matches the currently active page.
  bool matchesActivePage(String? pageUrl) {
    if (pageUrl == null || pageUrl.trim().isEmpty) return true;
    if (_activePageScopeKey.isEmpty) return true;
    return normalizeWebPageScopeUrl(pageUrl) == _activePageScopeKey;
  }

  /// Starts a new page navigation scope when [pageUrl] differs from the active
  /// page (or when [forceReset] is true). Cancels superseded in-flight probes.
  int beginNavigation(String pageUrl, {bool forceReset = false}) {
    final clean = pageUrl.trim();
    final scopeKey = normalizeWebPageScopeUrl(clean);
    if (!forceReset &&
        scopeKey.isNotEmpty &&
        scopeKey == _activePageScopeKey &&
        _pageGeneration > 0) {
      _activePageUrl = clean;
      return _pageGeneration;
    }
    if (!_probeCancelToken.isCancelled) {
      _probeCancelToken.cancel('page_navigated');
    }
    _probeCancelToken = CancelToken();
    _pageGeneration += 1;
    _activePageUrl = clean;
    _activePageScopeKey = scopeKey;
    _byGeneration[_pageGeneration] = <String, WebDetectedMedia>{};
    while (_byGeneration.length > kWebSnifferMaxGenerationsRetained) {
      final oldest = _byGeneration.keys.reduce((a, b) => a < b ? a : b);
      if (oldest == _pageGeneration) break;
      _byGeneration.remove(oldest);
    }
    return _pageGeneration;
  }

  void acceptRedirectedPageUrl({
    required int generation,
    required String finalPageUrl,
  }) {
    if (generation != _pageGeneration) return;
    final clean = finalPageUrl.trim();
    if (clean.isEmpty) return;
    _activePageUrl = clean;
    _activePageScopeKey = normalizeWebPageScopeUrl(clean);
  }

  bool canAcceptSniffResult({
    required int generation,
    required String resultPageUrl,
  }) {
    if (generation == _pageGeneration) return true;
    if (generation + 1 == _pageGeneration &&
        resultPageUrl.trim().isNotEmpty &&
        matchesActivePage(resultPageUrl)) {
      return true;
    }
    return false;
  }

  /// Adds or merges [media] into [generation].
  WebDetectedMedia? upsertCandidate(
    WebDetectedMedia media, {
    required int generation,
    String? reportedPageUrl,
    bool allowRedirectMatch = false,
  }) {
    final targetGen =
        (allowRedirectMatch &&
            canAcceptSniffResult(
              generation: generation,
              resultPageUrl: reportedPageUrl ?? media.pageUrl,
            ))
        ? _pageGeneration
        : generation;
    if (targetGen != _pageGeneration || _pageGeneration <= 0) return null;
    if (reportedPageUrl != null &&
        reportedPageUrl.trim().isNotEmpty &&
        !matchesActivePage(reportedPageUrl)) {
      return null;
    }

    final bucket = _byGeneration.putIfAbsent(
      targetGen,
      () => <String, WebDetectedMedia>{},
    );
    final existing = bucket[media.url];
    final merged = existing == null
        ? media.copyWith(pageGeneration: targetGen)
        : _mergeMedia(existing, media, targetGen);
    bucket[media.url] = merged;
    if (bucket.length > kWebSnifferMaxCandidatesPerPage) {
      _pruneBucket(bucket);
    }
    return bucket[media.url];
  }

  static void _pruneBucket(Map<String, WebDetectedMedia> bucket) {
    final entries = bucket.values.toList(growable: false)
      ..sort((a, b) {
        if (a.isShortAd != b.isShortAd) return a.isShortAd ? 1 : -1;
        return compareWebCandidatesBySizeDesc(a, b);
      });
    bucket
      ..clear()
      ..addEntries(
        entries
            .take(kWebSnifferMaxCandidatesPerPage)
            .map((e) => MapEntry(e.url, e)),
      );
  }

  bool applyProbeResult({
    required int generation,
    required String mediaUrl,
    required WebProbeResult probe,
  }) {
    if (generation != _pageGeneration) return false;
    final bucket = _byGeneration[generation];
    if (bucket == null) return false;
    final existing = bucket[mediaUrl];
    if (existing == null) return false;

    final updated = existing.copyWith(
      contentLengthBytes: probe.contentLengthBytes ?? existing.contentLengthBytes,
      estimatedSizeBytes: probe.estimatedSizeBytes ?? existing.estimatedSizeBytes,
      durationSeconds: probe.durationSeconds ?? existing.durationSeconds,
      width: probe.width ?? existing.width,
      height: probe.height ?? existing.height,
      bandwidthBps: probe.bandwidthBps ?? existing.bandwidthBps,
      probeCompleted: true,
    );
    bucket[mediaUrl] = updated;
    return true;
  }

  void clear({bool allPages = false}) {
    if (allPages || !_currentPageOnly) {
      _byGeneration.clear();
      if (_pageGeneration > 0) {
        _byGeneration[_pageGeneration] = <String, WebDetectedMedia>{};
      }
    } else {
      _byGeneration[_pageGeneration]?.clear();
    }
  }

  void dispose() {
    if (!_probeCancelToken.isCancelled) {
      _probeCancelToken.cancel('disposed');
    }
  }

  Iterable<WebDetectedMedia> _scopedRawCandidates() {
    if (_currentPageOnly) {
      return _byGeneration[_pageGeneration]?.values ?? const [];
    }
    final dedup = <String, WebDetectedMedia>{};
    final gens = _byGeneration.keys.toList()..sort();
    for (final g in gens) {
      final bucket = _byGeneration[g];
      if (bucket == null) continue;
      for (final item in bucket.values) {
        dedup[item.url] = item;
      }
    }
    return dedup.values;
  }

  List<WebDetectedMedia> get visibleCandidates {
    final list = _scopedRawCandidates()
        .where((c) => !c.isShortAd)
        .toList(growable: false);
    list.sort(compareWebCandidatesBySizeDesc);
    return list;
  }

  int get hiddenShortAdCount =>
      _scopedRawCandidates().where((c) => c.isShortAd).length;

  bool get hasOtherPageCandidates {
    for (final entry in _byGeneration.entries) {
      if (entry.key == _pageGeneration) continue;
      if (entry.value.values.any((c) => !c.isShortAd)) return true;
    }
    return false;
  }

  static WebDetectedMedia _mergeMedia(
    WebDetectedMedia existing,
    WebDetectedMedia incoming,
    int generation,
  ) {
    final bestTitle = existing.title.trim().isNotEmpty
        ? existing.title
        : incoming.title;
    final bestQuality =
        existing.qualityLabel != 'Auto' && existing.qualityLabel.isNotEmpty
        ? existing.qualityLabel
        : incoming.qualityLabel;
    return existing.copyWith(
      title: bestTitle,
      qualityLabel: bestQuality,
      width: existing.width ?? incoming.width,
      height: existing.height ?? incoming.height,
      bandwidthBps: existing.bandwidthBps ?? incoming.bandwidthBps,
      cookie: existing.cookie ?? incoming.cookie,
      posterUrl: existing.posterUrl ?? incoming.posterUrl,
      contentLengthBytes:
          existing.contentLengthBytes ?? incoming.contentLengthBytes,
      estimatedSizeBytes:
          existing.estimatedSizeBytes ?? incoming.estimatedSizeBytes,
      durationSeconds: existing.durationSeconds ?? incoming.durationSeconds,
      probeCompleted: existing.probeCompleted || incoming.probeCompleted,
      pageGeneration: generation,
    );
  }
}

/// Parses multi-candidate (`List<Map>`) or legacy single-candidate (`Map`)
/// payloads returned by Android's `WebViewSniffer` MethodChannel into
/// SSRF-validated, origin-safe [WebDetectedMedia] items.
List<WebDetectedMedia> parseWebAndroidNativePayload(
  Object? rawPayload, {
  required String pageUrl,
  required String pageTitle,
  required String fallbackUserAgent,
  String? fallbackCookie,
  String? posterUrl,
  bool allowLan = false,
  int? detectedAtMs,
}) {
  final entries = <Map<Object?, Object?>>[];
  if (rawPayload is List) {
    for (final item in rawPayload) {
      if (item is Map) entries.add(item);
    }
  } else if (rawPayload is Map) {
    final nested = rawPayload['candidates'];
    if (nested is List) {
      for (final item in nested) {
        if (item is Map) entries.add(item);
      }
    } else {
      entries.add(rawPayload);
    }
  }
  if (entries.isEmpty) return const [];

  final now = detectedAtMs ?? DateTime.now().millisecondsSinceEpoch;
  final pageOrigin = webOriginKey(Uri.tryParse(pageUrl));
  final seen = <String>{};
  final out = <WebDetectedMedia>[];

  for (final entry in entries) {
    final rawUrl = (entry['url'] ?? entry['streamUrl'])?.toString().trim();
    if (rawUrl == null || rawUrl.isEmpty) continue;
    final normalized = normalizeWebCandidateUrl(rawUrl);
    if (normalized == null || !seen.add(normalized)) continue;
    try {
      WebSsrfGuard.parseAndValidate(normalized, allowLan: allowLan);
    } catch (_) {
      continue;
    }
    final mimeType = entry['mimeType']?.toString();
    final kind =
        classifyWebMediaUrl(normalized, mimeType: mimeType) ?? WebMediaKind.hls;
    final candOrigin = webOriginKey(Uri.tryParse(normalized));
    final nativeCookie = entry['cookie']?.toString().trim();
    final effectiveCookie = (nativeCookie != null && nativeCookie.isNotEmpty)
        ? nativeCookie
        : ((fallbackCookie != null &&
                  pageOrigin != null &&
                  candOrigin == pageOrigin)
              ? fallbackCookie
              : null);

    final clRaw = entry['contentLength'];
    final contentLength = (clRaw is num && clRaw > 0) ? clRaw.toInt() : null;
    final durRaw = entry['durationSeconds'];
    final durationSeconds = (durRaw is num && durRaw.isFinite && durRaw > 0)
        ? durRaw.toDouble()
        : null;
    final wRaw = entry['width'];
    final hRaw = entry['height'];
    final width = (wRaw is num && wRaw > 0) ? wRaw.round() : null;
    final height = (hRaw is num && hRaw > 0) ? hRaw.round() : null;
    final entryTitle = entry['title']?.toString().trim();
    final referer = entry['referer']?.toString().trim();
    final entryUa = entry['userAgent']?.toString().trim();

    out.add(
      WebDetectedMedia(
        url: normalized,
        title: (entryTitle != null && entryTitle.isNotEmpty)
            ? entryTitle
            : pageTitle,
        kind: kind,
        pageUrl: pageUrl,
        qualityLabel: (height != null && height > 0)
            ? '${height}p'
            : inferWebQualityFromUrl(normalized),
        width: width,
        height: height,
        referer: (referer != null && referer.isNotEmpty) ? referer : pageUrl,
        userAgent: (entryUa != null && entryUa.isNotEmpty)
            ? entryUa
            : fallbackUserAgent,
        cookie: effectiveCookie,
        posterUrl: posterUrl,
        contentLengthBytes: contentLength,
        durationSeconds: durationSeconds,
        probeCompleted: contentLength != null && durationSeconds != null,
        detectedAtMs: now,
      ),
    );
  }

  out.sort(compareWebCandidatesBySizeDesc);
  return out;
}
