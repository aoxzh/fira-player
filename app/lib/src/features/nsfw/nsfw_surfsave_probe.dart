// Probing, page-scoped session state, size-descending sorting, and `< 10s`
// short-clip/ad filtering for SurfSave inside Fira Player's isolated NSFW Hub.
//
// All network probes route through `NsfwSsrfGuard` with hop-by-hop redirect
// validation, origin-scoped cookies, bounded concurrency, and short timeouts.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'nsfw_http_client.dart';
import 'nsfw_online_models.dart';
import 'nsfw_surfsave_engine.dart';

export 'nsfw_surfsave_session.dart';

/// Maximum concurrent metadata probe requests per page.
const int kSurfSaveProbeConcurrency = 3;

/// Short timeout for lightweight HEAD / Range / HLS playlist probes.
const Duration kSurfSaveProbeTimeout = Duration(seconds: 6);

/// Hard byte cap for MP4 head/tail Range reads so servers ignoring `Range`
/// cannot stream unbounded data into memory.
const int kSurfSaveMp4ProbeChunkBytes = 131072; // 128 KiB

/// Hard byte cap for HLS playlist probe reads.
const int kSurfSavePlaylistProbeMaxBytes = 512 * 1024; // 512 KiB

const _kProbeRedirectCodes = <int>{301, 302, 303, 307, 308};

/// Executes an HTTP request with hop-by-hop `NsfwSsrfGuard` redirect validation
/// and cross-origin credential scrubbing (`Cookie`, `Authorization`, etc.).
Future<({Response<T> response, Uri finalUri, Map<String, String> headers})>
surfSaveRequestWithValidatedRedirects<T>({
  required Dio client,
  required String rawUrl,
  required Map<String, String> headers,
  required ResponseType responseType,
  required bool allowLan,
  String method = 'GET',
  CancelToken? cancelToken,
  int maxRedirects = kNsfwMaxRedirects,
  bool requireOkOrPartial = false,
  bool acceptNon2xx = false,
}) async {
  var currentUri = NsfwSsrfGuard.parseAndValidate(rawUrl, allowLan: allowLan);
  var activeHeaders = Map<String, String>.from(headers);

  for (var hop = 0; hop <= maxRedirects; hop++) {
    NsfwSsrfGuard.validateUri(currentUri, allowLan: allowLan);
    final resp = await client.requestUri<T>(
      currentUri,
      cancelToken: cancelToken,
      options: Options(
        method: method,
        headers: activeHeaders,
        responseType: responseType,
        followRedirects: false,
        validateStatus: (_) => true,
      ),
    );
    final code = resp.statusCode ?? 0;
    if (_kProbeRedirectCodes.contains(code)) {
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
    if (!acceptNon2xx) {
      final ok = requireOkOrPartial
          ? (code == 200 || code == 206)
          : (code >= 200 && code < 300);
      if (!ok) {
        throw NsfwHttpClient.classifyHttpStatus(code, host: currentUri.host);
      }
    }
    return (response: resp, finalUri: currentUri, headers: activeHeaders);
  }
  throw NsfwSourceFailure(
    code: NsfwSourceFailureCode.network,
    message: 'Exhausted redirect hops.',
    host: currentUri.host,
  );
}

/// Lightweight SSRF-guarded metadata prober extracting video byte sizes and
/// durations for direct videos (HEAD / Range + MP4 `mvhd`) and HLS playlists
/// (`#EXTINF` total sum + `BANDWIDTH` or sampled segment size estimation).
class SurfSaveMediaProber {
  const SurfSaveMediaProber._();

  static final RegExp _contentRangeTotalRe = RegExp(
    r'bytes\s+\d+-\d+/(\d+)',
    caseSensitive: false,
  );
  static final RegExp _extInfRe = RegExp(
    r'^#EXTINF:\s*([0-9]+(?:\.[0-9]+)?)',
    caseSensitive: false,
  );
  static final RegExp _mediaSeqRe = RegExp(
    r'^#EXT-X-MEDIA-SEQUENCE:\s*(\d+)',
    caseSensitive: false,
  );
  static final RegExp _avgBandwidthRe = RegExp(
    r'AVERAGE-BANDWIDTH=(\d+)',
    caseSensitive: false,
  );
  static final RegExp _bandwidthRe = RegExp(
    r'(?:^|,)BANDWIDTH=(\d+)',
    caseSensitive: false,
  );

  /// Probes a batch of candidates with bounded concurrency (`maxConcurrency`),
  /// invoking [onCandidateProbed] as each finishes so UI can re-sort live.
  static Future<void> probeBatch({
    required List<SurfSaveDetectedMedia> candidates,
    required void Function(SurfSaveDetectedMedia candidate, SurfSaveProbeResult result)
    onCandidateProbed,
    bool allowLan = false,
    CancelToken? cancelToken,
    int maxConcurrency = kSurfSaveProbeConcurrency,
    Dio? dio,
    Future<SurfSaveProbeResult> Function(
      SurfSaveDetectedMedia candidate,
      CancelToken? cancelToken,
    )?
    probeOverride,
  }) async {
    if (candidates.isEmpty || (cancelToken?.isCancelled ?? false)) return;
    final client =
        (probeOverride != null)
        ? null
        : (dio ??
              Dio(
                BaseOptions(
                  connectTimeout: kSurfSaveProbeTimeout,
                  receiveTimeout: kSurfSaveProbeTimeout,
                  followRedirects: false,
                  validateStatus: (_) => true,
                ),
              ));
    final workerCount = math.min(
      math.max(1, maxConcurrency),
      candidates.length,
    );
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (cancelToken?.isCancelled ?? false) return;
        final idx = nextIndex++;
        if (idx >= candidates.length) return;
        final item = candidates[idx];
        final result = probeOverride != null
            ? await probeOverride(item, cancelToken)
            : await probeCandidate(
                candidate: item,
                allowLan: allowLan,
                cancelToken: cancelToken,
                dio: client,
              );
        if (cancelToken?.isCancelled ?? false) return;
        onCandidateProbed(item, result);
      }
    }

    try {
      await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    } finally {
      if (dio == null) client?.close();
    }
  }

  /// Probes a single candidate for size (`contentLengthBytes` /
  /// `estimatedSizeBytes`) and duration (`durationSeconds`).
  static Future<SurfSaveProbeResult> probeCandidate({
    required SurfSaveDetectedMedia candidate,
    bool allowLan = false,
    CancelToken? cancelToken,
    Dio? dio,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const SurfSaveProbeResult();
    final client =
        dio ??
        Dio(
          BaseOptions(
            connectTimeout: kSurfSaveProbeTimeout,
            receiveTimeout: kSurfSaveProbeTimeout,
            followRedirects: false,
            validateStatus: (_) => true,
          ),
        );
    try {
      if (candidate.kind == SurfSaveMediaKind.hls) {
        return await _probeHlsCandidate(
          client: client,
          candidate: candidate,
          allowLan: allowLan,
          cancelToken: cancelToken,
        );
      }
      if (candidate.kind == SurfSaveMediaKind.dash) {
        final size = await _probeDirectContentLength(
          client: client,
          url: candidate.url,
          headers: candidate.buildPlaybackHeaders(),
          allowLan: allowLan,
          cancelToken: cancelToken,
        );
        return SurfSaveProbeResult(contentLengthBytes: size);
      }
      return await _probeDirectVideoCandidate(
        client: client,
        candidate: candidate,
        allowLan: allowLan,
        cancelToken: cancelToken,
      );
    } catch (_) {
      return const SurfSaveProbeResult();
    } finally {
      if (dio == null) client.close();
    }
  }

  static Future<SurfSaveProbeResult> _probeDirectVideoCandidate({
    required Dio client,
    required SurfSaveDetectedMedia candidate,
    required bool allowLan,
    CancelToken? cancelToken,
  }) async {
    final baseHeaders = candidate.buildPlaybackHeaders();
    int? sizeBytes = candidate.contentLengthBytes;
    double? durationSeconds = candidate.durationSeconds;

    final shouldParseMp4 =
        durationSeconds == null &&
        (candidate.kind == SurfSaveMediaKind.mp4 ||
            RegExp(r'\.(mp4|m4v|mov)(\?|#|$)', caseSensitive: false)
                .hasMatch(candidate.url));

    // 1. Lightweight HEAD to obtain Content-Length when not already known.
    if (sizeBytes == null || sizeBytes <= 0) {
      sizeBytes = await _probeHeadContentLength(
        client: client,
        url: candidate.url,
        headers: baseHeaders,
        allowLan: allowLan,
        cancelToken: cancelToken,
      );
    }

    // 2. If MP4 duration is needed, read small head Range (also supplies total
    //    length via Content-Range if HEAD was unsupported or omitted size).
    if (shouldParseMp4) {
      final headEndByte = (sizeBytes != null && sizeBytes > 0)
          ? math.min(kSurfSaveMp4ProbeChunkBytes - 1, sizeBytes - 1)
          : kSurfSaveMp4ProbeChunkBytes - 1;
      final head = await _fetchBoundedRange(
        client: client,
        url: candidate.url,
        headers: baseHeaders,
        startByte: 0,
        endByte: headEndByte,
        allowLan: allowLan,
        cancelToken: cancelToken,
      );
      if (head != null) {
        if ((sizeBytes == null || sizeBytes <= 0) &&
            head.totalLengthBytes != null &&
            head.totalLengthBytes! > 0) {
          sizeBytes = head.totalLengthBytes;
        }
        durationSeconds = parseMp4DurationSeconds(head.bytes);

        // If `moov` wasn't at the start, jump directly to its computed offset or
        // read the tail chunk (common for non-fast-start MP4 files).
        if (durationSeconds == null &&
            sizeBytes != null &&
            sizeBytes > head.bytes.length &&
            !(cancelToken?.isCancelled ?? false)) {
          final moovOffset = findMp4MoovOffset(head.bytes, sizeBytes);
          if (moovOffset != null &&
              moovOffset >= head.bytes.length &&
              moovOffset < sizeBytes) {
            final moovEnd = math.min(
              moovOffset + kSurfSaveMp4ProbeChunkBytes - 1,
              sizeBytes - 1,
            );
            final moovChunk = await _fetchBoundedRange(
              client: client,
              url: candidate.url,
              headers: baseHeaders,
              startByte: moovOffset,
              endByte: moovEnd,
              allowLan: allowLan,
              cancelToken: cancelToken,
            );
            if (moovChunk != null) {
              durationSeconds = parseMp4DurationSeconds(moovChunk.bytes);
            }
          }

          if (durationSeconds == null && !(cancelToken?.isCancelled ?? false)) {
            final tailStart = math.max(
              0,
              sizeBytes - kSurfSaveMp4ProbeChunkBytes,
            );
            if (tailStart > 0 && tailStart != moovOffset) {
              final tailChunk = await _fetchBoundedRange(
                client: client,
                url: candidate.url,
                headers: baseHeaders,
                startByte: tailStart,
                endByte: sizeBytes - 1,
                allowLan: allowLan,
                cancelToken: cancelToken,
              );
              if (tailChunk != null) {
                durationSeconds = parseMp4DurationSeconds(tailChunk.bytes);
              }
            }
          }
        }
      }
    } else if (sizeBytes == null || sizeBytes <= 0) {
      // Fallback `Range: bytes=0-0` for non-MP4 direct URLs when HEAD didn't
      // provide Content-Length.
      final probe = await _fetchBoundedRange(
        client: client,
        url: candidate.url,
        headers: baseHeaders,
        startByte: 0,
        endByte: 0,
        allowLan: allowLan,
        cancelToken: cancelToken,
      );
      if (probe?.totalLengthBytes != null && probe!.totalLengthBytes! > 0) {
        sizeBytes = probe.totalLengthBytes;
      }
    }

    return SurfSaveProbeResult(
      contentLengthBytes: sizeBytes,
      durationSeconds: durationSeconds,
    );
  }

  static Future<int?> _probeDirectContentLength({
    required Dio client,
    required String url,
    required Map<String, String> headers,
    required bool allowLan,
    CancelToken? cancelToken,
  }) async {
    final headSize = await _probeHeadContentLength(
      client: client,
      url: url,
      headers: headers,
      allowLan: allowLan,
      cancelToken: cancelToken,
    );
    if (headSize != null && headSize > 0) return headSize;
    final range = await _fetchBoundedRange(
      client: client,
      url: url,
      headers: headers,
      startByte: 0,
      endByte: 0,
      allowLan: allowLan,
      cancelToken: cancelToken,
    );
    return (range?.totalLengthBytes != null && range!.totalLengthBytes! > 0)
        ? range.totalLengthBytes
        : null;
  }

  static Future<int?> _probeHeadContentLength({
    required Dio client,
    required String url,
    required Map<String, String> headers,
    required bool allowLan,
    CancelToken? cancelToken,
  }) async {
    try {
      final res = await surfSaveRequestWithValidatedRedirects<dynamic>(
        client: client,
        rawUrl: url,
        headers: headers,
        method: 'HEAD',
        responseType: ResponseType.plain,
        allowLan: allowLan,
        cancelToken: cancelToken,
        acceptNon2xx: true,
      );
      final code = res.response.statusCode ?? 0;
      if (code < 200 || code >= 300) return null;
      final ct = (res.response.headers.value(Headers.contentTypeHeader) ?? '')
          .toLowerCase();
      if (ct.contains('text/html')) return null;
      final cl = int.tryParse(
        res.response.headers.value(Headers.contentLengthHeader)?.trim() ?? '',
      );
      return (cl != null && cl > 0) ? cl : null;
    } catch (_) {
      return null;
    }
  }

  static Future<({Uint8List bytes, int? totalLengthBytes})?> _fetchBoundedRange({
    required Dio client,
    required String url,
    required Map<String, String> headers,
    required int startByte,
    required int endByte,
    required bool allowLan,
    CancelToken? cancelToken,
  }) async {
    try {
      final reqHeaders = <String, String>{
        ...headers,
        'Range': 'bytes=$startByte-$endByte',
      };
      final res = await surfSaveRequestWithValidatedRedirects<ResponseBody>(
        client: client,
        rawUrl: url,
        headers: reqHeaders,
        method: 'GET',
        responseType: ResponseType.stream,
        allowLan: allowLan,
        cancelToken: cancelToken,
        acceptNon2xx: true,
      );
      final code = res.response.statusCode ?? 0;
      final body = res.response.data;
      if (code != 200 && code != 206) {
        try {
          await body?.stream.listen((_) {}).cancel();
        } catch (_) {}
        return null;
      }
      final ct = (res.response.headers.value(Headers.contentTypeHeader) ?? '')
          .toLowerCase();
      if (ct.contains('text/html')) {
        try {
          await body?.stream.listen((_) {}).cancel();
        } catch (_) {}
        return null;
      }

      int? totalBytes;
      final contentRange = res.response.headers.value('content-range');
      if (contentRange != null) {
        final m = _contentRangeTotalRe.firstMatch(contentRange);
        if (m != null) totalBytes = int.tryParse(m.group(1)!);
      }
      if (totalBytes == null && code == 200) {
        final cl = int.tryParse(
          res.response.headers.value(Headers.contentLengthHeader)?.trim() ?? '',
        );
        if (cl != null && cl > 0) totalBytes = cl;
      }

      final maxToRead = math.min(
        kSurfSaveMp4ProbeChunkBytes,
        math.max(1, endByte - startByte + 1),
      );
      final builder = BytesBuilder(copy: false);
      if (body != null) {
        final completer = Completer<void>();
        late final StreamSubscription<Uint8List> sub;
        sub = body.stream.listen(
          (chunk) {
            final remaining = maxToRead - builder.length;
            if (remaining <= 0) {
              unawaited(sub.cancel());
              if (!completer.isCompleted) completer.complete();
              return;
            }
            if (chunk.length <= remaining) {
              builder.add(chunk);
            } else {
              builder.add(chunk.sublist(0, remaining));
              unawaited(sub.cancel());
              if (!completer.isCompleted) completer.complete();
            }
          },
          onDone: () {
            if (!completer.isCompleted) completer.complete();
          },
          onError: (_) {
            if (!completer.isCompleted) completer.complete();
          },
          cancelOnError: true,
        );
        await completer.future;
      }
      return (bytes: builder.takeBytes(), totalLengthBytes: totalBytes);
    } catch (_) {
      return null;
    }
  }

  /// Parses an HLS media playlist's `#EXTINF` total duration and live status.
  static ({
    double? durationSeconds,
    bool isLiveWindow,
    String? initMapUrl,
    List<String> mediaSegmentUrls,
  }) parseHlsMediaPlaylistInfo(String m3u8Content, String playlistUrl) {
    final baseUri = Uri.tryParse(playlistUrl);
    final lines = m3u8Content.split(RegExp(r'\r?\n'));
    var totalDuration = 0.0;
    var extInfCount = 0;
    var hasEndList = false;
    var isVodType = false;
    var mediaSequence = 0;
    String? initMapUrl;
    final segments = <String>[];

    final mapUriRe = RegExp(
      r'''(?:^|,)\s*URI\s*=\s*(?:"([^"]+)"|'([^']+)'|([^,\s]+))''',
      caseSensitive: false,
    );

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final upper = line.toUpperCase();
      if (upper == '#EXT-X-ENDLIST') {
        hasEndList = true;
        continue;
      }
      if (upper.startsWith('#EXT-X-PLAYLIST-TYPE:') &&
          upper.contains('VOD')) {
        isVodType = true;
        continue;
      }
      final seqMatch = _mediaSeqRe.firstMatch(line);
      if (seqMatch != null) {
        mediaSequence = int.tryParse(seqMatch.group(1)!) ?? 0;
        continue;
      }
      final infMatch = _extInfRe.firstMatch(line);
      if (infMatch != null) {
        final d = double.tryParse(infMatch.group(1)!);
        if (d != null && d > 0) {
          totalDuration += d;
          extInfCount++;
        }
        continue;
      }
      if (upper.startsWith('#EXT-X-MAP:')) {
        final m = mapUriRe.firstMatch(line.substring('#EXT-X-MAP:'.length));
        final raw = m?.group(1) ?? m?.group(2) ?? m?.group(3);
        if (raw != null) {
          initMapUrl ??= SurfSaveMediaSniffer.normalizeCandidateUrl(
            raw,
            baseUri: baseUri,
          );
        }
        continue;
      }
      if (line.startsWith('#')) continue;
      final resolved = SurfSaveMediaSniffer.normalizeCandidateUrl(
        line,
        baseUri: baseUri,
      );
      if (resolved != null) segments.add(resolved);
    }

    final isLiveWindow = !hasEndList && !isVodType && mediaSequence > 0;
    final duration = (extInfCount > 0 && totalDuration > 0 && !isLiveWindow)
        ? totalDuration
        : null;
    return (
      durationSeconds: duration,
      isLiveWindow: isLiveWindow,
      initMapUrl: initMapUrl,
      mediaSegmentUrls: segments,
    );
  }

  static Future<SurfSaveProbeResult> _probeHlsCandidate({
    required Dio client,
    required SurfSaveDetectedMedia candidate,
    required bool allowLan,
    CancelToken? cancelToken,
  }) async {
    final baseHeaders = candidate.buildPlaybackHeaders();
    final res = await surfSaveRequestWithValidatedRedirects<String>(
      client: client,
      rawUrl: candidate.url,
      headers: baseHeaders,
      responseType: ResponseType.plain,
      allowLan: allowLan,
      cancelToken: cancelToken,
    );
    var currentUri = res.finalUri;
    var currentHeaders = res.headers;
    var body = res.response.data ?? '';
    if (body.length > kSurfSavePlaylistProbeMaxBytes) {
      body = body.substring(0, kSurfSavePlaylistProbeMaxBytes);
    }

    var bandwidthBps = candidate.bandwidthBps;
    int? width = candidate.width;
    int? height = candidate.height;

    // If this is a master playlist, follow the best variant to read `#EXTINF`.
    if (body.contains('#EXT-X-STREAM-INF')) {
      final best = _pickBestMasterVariant(body, currentUri);
      if (best == null) return const SurfSaveProbeResult();
      bandwidthBps = bandwidthBps ?? best.bandwidthBps;
      width = width ?? best.width;
      height = height ?? best.height;

      final variantUri = NsfwSsrfGuard.parseAndValidate(
        best.url,
        allowLan: allowLan,
      );
      final variantRes = await surfSaveRequestWithValidatedRedirects<String>(
        client: client,
        rawUrl: best.url,
        headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
          fromUri: currentUri,
          toUri: variantUri,
          headers: currentHeaders,
        ),
        responseType: ResponseType.plain,
        allowLan: allowLan,
        cancelToken: cancelToken,
      );
      currentUri = variantRes.finalUri;
      currentHeaders = variantRes.headers;
      body = variantRes.response.data ?? '';
      if (body.length > kSurfSavePlaylistProbeMaxBytes) {
        body = body.substring(0, kSurfSavePlaylistProbeMaxBytes);
      }
    }

    final info = parseHlsMediaPlaylistInfo(body, currentUri.toString());
    final duration = info.durationSeconds ?? candidate.durationSeconds;
    int? estimatedSizeBytes;

    if (bandwidthBps != null &&
        bandwidthBps > 0 &&
        duration != null &&
        duration > 0) {
      estimatedSizeBytes = ((bandwidthBps * duration) / 8.0).round();
    } else if (info.mediaSegmentUrls.isNotEmpty &&
        !(cancelToken?.isCancelled ?? false)) {
      estimatedSizeBytes = await _estimateHlsSizeBySamplingSegments(
        client: client,
        playlistUri: currentUri,
        playlistHeaders: currentHeaders,
        initMapUrl: info.initMapUrl,
        mediaSegmentUrls: info.mediaSegmentUrls,
        allowLan: allowLan,
        cancelToken: cancelToken,
      );
    }

    return SurfSaveProbeResult(
      estimatedSizeBytes: estimatedSizeBytes,
      durationSeconds: duration,
      width: width,
      height: height,
      bandwidthBps: bandwidthBps,
    );
  }

  static ({String url, int? bandwidthBps, int? width, int? height})?
  _pickBestMasterVariant(String m3u8Content, Uri baseUri) {
    final lines = m3u8Content.split(RegExp(r'\r?\n'));
    ({String url, int? bandwidthBps, int? width, int? height})? best;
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
      final resolved = SurfSaveMediaSniffer.normalizeCandidateUrl(
        nextUri,
        baseUri: baseUri,
      );
      if (resolved == null) continue;
      final avgMatch = _avgBandwidthRe.firstMatch(attrs);
      final bwMatch = _bandwidthRe.firstMatch(attrs);
      final bw = int.tryParse(avgMatch?.group(1) ?? bwMatch?.group(1) ?? '');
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
      final cand = (url: resolved, bandwidthBps: bw, width: w, height: h);
      if (best == null ||
          (cand.bandwidthBps ?? 0) > (best.bandwidthBps ?? 0) ||
          ((cand.bandwidthBps ?? 0) == (best.bandwidthBps ?? 0) &&
              (cand.height ?? 0) > (best.height ?? 0))) {
        best = cand;
      }
    }
    return best;
  }

  static Future<int?> _estimateHlsSizeBySamplingSegments({
    required Dio client,
    required Uri playlistUri,
    required Map<String, String> playlistHeaders,
    required String? initMapUrl,
    required List<String> mediaSegmentUrls,
    required bool allowLan,
    CancelToken? cancelToken,
  }) async {
    final count = mediaSegmentUrls.length;
    final sampleIndices = <int>{0};
    if (count > 2) sampleIndices.add(count ~/ 2);
    if (count > 1) sampleIndices.add(count - 1);

    var sampledSum = 0;
    var sampledCount = 0;

    for (final idx in sampleIndices) {
      if (cancelToken?.isCancelled ?? false) return null;
      final segUrl = mediaSegmentUrls[idx];
      try {
        final segUri = NsfwSsrfGuard.parseAndValidate(
          segUrl,
          allowLan: allowLan,
        );
        final segSize = await _probeDirectContentLength(
          client: client,
          url: segUrl,
          headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
            fromUri: playlistUri,
            toUri: segUri,
            headers: playlistHeaders,
          ),
          allowLan: allowLan,
          cancelToken: cancelToken,
        );
        if (segSize != null && segSize > 0) {
          sampledSum += segSize;
          sampledCount++;
        }
      } catch (_) {}
    }

    if (sampledCount == 0) return null;

    var initBytes = 0;
    if (initMapUrl != null && !(cancelToken?.isCancelled ?? false)) {
      try {
        final initUri = NsfwSsrfGuard.parseAndValidate(
          initMapUrl,
          allowLan: allowLan,
        );
        initBytes =
            await _probeDirectContentLength(
              client: client,
              url: initMapUrl,
              headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
                fromUri: playlistUri,
                toUri: initUri,
                headers: playlistHeaders,
              ),
              allowLan: allowLan,
              cancelToken: cancelToken,
            ) ??
            0;
      } catch (_) {}
    }

    if (sampledCount == count) {
      return sampledSum + initBytes;
    }
    return ((sampledSum / sampledCount) * count).round() + initBytes;
  }

  /// Walks top-level ISO-BMFF boxes in [headBytes] to locate the byte offset
  /// of a trailing `moov` box when `mdat` precedes `moov`.
  static int? findMp4MoovOffset(Uint8List headBytes, int totalFileSize) {
    if (headBytes.length < 8) return null;
    final bd = ByteData.sublistView(headBytes);
    var offset = 0;
    while (offset + 8 <= headBytes.length) {
      final rawSize = bd.getUint32(offset, Endian.big);
      final type = String.fromCharCodes(headBytes.sublist(offset + 4, offset + 8));
      int boxSize;
      if (rawSize == 1) {
        if (offset + 16 > headBytes.length) return null;
        boxSize = bd.getUint64(offset + 8, Endian.big);
        if (boxSize < 16) return null;
      } else if (rawSize == 0) {
        return null;
      } else {
        if (rawSize < 8) return null;
        boxSize = rawSize;
      }
      if (type == 'moov') return offset;
      final next = offset + boxSize;
      if (next <= offset || next >= totalFileSize) return null;
      if (next >= headBytes.length) {
        // Common layout: `ftyp` + `mdat` -> `moov` starts right after `mdat`.
        return type == 'mdat' ? next : null;
      }
      offset = next;
    }
    return null;
  }

  /// Extracts duration in seconds from an MP4 `moov` -> `mvhd` box inside
  /// [bytes] (supports both version 0 32-bit and version 1 64-bit `mvhd`, and
  /// handles both box-aligned head chunks and unaligned tail chunks).
  static double? parseMp4DurationSeconds(Uint8List bytes) {
    if (bytes.length < 32) return null;

    // 1. Box-aligned walk from offset 0 (fast-start MP4 or exact `moov` chunk).
    final fromAligned = _walkBoxesForMvhd(bytes, 0, bytes.length);
    if (fromAligned != null) return fromAligned;

    // 2. Signature scan for `moov` inside an unaligned tail Range chunk.
    for (var i = 4; i <= bytes.length - 4; i++) {
      if (bytes[i] == 0x6D && // 'm'
          bytes[i + 1] == 0x6F && // 'o'
          bytes[i + 2] == 0x6F && // 'o'
          bytes[i + 3] == 0x76) { // 'v'
        final boxStart = i - 4;
        final bd = ByteData.sublistView(bytes);
        final rawSize = bd.getUint32(boxStart, Endian.big);
        var headerSize = 8;
        int end;
        if (rawSize == 1) {
          if (boxStart + 16 > bytes.length) continue;
          headerSize = 16;
          final large = bd.getUint64(boxStart + 8, Endian.big);
          if (large < 32) continue;
          end = math.min(bytes.length, boxStart + large);
        } else if (rawSize == 0) {
          end = bytes.length;
        } else {
          if (rawSize < 32) continue;
          end = math.min(bytes.length, boxStart + rawSize);
        }
        final dur = _walkBoxesForMvhd(bytes, boxStart + headerSize, end);
        if (dur != null) return dur;
      }
    }
    return null;
  }

  static double? _walkBoxesForMvhd(Uint8List bytes, int start, int end) {
    final bd = ByteData.sublistView(bytes);
    var offset = start;
    while (offset + 8 <= end) {
      final rawSize = bd.getUint32(offset, Endian.big);
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      var headerSize = 8;
      int boxEnd;
      if (rawSize == 1) {
        if (offset + 16 > end) return null;
        headerSize = 16;
        final large = bd.getUint64(offset + 8, Endian.big);
        if (large < 16) return null;
        boxEnd = math.min(end, offset + large);
      } else if (rawSize == 0) {
        boxEnd = end;
      } else {
        if (rawSize < 8) return null;
        boxEnd = math.min(end, offset + rawSize);
      }

      if (type == 'mvhd') {
        return _parseMvhdPayload(bytes, offset + headerSize, boxEnd);
      }
      if (type == 'moov') {
        final inner = _walkBoxesForMvhd(bytes, offset + headerSize, boxEnd);
        if (inner != null) return inner;
      }
      if (boxEnd <= offset) return null;
      offset = boxEnd;
    }
    return null;
  }

  static double? _parseMvhdPayload(Uint8List bytes, int payloadStart, int end) {
    if (payloadStart + 20 > end) return null;
    final bd = ByteData.sublistView(bytes);
    final version = bytes[payloadStart];
    if (version == 0) {
      final timescale = bd.getUint32(payloadStart + 12, Endian.big);
      final duration = bd.getUint32(payloadStart + 16, Endian.big);
      if (timescale == 0 || duration == 0 || duration == 0xFFFFFFFF) {
        return null;
      }
      return duration / timescale;
    }
    if (version == 1) {
      if (payloadStart + 32 > end) return null;
      final timescale = bd.getUint32(payloadStart + 20, Endian.big);
      final hi = bd.getUint32(payloadStart + 24, Endian.big);
      final lo = bd.getUint32(payloadStart + 28, Endian.big);
      if (timescale == 0) return null;
      if (hi == 0xFFFFFFFF && lo == 0xFFFFFFFF) return null;
      final duration = hi * 4294967296.0 + lo;
      if (duration <= 0) return null;
      return duration / timescale;
    }
    return null;
  }
}
