// Compatibility shim delegating SurfSave metadata probing & validated redirect
// traversal to the shared `WebMediaProber` while preserving `NsfwSourceFailure`.

import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../downloads/web_ssrf_guard.dart';
import '../downloads/web_video_prober.dart';
import '../downloads/web_video_sniffer_session.dart';
import 'nsfw_http_client.dart';
import 'nsfw_surfsave_session.dart';

export 'nsfw_surfsave_session.dart';

const int kSurfSaveProbeConcurrency = kWebProbeConcurrency;
const Duration kSurfSaveProbeTimeout = kWebProbeTimeout;
const int kSurfSaveMp4ProbeChunkBytes = kWebMp4ProbeChunkBytes;
const int kSurfSavePlaylistProbeMaxBytes = kWebPlaylistProbeMaxBytes;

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
  try {
    return await webRequestWithValidatedRedirects<T>(
      client: client,
      rawUrl: rawUrl,
      headers: headers,
      responseType: responseType,
      allowLan: allowLan,
      method: method,
      cancelToken: cancelToken,
      maxRedirects: maxRedirects,
      requireOkOrPartial: requireOkOrPartial,
      acceptNon2xx: acceptNon2xx,
    );
  } on WebRequestFailure catch (e) {
    throw mapWebFailureToNsfw(e);
  }
}

class SurfSaveMediaProber {
  const SurfSaveMediaProber._();

  static Future<void> probeBatch({
    required List<WebDetectedMedia> candidates,
    required void Function(WebDetectedMedia candidate, SurfSaveProbeResult result)
    onCandidateProbed,
    bool allowLan = false,
    CancelToken? cancelToken,
    int maxConcurrency = kSurfSaveProbeConcurrency,
    Dio? dio,
    Future<SurfSaveProbeResult> Function(
      WebDetectedMedia candidate,
      CancelToken? cancelToken,
    )?
    probeOverride,
  }) => WebMediaProber.probeBatch(
    candidates: candidates,
    onCandidateProbed: onCandidateProbed,
    allowLan: allowLan,
    cancelToken: cancelToken,
    maxConcurrency: maxConcurrency,
    dio: dio,
    probeOverride: probeOverride,
  );

  static Future<SurfSaveProbeResult> probeCandidate({
    required WebDetectedMedia candidate,
    bool allowLan = false,
    CancelToken? cancelToken,
    Dio? dio,
  }) => WebMediaProber.probeCandidate(
    candidate: candidate,
    allowLan: allowLan,
    cancelToken: cancelToken,
    dio: dio,
  );

  static ({
    double? durationSeconds,
    bool isLiveWindow,
    String? initMapUrl,
    List<String> mediaSegmentUrls,
  })
  parseHlsMediaPlaylistInfo(String m3u8Content, String playlistUrl) =>
      WebMediaProber.parseHlsMediaPlaylistInfo(m3u8Content, playlistUrl);

  static int? findMp4MoovOffset(Uint8List headBytes, int totalFileSize) =>
      WebMediaProber.findMp4MoovOffset(headBytes, totalFileSize);

  static double? parseMp4DurationSeconds(Uint8List bytes) =>
      WebMediaProber.parseMp4DurationSeconds(bytes);
}
