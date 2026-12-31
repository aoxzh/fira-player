// Compatibility shim delegating SurfSave page-scoped session state,
// origin-scoped cookie jar, size-descending sorting, `< 10s` ad filtering,
// and formatting helpers to the shared Offline Downloads Web Sniffer module.

import '../downloads/web_ssrf_guard.dart';
import '../downloads/web_video_sniffer_session.dart';
import 'nsfw_online_models.dart';

const double kSurfSaveMinDurationSeconds = kWebSnifferMinDurationSeconds;
const int kSurfSaveMaxCandidatesPerPage = kWebSnifferMaxCandidatesPerPage;
const int kSurfSaveMaxGenerationsRetained = kWebSnifferMaxGenerationsRetained;

String? surfSaveOriginKey(Uri? uri) => webOriginKey(uri);

typedef SurfSaveOriginCookieJar = WebOriginCookieJar;
typedef SurfSaveProbeResult = WebProbeResult;
typedef SurfSaveCandidateSession = WebCandidateSession;

String normalizeSurfSavePageScopeUrl(String rawUrl) =>
    normalizeWebPageScopeUrl(rawUrl);

int compareSurfSaveCandidatesBySizeDesc(
  WebDetectedMedia a,
  WebDetectedMedia b,
) => compareWebCandidatesBySizeDesc(a, b);

String formatSurfSaveBytes(int bytes, {bool estimated = false}) =>
    formatWebMediaBytes(bytes, estimated: estimated);

String formatSurfSaveDuration(double seconds) => formatWebMediaDuration(seconds);

List<WebDetectedMedia> parseSurfSaveAndroidNativePayload(
  Object? rawPayload, {
  required String pageUrl,
  required String pageTitle,
  required String fallbackUserAgent,
  String? fallbackCookie,
  String? posterUrl,
  bool allowLan = false,
  int? detectedAtMs,
}) => parseWebAndroidNativePayload(
  rawPayload,
  pageUrl: pageUrl,
  pageTitle: pageTitle,
  fallbackUserAgent: fallbackUserAgent,
  fallbackCookie: fallbackCookie,
  posterUrl: posterUrl,
  allowLan: allowLan,
  detectedAtMs: detectedAtMs,
);

/// Maps a shared [WebRequestFailure] to an NSFW-typed [NsfwSourceFailure].
NsfwSourceFailure mapWebFailureToNsfw(WebRequestFailure f) => NsfwSourceFailure(
  code: switch (f.code) {
    WebFailureCode.cloudflareChallenge =>
      NsfwSourceFailureCode.cloudflareChallenge,
    WebFailureCode.authRequired => NsfwSourceFailureCode.authRequired,
    WebFailureCode.rateLimited => NsfwSourceFailureCode.rateLimited,
    WebFailureCode.geoRestricted => NsfwSourceFailureCode.geoRestricted,
    WebFailureCode.notFound => NsfwSourceFailureCode.notFound,
    WebFailureCode.gone => NsfwSourceFailureCode.gone,
    WebFailureCode.emptyStream => NsfwSourceFailureCode.emptyStream,
    WebFailureCode.parseError => NsfwSourceFailureCode.parseError,
    WebFailureCode.dnsError => NsfwSourceFailureCode.dnsError,
    WebFailureCode.tlsError => NsfwSourceFailureCode.tlsError,
    WebFailureCode.timeout => NsfwSourceFailureCode.timeout,
    WebFailureCode.serverError => NsfwSourceFailureCode.serverError,
    WebFailureCode.ssrfBlocked => NsfwSourceFailureCode.ssrfBlocked,
    WebFailureCode.network => NsfwSourceFailureCode.network,
  },
  message: f.message,
  statusCode: f.statusCode,
  host: f.host,
  challengeUrl: f.challengeUrl,
  cause: f.cause,
);

/// Maps an [NsfwSourceFailure] to a shared [WebRequestFailure].
WebRequestFailure mapNsfwFailureToWeb(NsfwSourceFailure f) => WebRequestFailure(
  code: switch (f.code) {
    NsfwSourceFailureCode.cloudflareChallenge =>
      WebFailureCode.cloudflareChallenge,
    NsfwSourceFailureCode.authRequired => WebFailureCode.authRequired,
    NsfwSourceFailureCode.rateLimited => WebFailureCode.rateLimited,
    NsfwSourceFailureCode.geoRestricted => WebFailureCode.geoRestricted,
    NsfwSourceFailureCode.notFound => WebFailureCode.notFound,
    NsfwSourceFailureCode.gone => WebFailureCode.gone,
    NsfwSourceFailureCode.emptyStream => WebFailureCode.emptyStream,
    NsfwSourceFailureCode.parseError => WebFailureCode.parseError,
    NsfwSourceFailureCode.dnsError => WebFailureCode.dnsError,
    NsfwSourceFailureCode.tlsError => WebFailureCode.tlsError,
    NsfwSourceFailureCode.timeout => WebFailureCode.timeout,
    NsfwSourceFailureCode.serverError => WebFailureCode.serverError,
    NsfwSourceFailureCode.ssrfBlocked => WebFailureCode.ssrfBlocked,
    NsfwSourceFailureCode.network => WebFailureCode.network,
  },
  message: f.message,
  statusCode: f.statusCode,
  host: f.host,
  challengeUrl: f.challengeUrl,
  cause: f.cause,
);
