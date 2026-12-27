// Page-scoped session state, origin-scoped cookie jar, size-descending
// comparator, `< 10s` ad filtering, and formatting helpers for SurfSave.

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show immutable;

import 'nsfw_http_client.dart';
import 'nsfw_surfsave_engine.dart';

/// Candidates with a confirmed duration strictly shorter than 10 seconds are
/// treated as short ads/previews and hidden from the SurfSave list.
const double kSurfSaveMinDurationSeconds = 10.0;

/// Maximum candidates retained per page navigation so long browsing sessions
/// never grow memory unbounded.
const int kSurfSaveMaxCandidatesPerPage = 100;

/// Maximum recent page generations kept in memory for optional "All pages" view.
const int kSurfSaveMaxGenerationsRetained = 8;

/// Canonical origin key (`scheme://host[:port]`) for strict cookie scoping.
String? surfSaveOriginKey(Uri? uri) =>
    (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.trim().isEmpty)
    ? null
    : uri.origin.toLowerCase();

/// Origin-scoped in-memory cookie & session jar preventing Site A cookies from
/// leaking to Site B or unrelated media origins in SurfSave and NSFW Online Hub.
class SurfSaveOriginCookieJar {
  final Map<String, String> _byOrigin = <String, String>{};
  final Map<String, String> _uaByOrigin = <String, String>{};

  static String? originKeyForUrl(String rawUrl) =>
      surfSaveOriginKey(Uri.tryParse(rawUrl.trim()));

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

  /// Merges `name=value` cookie pairs into the existing origin cookie string,
  /// overriding keys with the same name while preserving other pairs.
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
String normalizeSurfSavePageScopeUrl(String rawUrl) {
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

/// Extracts an inferred resolution height from [SurfSaveDetectedMedia] for
/// tie-breaking when two candidates have identical or unknown sizes.
int _effectiveResolutionScore(SurfSaveDetectedMedia m) {
  var h = m.height ?? 0;
  final w = m.width ?? 0;
  if (h <= 0) {
    final match = RegExp(r'^(\d{3,4})p$', caseSensitive: false)
        .firstMatch(m.qualityLabel.trim());
    if (match != null) {
      h = int.tryParse(match.group(1)!) ?? 0;
    }
  }
  return h * 10000 + w;
}

/// Comparator sorting candidates strictly by detected video size descending
/// (known size above unknown size), tie-breaking by resolution, bandwidth,
/// duration, recency, and media kind.
int compareSurfSaveCandidatesBySizeDesc(
  SurfSaveDetectedMedia a,
  SurfSaveDetectedMedia b,
) {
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

  final resCmp = _effectiveResolutionScore(b).compareTo(
    _effectiveResolutionScore(a),
  );
  if (resCmp != 0) return resCmp;

  final bwCmp = (b.bandwidthBps ?? 0).compareTo(a.bandwidthBps ?? 0);
  if (bwCmp != 0) return bwCmp;

  final durCmp = (b.durationSeconds ?? 0.0).compareTo(a.durationSeconds ?? 0.0);
  if (durCmp != 0) return durCmp;

  final timeCmp = b.detectedAtMs.compareTo(a.detectedAtMs);
  if (timeCmp != 0) return timeCmp;

  return b.rankScore.compareTo(a.rankScore);
}

/// Formats a byte count cleanly for SurfSave candidate rows (e.g. `128.4 MB`,
/// or `~84.2 MB` when estimated from HLS bitrate / sampled segments).
String formatSurfSaveBytes(int bytes, {bool estimated = false}) {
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
String formatSurfSaveDuration(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '';
  final total = seconds.round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// Result returned by `SurfSaveMediaProber.probeCandidate`.
@immutable
class SurfSaveProbeResult {
  const SurfSaveProbeResult({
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
class SurfSaveCandidateSession {
  int _pageGeneration = 0;
  String _activePageUrl = '';
  String _activePageScopeKey = '';
  bool _currentPageOnly = true;
  CancelToken _probeCancelToken = CancelToken();

  // Keyed by generation -> (candidateUrl -> media)
  final Map<int, Map<String, SurfSaveDetectedMedia>> _byGeneration = {};

  int get pageGeneration => _pageGeneration;
  String get activePageUrl => _activePageUrl;
  bool get currentPageOnly => _currentPageOnly;
  CancelToken get probeCancelToken => _probeCancelToken;

  void setCurrentPageOnly(bool value) {
    _currentPageOnly = value;
  }

  /// Returns true when [urlA] and [urlB] refer to the same top-level page
  /// (ignoring `#fragment`, host case, default port, and trailing `/`).
  static bool isSamePageUrl(String urlA, String urlB) {
    final a = normalizeSurfSavePageScopeUrl(urlA);
    final b = normalizeSurfSavePageScopeUrl(urlB);
    return a.isNotEmpty && a == b;
  }

  /// Checks whether a reported [pageUrl] matches the currently active page.
  bool matchesActivePage(String? pageUrl) {
    if (pageUrl == null || pageUrl.trim().isEmpty) return true;
    if (_activePageScopeKey.isEmpty) return true;
    return normalizeSurfSavePageScopeUrl(pageUrl) == _activePageScopeKey;
  }

  /// Starts a new page navigation scope when [pageUrl] differs from the active
  /// page (or when [forceReset] is true, e.g. explicit Open & Sniff / reload).
  ///
  /// Cancels any in-flight probes from superseded generations and returns the
  /// active generation number.
  int beginNavigation(String pageUrl, {bool forceReset = false}) {
    final clean = pageUrl.trim();
    final scopeKey = normalizeSurfSavePageScopeUrl(clean);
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
    _byGeneration[_pageGeneration] = <String, SurfSaveDetectedMedia>{};
    while (_byGeneration.length > kSurfSaveMaxGenerationsRetained) {
      final oldest = _byGeneration.keys.reduce((a, b) => a < b ? a : b);
      if (oldest == _pageGeneration) break;
      _byGeneration.remove(oldest);
    }
    return _pageGeneration;
  }

  /// Updates the active page URL when an in-flight sniff followed a top-level
  /// redirect on the same generation, without clearing its candidates.
  void acceptRedirectedPageUrl({
    required int generation,
    required String finalPageUrl,
  }) {
    if (generation != _pageGeneration) return;
    final clean = finalPageUrl.trim();
    if (clean.isEmpty) return;
    _activePageUrl = clean;
    _activePageScopeKey = normalizeSurfSavePageScopeUrl(clean);
  }

  /// Returns true if an async sniff response started at [generation] is still
  /// valid for the current page (either exact generation match, or WebView
  /// followed the exact same redirect target during that sniff).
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
  ///
  /// Returns the merged candidate if accepted (or `null` if rejected because
  /// [generation] is stale or [reportedPageUrl] belongs to a non-active page).
  SurfSaveDetectedMedia? upsertCandidate(
    SurfSaveDetectedMedia media, {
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
      () => <String, SurfSaveDetectedMedia>{},
    );
    final existing = bucket[media.url];
    final merged = existing == null
        ? media.copyWith(pageGeneration: targetGen)
        : _mergeMedia(existing, media, targetGen);
    bucket[media.url] = merged;
    if (bucket.length > kSurfSaveMaxCandidatesPerPage) {
      _pruneBucket(bucket);
    }
    return bucket[media.url];
  }

  static void _pruneBucket(Map<String, SurfSaveDetectedMedia> bucket) {
    final entries = bucket.values.toList(growable: false)
      ..sort((a, b) {
        if (a.isShortAd != b.isShortAd) return a.isShortAd ? 1 : -1;
        return compareSurfSaveCandidatesBySizeDesc(a, b);
      });
    bucket
      ..clear()
      ..addEntries(
        entries
            .take(kSurfSaveMaxCandidatesPerPage)
            .map((e) => MapEntry(e.url, e)),
      );
  }

  /// Applies async probe results strictly to the matching [generation].
  /// Returns true if state changed.
  bool applyProbeResult({
    required int generation,
    required String mediaUrl,
    required SurfSaveProbeResult probe,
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

  /// Clears either the current page's candidates or all session candidates.
  void clear({bool allPages = false}) {
    if (allPages || !_currentPageOnly) {
      _byGeneration.clear();
      if (_pageGeneration > 0) {
        _byGeneration[_pageGeneration] = <String, SurfSaveDetectedMedia>{};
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

  Iterable<SurfSaveDetectedMedia> _scopedRawCandidates() {
    if (_currentPageOnly) {
      return _byGeneration[_pageGeneration]?.values ?? const [];
    }
    final dedup = <String, SurfSaveDetectedMedia>{};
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

  /// Visible candidates for the active view:
  /// - Strictly scoped to current page when [currentPageOnly] is true.
  /// - Excludes confirmed short clips/ads (`0 < durationSeconds < 10.0`).
  /// - Sorted strictly by detected video size descending.
  List<SurfSaveDetectedMedia> get visibleCandidates {
    final list = _scopedRawCandidates()
        .where((c) => !c.isShortAd)
        .toList(growable: false);
    list.sort(compareSurfSaveCandidatesBySizeDesc);
    return list;
  }

  /// Number of candidates hidden because their detected duration is `< 10s`.
  int get hiddenShortAdCount =>
      _scopedRawCandidates().where((c) => c.isShortAd).length;

  /// Whether previous pages in this session have captured non-ad candidates.
  bool get hasOtherPageCandidates {
    for (final entry in _byGeneration.entries) {
      if (entry.key == _pageGeneration) continue;
      if (entry.value.values.any((c) => !c.isShortAd)) return true;
    }
    return false;
  }

  static SurfSaveDetectedMedia _mergeMedia(
    SurfSaveDetectedMedia existing,
    SurfSaveDetectedMedia incoming,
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
/// SSRF-validated, origin-safe [SurfSaveDetectedMedia] items.
List<SurfSaveDetectedMedia> parseSurfSaveAndroidNativePayload(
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
  final pageOrigin = surfSaveOriginKey(Uri.tryParse(pageUrl));
  final seen = <String>{};
  final out = <SurfSaveDetectedMedia>[];

  for (final entry in entries) {
    final rawUrl = (entry['url'] ?? entry['streamUrl'])?.toString().trim();
    if (rawUrl == null || rawUrl.isEmpty) continue;
    final normalized = SurfSaveMediaSniffer.normalizeCandidateUrl(rawUrl);
    if (normalized == null || !seen.add(normalized)) continue;
    try {
      NsfwSsrfGuard.parseAndValidate(normalized, allowLan: allowLan);
    } catch (_) {
      continue;
    }
    final mimeType = entry['mimeType']?.toString();
    final kind =
        SurfSaveMediaSniffer.classifyMediaUrl(normalized, mimeType: mimeType) ??
        SurfSaveMediaKind.hls;
    final candOrigin = surfSaveOriginKey(Uri.tryParse(normalized));
    final nativeCookie = entry['cookie']?.toString().trim();
    final effectiveCookie =
        (nativeCookie != null && nativeCookie.isNotEmpty)
        ? nativeCookie
        : ((fallbackCookie != null &&
                  pageOrigin != null &&
                  candOrigin == pageOrigin)
              ? fallbackCookie
              : null);

    final clRaw = entry['contentLength'];
    final contentLength = (clRaw is num && clRaw > 0) ? clRaw.toInt() : null;
    final durRaw = entry['durationSeconds'];
    final durationSeconds =
        (durRaw is num && durRaw.isFinite && durRaw > 0)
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
      SurfSaveDetectedMedia(
        url: normalized,
        title: (entryTitle != null && entryTitle.isNotEmpty)
            ? entryTitle
            : pageTitle,
        kind: kind,
        pageUrl: pageUrl,
        qualityLabel: (height != null && height > 0)
            ? '${height}p'
            : SurfSaveMediaSniffer.inferQualityFromUrl(normalized),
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

  out.sort(compareSurfSaveCandidatesBySizeDesc);
  return out;
}
