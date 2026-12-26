// Multi-segment HLS (`.m3u8`) parser & downloader for SurfSave inside
// Fira Player's isolated NSFW Hub.
//
// Preserves AES-128 / DRM rejection, `#EXT-X-MAP` fMP4 init segment prepending,
// hop-by-hop `NsfwSsrfGuard` redirect validation, cross-origin credential
// scrubbing, and guaranteed `IOSink` close safety.

import 'dart:io';

import 'package:dio/dio.dart';

import 'nsfw_http_client.dart';
import 'nsfw_surfsave_engine.dart';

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
      var res = await surfSaveRequestWithValidatedRedirects<String>(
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
        res = await surfSaveRequestWithValidatedRedirects<String>(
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
          final segResp = await surfSaveRequestWithValidatedRedirects<List<int>>(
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
