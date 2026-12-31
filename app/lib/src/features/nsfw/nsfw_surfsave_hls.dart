// Compatibility shim delegating SurfSave multi-segment HLS downloading &
// AES-128-CBC decryption to the shared `WebHlsDownloader` while preserving
// `NsfwSourceFailure` error types for isolated NSFW callers.

import 'dart:io';

import 'package:dio/dio.dart';

import '../downloads/web_hls_downloader.dart';
import '../downloads/web_ssrf_guard.dart';
import 'nsfw_surfsave_session.dart';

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

const int kSurfSaveHlsConcurrency = kWebHlsConcurrency;
const int kSurfSaveHlsMaxRetries = kWebHlsMaxRetries;

class SurfSaveHlsDownloader {
  const SurfSaveHlsDownloader._();

  static bool hasUnsupportedEncryption(String m3u8Content) =>
      WebHlsDownloader.hasUnsupportedEncryption(m3u8Content);

  static List<String> parseSegmentUrls(String m3u8Content, String playlistUrl) =>
      WebHlsDownloader.parseSegmentUrls(m3u8Content, playlistUrl);

  static Map<String, String> stripHeadersCaseInsensitive(
    Map<String, String> headers,
    Set<String> lowerNames,
  ) => WebHlsDownloader.stripHeadersCaseInsensitive(headers, lowerNames);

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
    try {
      return await WebHlsDownloader.requestWithHeaderFallback<T>(
        client: client,
        rawUrl: rawUrl,
        headers: headers,
        responseType: responseType,
        allowLan: allowLan,
        cancelToken: cancelToken,
        requireOkOrPartial: requireOkOrPartial,
      );
    } on WebRequestFailure catch (e) {
      throw mapWebFailureToNsfw(e);
    }
  }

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
    try {
      return await WebHlsDownloader.downloadHlsToPartFile(
        playlistUrl: playlistUrl,
        partFile: partFile,
        headers: headers,
        allowLan: allowLan,
        cancelToken: cancelToken,
        onProgress: onProgress,
        dio: dio,
        concurrency: concurrency,
        maxRetries: maxRetries,
      );
    } on WebRequestFailure catch (e) {
      throw mapWebFailureToNsfw(e);
    }
  }
}
