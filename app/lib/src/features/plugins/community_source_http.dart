// Hardened SSRF guard and streaming-capped HTTP client for Community Source
// Bridge. Enforces http/https-only schemes, blocks private/loopback/link-local/
// cloud-metadata/IPv4-mapped-IPv6/ULA/zone-ID targets, re-validates every
// redirect hop (max 5), enforces a 10s timeout + streaming 4 MiB body cap, and
// never forwards FirePlayer NAS/server tokens or cookies.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Default network timeout for community feed & manifest requests.
const Duration kCommunityHttpTimeout = Duration(seconds: 10);

/// Hard streaming body cap (4 MiB) for untrusted community feed responses.
const int kCommunityMaxResponseBytes = 4 * 1024 * 1024;

/// Maximum redirect hops followed with per-hop SSRF re-validation.
const int kCommunityMaxRedirects = 5;

/// Structured error categories for [CommunitySourceException].
enum CommunitySourceErrorCode {
  unavailable,
  disclaimerRequired,
  ssrfBlocked,
  invalidUrl,
  redirectLimitExceeded,
  responseTooLarge,
  timeout,
  httpError,
  parseError,
}

/// Typed exception raised by Community Source Bridge network and service APIs.
class CommunitySourceException implements Exception {
  const CommunitySourceException(this.code, this.message);

  final CommunitySourceErrorCode code;
  final String message;

  @override
  String toString() => 'CommunitySourceException(${code.name}): $message';
}

/// DNS lookup signature injectable for deterministic SSRF tests.
typedef CommunityDnsLookup = Future<List<InternetAddress>> Function(String host);

/// Validated URI paired with the pre-resolved, SSRF-checked IP addresses to pin
/// during TCP/TLS connection establishment (eliminating DNS-rebinding TOCTOU).
class CommunityValidatedEndpoint {
  const CommunityValidatedEndpoint({
    required this.uri,
    required this.resolvedAddresses,
  });

  final Uri uri;
  final List<InternetAddress> resolvedAddresses;
}

/// Hardened SSRF & URL policy guard.
class CommunitySsrfGuard {
  CommunitySsrfGuard({
    CommunityDnsLookup? dnsLookup,
    this.allowLoopbackForTest = false,
  }) : _dnsLookup = dnsLookup ?? InternetAddress.lookup;

  final CommunityDnsLookup _dnsLookup;

  /// Test-only escape hatch allowing loopback targets for local fixture servers.
  final bool allowLoopbackForTest;

  /// Synchronous syntactic & literal-IP SSRF check (no DNS lookup).
  ///
  /// Rejects non-http(s) schemes, embedded credentials (`user:pass@`), IPv6
  /// zone IDs (`%`), reserved/local hostnames (`localhost`, `.local`,
  /// `.internal`, cloud metadata), obfuscated IP literals (decimal/hex/octal),
  /// and any non-public IPv4/IPv6 literal.
  static bool isStaticSafePublicUrl(String? rawUrl) {
    if (rawUrl == null) return false;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (authorityContainsZoneId(trimmed)) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    const staticGuard = _StaticPublicSsrfChecker();
    return staticGuard.checkSyntaxAndLiteral(uri) == null;
  }

  /// Parses and validates [rawUrl] against all SSRF rules (scheme, host, zone
  /// IDs, IP literals, and DNS resolution).
  Future<Uri> validateUrlString(String rawUrl) async =>
      (await validateAndResolveUrlString(rawUrl)).uri;

  /// Parses, validates, and resolves [rawUrl], returning the validated [Uri]
  /// alongside the pinned [InternetAddress] list for connection establishment.
  Future<CommunityValidatedEndpoint> validateAndResolveUrlString(
    String rawUrl,
  ) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.invalidUrl,
        'URL cannot be empty.',
      );
    }
    if (authorityContainsZoneId(trimmed)) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'IPv6 zone identifiers (%) are not permitted.',
      );
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.invalidUrl,
        'Malformed URL.',
      );
    }
    return validateAndResolveUri(uri);
  }

  /// Validates [uri] against all SSRF rules and resolves its hostname.
  Future<Uri> validateUri(Uri uri) async =>
      (await validateAndResolveUri(uri)).uri;

  /// Validates [uri] against all SSRF rules and returns the pinned
  /// [InternetAddress] list so the caller can connect without re-resolving DNS.
  Future<CommunityValidatedEndpoint> validateAndResolveUri(Uri uri) async {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'Only http and https schemes are allowed (got "$scheme").',
      );
    }
    if (uri.userInfo.isNotEmpty) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'Embedded URL credentials are not permitted.',
      );
    }
    if (!uri.hasAuthority || uri.host.trim().isEmpty) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.invalidUrl,
        'URL must specify a valid host.',
      );
    }
    if (uri.host.contains('%') ||
        uri.authority.contains('%') ||
        uri.host.toLowerCase().contains('%25')) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'Zone IDs (%) in host are not permitted.',
      );
    }

    var host = uri.host.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.isEmpty) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.invalidUrl,
        'URL host is empty.',
      );
    }

    if (_isBlockedHostname(host)) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'Host "$host" is blocked by SSRF policy.',
      );
    }

    if (looksLikeObfuscatedIpLiteral(host)) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'Obfuscated IP literal "$host" is blocked by SSRF policy.',
      );
    }

    final literalIp = InternetAddress.tryParse(host);
    if (literalIp != null) {
      if (isBlockedAddress(literalIp)) {
        throw CommunitySourceException(
          CommunitySourceErrorCode.ssrfBlocked,
          'IP address "${literalIp.address}" is blocked by SSRF policy.',
        );
      }
      return CommunityValidatedEndpoint(
        uri: uri,
        resolvedAddresses: List<InternetAddress>.unmodifiable([literalIp]),
      );
    }

    List<InternetAddress> resolved;
    try {
      resolved = await _dnsLookup(host);
    } catch (e) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.httpError,
        'DNS lookup failed for "$host": $e',
      );
    }
    if (resolved.isEmpty) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.httpError,
        'DNS lookup returned no addresses for "$host".',
      );
    }
    for (final addr in resolved) {
      if (isBlockedAddress(addr)) {
        throw CommunitySourceException(
          CommunitySourceErrorCode.ssrfBlocked,
          'Resolved address "${addr.address}" for "$host" is blocked by SSRF policy.',
        );
      }
    }
    return CommunityValidatedEndpoint(
      uri: uri,
      resolvedAddresses: List<InternetAddress>.unmodifiable(resolved),
    );
  }

  /// Checks whether [address] falls into any blocked loopback, private,
  /// link-local, metadata, ULA, or reserved range.
  bool isBlockedAddress(InternetAddress address) {
    final raw = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
      return _isBlockedIpv4Bytes(raw[0], raw[1], raw[2], raw[3]);
    }
    if (address.type == InternetAddressType.IPv6 && raw.length == 16) {
      return _isBlockedIpv6Bytes(raw);
    }
    return true;
  }

  bool _isBlockedHostname(String host) {
    if (host == 'localhost' || host.endsWith('.localhost')) {
      return !allowLoopbackForTest;
    }
    if (host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host == 'metadata' ||
        host == 'metadata.goog' ||
        host == 'metadata.google.internal' ||
        host.endsWith('.metadata.google.internal') ||
        host == 'instance-data') {
      return true;
    }
    return false;
  }

  bool _isBlockedIpv4Bytes(int a, int b, int c, int d) {
    if (a == 0) return true; // 0.0.0.0/8
    if (a == 10) return true; // RFC1918 10.0.0.0/8
    if (a == 100 && (b & 0xC0) == 64) return true; // RFC6598 CGNAT
    if (a == 127) return !allowLoopbackForTest; // Loopback 127.0.0.0/8
    if (a == 169 && b == 254) return true; // Link-local / cloud metadata
    if (a == 172 && b >= 16 && b <= 31) return true; // RFC1918 172.16.0.0/12
    if (a == 192 && b == 0 && c == 0) return true; // IETF protocol assignments
    if (a == 192 && b == 168) return true; // RFC1918 192.168.0.0/16
    if (a == 198 && (b == 18 || b == 19)) return true; // Benchmarking
    if (a >= 224) return true; // Multicast & reserved/broadcast
    return false;
  }

  bool _isBlockedIpv6Bytes(Uint8List b) {
    var allZero = true;
    for (var i = 0; i < 16; i++) {
      if (b[i] != 0) {
        allZero = false;
        break;
      }
    }
    if (allZero) return true; // ::

    var first15Zero = true;
    for (var i = 0; i < 15; i++) {
      if (b[i] != 0) {
        first15Zero = false;
        break;
      }
    }
    if (first15Zero && b[15] == 1) return !allowLoopbackForTest; // ::1

    var first10Zero = true;
    for (var i = 0; i < 10; i++) {
      if (b[i] != 0) {
        first10Zero = false;
        break;
      }
    }
    // IPv4-mapped ::ffff:0:0/96
    if (first10Zero && b[10] == 0xFF && b[11] == 0xFF) {
      return _isBlockedIpv4Bytes(b[12], b[13], b[14], b[15]);
    }
    // Deprecated IPv4-compatible ::/96
    if (first10Zero && b[10] == 0 && b[11] == 0) {
      return _isBlockedIpv4Bytes(b[12], b[13], b[14], b[15]);
    }
    // NAT64 64:ff9b::/96 & 64:ff9b:1::/48
    if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xFF && b[3] == 0x9B) {
      return _isBlockedIpv4Bytes(b[12], b[13], b[14], b[15]);
    }
    // 6to4 2002::/16
    if (b[0] == 0x20 && b[1] == 0x02) {
      return _isBlockedIpv4Bytes(b[2], b[3], b[4], b[5]);
    }
    // AWS EC2 IPv6 metadata fd00:ec2::/32
    if (b[0] == 0xFD && b[1] == 0x00 && b[2] == 0x0E && b[3] == 0xC2) {
      return true;
    }
    if ((b[0] & 0xFE) == 0xFC) return true; // ULA fc00::/7
    if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) return true; // Link-local fe80::/10
    if (b[0] == 0xFE && (b[1] & 0xC0) == 0xC0) return true; // Site-local fec0::/10
    if (b[0] == 0xFF) return true; // Multicast ff00::/8
    return false;
  }

  /// Returns `true` if the authority section of [rawUrl] contains a `%`
  /// (IPv6 zone identifier or percent-encoded zone ID).
  static bool authorityContainsZoneId(String rawUrl) {
    final schemeIdx = rawUrl.indexOf('://');
    if (schemeIdx < 0) return false;
    final rest = rawUrl.substring(schemeIdx + 3);
    final endAuthority = rest.indexOf(RegExp(r'[/?#]'));
    final authority = endAuthority < 0 ? rest : rest.substring(0, endAuthority);
    return authority.contains('%');
  }

  /// Returns `true` if [host] is an obfuscated IPv4 literal (integer, hex,
  /// short dotted form, or octal/hex octet).
  static bool looksLikeObfuscatedIpLiteral(String host) {
    if (RegExp(r'^\d+$').hasMatch(host)) return true;
    if (RegExp(r'^0x[0-9a-f]+$').hasMatch(host)) return true;
    final parts = host.split('.');
    if (parts.length >= 2 &&
        parts.length <= 4 &&
        parts.every((p) => RegExp(r'^(0x[0-9a-f]+|\d+)$').hasMatch(p))) {
      if (parts.length != 4) return true;
      for (final p in parts) {
        if (p.startsWith('0x') || (p.length > 1 && p.startsWith('0'))) {
          return true;
        }
      }
    }
    return false;
  }
}

class _StaticPublicSsrfChecker {
  const _StaticPublicSsrfChecker();

  String? checkSyntaxAndLiteral(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return 'scheme';
    if (uri.userInfo.isNotEmpty) return 'userinfo';
    if (!uri.hasAuthority || uri.host.trim().isEmpty) return 'host';
    if (uri.host.contains('%') ||
        uri.authority.contains('%') ||
        uri.host.toLowerCase().contains('%25')) {
      return 'zone';
    }
    var host = uri.host.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.isEmpty) return 'host';
    final guard = CommunitySsrfGuard();
    if (guard._isBlockedHostname(host)) return 'hostname';
    if (CommunitySsrfGuard.looksLikeObfuscatedIpLiteral(host)) {
      return 'obfuscated_ip';
    }
    final literalIp = InternetAddress.tryParse(host);
    if (literalIp != null && guard.isBlockedAddress(literalIp)) {
      return 'ip';
    }
    return null;
  }
}

/// Creates a [ConnectionTask] pinned directly to [pinnedAddresses] without any
/// secondary DNS lookup, preserving the original [targetUri.host] for HTTP
/// `Host` header and TLS SNI / X.509 certificate validation.
Future<ConnectionTask<Socket>> createPinnedConnectionTask({
  required Uri targetUri,
  required List<InternetAddress> pinnedAddresses,
  required Duration timeout,
}) async {
  if (pinnedAddresses.isEmpty) {
    throw const SocketException('No validated IP addresses available.');
  }
  final isHttps = targetUri.scheme.toLowerCase() == 'https';
  final port = targetUri.hasPort ? targetUri.port : (isHttps ? 443 : 80);
  var cancelled = false;
  ConnectionTask<Socket>? activeTcpTask;

  Future<Socket> connect() async {
    Object? lastError;
    for (final addr in pinnedAddresses) {
      if (cancelled) {
        throw const SocketException('Connection attempt cancelled.');
      }
      try {
        final tcpTask = await Socket.startConnect(addr, port);
        activeTcpTask = tcpTask;
        if (cancelled) {
          tcpTask.cancel();
          throw const SocketException('Connection attempt cancelled.');
        }
        final rawSocket = await tcpTask.socket.timeout(timeout);
        if (cancelled) {
          rawSocket.destroy();
          throw const SocketException('Connection attempt cancelled.');
        }
        if (!isHttps) {
          return rawSocket;
        }
        try {
          return await SecureSocket.secure(
            rawSocket,
            host: targetUri.host,
          ).timeout(timeout);
        } catch (e) {
          rawSocket.destroy();
          rethrow;
        }
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ??
        const SocketException('Failed to connect to pinned address.');
  }

  return ConnectionTask.fromSocket<Socket>(connect(), () {
    cancelled = true;
    activeTcpTask?.cancel();
  });
}

/// Low-level HTTP response stream returned by [CommunityHttpTransport].
class CommunityHttpRawResponse {
  const CommunityHttpRawResponse({
    required this.statusCode,
    required this.headers,
    required this.byteStream,
    this.contentLength = -1,
    this.remoteAddress,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Stream<List<int>> byteStream;
  final int contentLength;
  final InternetAddress? remoteAddress;
}

/// Injectable single-hop HTTP transport (must NOT auto-follow redirects).
typedef CommunityHttpTransport = Future<CommunityHttpRawResponse> Function(
  Uri uri, {
  required Map<String, String> headers,
  required Duration timeout,
});

/// Hardened HTTP client enforcing SSRF validation + IP-pinned TCP/TLS sockets
/// on every redirect hop, strict 10s timeout, streaming 4 MiB body cap, and
/// zero credential/cookie forwarding.
class CommunityHardenedHttpClient {
  CommunityHardenedHttpClient({
    CommunitySsrfGuard? ssrfGuard,
    CommunityHttpTransport? transport,
    bool? requireRemoteAddress,
    this.timeout = kCommunityHttpTimeout,
    this.maxResponseBytes = kCommunityMaxResponseBytes,
    this.maxRedirects = kCommunityMaxRedirects,
  }) : ssrfGuard = ssrfGuard ?? CommunitySsrfGuard(),
       _customTransport = transport,
       _requireRemoteAddress = requireRemoteAddress ?? (transport == null);

  final CommunitySsrfGuard ssrfGuard;
  final CommunityHttpTransport? _customTransport;
  final bool _requireRemoteAddress;
  final Duration timeout;
  final int maxResponseBytes;
  final int maxRedirects;

  static const Map<String, String> _safeHeaders = {
    'User-Agent': 'FiraPlayer-CommunityBridge/1.0',
    'Accept': 'application/json, application/xml, text/xml;q=0.9, */*;q=0.5',
  };

  static const Map<String, String> _safeImageHeaders = {
    'User-Agent': 'FiraPlayer-CommunityBridge/1.0',
    'Accept': 'image/webp, image/png, image/jpeg, image/*;q=0.8',
  };

  /// Performs a hardened GET request returning the UTF-8 decoded body string.
  Future<String> getText(String rawUrl) async {
    final bytes = await _getRawBytes(
      rawUrl,
      baseHeaders: _safeHeaders,
      byteLimit: maxResponseBytes,
    );
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Performs a hardened GET request returning raw response bytes (used for
  /// SSRF-safe community poster images with pinned IP & per-hop redirect guard).
  Future<Uint8List> getBytes(
    String rawUrl, {
    int? maxBytes,
  }) {
    final limit = maxBytes != null && maxBytes > 0 && maxBytes < maxResponseBytes
        ? maxBytes
        : maxResponseBytes;
    return _getRawBytes(
      rawUrl,
      baseHeaders: _safeImageHeaders,
      byteLimit: limit,
    );
  }

  Future<Uint8List> _getRawBytes(
    String rawUrl, {
    required Map<String, String> baseHeaders,
    required int byteLimit,
  }) async {
    var currentEndpoint = await ssrfGuard.validateAndResolveUrlString(rawUrl);
    final deadline = DateTime.now().add(timeout);

    for (var hop = 0; hop <= maxRedirects; hop++) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        throw const CommunitySourceException(
          CommunitySourceErrorCode.timeout,
          'Request timed out.',
        );
      }

      // Isolated neutral headers on every hop: never forward Cookie or
      // Authorization headers or any FirePlayer NAS/server tokens.
      final headers = Map<String, String>.unmodifiable(baseHeaders);
      final responseFuture = _customTransport != null
          ? _customTransport(
              currentEndpoint.uri,
              headers: headers,
              timeout: remaining,
            )
          : _pinnedIoTransport(
              currentEndpoint,
              headers: headers,
              timeout: remaining,
            );
      final response = await responseFuture.timeout(
        remaining,
        onTimeout: () => throw const CommunitySourceException(
          CommunitySourceErrorCode.timeout,
          'Request timed out while waiting for response.',
        ),
      );

      final remoteAddr = response.remoteAddress;
      if (remoteAddr == null) {
        if (_requireRemoteAddress) {
          await _drainSafely(response.byteStream);
          throw const CommunitySourceException(
            CommunitySourceErrorCode.ssrfBlocked,
            'Unable to verify connected peer address (failed closed).',
          );
        }
      } else if (ssrfGuard.isBlockedAddress(remoteAddr)) {
        await _drainSafely(response.byteStream);
        throw CommunitySourceException(
          CommunitySourceErrorCode.ssrfBlocked,
          'Connected peer "${remoteAddr.address}" is blocked by SSRF policy.',
        );
      }

      if (_isRedirectStatus(response.statusCode)) {
        await _drainSafely(response.byteStream);
        if (hop >= maxRedirects) {
          throw CommunitySourceException(
            CommunitySourceErrorCode.redirectLimitExceeded,
            'Exceeded maximum of $maxRedirects redirect hops.',
          );
        }
        final location = _headerLookup(response.headers, 'location')?.trim();
        if (location == null || location.isEmpty) {
          throw CommunitySourceException(
            CommunitySourceErrorCode.httpError,
            'Redirect response (${response.statusCode}) missing Location header.',
          );
        }
        currentEndpoint = location.contains('://')
            ? await ssrfGuard.validateAndResolveUrlString(location)
            : await ssrfGuard.validateAndResolveUri(
                currentEndpoint.uri.resolve(location),
              );
        continue;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _drainSafely(response.byteStream);
        throw CommunitySourceException(
          CommunitySourceErrorCode.httpError,
          'Remote source returned HTTP ${response.statusCode}.',
        );
      }

      if (response.contentLength > byteLimit) {
        await _drainSafely(response.byteStream);
        throw CommunitySourceException(
          CommunitySourceErrorCode.responseTooLarge,
          'Response Content-Length (${response.contentLength} bytes) exceeds $byteLimit byte limit.',
        );
      }

      return _readBoundedBytes(
        response.byteStream,
        deadline: deadline,
        byteLimit: byteLimit,
      );
    }

    throw CommunitySourceException(
      CommunitySourceErrorCode.redirectLimitExceeded,
      'Exceeded maximum of $maxRedirects redirect hops.',
    );
  }

  Future<Uint8List> _readBoundedBytes(
    Stream<List<int>> byteStream, {
    required DateTime deadline,
    required int byteLimit,
  }) async {
    final builder = BytesBuilder(copy: false);
    var totalBytes = 0;
    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> sub;

    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.timeout,
        'Request timed out before body read.',
      );
    }

    final timer = Timer(remaining, () {
      if (!completer.isCompleted) {
        unawaited(sub.cancel());
        completer.completeError(
          const CommunitySourceException(
            CommunitySourceErrorCode.timeout,
            'Response body read timed out.',
          ),
        );
      }
    });

    sub = byteStream.listen(
      (chunk) {
        totalBytes += chunk.length;
        if (totalBytes > byteLimit) {
          timer.cancel();
          unawaited(sub.cancel());
          if (!completer.isCompleted) {
            completer.completeError(
              CommunitySourceException(
                CommunitySourceErrorCode.responseTooLarge,
                'Streaming response exceeded $byteLimit byte limit.',
              ),
            );
          }
          return;
        }
        builder.add(chunk);
      },
      onError: (Object error, StackTrace stack) {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.completeError(
            CommunitySourceException(
              CommunitySourceErrorCode.httpError,
              'Error reading response body: $error',
            ),
            stack,
          );
        }
      },
      onDone: () {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  static bool _isRedirectStatus(int code) =>
      code == 301 || code == 302 || code == 303 || code == 307 || code == 308;

  static String? _headerLookup(Map<String, String> headers, String name) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  static Future<void> _drainSafely(Stream<List<int>> stream) async {
    try {
      final sub = stream.listen((_) {}, onError: (_, _) {});
      unawaited(sub.cancel().catchError((Object _) {}));
    } catch (_) {}
  }

  static Future<CommunityHttpRawResponse> _pinnedIoTransport(
    CommunityValidatedEndpoint endpoint, {
    required Map<String, String> headers,
    required Duration timeout,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 2)
      ..autoUncompress = true;
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory =
        (Uri targetUri, String? proxyHost, int? proxyPort) {
          return createPinnedConnectionTask(
            targetUri: targetUri,
            pinnedAddresses: endpoint.resolvedAddresses,
            timeout: timeout,
          );
        };
    try {
      final request = await client.getUrl(endpoint.uri).timeout(timeout);
      request.followRedirects = false;
      request.persistentConnection = false;
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);

      final normalizedHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isNotEmpty) {
          normalizedHeaders[name.toLowerCase()] = values.join(', ');
        }
      });

      final controller = StreamController<List<int>>();
      late final StreamSubscription<List<int>> sub;
      sub = response.listen(
        controller.add,
        onError: (Object e, StackTrace st) {
          controller.addError(e, st);
          client.close(force: true);
        },
        onDone: () {
          unawaited(controller.close());
          client.close(force: true);
        },
      );
      controller.onCancel = () async {
        client.close(force: true);
        await sub.cancel();
      };

      return CommunityHttpRawResponse(
        statusCode: response.statusCode,
        headers: normalizedHeaders,
        byteStream: controller.stream,
        contentLength: response.contentLength,
        remoteAddress: response.connectionInfo?.remoteAddress,
      );
    } on TimeoutException {
      client.close(force: true);
      throw const CommunitySourceException(
        CommunitySourceErrorCode.timeout,
        'Connection timed out.',
      );
    } catch (e) {
      client.close(force: true);
      if (e is CommunitySourceException) rethrow;
      throw CommunitySourceException(
        CommunitySourceErrorCode.httpError,
        'Network error: $e',
      );
    }
  }
}
