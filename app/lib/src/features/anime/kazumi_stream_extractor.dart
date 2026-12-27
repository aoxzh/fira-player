// Clean-room MPL-2.0 direct video stream extractor for Kazumi episode pages
// AND VLC-style "Paste URL / Webpage to Play":
// - Direct media URLs (.m3u8/.mp4/.mkv/.flv/.ts/.mpd/.webm, rtsp://, rtmp://)
// - MacCMS `var player_aaaa` / `player_data` / `player_config` (encrypt 0/1/2 + hex)
// - DPlayer / ArtPlayer / Aliplayer / Plyr / Clappr / JWPlayer JS configs
// - `<video>` / `<source>` elements, escaped/percent-encoded/base64 URLs
// - Structured error classification so UI shows exact upstream vs WebView causes.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;

import 'kazumi_models.dart';
import 'kazumi_xpath.dart';

/// Structured diagnostic category for Kazumi rule / stream resolution outcomes.
enum KazumiResolveFailureKind {
  timeout,
  cloudflareOrBlocked,
  needsWebViewSniff,
  networkError,
  parseError,
}

/// Diagnoses an error or failed resolution into an honest user-facing reason.
KazumiResolveFailureKind classifyKazumiFailure(Object? error, {bool needsWebView = false}) {
  if (error == null) {
    return needsWebView
        ? KazumiResolveFailureKind.needsWebViewSniff
        : KazumiResolveFailureKind.parseError;
  }
  final status = parseHttpStatusFromError(error);
  final msg = error.toString().toLowerCase();
  // HTTP 520-529 are Cloudflare origin outages (upstream site down, not a human check).
  if (status != null && status >= 520 && status <= 529) {
    return KazumiResolveFailureKind.networkError;
  }
  if (msg.contains('timeout') || msg.contains('timed out')) {
    return KazumiResolveFailureKind.timeout;
  }
  if (msg.contains('cf-mitigated') ||
      msg.contains('cloudflare') ||
      msg.contains('cf-ray') ||
      msg.contains('cdn-cgi/challenge') ||
      msg.contains('just a moment') ||
      msg.contains('attention required') ||
      msg.contains('turnstile') ||
      msg.contains('captcha') ||
      msg.contains('403') ||
      msg.contains('429')) {
    return KazumiResolveFailureKind.cloudflareOrBlocked;
  }
  if (msg.contains('socket') ||
      msg.contains('handshake') ||
      msg.contains('certificate') ||
      msg.contains('failed host lookup') ||
      msg.contains('connection') ||
      msg.contains('http 5') ||
      msg.contains('http 404')) {
    return KazumiResolveFailureKind.networkError;
  }
  if (needsWebView || msg.contains('no_stream_found')) {
    return KazumiResolveFailureKind.needsWebViewSniff;
  }
  return KazumiResolveFailureKind.parseError;
}

/// Human-readable Chinese/English status tag for Kazumi rule & stream errors.
String formatKazumiFailureLabel(
  KazumiResolveFailureKind kind, {
  required bool isZh,
}) => switch (kind) {
  KazumiResolveFailureKind.timeout => isZh
      ? '对方源站连接超时（非 Fira Player 问题）'
      : 'Upstream source timed out (not a Fira Player issue)',
  KazumiResolveFailureKind.cloudflareOrBlocked => isZh
      ? '源站 403 / 需 Cloudflare 人机验证'
      : 'Source 403 / Cloudflare verification required',
  KazumiResolveFailureKind.needsWebViewSniff => isZh
      ? (Platform.isAndroid
            ? '当前线路未解析到直链（对方片源或线路故障，非 Fira Player 问题）'
            : '当前线路未找到直链（对方片源加密或已失效，请切换其他源或线路，或在内置浏览器打开检查）')
      : (Platform.isAndroid
            ? 'No playable stream returned by upstream route (not a Fira Player issue)'
            : 'No direct stream found from upstream route (switch source or check in built-in browser)'),
  KazumiResolveFailureKind.networkError => isZh
      ? '对方源站或线路故障/无法连接（非 Fira Player 问题）'
      : 'Upstream source unreachable or offline (not a Fira Player issue)',
  KazumiResolveFailureKind.parseError => isZh
      ? '对方源站返回异常或规则解析失败（非 Fira Player 问题）'
      : 'Upstream source returned unexpected data (not a Fira Player issue)',
};

/// Returns true when [uri] points directly to a playable media stream rather
/// than an HTML webpage (used by VLC-style "Paste URL to Play" & API rules).
bool isDirectPlayableMediaUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'rtmp' ||
      scheme == 'rtmps' ||
      scheme == 'rtsp' ||
      scheme == 'rtsps' ||
      scheme == 'udp' ||
      scheme == 'rtp' ||
      scheme == 'mms' ||
      scheme == 'file') {
    return true;
  }
  if (scheme != 'http' && scheme != 'https') return false;
  final path = uri.path.toLowerCase();
  if (RegExp(r'\.(m3u8|mp4|mkv|flv|ts|mpd|webm|mov|avi|m4v|m2ts)$')
      .hasMatch(path)) {
    return true;
  }
  final full = uri.toString().toLowerCase();
  return RegExp(r'\.(m3u8|mp4|mkv|flv|mpd|webm)(\?|#|$)').hasMatch(full);
}

/// Result returned by [extractPlayableUrlFromWebPage].
@immutable
class ExtractedWebStream {
  const ExtractedWebStream({
    required this.streamUrl,
    required this.httpHeaders,
    this.wasDirectUrl = false,
    this.usedNativeWebView = false,
  });

  final String streamUrl;
  final Map<String, String> httpHeaders;
  final bool wasDirectUrl;
  final bool usedNativeWebView;
}

/// Extracts candidate direct media URLs (`.m3u8` / `.mp4` / `.flv` / `.mkv` /
/// `<video src>` / MacCMS `player_aaaa` / DPlayer / ArtPlayer / Aliplayer) from HTML.
KazumiResolvedStream extractDirectVideoStreamFromHtml({
  required String html,
  required String pageUrl,
  required Map<String, String> headers,
}) {
  final doc = parseKazumiHtml(html);

  // 1) Decode MacCMS / anime JS player config blocks (`var player_aaaa = {...}`).
  final playerConfigUrl = _extractJsPlayerConfigUrl(html, pageUrl);
  if (playerConfigUrl != null) {
    return KazumiResolvedStream(
      streamUrl: playerConfigUrl,
      pageUrl: pageUrl,
      httpHeaders: headers,
    );
  }

  // 2) Standard HTML5 <video> / <source> elements.
  for (final xpath in const [
    '//video/@src',
    '//video//source/@src',
    '//source/@src',
  ]) {
    for (final raw in evaluateKazumiXPathStrings(doc, xpath)) {
      final resolved = resolveKazumiUrl(pageUrl, raw);
      if (isValidKazumiHttpUrl(resolved)) {
        return KazumiResolvedStream(
          streamUrl: resolved,
          pageUrl: pageUrl,
          httpHeaders: headers,
        );
      }
    }
  }

  // 3) DPlayer / ArtPlayer / Aliplayer / Plyr / Clappr / JWPlayer JS assignments
  //    e.g. `new Artplayer({ url: '...' })`, `video: { url: '...' }`,
  //    `source: '...'`, `var vid = '...'`, `playUrl = '...'`, `file: '...'`.
  final normalized = html.replaceAll(r'\/', '/');
  final playerKeyMatch = RegExp(
    r'''(?:["']?(?:url|source|playurl|play_url|video_url|vid|file|src|m3u8)["']?\s*[:=]\s*["'])([^"'<>\s]{8,1200})["']''',
    caseSensitive: false,
  );
  for (final m in playerKeyMatch.allMatches(normalized)) {
    final raw = decodeHtmlEntities(m.group(1)!.trim());
    for (final candidate in _decodeObfuscatedCandidates(raw, pageUrl)) {
      if (_looksLikeStreamUrl(candidate)) {
        return KazumiResolvedStream(
          streamUrl: candidate,
          pageUrl: pageUrl,
          httpHeaders: headers,
        );
      }
    }
  }

  // 4) Raw absolute media URL anywhere in script/HTML.
  final mediaMatch = RegExp(
    r'''https?://[^\s"'<>\\]+?\.(?:m3u8|mp4|flv|mkv|mpd)(?:\?[^\s"'<>\\]*)?''',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (mediaMatch != null) {
    final raw = decodeHtmlEntities(mediaMatch.group(0)!);
    if (isValidKazumiHttpUrl(raw)) {
      return KazumiResolvedStream(
        streamUrl: raw,
        pageUrl: pageUrl,
        httpHeaders: headers,
      );
    }
  }

  // 5) Percent-encoded stream URL in query/JS parameters.
  final encodedMatch = RegExp(
    r'https?%3A%2F%2F[^\s"&<>]+?\.(?:m3u8|mp4)(?:%3F[^\s"&<>]*)?',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (encodedMatch != null) {
    try {
      final decoded = Uri.decodeComponent(encodedMatch.group(0)!);
      if (isValidKazumiHttpUrl(decoded)) {
        return KazumiResolvedStream(
          streamUrl: decoded,
          pageUrl: pageUrl,
          httpHeaders: headers,
        );
      }
    } catch (_) {}
  }

  return KazumiResolvedStream(
    pageUrl: pageUrl,
    httpHeaders: headers,
    needsWebviewSniff: true,
  );
}

bool _looksLikeStreamUrl(String url) {
  if (!isValidKazumiHttpUrl(url)) return false;
  final lower = url.toLowerCase();
  if (RegExp(r'\.(js|css|png|jpg|jpeg|gif|webp|svg|ico|woff2?|html?)(\?|$|#)')
      .hasMatch(lower)) {
    return false;
  }
  return RegExp(r'\.(m3u8|mp4|flv|mkv|mpd|webm)(\?|$|#)').hasMatch(lower) ||
      lower.contains('/hls/') ||
      lower.contains('/m3u8');
}

/// Decodes raw, percent-encoded, `\xHH` hex-escaped, or Base64-encoded URLs.
Iterable<String> _decodeObfuscatedCandidates(String raw, String pageUrl) sync* {
  if (raw.isEmpty) return;
  final hexDecoded = raw.contains(r'\x')
      ? raw.replaceAllMapped(
          RegExp(r'\\x([0-9a-fA-F]{2})'),
          (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
        )
      : raw;
  yield resolveKazumiUrl(pageUrl, hexDecoded);

  if (hexDecoded.contains('%')) {
    try {
      yield resolveKazumiUrl(pageUrl, Uri.decodeComponent(hexDecoded));
    } catch (_) {}
  }

  if (RegExp(r'^[A-Za-z0-9+/_=-]{16,}$').hasMatch(hexDecoded)) {
    try {
      final std = hexDecoded.replaceAll('-', '+').replaceAll('_', '/');
      final decoded = utf8
          .decode(base64Decode(base64.normalize(std)), allowMalformed: true)
          .trim();
      if (decoded.startsWith('http://') || decoded.startsWith('https://')) {
        yield decoded;
      } else if (decoded.contains('%')) {
        yield Uri.decodeComponent(decoded);
      }
    } catch (_) {}
  }
}

/// Decodes common CMS/anime JS player config blocks such as
/// `var player_aaaa = { "url": "...", "encrypt": 0|1|2 }`.
String? _extractJsPlayerConfigUrl(String html, String pageUrl) {
  final blockRe = RegExp(
    r'(?:var|let|const)?\s*player_(?:aaaa|data|config)\s*=\s*(\{[\s\S]*?\})\s*(?:;|</script>|\n)',
    caseSensitive: false,
  );
  for (final match in blockRe.allMatches(html)) {
    final rawBlock = match.group(1);
    if (rawBlock == null || rawBlock.isEmpty) continue;
    String? rawUrl;
    var encrypt = 0;

    try {
      final decoded = jsonDecode(rawBlock);
      if (decoded is Map<String, dynamic>) {
        rawUrl = decoded['url']?.toString();
        final encVal = decoded['encrypt'];
        encrypt = encVal is int
            ? encVal
            : int.tryParse(encVal?.toString() ?? '0') ?? 0;
      }
    } catch (_) {
      final urlM = RegExp(
        r'''["']url["']\s*:\s*["']([^"']+)["']''',
      ).firstMatch(rawBlock);
      final encM = RegExp(
        r'''["']encrypt["']\s*:\s*["']?(\d+)["']?''',
      ).firstMatch(rawBlock);
      rawUrl = urlM?.group(1);
      encrypt = int.tryParse(encM?.group(1) ?? '0') ?? 0;
    }

    if (rawUrl == null || rawUrl.trim().isEmpty) continue;
    final candidate = _decodePlayerConfigUrl(rawUrl.trim(), encrypt);
    if (candidate == null) continue;
    final resolved = resolveKazumiUrl(pageUrl, candidate);
    if (isValidKazumiHttpUrl(resolved) && _looksLikeStreamUrl(resolved)) {
      return resolved;
    }
  }
  return null;
}

String? _decodePlayerConfigUrl(String rawUrl, int encrypt) {
  String unescapeJs(String input) {
    final uReplaced = input.replaceAllMapped(
      RegExp(r'%u([0-9a-fA-F]{4})'),
      (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
    );
    try {
      return Uri.decodeComponent(uReplaced);
    } catch (_) {
      return uReplaced;
    }
  }

  var candidate = rawUrl.replaceAll(r'\/', '/');
  if (encrypt == 1) {
    candidate = unescapeJs(candidate);
  } else if (encrypt == 2) {
    try {
      final padded = base64.normalize(candidate.replaceAll(RegExp(r'\s+'), ''));
      final b64Decoded = utf8.decode(base64.decode(padded), allowMalformed: true);
      candidate = unescapeJs(b64Decoded);
    } catch (_) {
      return null;
    }
  }
  candidate = decodeHtmlEntities(candidate.trim());
  return candidate.isEmpty ? null : candidate;
}

/// Checks whether an HTML response looks like a Cloudflare / Turnstile /
/// anti-bot human verification wall.
bool isLikelyCloudflareOrBotWall(String html) {
  final lower = html.toLowerCase();
  if (lower.contains('cf-browser-verification') ||
      lower.contains('just a moment...') ||
      lower.contains('<title>just a moment') ||
      lower.contains('cdn-cgi/challenge-platform') ||
      lower.contains('cdn-cgi/challenge') ||
      lower.contains('cdn-cgi/l/chk_jschl') ||
      lower.contains('challenge-platform') ||
      lower.contains('_cf_chl_opt') ||
      lower.contains('__cf_chl_tk') ||
      lower.contains('cf_chl_prog') ||
      lower.contains('challenges.cloudflare.com') ||
      lower.contains('cf-turnstile') ||
      lower.contains('checking your browser before accessing') ||
      lower.contains('enable javascript and cookies to continue')) {
    return true;
  }
  if (lower.contains('attention required') &&
      (lower.contains('cloudflare') || lower.contains('cf-ray'))) {
    return true;
  }
  if (lower.contains('turnstile') &&
      (lower.contains('cloudflare') ||
          lower.contains('challenge') ||
          lower.contains('verify'))) {
    return true;
  }
  if (lower.contains('verify you are human') &&
      (lower.contains('cloudflare') || lower.contains('ray id'))) {
    return true;
  }
  return false;
}

/// Normalizes a [KazumiRuleModel.baseURL] safely (handles missing trailing slash).
String normalizeKazumiBaseUrl(String baseUrl) {
  final trimmed = baseUrl.trim();
  if (trimmed.isEmpty) return trimmed;
  return trimmed.endsWith('/') ? trimmed : '$trimmed/';
}

/// Extracts an HTTP status code from [HttpException] messages if present.
int? parseHttpStatusFromError(Object error) {
  if (error is HttpException) {
    final m = RegExp(r'\b([45]\d{2})\b').firstMatch(error.message);
    if (m != null) return int.tryParse(m.group(1)!);
  }
  final m = RegExp(r'\bHTTP\s+([45]\d{2})\b', caseSensitive: false)
      .firstMatch(error.toString());
  return m != null ? int.tryParse(m.group(1)!) : null;
}
