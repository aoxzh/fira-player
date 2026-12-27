// Shared HTTP transport & SSRF guard for Peach-Mitao NSFW Online Source Adapters.
//
// Security invariants:
// - Explicit-call-only: ZERO background network requests on startup or when locked.
// - SSRF guard: allows only `http` / `https`, strictly rejects embedded userinfo,
//   link-local metadata (`169.254.0.0/16`, `fe80::/10`), and unspecified IPs
//   (`0.0.0.0`, `::`). Private LAN & loopback are rejected unless `allowLan` is
//   explicitly enabled on the source (e.g., self-hosted Peach server).
// - Bounded reads (`<= 5 MiB`, 15s timeout).
// - Credential header injection (`Authorization`, `Cookie`, `X-Token`, `X-Api-Key`)
//   is strictly scoped to the origin host and stripped on cross-host redirects.

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import 'nsfw_online_models.dart';
import 'nsfw_source_diagnostics.dart';
import 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar;

/// Maximum allowed HTTP response body size (5 MiB).
const int kNsfwMaxResponseBytes = 5 * 1024 * 1024;

/// Default connect & receive timeout (15 seconds).
const Duration kNsfwHttpTimeout = Duration(seconds: 15);

/// Maximum manual redirect hops per request.
const int kNsfwMaxRedirects = 5;

/// Parsed HTTP response passed between `NsfwHttpClient` and source adapters.
class NsfwHttpResponse {
  const NsfwHttpResponse({
    required this.statusCode,
    required this.body,
    required this.finalUri,
    this.headers = const {},
  });

  final int statusCode;
  final String body;
  final Uri finalUri;
  final Map<String, String> headers;
}

/// Mockable GET transport callback for deterministic unit & widget tests.
typedef NsfwHttpFetcher = Future<NsfwHttpResponse> Function(
  Uri uri, {
  Map<String, String> headers,
  bool allowLan,
});

/// Mockable multi-method transport callback (GET/POST/DELETE) for tests.
typedef NsfwHttpMethodFetcher = Future<NsfwHttpResponse> Function(
  String method,
  Uri uri, {
  Map<String, String> headers,
  Object? body,
  bool allowLan,
});

/// Validates URLs against SSRF, credential-leak, and LAN-boundary rules.
abstract final class NsfwSsrfGuard {
  /// Validates [uri] synchronously and throws [NsfwSourceFailure]
  /// (`NsfwSourceFailureCode.ssrfBlocked`) if disallowed.
  static Uri validateUri(Uri uri, {bool allowLan = false}) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.ssrfBlocked,
        message: 'Unsupported scheme "$scheme" (only http/https allowed).',
        host: uri.host,
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.ssrfBlocked,
        message: 'Embedded URL credentials (userinfo) are forbidden.',
        host: uri.host,
      );
    }
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.ssrfBlocked,
        message: 'URL host is empty.',
      );
    }

    // Always block link-local metadata & unspecified addresses regardless of allowLan.
    if (isAlwaysBlockedHost(host)) {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.ssrfBlocked,
        message: 'Host "$host" is blocked by SSRF metadata/unspecified guard.',
        host: host,
      );
    }

    // Block loopback and RFC1918 / local hosts unless `allowLan` is enabled.
    if (!allowLan && isPrivateOrLoopbackHost(host)) {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.ssrfBlocked,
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
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.ssrfBlocked,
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
      // 0.0.0.0/8 (unspecified / "this host")
      if (a == 0) return true;
      // 169.254.0.0/16 (link-local / cloud metadata)
      if (a == 169 && b == 254) return true;
      // 224.0.0.0/4 multicast & 240.0.0.0/4 reserved
      if (a >= 224) return true;
      return false;
    }
    if (ip.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final allZero = bytes.every((b) => b == 0);
      if (allZero) return true;
      // fe80::/10 link-local
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
      // ff00::/8 multicast
      if (bytes[0] == 0xff) return true;
      // IPv4-mapped IPv6 ::ffff:a.b.c.d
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
      if (a == 127) return true; // 127.0.0.0/8 loopback
      if (a == 10) return true; // 10.0.0.0/8 private
      if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
      if (a == 192 && b == 168) return true; // 192.168.0.0/16
      if (a == 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 CGNAT
      return false;
    }
    if (ip.type == InternetAddressType.IPv6 && bytes.length == 16) {
      // ::1 loopback
      final isLoopback =
          bytes.sublist(0, 15).every((b) => b == 0) && bytes[15] == 1;
      if (isLoopback) return true;
      // fc00::/7 Unique Local Address (ULA)
      if ((bytes[0] & 0xfe) == 0xfc) return true;
      // IPv4-mapped IPv6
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
      ...kSensitiveNsfwHeaderNames,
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

/// Shared bounded `dio` HTTP client with SSRF validation, host-scoped secret
/// injection, cross-host redirect scrubbing, and structured failure mapping.
class NsfwHttpClient {
  NsfwHttpClient({
    this.fetcher,
    this.methodFetcher,
    this.dio,
    this.cookieJar,
    this.maxBytes = kNsfwMaxResponseBytes,
    this.timeout = kNsfwHttpTimeout,
  });

  final NsfwHttpFetcher? fetcher;
  final NsfwHttpMethodFetcher? methodFetcher;
  final Dio? dio;
  final SurfSaveOriginCookieJar? cookieJar;
  final int maxBytes;
  final Duration timeout;

  Dio _ensureDio() =>
      dio ??
      Dio(
        BaseOptions(
          connectTimeout: timeout,
          receiveTimeout: timeout,
          sendTimeout: timeout,
          followRedirects: false,
          validateStatus: (_) => true,
          responseType: ResponseType.bytes,
        ),
      );

  /// Performs an explicit GET request with SSRF validation, credential scoping,
  /// cross-host redirect scrubbing, and bounded response reading.
  Future<NsfwHttpResponse> get(
    String rawUrl, {
    bool allowLan = false,
    Map<String, String> customHeaders = const {},
    NsfwSourceSecret? secret,
  }) => request(
    'GET',
    rawUrl,
    allowLan: allowLan,
    customHeaders: customHeaders,
    secret: secret,
  );

  /// Performs an explicit HTTP request (`GET` / `POST` / `DELETE`) with SSRF
  /// validation, credential scoping, cross-host redirect scrubbing, and bounded
  /// response reading.
  Future<NsfwHttpResponse> request(
    String method,
    String rawUrl, {
    Object? body,
    bool allowLan = false,
    Map<String, String> customHeaders = const {},
    NsfwSourceSecret? secret,
  }) async {
    final upperMethod = method.trim().toUpperCase();
    var currentUri = NsfwSsrfGuard.parseAndValidate(
      rawUrl,
      allowLan: allowLan,
    );
    final originUri = currentUri;

    final secretHeaders = secret?.buildCredentialHeaders() ?? const {};
    final jarCookie = cookieJar?.cookieForUrl(currentUri.toString());
    final jarUa = cookieJar?.userAgentForUrl(currentUri.toString());
    var activeHeaders = <String, String>{
      'User-Agent': jarUa ?? 'FiraPlayer/1.0',
      'Accept': 'application/json, text/plain, */*',
      if (body != null) 'Content-Type': 'application/json',
      ...customHeaders,
      if (jarCookie != null && jarCookie.isNotEmpty) 'Cookie': jarCookie,
      ...secretHeaders,
    };
    if (jarCookie != null &&
        jarCookie.isNotEmpty &&
        secretHeaders['Cookie'] != null &&
        secretHeaders['Cookie']!.trim().isNotEmpty) {
      activeHeaders['Cookie'] = '${secretHeaders['Cookie']}; $jarCookie';
    }

    for (var hop = 0; hop <= kNsfwMaxRedirects; hop++) {
      NsfwSsrfGuard.validateUri(currentUri, allowLan: allowLan);

      final response = await _performSingleHop(
        upperMethod,
        currentUri,
        headers: activeHeaders,
        requestBody: body,
        allowLan: allowLan,
      );

      final code = response.statusCode;
      if (code == 301 ||
          code == 302 ||
          code == 303 ||
          code == 307 ||
          code == 308) {
        final loc = _findHeader(response.headers, 'location');
        if (loc == null || loc.trim().isEmpty) {
          throw NsfwSourceFailure(
            code: NsfwSourceFailureCode.network,
            message: 'Redirect ($code) missing Location header.',
            statusCode: code,
            host: currentUri.host,
          );
        }
        if (hop == kNsfwMaxRedirects) {
          throw NsfwSourceFailure(
            code: NsfwSourceFailureCode.network,
            message: 'Too many redirects (>$kNsfwMaxRedirects).',
            statusCode: code,
            host: currentUri.host,
          );
        }
        final nextUri = currentUri.resolve(loc.trim());
        NsfwSsrfGuard.validateUri(nextUri, allowLan: allowLan);
        activeHeaders = NsfwSsrfGuard.sanitizeHeadersForRedirect(
          fromUri: originUri,
          toUri: nextUri,
          headers: activeHeaders,
          extraSecretHeaderNames: secretHeaders.keys.toSet(),
        );
        currentUri = nextUri;
        continue;
      }

      if (code >= 400) {
        throw classifyHttpStatus(
          code,
          host: currentUri.host,
          headers: response.headers,
          body: response.body,
          url: currentUri.toString(),
        );
      }
      if (utf8.encode(response.body).length > maxBytes) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.parseError,
          message: 'Response exceeded max allowed size ($maxBytes bytes).',
          statusCode: code,
          host: currentUri.host,
        );
      }
      return response;
    }

    throw NsfwSourceFailure(
      code: NsfwSourceFailureCode.network,
      message: 'Exhausted redirect hops.',
      host: currentUri.host,
    );
  }

  /// Explicit POST JSON request with SSRF validation and failure mapping.
  Future<dynamic> postJson(
    String rawUrl, {
    Object? body,
    bool allowLan = false,
    Map<String, String> customHeaders = const {},
    NsfwSourceSecret? secret,
  }) async {
    final resp = await request(
      'POST',
      rawUrl,
      body: body,
      allowLan: allowLan,
      customHeaders: customHeaders,
      secret: secret,
    );
    if (resp.body.trim().isEmpty) return const <String, dynamic>{};
    try {
      return jsonDecode(resp.body);
    } catch (e) {
      if (NsfwCfDetector.isCloudflareChallenge(
        statusCode: resp.statusCode,
        headers: resp.headers,
        body: resp.body,
      )) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.cloudflareChallenge,
          message:
              'Cloudflare human verification challenge on ${resp.finalUri.host}',
          statusCode: resp.statusCode,
          host: resp.finalUri.host,
          challengeUrl: resp.finalUri.toString(),
          cause: e,
        );
      }
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Failed to parse JSON response: $e',
        statusCode: resp.statusCode,
        host: resp.finalUri.host,
        cause: e,
      );
    }
  }

  /// Explicit DELETE request with SSRF validation and failure mapping.
  Future<NsfwHttpResponse> delete(
    String rawUrl, {
    bool allowLan = false,
    Map<String, String> customHeaders = const {},
    NsfwSourceSecret? secret,
  }) => request(
    'DELETE',
    rawUrl,
    allowLan: allowLan,
    customHeaders: customHeaders,
    secret: secret,
  );

  /// Convenience helper that decodes a JSON payload and classifies parse errors.
  Future<dynamic> getJson(
    String rawUrl, {
    bool allowLan = false,
    Map<String, String> customHeaders = const {},
    NsfwSourceSecret? secret,
  }) async {
    final resp = await get(
      rawUrl,
      allowLan: allowLan,
      customHeaders: customHeaders,
      secret: secret,
    );
    try {
      return jsonDecode(resp.body);
    } catch (e) {
      if (NsfwCfDetector.isCloudflareChallenge(
        statusCode: resp.statusCode,
        headers: resp.headers,
        body: resp.body,
      )) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.cloudflareChallenge,
          message:
              'Cloudflare human verification challenge on ${resp.finalUri.host}',
          statusCode: resp.statusCode,
          host: resp.finalUri.host,
          challengeUrl: resp.finalUri.toString(),
          cause: e,
        );
      }
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Failed to parse JSON response: $e',
        statusCode: resp.statusCode,
        host: resp.finalUri.host,
        cause: e,
      );
    }
  }

  Future<NsfwHttpResponse> _performSingleHop(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    Object? requestBody,
    required bool allowLan,
  }) async {
    if (methodFetcher != null) {
      try {
        return await methodFetcher!(
          method,
          uri,
          headers: headers,
          body: requestBody,
          allowLan: allowLan,
        );
      } on NsfwSourceFailure {
        rethrow;
      } catch (e) {
        throw classifyException(e, host: uri.host);
      }
    }
    if (fetcher != null && method == 'GET') {
      try {
        return await fetcher!(uri, headers: headers, allowLan: allowLan);
      } on NsfwSourceFailure {
        rethrow;
      } catch (e) {
        throw classifyException(e, host: uri.host);
      }
    }

    final dio = _ensureDio();
    try {
      final res = await dio.requestUri<List<int>>(
        uri,
        data: requestBody != null
            ? (requestBody is String ? requestBody : jsonEncode(requestBody))
            : null,
        options: Options(
          method: method,
          headers: headers,
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
      final status = res.statusCode ?? 0;
      final contentLenHeader = res.headers.value(Headers.contentLengthHeader);
      final declaredLen = int.tryParse(contentLenHeader ?? '');
      if (declaredLen != null && declaredLen > maxBytes) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.parseError,
          message:
              'Content-Length ($declaredLen) exceeds $maxBytes byte limit.',
          statusCode: status,
          host: uri.host,
        );
      }
      final rawBytes = res.data ?? const <int>[];
      if (rawBytes.length > maxBytes) {
        throw NsfwSourceFailure(
          code: NsfwSourceFailureCode.parseError,
          message:
              'Response body (${rawBytes.length} bytes) exceeds $maxBytes byte limit.',
          statusCode: status,
          host: uri.host,
        );
      }
      final flatHeaders = <String, String>{};
      res.headers.forEach((name, values) {
        if (values.isNotEmpty) flatHeaders[name] = values.join(', ');
      });
      final body = utf8.decode(rawBytes, allowMalformed: true);
      return NsfwHttpResponse(
        statusCode: status,
        body: body,
        finalUri: uri,
        headers: flatHeaders,
      );
    } on NsfwSourceFailure {
      rethrow;
    } on DioException catch (e) {
      throw classifyException(e, host: uri.host);
    } catch (e) {
      throw classifyException(e, host: uri.host);
    }
  }

  /// Classifies an HTTP >= 400 status into the Peach failure taxonomy,
  /// detecting Cloudflare human-verification challenges first.
  static NsfwSourceFailure classifyHttpStatus(
    int statusCode, {
    String? host,
    Map<String, String> headers = const {},
    String? body,
    String? url,
  }) {
    if (NsfwCfDetector.isCloudflareChallenge(
      statusCode: statusCode,
      headers: headers,
      body: body,
    )) {
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.cloudflareChallenge,
        message:
            'Cloudflare human verification required (HTTP $statusCode) on ${host ?? 'source'}',
        statusCode: statusCode,
        host: host,
        challengeUrl: url,
      );
    }
    final code = switch (statusCode) {
      401 || 403 => NsfwSourceFailureCode.authRequired,
      404 => NsfwSourceFailureCode.notFound,
      410 => NsfwSourceFailureCode.gone,
      429 => NsfwSourceFailureCode.rateLimited,
      451 => NsfwSourceFailureCode.geoRestricted,
      >= 500 && < 600 => NsfwSourceFailureCode.serverError,
      _ => NsfwSourceFailureCode.network,
    };
    return NsfwSourceFailure(
      code: code,
      message: 'HTTP $statusCode from ${host ?? 'source'}',
      statusCode: statusCode,
      host: host,
      challengeUrl: url,
    );
  }

  /// Classifies arbitrary Dio/Socket/TLS/DNS/Timeout/Format exceptions.
  static NsfwSourceFailure classifyException(
    Object error, {
    String? host,
    String? url,
  }) {
    if (error is NsfwSourceFailure) return error;
    if (error is FormatException) {
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: error.message,
        host: host,
        challengeUrl: url,
        cause: error,
      );
    }
    if (error is HandshakeException || error is TlsException) {
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.tlsError,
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
        return classifyHttpStatus(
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
        return NsfwSourceFailure(
          code: NsfwSourceFailureCode.tlsError,
          message: error.message ?? 'SSL/TLS certificate handshake failed.',
          host: host ?? error.requestOptions.uri.host,
          challengeUrl: url ?? error.requestOptions.uri.toString(),
          cause: error,
        );
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return NsfwSourceFailure(
          code: NsfwSourceFailureCode.timeout,
          message: 'Connection timed out.',
          host: host ?? error.requestOptions.uri.host,
          challengeUrl: url ?? error.requestOptions.uri.toString(),
          cause: error,
        );
      }
      final innerText = '${error.error ?? ''} ${error.message ?? ''}'
          .toLowerCase();
      if (_looksLikeDnsError(innerText)) {
        return NsfwSourceFailure(
          code: NsfwSourceFailureCode.dnsError,
          message: error.message ?? 'Failed host DNS lookup.',
          host: host ?? error.requestOptions.uri.host,
          challengeUrl: url ?? error.requestOptions.uri.toString(),
          cause: error,
        );
      }
      if (_looksLikeTlsError(innerText)) {
        return NsfwSourceFailure(
          code: NsfwSourceFailureCode.tlsError,
          message: error.message ?? 'TLS handshake error.',
          host: host ?? error.requestOptions.uri.host,
          challengeUrl: url ?? error.requestOptions.uri.toString(),
          cause: error,
        );
      }
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.network,
        message: error.message ?? 'Network transport error.',
        host: host ?? error.requestOptions.uri.host,
        challengeUrl: url ?? error.requestOptions.uri.toString(),
        cause: error,
      );
    }
    final text = error.toString().toLowerCase();
    if (_looksLikeTlsError(text)) {
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.tlsError,
        message: error.toString(),
        host: host,
        challengeUrl: url,
        cause: error,
      );
    }
    if (_looksLikeDnsError(text)) {
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.dnsError,
        message: error.toString(),
        host: host,
        challengeUrl: url,
        cause: error,
      );
    }
    if (text.contains('timeout') || text.contains('timed out')) {
      return NsfwSourceFailure(
        code: NsfwSourceFailureCode.timeout,
        message: error.toString(),
        host: host,
        challengeUrl: url,
        cause: error,
      );
    }
    return NsfwSourceFailure(
      code: NsfwSourceFailureCode.network,
      message: error.toString(),
      host: host,
      challengeUrl: url,
      cause: error,
    );
  }

  static bool _looksLikeDnsError(String lower) =>
      lower.contains('failed host lookup') ||
      lower.contains('no address associated with hostname') ||
      lower.contains('nodename nor servname') ||
      lower.contains('name or service not known') ||
      lower.contains('getaddrinfo') ||
      lower.contains('enotfound');

  static bool _looksLikeTlsError(String lower) =>
      lower.contains('handshakeexception') ||
      lower.contains('certificate_verify_failed') ||
      lower.contains('bad certificate') ||
      lower.contains('tlsexception') ||
      lower.contains('ssl handshake');

  static String? _findHeader(Map<String, String> headers, String key) {
    final target = key.toLowerCase();
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == target) return e.value;
    }
    return null;
  }
}
