// Shared multi-segment HLS (`.m3u8`) concurrent downloader & Range-resumable
// direct video streaming transport (`defaultWebDownloadTransport`).
//
// Features:
// - Standard HLS `METHOD=AES-128` decryption (explicit IV & sequence IV,
//   inline `data:` keys & SSRF-validated HTTP(S) key URIs with caching)
// - Strict rejection of true DRM (`SAMPLE-AES`, Widevine, FairPlay)
// - `#EXT-X-MAP` fMP4 init segment prepending & `#EXT-X-BYTERANGE` Range reads
// - Disguised fake image-header stripping before MPEG-TS `0x47`
// - Bounded concurrent worker pool (6 workers) + per-segment retry + in-order flush
// - Smart HTTP 403 `Origin`/`Referer` fallback & hop-by-hop SSRF validation

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show VoidCallback;

import 'web_hls_crypto.dart';
import 'web_ssrf_guard.dart';
import 'web_video_prober.dart';
import 'web_video_sniffer_engine.dart';
import 'web_video_sniffer_session.dart';

export 'web_hls_crypto.dart'
    show
        WebHlsKeySpec,
        WebHlsParsedPlaylist,
        WebHlsSegment,
        buildHlsAes128Iv,
        decryptAes128Cbc,
        encryptAes128Cbc,
        hasUnsupportedHlsEncryption,
        parseHlsMediaPlaylist,
        stripDisguisedTsHeader;

/// Default concurrent segment download worker count for HLS streams.
const int kWebHlsConcurrency = 6;

/// Default retry attempts per playlist / key / segment on transient failures.
const int kWebHlsMaxRetries = 3;

/// Handle passed to [WebDownloadTransport] allowing pause/cancel interruption.
class WebDownloadCancelHandle {
  final CancelToken dioToken = CancelToken();
  bool _cancelled = false;
  bool _paused = false;
  final List<VoidCallback> _listeners = [];

  bool get isCancelled => _cancelled;
  bool get isPaused => _paused;
  bool get isStopped => _cancelled || _paused;

  void addListener(VoidCallback cb) => _listeners.add(cb);

  void pause() {
    if (_paused || _cancelled) return;
    _paused = true;
    if (!dioToken.isCancelled) dioToken.cancel('paused');
    for (final cb in List<VoidCallback>.from(_listeners)) {
      cb();
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!dioToken.isCancelled) dioToken.cancel('cancelled');
    for (final cb in List<VoidCallback>.from(_listeners)) {
      cb();
    }
  }
}

/// Streaming download transport callback (mockable for deterministic tests).
typedef WebDownloadTransport = Future<void> Function({
  required Uri uri,
  required File partFile,
  required Map<String, String> headers,
  required bool allowLan,
  required WebDownloadCancelHandle cancelHandle,
  required void Function(int receivedBytes, int totalBytes) onProgress,
});

/// Multi-segment HLS (`.m3u8`) downloader saving segments sequentially into a
/// single local `.ts` media file via atomic `.part` rename.
class WebHlsDownloader {
  const WebHlsDownloader._();

  static bool hasUnsupportedEncryption(String m3u8Content) =>
      hasUnsupportedHlsEncryption(m3u8Content);

  static List<String> parseSegmentUrls(String m3u8Content, String playlistUrl) =>
      parseHlsMediaPlaylist(m3u8Content, playlistUrl)
          .segments
          .map((s) => s.url)
          .toList(growable: false);

  static Map<String, String> stripHeadersCaseInsensitive(
    Map<String, String> headers,
    Set<String> lowerNames,
  ) {
    final out = <String, String>{};
    for (final e in headers.entries) {
      if (!lowerNames.contains(e.key.trim().toLowerCase())) {
        out[e.key] = e.value;
      }
    }
    return out;
  }

  static bool _hasHeaderCaseInsensitive(
    Map<String, String> headers,
    String lowerName,
  ) => headers.keys.any((k) => k.trim().toLowerCase() == lowerName);

  /// Executes an SSRF-validated GET with automatic HTTP 403 header fallback.
  static Future<({Response<T> response, Uri finalUri, Map<String, String> headers})>
  requestWithHeaderFallback<T>({
    required Dio client,
    required String rawUrl,
    required Map<String, String> headers,
    required ResponseType responseType,
    required bool allowLan,
    CancelToken? cancelToken,
    bool requireOkOrPartial = true,
  }) async {
    final candidates = <Map<String, String>>[headers];
    final refEntry = headers.entries
        .where((e) => e.key.trim().toLowerCase() == 'referer')
        .firstOrNull;
    final refOrigin = refEntry != null
        ? webOriginKey(Uri.tryParse(refEntry.value.trim()))
        : null;
    if (refOrigin != null) {
      final originSlash = '$refOrigin/';
      if (refEntry!.value.trim() != originSlash) {
        candidates.add(<String, String>{
          ...headers,
          'Referer': originSlash,
          'Origin': refOrigin,
        });
      }
    }
    if (_hasHeaderCaseInsensitive(headers, 'origin')) {
      candidates.add(
        stripHeadersCaseInsensitive(headers, const {
          'origin',
          'sec-fetch-dest',
          'sec-fetch-mode',
          'sec-fetch-site',
        }),
      );
    }
    if (_hasHeaderCaseInsensitive(headers, 'referer')) {
      candidates.add(
        stripHeadersCaseInsensitive(headers, const {
          'origin',
          'referer',
          'sec-fetch-dest',
          'sec-fetch-mode',
          'sec-fetch-site',
        }),
      );
    }

    WebRequestFailure? last403;
    for (var i = 0; i < candidates.length; i++) {
      try {
        return await webRequestWithValidatedRedirects<T>(
          client: client,
          rawUrl: rawUrl,
          headers: candidates[i],
          responseType: responseType,
          allowLan: allowLan,
          cancelToken: cancelToken,
          requireOkOrPartial: requireOkOrPartial,
        );
      } on WebRequestFailure catch (e) {
        if (e.statusCode == 403 && i < candidates.length - 1) {
          last403 = e;
          continue;
        }
        rethrow;
      }
    }
    throw last403!;
  }

  static bool _isRetryableError(Object e) {
    if (e is DioException) {
      if (e.type == DioExceptionType.cancel) return false;
      final status = e.response?.statusCode;
      if (status != null &&
          status >= 400 &&
          status < 500 &&
          status != 408 &&
          status != 429) {
        return false;
      }
      return true;
    }
    if (e is WebRequestFailure) {
      return switch (e.code) {
        WebFailureCode.timeout ||
        WebFailureCode.network ||
        WebFailureCode.rateLimited ||
        WebFailureCode.serverError => true,
        _ => false,
      };
    }
    return e is SocketException || e is TimeoutException || e is HttpException;
  }

  static Future<T> _withRetries<T>(
    Future<T> Function() action, {
    required int maxRetries,
    CancelToken? cancelToken,
  }) async {
    final attempts = math.max(1, maxRetries);
    Object? lastError;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: 'hls'),
          reason: 'cancelled',
        );
      }
      try {
        return await action();
      } catch (e) {
        lastError = e;
        if (attempt >= attempts || !_isRetryableError(e)) rethrow;
        if (cancelToken?.isCancelled ?? false) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 250 * attempt));
      }
    }
    throw lastError!;
  }

  /// Downloads an HLS `.m3u8` stream into [partFile] (without atomic rename).
  static Future<int> downloadHlsToPartFile({
    required String playlistUrl,
    required File partFile,
    required Map<String, String> headers,
    bool allowLan = false,
    CancelToken? cancelToken,
    void Function(int bytesReceived, int estimatedTotalBytes)? onProgress,
    Dio? dio,
    int concurrency = kWebHlsConcurrency,
    int maxRetries = kWebHlsMaxRetries,
  }) async {
    WebSsrfGuard.parseAndValidate(playlistUrl, allowLan: allowLan);
    final client =
        dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 45),
            followRedirects: false,
            validateStatus: (_) => true,
          ),
        );

    final hasOrigin = _hasHeaderCaseInsensitive(headers, 'origin');
    final effectiveHeaders = <String, String>{
      'User-Agent': WebVideoSniffer.desktopUserAgent,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
      if (hasOrigin) ...{
        'Sec-Fetch-Dest': 'empty',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Site': 'cross-site',
      },
      ...headers,
    };

    try {
      var res = await _withRetries(
        () => requestWithHeaderFallback<String>(
          client: client,
          rawUrl: playlistUrl,
          headers: effectiveHeaders,
          responseType: ResponseType.plain,
          allowLan: allowLan,
          cancelToken: cancelToken,
          requireOkOrPartial: true,
        ),
        maxRetries: maxRetries,
        cancelToken: cancelToken,
      );
      var currentUri = res.finalUri;
      var currentHeaders = res.headers;
      var body = res.response.data ?? '';

      if (body.contains('#EXT-X-STREAM-INF')) {
        final variants = WebVideoSniffer.parseHlsMasterVariants(
          m3u8Content: body,
          masterUrl: currentUri.toString(),
          title: 'HLS',
          pageUrl: currentUri.toString(),
        );
        if (variants.isEmpty) throw StateError('Empty HLS master playlist');
        final variantUri = WebSsrfGuard.parseAndValidate(
          variants.first.url,
          allowLan: allowLan,
        );
        res = await _withRetries(
          () => requestWithHeaderFallback<String>(
            client: client,
            rawUrl: variants.first.url,
            headers: WebSsrfGuard.sanitizeHeadersForRedirect(
              fromUri: currentUri,
              toUri: variantUri,
              headers: currentHeaders,
            ),
            responseType: ResponseType.plain,
            allowLan: allowLan,
            cancelToken: cancelToken,
            requireOkOrPartial: true,
          ),
          maxRetries: maxRetries,
          cancelToken: cancelToken,
        );
        currentUri = res.finalUri;
        currentHeaders = res.headers;
        body = res.response.data ?? '';
      }

      if (!body.contains('#EXTM3U') && !body.contains('#EXTINF')) {
        final ct = (res.response.headers.value(Headers.contentTypeHeader) ?? '')
            .toLowerCase();
        if (ct.contains('text/html') ||
            body.trimLeft().toLowerCase().startsWith('<!doctype html') ||
            body.trimLeft().toLowerCase().startsWith('<html')) {
          throw WebRequestFailure(
            code: WebFailureCode.cloudflareChallenge,
            message:
                'Server returned an HTML verification/error page instead of HLS playlist on ${currentUri.host}.',
            statusCode: res.response.statusCode,
            host: currentUri.host,
            challengeUrl: currentUri.toString(),
          );
        }
      }

      if (hasUnsupportedEncryption(body)) {
        throw UnsupportedError(
          'DRM-encrypted HLS stream (SAMPLE-AES / Widevine / FairPlay) cannot be downloaded',
        );
      }

      final parsed = parseHlsMediaPlaylist(body, currentUri.toString());
      final segments = parsed.segments;
      if (segments.isEmpty) {
        throw StateError('No playable segments found in HLS playlist');
      }

      final keyCache = <String, Future<Uint8List>>{};
      Future<Uint8List> fetchKey(String keyUri) {
        return keyCache.putIfAbsent(keyUri, () async {
          final inline = tryDecodeDataKeyUri(keyUri);
          if (inline != null) {
            if (inline.length != 16) {
              throw FormatException(
                'Invalid inline AES-128 key length (${inline.length} bytes)',
              );
            }
            return inline;
          }
          final validatedKeyUri = WebSsrfGuard.parseAndValidate(
            keyUri,
            allowLan: allowLan,
          );
          final keyResp = await _withRetries(
            () => requestWithHeaderFallback<List<int>>(
              client: client,
              rawUrl: keyUri,
              headers: WebSsrfGuard.sanitizeHeadersForRedirect(
                fromUri: currentUri,
                toUri: validatedKeyUri,
                headers: currentHeaders,
              ),
              responseType: ResponseType.bytes,
              allowLan: allowLan,
              cancelToken: cancelToken,
              requireOkOrPartial: true,
            ),
            maxRetries: maxRetries,
            cancelToken: cancelToken,
          );
          final raw = keyResp.response.data;
          if (raw == null || raw.length != 16) {
            throw FormatException(
              'Invalid AES-128 key length (${raw?.length ?? 0} bytes) from ${validatedKeyUri.host}',
            );
          }
          return Uint8List.fromList(raw);
        });
      }

      await partFile.parent.create(recursive: true);
      final sink = partFile.openWrite(mode: FileMode.writeOnly);
      var totalBytes = 0;
      var completedSegments = 0;
      var nextWriteIndex = 0;
      var nextFetchIndex = 0;
      final pendingWrite = <int, Uint8List>{};
      final workerCount = math.min(math.max(1, concurrency), segments.length);
      final maxBufferedSegments = workerCount * 3;
      Object? firstError;
      StackTrace? firstStack;

      void flushContiguous() {
        while (pendingWrite.containsKey(nextWriteIndex)) {
          final chunk = pendingWrite.remove(nextWriteIndex)!;
          if (chunk.isNotEmpty) {
            sink.add(chunk);
            totalBytes += chunk.length;
          }
          nextWriteIndex++;
          completedSegments++;
          final estTotal = ((totalBytes / completedSegments) * segments.length)
              .round();
          onProgress?.call(
            totalBytes,
            estTotal > totalBytes ? estTotal : totalBytes,
          );
        }
      }

      Future<void> worker() async {
        while (true) {
          if (firstError != null) return;
          if (cancelToken?.isCancelled ?? false) {
            firstError ??= DioException.requestCancelled(
              requestOptions: RequestOptions(path: playlistUrl),
              reason: 'cancelled',
            );
            return;
          }
          while (pendingWrite.length >= maxBufferedSegments &&
              firstError == null &&
              !(cancelToken?.isCancelled ?? false)) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          if (firstError != null) return;
          final idx = nextFetchIndex++;
          if (idx >= segments.length) return;

          final seg = segments[idx];
          try {
            final segUri = WebSsrfGuard.parseAndValidate(
              seg.url,
              allowLan: allowLan,
            );
            final segHeaders = WebSsrfGuard.sanitizeHeadersForRedirect(
              fromUri: currentUri,
              toUri: segUri,
              headers: currentHeaders,
            );
            final range = seg.rangeHeader;
            if (range != null) segHeaders['Range'] = range;

            final segResp = await _withRetries(
              () => requestWithHeaderFallback<List<int>>(
                client: client,
                rawUrl: seg.url,
                headers: segHeaders,
                responseType: ResponseType.bytes,
                allowLan: allowLan,
                cancelToken: cancelToken,
                requireOkOrPartial: true,
              ),
              maxRetries: maxRetries,
              cancelToken: cancelToken,
            );

            var data = Uint8List.fromList(
              segResp.response.data ?? const <int>[],
            );
            if (data.isNotEmpty && (seg.key?.isAes128 ?? false)) {
              final keyBytes = await fetchKey(seg.key!.uri!);
              final iv = buildHlsAes128Iv(seg.key!.ivHex, seg.sequenceNumber);
              data = decryptAes128Cbc(data, keyBytes, iv);
            }
            if (data.isNotEmpty && !seg.isInitSegment) {
              data = stripDisguisedTsHeader(data);
            }
            if (firstError != null) return;
            pendingWrite[idx] = data;
            flushContiguous();
          } catch (e, st) {
            firstError ??= e;
            firstStack ??= st;
            return;
          }
        }
      }

      try {
        await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);
        if (firstError != null) {
          Error.throwWithStackTrace(
            firstError!,
            firstStack ?? StackTrace.current,
          );
        }
        flushContiguous();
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

/// Default Dio streaming download transport supporting `.part` HTTP Range resume,
/// HLS `.m3u8` delegation, 403 header fallback, and hop-by-hop SSRF validation.
Future<void> defaultWebDownloadTransport({
  required Uri uri,
  required File partFile,
  required Map<String, String> headers,
  required bool allowLan,
  required WebDownloadCancelHandle cancelHandle,
  required void Function(int receivedBytes, int totalBytes) onProgress,
  Dio? dio,
}) async {
  final currentUri = WebSsrfGuard.validateUri(uri, allowLan: allowLan);
  final lowerUri = currentUri.toString().toLowerCase();
  final baseHeaders = <String, String>{
    'User-Agent': WebVideoSniffer.desktopUserAgent,
    'Accept': '*/*',
    'Accept-Language': 'en-US,en;q=0.9',
    ...headers,
  };
  final isHlsByHint =
      lowerUri.contains('.m3u8') ||
      lowerUri.contains('format=m3u8') ||
      partFile.path.toLowerCase().endsWith('.ts.part');
  if (isHlsByHint) {
    await WebHlsDownloader.downloadHlsToPartFile(
      playlistUrl: currentUri.toString(),
      partFile: partFile,
      headers: baseHeaders,
      allowLan: allowLan,
      cancelToken: cancelHandle.dioToken,
      onProgress: onProgress,
      dio: dio,
    );
    return;
  }

  var existingBytes = partFile.existsSync() ? partFile.lengthSync() : 0;
  final client =
      dio ??
      Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(minutes: 10),
          followRedirects: false,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
  try {
    final headerVariants = <Map<String, String>>[
      baseHeaders,
      if (baseHeaders.keys.any((k) => k.toLowerCase() == 'origin'))
        WebHlsDownloader.stripHeadersCaseInsensitive(
          baseHeaders,
          const {'origin'},
        ),
      if (baseHeaders.keys.any((k) => k.toLowerCase() == 'referer'))
        WebHlsDownloader.stripHeadersCaseInsensitive(
          baseHeaders,
          const {'origin', 'referer'},
        ),
    ];

    Response<ResponseBody>? finalRes;
    Uri finalRequestUri = currentUri;
    WebRequestFailure? lastFailure;

    outer:
    for (var variantIdx = 0; variantIdx < headerVariants.length; variantIdx++) {
      for (
        var allowRange = existingBytes > 0 ? 1 : 0;
        allowRange >= 0;
        allowRange--
      ) {
        final useRange = allowRange == 1 && existingBytes > 0;
        var hopUri = currentUri;
        var activeHeaders = <String, String>{
          ...headerVariants[variantIdx],
          if (useRange) 'Range': 'bytes=$existingBytes-',
        };
        var retryWithoutRange = false;
        var retryNextHeaderVariant = false;

        for (var hop = 0; hop <= kWebMaxRedirects; hop++) {
          WebSsrfGuard.validateUri(hopUri, allowLan: allowLan);
          final res = await client.getUri<ResponseBody>(
            hopUri,
            cancelToken: cancelHandle.dioToken,
            options: Options(
              headers: activeHeaders,
              responseType: ResponseType.stream,
              followRedirects: false,
              validateStatus: (_) => true,
            ),
          );
          final status = res.statusCode ?? 0;
          if (status == 301 ||
              status == 302 ||
              status == 303 ||
              status == 307 ||
              status == 308) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            final loc = res.headers.value(HttpHeaders.locationHeader)?.trim();
            if (loc == null || loc.isEmpty) {
              throw WebRequestFailure(
                code: WebFailureCode.network,
                message: 'Redirect ($status) missing Location header.',
                statusCode: status,
                host: hopUri.host,
              );
            }
            if (hop == kWebMaxRedirects) {
              throw WebRequestFailure(
                code: WebFailureCode.network,
                message: 'Too many redirects (>$kWebMaxRedirects).',
                statusCode: status,
                host: hopUri.host,
              );
            }
            final nextUri = hopUri.resolve(loc);
            WebSsrfGuard.validateUri(nextUri, allowLan: allowLan);
            activeHeaders = WebSsrfGuard.sanitizeHeadersForRedirect(
              fromUri: hopUri,
              toUri: nextUri,
              headers: activeHeaders,
            );
            hopUri = nextUri;
            continue;
          }

          if (status != 200 && status != 206) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            lastFailure = classifyWebHttpStatus(status, host: hopUri.host);
            if (useRange && (status == 416 || status == 403)) {
              existingBytes = 0;
              retryWithoutRange = true;
              break;
            }
            if (status == 403 && variantIdx < headerVariants.length - 1) {
              retryNextHeaderVariant = true;
              break;
            }
            throw lastFailure;
          }

          final ct = (res.headers.value(Headers.contentTypeHeader) ?? '')
              .toLowerCase();
          if (ct.contains('mpegurl') ||
              ct.contains('m3u8') ||
              hopUri.toString().toLowerCase().contains('.m3u8')) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            await WebHlsDownloader.downloadHlsToPartFile(
              playlistUrl: hopUri.toString(),
              partFile: partFile,
              headers: activeHeaders,
              allowLan: allowLan,
              cancelToken: cancelHandle.dioToken,
              onProgress: onProgress,
              dio: client,
            );
            return;
          }
          if (ct.contains('text/html')) {
            final sub = res.data?.stream.listen((_) {}, onError: (_) {});
            await sub?.cancel();
            lastFailure = WebRequestFailure(
              code: WebFailureCode.cloudflareChallenge,
              message:
                  'Server returned HTML instead of video stream on ${hopUri.host}.',
              statusCode: status,
              host: hopUri.host,
              challengeUrl: hopUri.toString(),
            );
            if (variantIdx < headerVariants.length - 1) {
              retryNextHeaderVariant = true;
              break;
            }
            throw lastFailure;
          }

          finalRes = res;
          finalRequestUri = hopUri;
          break outer;
        }
        if (retryNextHeaderVariant) break;
        if (!retryWithoutRange) break;
      }
    }

    if (finalRes == null) {
      throw lastFailure ??
          WebRequestFailure(
            code: WebFailureCode.network,
            message: 'Exhausted redirect hops.',
            host: finalRequestUri.host,
          );
    }

    final status = finalRes.statusCode ?? 0;
    final body = finalRes.data;
    if (body == null) {
      throw const WebRequestFailure(
        code: WebFailureCode.network,
        message: 'Empty download response stream.',
      );
    }

    final isPartial = status == 206 && existingBytes > 0;
    final startOffset = isPartial ? existingBytes : 0;
    final contentLen =
        int.tryParse(
          finalRes.headers.value(Headers.contentLengthHeader) ?? '',
        ) ??
        0;
    final totalBytes = contentLen > 0 ? startOffset + contentLen : 0;

    final sink = partFile.openWrite(
      mode: isPartial ? FileMode.append : FileMode.write,
    );
    var received = startOffset;
    try {
      await for (final chunk in body.stream) {
        if (cancelHandle.isStopped) break;
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, totalBytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  } finally {
    if (dio == null) client.close();
  }
}
