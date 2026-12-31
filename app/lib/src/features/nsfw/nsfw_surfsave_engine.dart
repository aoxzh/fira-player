// Compatibility shim delegating SurfSave zero-rule web video sniffing to the
// shared `WebVideoSniffer` while preserving `SurfSaveSniffResult.failure` as
// `NsfwSourceFailure?` and all existing SurfSave symbols.

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart' show MethodChannel;

import '../downloads/web_video_sniffer_engine.dart';
import '../downloads/web_video_sniffer_session.dart';
import 'nsfw_online_models.dart';
import 'nsfw_surfsave_session.dart';

export 'nsfw_surfsave_hls.dart';
export 'nsfw_surfsave_probe.dart' hide SurfSaveOriginCookieJar;

typedef SurfSaveMediaKind = WebMediaKind;
typedef SurfSaveDetectedMedia = WebDetectedMedia;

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

class SurfSaveMediaSniffer {
  const SurfSaveMediaSniffer._();

  static const String desktopUserAgent = WebVideoSniffer.desktopUserAgent;
  static const String mobileUserAgent = WebVideoSniffer.mobileUserAgent;

  static SurfSaveMediaKind? classifyMediaUrl(
    String rawUrl, {
    String? mimeType,
  }) => WebVideoSniffer.classifyMediaUrl(rawUrl, mimeType: mimeType);

  static String? normalizeCandidateUrl(String raw, {Uri? baseUri}) =>
      WebVideoSniffer.normalizeCandidateUrl(raw, baseUri: baseUri);

  static ({
    String title,
    String? posterUrl,
    List<SurfSaveDetectedMedia> media,
    List<String> iframes,
  })
  extractFromHtml({
    required String html,
    required String pageUrl,
    String? userAgent,
    String? cookie,
  }) => WebVideoSniffer.extractFromHtml(
    html: html,
    pageUrl: pageUrl,
    userAgent: userAgent,
    cookie: cookie,
  );

  static String inferQualityFromUrl(String url) =>
      WebVideoSniffer.inferQualityFromUrl(url);

  static List<SurfSaveDetectedMedia> parseHlsMasterVariants({
    required String m3u8Content,
    required String masterUrl,
    required String title,
    required String pageUrl,
    String? referer,
    String? userAgent,
    String? cookie,
    String? posterUrl,
  }) => WebVideoSniffer.parseHlsMasterVariants(
    m3u8Content: m3u8Content,
    masterUrl: masterUrl,
    title: title,
    pageUrl: pageUrl,
    referer: referer,
    userAgent: userAgent,
    cookie: cookie,
    posterUrl: posterUrl,
  );

  static String buildWebViewSnifferJs() =>
      WebVideoSniffer.buildWebViewSnifferJs();

  static List<SurfSaveDetectedMedia> parseAndroidNativeSniffPayload(
    Object? rawPayload, {
    required String pageUrl,
    required String pageTitle,
    required String fallbackUserAgent,
    String? fallbackCookie,
    String? posterUrl,
    bool allowLan = false,
    int? detectedAtMs,
  }) => WebVideoSniffer.parseAndroidNativeSniffPayload(
    rawPayload,
    pageUrl: pageUrl,
    pageTitle: pageTitle,
    fallbackUserAgent: fallbackUserAgent,
    fallbackCookie: fallbackCookie,
    posterUrl: posterUrl,
    allowLan: allowLan,
    detectedAtMs: detectedAtMs,
  );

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
    final res = await WebVideoSniffer.sniffPage(
      pageUrl: pageUrl,
      userAgent: userAgent,
      cookie: cookie,
      adBlocker: adBlocker,
      allowLan: allowLan,
      dio: dio,
      useAndroidWebViewFallbackOverride: useAndroidWebViewFallbackOverride,
      androidSnifferChannelOverride: androidSnifferChannelOverride,
      probeCandidateOverride: probeCandidateOverride,
    );
    return SurfSaveSniffResult(
      pageUrl: res.pageUrl,
      pageTitle: res.pageTitle,
      candidates: res.candidates,
      posterUrl: res.posterUrl,
      usedNativeWebView: res.usedNativeWebView,
      error: res.error,
      failure: res.failure != null ? mapWebFailureToNsfw(res.failure!) : null,
    );
  }
}
