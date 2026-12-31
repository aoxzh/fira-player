// Shared outbound HTTP SSRF guard, passive Cloudflare / anti-bot detector,
// structured web failure taxonomy, and WebView cookie header utilities.
//
// Reused by BOTH general Offline Downloads Web Sniffer and isolated NSFW Hub
// (zero duplicated IP/SSRF/CF-marker/cookie logic).
//
// Safety invariant: Detection is strictly passive. FirePlayer NEVER solves,
// clicks through, computes, or bypasses CAPTCHA / Turnstile challenges.

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:webview_flutter/webview_flutter.dart' show WebViewCookie;

/// Maximum manual redirect hops permitted per guarded web request.
const int kWebMaxRedirects = 5;

/// Sensitive credential header names stripped on export and cross-origin redirects.
const Set<String> kSensitiveWebHeaderNames = {
  'authorization',
  'cookie',
  'x-token',
  'x-api-key',
  'api-key',
  'proxy-authorization',
};

/// Structured failure taxonomy shared across web sniffing and online source HTTP calls.
enum WebFailureCode {
  cloudflareChallenge,
  authRequired,
  rateLimited,
  geoRestricted,
  notFound,
  gone,
  emptyStream,
  parseError,
  dnsError,
  tlsError,
  timeout,
  serverError,
  ssrfBlocked,
  network,
}

/// Typed outbound web request failure with classification and optional HTTP metadata.
@immutable
class WebRequestFailure implements Exception {
  const WebRequestFailure({
    required this.code,
    required this.message,
    this.statusCode,
    this.host,
    this.challengeUrl,
    this.cause,
  });

  final WebFailureCode code;
  final String message;
  final int? statusCode;
  final String? host;
  final String? challengeUrl;
  final Object? cause;

  bool get isCloudflareChallenge =>
      code == WebFailureCode.cloudflareChallenge;

  @override
  String toString() =>
      'WebRequestFailure(${code.name}${statusCode != null ? ' HTTP $statusCode' : ''}: $message)';
}

/// Passive detector for Cloudflare / anti-bot human verification interstitials
/// and Cloudflare origin-outage status codes (HTTP 520–530).
abstract final class WebCfDetector {
  static const List<String> _strongBodyMarkers = <String>[
    'cdn-cgi/challenge-platform',
    'cdn-cgi/l/chk_jschl',
    '_cf_chl_opt',
    'window._cf_chl',
    'cf-chl-bypass',
    'cf-chl-widget',
    'challenges.cloudflare.com/turnstile',
    'cf-turnstile',
    'attention required! | cloudflare',
    'checking your browser before accessing',
    '<title>just a moment...',
    '<title>just a moment',
  ];

  static const List<String> _contextualBodyMarkers = <String>[
    'just a moment',
    'enable javascript and cookies to continue',
    'verify you are human',
    'ddos protection by cloudflare',
    'cloudflare ray id',
    'performance & security by cloudflare',
    'human verification',
  ];

  /// Case-insensitive lookup in a flat HTTP header map.
  static String? findHeaderIgnoreCase(Map<String, String> headers, String key) {
    final target = key.trim().toLowerCase();
    for (final e in headers.entries) {
      if (e.key.trim().toLowerCase() == target) return e.value;
    }
    return null;
  }

  /// True for Cloudflare origin-down / unreachable status codes (`520..530`).
  static bool isCloudflareOriginOutageStatus(int? statusCode) =>
      statusCode != null && statusCode >= 520 && statusCode <= 530;

  /// Returns true when the HTTP response represents a Cloudflare or anti-bot
  /// human-verification interstitial that the user can complete manually.
  static bool isCloudflareChallenge({
    int? statusCode,
    Map<String, String> headers = const {},
    String? body,
  }) {
    if (isCloudflareOriginOutageStatus(statusCode)) return false;

    final cfMitigated = findHeaderIgnoreCase(
      headers,
      'cf-mitigated',
    )?.toLowerCase();
    if (cfMitigated != null && cfMitigated.contains('challenge')) {
      return true;
    }

    final lowerBody = (body ?? '').toLowerCase();
    if (lowerBody.isEmpty) return false;

    for (final marker in _strongBodyMarkers) {
      if (lowerBody.contains(marker)) return true;
    }

    final server = findHeaderIgnoreCase(headers, 'server')?.toLowerCase() ?? '';
    final hasCfHeader =
        server.contains('cloudflare') ||
        findHeaderIgnoreCase(headers, 'cf-ray') != null;
    final isChallengeStatus =
        statusCode == 403 || statusCode == 503 || statusCode == 429;
    if (isChallengeStatus || hasCfHeader) {
      for (final marker in _contextualBodyMarkers) {
        if (lowerBody.contains(marker)) return true;
      }
    }
    return false;
  }
}

/// Validates outbound URLs against SSRF, embedded-userinfo, and LAN-boundary rules.
abstract final class WebSsrfGuard {
  /// Validates [uri] synchronously and throws [WebRequestFailure]
  /// (`WebFailureCode.ssrfBlocked`) if disallowed.
  static Uri validateUri(Uri uri, {bool allowLan = false}) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw WebRequestFailure(
        code: WebFailureCode.ssrfBlocked,
        message: 'Unsupported scheme "$scheme" (only http/https allowed).',
        host: uri.host,
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw WebRequestFailure(
        code: WebFailureCode.ssrfBlocked,
        message: 'Embedded URL credentials (userinfo) are forbidden.',
        host: uri.host,
      );
    }
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) {
      throw const WebRequestFailure(
        code: WebFailureCode.ssrfBlocked,
        message: 'URL host is empty.',
      );
    }

    if (isAlwaysBlockedHost(host)) {
      throw WebRequestFailure(
        code: WebFailureCode.ssrfBlocked,
        message: 'Host "$host" is blocked by SSRF metadata/unspecified guard.',
        host: host,
      );
    }

    if (!allowLan && isPrivateOrLoopbackHost(host)) {
      throw WebRequestFailure(
        code: WebFailureCode.ssrfBlocked,
        message:
            'Host "$host" is a LAN/loopback address; enable "Allow LAN" on this source to permit it.',
        host: host,
      );
    }

    return uri;
  }

  /// Validates a raw URL string and returns the parsed [Uri].
  static Uri parseAndValidate(String rawUrl, {bool allowLan = false}) {
    final trimmed = rawUrl.trim();
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasScheme) {
      throw WebRequestFailure(
        code: WebFailureCode.ssrfBlocked,
        message: 'Invalid URL "$trimmed".',
      );
    }
    return validateUri(parsed, allowLan: allowLan);
  }

  /// Returns true for link-local metadata (`169.254.0.0/16`, `fe80::/10`),
  /// unspecified (`0.0.0.0`, `::`), or cloud metadata hostnames.
  static bool isAlwaysBlockedHost(String rawHost) {
    final host = _stripBrackets(rawHost.trim().toLowerCase());
    if (host == '0.0.0.0' ||
        host == '::' ||
        host == '0:0:0:0:0:0:0:0' ||
        host == 'metadata.google.internal' ||
        host == 'metadata.goog') {
      return true;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip != null) {
      return _isAlwaysBlockedAddress(ip);
    }
    return false;
  }

  /// Returns true for loopback, RFC1918 private networks, CGNAT, ULA IPv6,
  /// `localhost`, or `.local` mDNS hostnames.
  static bool isPrivateOrLoopbackHost(String rawHost) {
    final host = _stripBrackets(rawHost.trim().toLowerCase());
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local')) {
      return true;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip != null) {
      return _isPrivateOrLoopbackAddress(ip);
    }
    return false;
  }

  static bool _isAlwaysBlockedAddress(InternetAddress ip) {
    final bytes = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0];
      final b = bytes[1];
      if (a == 0) return true;
      if (a == 169 && b == 254) return true;
      if (a >= 224) return true;
      return false;
    }
    if (ip.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final allZero = bytes.every((b) => b == 0);
      if (allZero) return true;
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
      if (bytes[0] == 0xff) return true;
      final isV4Mapped =
          bytes.sublist(0, 10).every((b) => b == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      if (isV4Mapped) {
        final v4 = InternetAddress.fromRawAddress(
          bytes.sublist(12, 16),
          type: InternetAddressType.IPv4,
        );
        return _isAlwaysBlockedAddress(v4);
      }
    }
    return false;
  }

  static bool _isPrivateOrLoopbackAddress(InternetAddress ip) {
    final bytes = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0];
      final b = bytes[1];
      if (a == 127) return true;
      if (a == 10) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 192 && b == 168) return true;
      if (a == 100 && b >= 64 && b <= 127) return true;
      return false;
    }
    if (ip.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final isLoopback =
          bytes.sublist(0, 15).every((b) => b == 0) && bytes[15] == 1;
      if (isLoopback) return true;
      if ((bytes[0] & 0xfe) == 0xfc) return true;
      final isV4Mapped =
          bytes.sublist(0, 10).every((b) => b == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      if (isV4Mapped) {
        final v4 = InternetAddress.fromRawAddress(
          bytes.sublist(12, 16),
          type: InternetAddressType.IPv4,
        );
        return _isPrivateOrLoopbackAddress(v4);
      }
    }
    return false;
  }

  /// Strips sensitive credential headers when redirecting across origin boundaries.
  static Map<String, String> sanitizeHeadersForRedirect({
    required Uri fromUri,
    required Uri toUri,
    required Map<String, String> headers,
    Set<String> extraSecretHeaderNames = const {},
  }) {
    final sameOrigin =
        fromUri.scheme.toLowerCase() == toUri.scheme.toLowerCase() &&
        fromUri.host.toLowerCase() == toUri.host.toLowerCase() &&
        fromUri.port == toUri.port;
    if (sameOrigin) return Map<String, String>.from(headers);

    final blocked = {
      ...kSensitiveWebHeaderNames,
      for (final h in extraSecretHeaderNames) h.trim().toLowerCase(),
    };
    final out = <String, String>{};
    for (final e in headers.entries) {
      if (blocked.contains(e.key.trim().toLowerCase())) continue;
      out[e.key] = e.value;
    }
    return out;
  }

  static String _stripBrackets(String host) =>
      (host.startsWith('[') && host.endsWith(']'))
      ? host.substring(1, host.length - 1)
      : host;
}

/// Classifies an HTTP >= 400 status into [WebRequestFailure], detecting
/// Cloudflare human-verification challenges first.
WebRequestFailure classifyWebHttpStatus(
  int statusCode, {
  String? host,
  Map<String, String> headers = const {},
  String? body,
  String? url,
}) {
  if (WebCfDetector.isCloudflareChallenge(
    statusCode: statusCode,
    headers: headers,
    body: body,
  )) {
    return WebRequestFailure(
      code: WebFailureCode.cloudflareChallenge,
      message:
          'Cloudflare human verification required (HTTP $statusCode) on ${host ?? 'source'}',
      statusCode: statusCode,
      host: host,
      challengeUrl: url,
    );
  }
  final code = switch (statusCode) {
    401 || 403 => WebFailureCode.authRequired,
    404 => WebFailureCode.notFound,
    410 => WebFailureCode.gone,
    429 => WebFailureCode.rateLimited,
    451 => WebFailureCode.geoRestricted,
    >= 500 && < 600 => WebFailureCode.serverError,
    _ => WebFailureCode.network,
  };
  return WebRequestFailure(
    code: code,
    message: 'HTTP $statusCode from ${host ?? 'source'}',
    statusCode: statusCode,
    host: host,
    challengeUrl: url,
  );
}

/// Classifies arbitrary Dio/Socket/TLS/DNS/Timeout/Format exceptions.
WebRequestFailure classifyWebException(
  Object error, {
  String? host,
  String? url,
}) {
  if (error is WebRequestFailure) return error;
  if (error is FormatException) {
    return WebRequestFailure(
      code: WebFailureCode.parseError,
      message: error.message,
      host: host,
      challengeUrl: url,
      cause: error,
    );
  }
  if (error is HandshakeException || error is TlsException) {
    return WebRequestFailure(
      code: WebFailureCode.tlsError,
      message: error.toString(),
      host: host,
      challengeUrl: url,
      cause: error,
    );
  }
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (status != null && status >= 400) {
      final flatHeaders = <String, String>{};
      error.response?.headers.forEach((name, values) {
        if (values.isNotEmpty) flatHeaders[name] = values.join(', ');
      });
      final rawData = error.response?.data;
      final body = rawData is String
          ? rawData
          : (rawData is List<int>
                ? utf8.decode(rawData, allowMalformed: true)
                : null);
      return classifyWebHttpStatus(
        status,
        host: host ?? error.requestOptions.uri.host,
        headers: flatHeaders,
        body: body,
        url: url ?? error.requestOptions.uri.toString(),
      );
    }
    if (error.type == DioExceptionType.badCertificate ||
        error.error is HandshakeException ||
        error.error is TlsException) {
      return WebRequestFailure(
        code: WebFailureCode.tlsError,
        message: error.message ?? 'SSL/TLS certificate handshake failed.',
        host: host ?? error.requestOptions.uri.host,
        challengeUrl: url ?? error.requestOptions.uri.toString(),
        cause: error,
      );
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return WebRequestFailure(
        code: WebFailureCode.timeout,
        message: 'Connection timed out.',
        host: host ?? error.requestOptions.uri.host,
        challengeUrl: url ?? error.requestOptions.uri.toString(),
        cause: error,
      );
    }
    final innerText = '${error.error ?? ''} ${error.message ?? ''}'
        .toLowerCase();
    if (_looksLikeDnsError(innerText)) {
      return WebRequestFailure(
        code: WebFailureCode.dnsError,
        message: error.message ?? 'Failed host DNS lookup.',
        host: host ?? error.requestOptions.uri.host,
        challengeUrl: url ?? error.requestOptions.uri.toString(),
        cause: error,
      );
    }
    if (_looksLikeTlsError(innerText)) {
      return WebRequestFailure(
        code: WebFailureCode.tlsError,
        message: error.message ?? 'TLS handshake error.',
        host: host ?? error.requestOptions.uri.host,
        challengeUrl: url ?? error.requestOptions.uri.toString(),
        cause: error,
      );
    }
    return WebRequestFailure(
      code: WebFailureCode.network,
      message: error.message ?? 'Network transport error.',
      host: host ?? error.requestOptions.uri.host,
      challengeUrl: url ?? error.requestOptions.uri.toString(),
      cause: error,
    );
  }
  final text = error.toString().toLowerCase();
  if (_looksLikeTlsError(text)) {
    return WebRequestFailure(
      code: WebFailureCode.tlsError,
      message: error.toString(),
      host: host,
      challengeUrl: url,
      cause: error,
    );
  }
  if (_looksLikeDnsError(text)) {
    return WebRequestFailure(
      code: WebFailureCode.dnsError,
      message: error.toString(),
      host: host,
      challengeUrl: url,
      cause: error,
    );
  }
  if (text.contains('timeout') || text.contains('timed out')) {
    return WebRequestFailure(
      code: WebFailureCode.timeout,
      message: error.toString(),
      host: host,
      challengeUrl: url,
      cause: error,
    );
  }
  return WebRequestFailure(
    code: WebFailureCode.network,
    message: error.toString(),
    host: host,
    challengeUrl: url,
    cause: error,
  );
}

bool _looksLikeDnsError(String lower) =>
    lower.contains('failed host lookup') ||
    lower.contains('no address associated with hostname') ||
    lower.contains('nodename nor servname') ||
    lower.contains('name or service not known') ||
    lower.contains('getaddrinfo') ||
    lower.contains('enotfound');

bool _looksLikeTlsError(String lower) =>
    lower.contains('handshakeexception') ||
    lower.contains('certificate_verify_failed') ||
    lower.contains('bad certificate') ||
    lower.contains('tlsexception') ||
    lower.contains('ssl handshake');

/// Safely unquotes string values returned by WebView JS execution bridges.
String? decodeWebViewJsString(Object? raw) {
  if (raw == null) return null;
  var text = raw.toString().trim();
  if (text.isEmpty || text == 'null' || text == 'undefined') return null;
  if (text.length >= 2 &&
      ((text.startsWith('"') && text.endsWith('"')) ||
          (text.startsWith("'") && text.endsWith("'")))) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is String) text = decoded.trim();
    } catch (_) {
      text = text.substring(1, text.length - 1).trim();
    }
  }
  return text.isEmpty ? null : text;
}

/// Formats native `webview_flutter` [WebViewCookie] entries (including `HttpOnly`)
/// into an HTTP `Cookie` header string.
String? formatMobileWebViewCookies(Iterable<WebViewCookie> cookies) {
  final pairs = <String, String>{};
  for (final c in cookies) {
    final name = c.name.trim();
    if (name.isEmpty) continue;
    pairs[name] = c.value.trim();
  }
  if (pairs.isEmpty) return null;
  return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// Merges multiple `Cookie` header strings, letting later entries override duplicates.
String? mergeWebViewCookieHeaders(Iterable<String?> headers) {
  final merged = <String, String>{};
  for (final raw in headers) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) continue;
    for (final segment in trimmed.split(';')) {
      final pair = segment.trim();
      if (pair.isEmpty) continue;
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final key = pair.substring(0, eq).trim();
      final val = pair.substring(eq + 1).trim();
      if (key.isNotEmpty) merged[key] = val;
    }
  }
  if (merged.isEmpty) return null;
  return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
}
