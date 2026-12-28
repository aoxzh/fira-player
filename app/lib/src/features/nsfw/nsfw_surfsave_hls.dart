// Multi-segment HLS (`.m3u8`) parser, AES-128-CBC decryptor & concurrent
// downloader for SurfSave inside Fira Player's isolated NSFW Hub.
//
// Features (aligned with N_m3u8DL-RE / MediaGo / Cat-Catch / 1DM):
// - Standard HLS `METHOD=AES-128` decryption (explicit IV & media-sequence IV,
//   inline `data:` keys & SSRF-validated HTTP(S) key URIs with caching)
// - Strict rejection of true DRM (`SAMPLE-AES`, Widevine, FairPlay)
// - `#EXT-X-MAP` fMP4 init segment prepending & `#EXT-X-BYTERANGE` Range reads
// - Disguised fake image-header stripping (PNG/JPEG/GIF/BMP prefix -> MPEG-TS `0x47`)
// - Bounded concurrent worker pool + per-segment retry + in-order streaming flush
// - Smart HTTP 403 `Origin`/`Referer` header fallback & hop-by-hop SSRF validation

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'nsfw_hls_crypto.dart';
import 'nsfw_http_client.dart';
import 'nsfw_online_models.dart';
import 'nsfw_surfsave_engine.dart';

export 'nsfw_hls_crypto.dart'
    show
        SurfSaveHlsKeySpec,
        SurfSaveHlsParsedPlaylist,
        SurfSaveHlsSegment,
        buildHlsAes128Iv,
        decryptAes128Cbc,
        encryptAes128Cbc,
        hasUnsupportedHlsEncryption,
        parseHlsMediaPlaylist,
        stripDisguisedTsHeader;

/// Default concurrent segment download worker count for HLS streams.
const int kSurfSaveHlsConcurrency = 6;

/// Default retry attempts per playlist / key / segment on transient failures.
const int kSurfSaveHlsMaxRetries = 3;

/// Multi-segment HLS (`.m3u8`) downloader saving segments sequentially into a single
/// local `.ts` media file via atomic `.part` rename (compatible with `NsfwDownloadManager`).
class SurfSaveHlsDownloader {
  const SurfSaveHlsDownloader._();

  /// Returns true when [m3u8Content] declares unsupported DRM encryption
  /// (`SAMPLE-AES`, Widevine, FairPlay, or missing key URI). Standard HLS
  /// `METHOD=NONE` and `METHOD=AES-128` are supported.
  static bool hasUnsupportedEncryption(String m3u8Content) =>
      hasUnsupportedHlsEncryption(m3u8Content);

  /// Parses `#EXT-X-MAP` fMP4 init URIs and media segment URLs in playback order.
  static List<String> parseSegmentUrls(String m3u8Content, String playlistUrl) =>
      parseHlsMediaPlaylist(m3u8Content, playlistUrl)
          .segments
          .map((s) => s.url)
          .toList(growable: false);

  /// Strips keys case-insensitively from a header map.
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

  /// Executes an SSRF-validated GET request with automatic HTTP 403 header
  /// fallback (`full headers` -> `origin-only Referer + Origin` -> `drop Origin`
  /// -> `drop Origin & Referer`) so both hotlink-protected CDNs (e.g.
  /// `strict-origin-when-cross-origin` policies) and signed object stores succeed seamlessly.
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
        ? surfSaveOriginKey(Uri.tryParse(refEntry.value.trim()))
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

    NsfwSourceFailure? last403;
    for (var i = 0; i < candidates.length; i++) {
      try {
        return await surfSaveRequestWithValidatedRedirects<T>(
          client: client,
          rawUrl: rawUrl,
          headers: candidates[i],
          responseType: responseType,
          allowLan: allowLan,
          cancelToken: cancelToken,
          requireOkOrPartial: requireOkOrPartial,
        );
      } on NsfwSourceFailure catch (e) {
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
      if (status != null && status >= 400 && status < 500 && status != 408 && status != 429) {
        return false;
      }
      return true;
    }
    if (e is NsfwSourceFailure) {
      return switch (e.code) {
        NsfwSourceFailureCode.timeout ||
        NsfwSourceFailureCode.network ||
        NsfwSourceFailureCode.rateLimited ||
        NsfwSourceFailureCode.serverError => true,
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
    int concurrency = kSurfSaveHlsConcurrency,
    int maxRetries = kSurfSaveHlsMaxRetries,
  }) async {
    NsfwSsrfGuard.parseAndValidate(playlistUrl, allowLan: allowLan);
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
      'User-Agent': SurfSaveMediaSniffer.desktopUserAgent,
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
        res = await _withRetries(
          () => requestWithHeaderFallback<String>(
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
          throw NsfwSourceFailure(
            code: NsfwSourceFailureCode.cloudflareChallenge,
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
          final validatedKeyUri = NsfwSsrfGuard.parseAndValidate(
            keyUri,
            allowLan: allowLan,
          );
          final keyResp = await _withRetries(
            () => requestWithHeaderFallback<List<int>>(
              client: client,
              rawUrl: keyUri,
              headers: NsfwSsrfGuard.sanitizeHeadersForRedirect(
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
          // Backpressure: wait briefly if out-of-order buffer grows large.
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
            final segUri = NsfwSsrfGuard.parseAndValidate(
              seg.url,
              allowLan: allowLan,
            );
            final segHeaders = NsfwSsrfGuard.sanitizeHeadersForRedirect(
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

            var data = Uint8List.fromList(segResp.response.data ?? const <int>[]);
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
          Error.throwWithStackTrace(firstError!, firstStack ?? StackTrace.current);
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
