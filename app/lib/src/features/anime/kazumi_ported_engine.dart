// Direct port of Predidit/Kazumi production rule engine primitives:
// - `KazumiDioClient`: Dio + CookieJar + randomized browser UA / Accept-Language
//   + `cf-mitigated` Cloudflare challenge detection + POST form/JSON support
// - `normalizeKazumiEpisodeUrl`: verbatim port of Kazumi `episode_url.dart`
// - `KazumiPortedXPathParser`: real `package:html` + `xpath_selector_html_parser`
//   XPath 1.0 search & chapter parser (ported from `XPathRuleStrategy`)
// - `KazumiPortedJsonPath`: real `package:json_path` evaluator + `variables` /
//   `episodePage` template engine (ported from `ApiRuleStrategy`)
// - `fetchKazumiRuleShopCatalog`: Kazumi Rule Shop (`index.json`) browser loader

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:json_path/json_path.dart';
import 'package:xpath_selector/xpath_selector.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

import 'anime_source_diagnostics.dart';
import 'kazumi_models.dart';

/// Realistic Chrome desktop User-Agents (ported from Kazumi `constants.dart`).
const List<String> kKazumiUserAgents = [
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36',
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/132.0.0.0 Safari/537.36 Edg/132.0.0.0',
  'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
];

const List<String> kKazumiAcceptLanguages = [
  'zh-CN,zh;q=0.9,en;q=0.8',
  'zh-CN,zh;q=0.9,zh-TW;q=0.8,en;q=0.7',
  'zh-CN,zh-Hans;q=0.9,en-US;q=0.8,en;q=0.7',
];

final Random _kazumiRng = Random();

String getKazumiRandomUA() =>
    kKazumiUserAgents[_kazumiRng.nextInt(kKazumiUserAgents.length)];

String getKazumiRandomAcceptLanguage() =>
    kKazumiAcceptLanguages[_kazumiRng.nextInt(kKazumiAcceptLanguages.length)];

/// Verbatim port of Kazumi `normalizeEpisodeUrl` (`lib/utils/episode_url.dart`).
String normalizeKazumiEpisodeUrl(String baseUrl, String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';

  final rawUri = Uri.tryParse(trimmed);
  final baseUri = Uri.tryParse(baseUrl.trim());
  final hasValidBase =
      baseUri != null && baseUri.hasScheme && baseUri.host.isNotEmpty;

  Uri? resolved;
  if (rawUri != null && rawUri.hasScheme && rawUri.host.isNotEmpty) {
    resolved = rawUri;
  } else if (hasValidBase) {
    try {
      resolved = baseUri.resolve(trimmed);
    } catch (_) {
      resolved = null;
    }
  }

  if (resolved == null || resolved.host.isEmpty) {
    return trimmed;
  }

  if (hasValidBase &&
      _isHttpScheme(baseUri.scheme) &&
      _isHttpScheme(resolved.scheme) &&
      resolved.scheme != baseUri.scheme &&
      resolved.host == baseUri.host &&
      resolved.hasPort == baseUri.hasPort &&
      (!resolved.hasPort || resolved.port == baseUri.port)) {
    resolved = resolved.replace(scheme: baseUri.scheme);
  }

  final hasQuery = resolved.hasQuery && resolved.query.isNotEmpty;
  final hasFragment = resolved.hasFragment && resolved.fragment.isNotEmpty;

  final normalized = Uri(
    scheme: resolved.scheme,
    host: resolved.host,
    port: resolved.hasPort ? resolved.port : null,
    path: resolved.path,
    query: hasQuery ? resolved.query : null,
    fragment: hasFragment ? resolved.fragment : null,
  );

  return normalized.toString();
}

bool _isHttpScheme(String scheme) => scheme == 'http' || scheme == 'https';

/// Normalizes an HTTP(S) URL to its origin key (`scheme://host[:port]`).
String normalizeAnimeOrigin(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || !_isHttpScheme(uri.scheme.toLowerCase()) || uri.host.isEmpty) {
    return '';
  }
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();
  final includePort =
      uri.hasPort &&
      !((scheme == 'http' && uri.port == 80) ||
          (scheme == 'https' && uri.port == 443));
  return includePort ? '$scheme://$host:${uri.port}' : '$scheme://$host';
}

/// Origin-scoped session cookies + matching User-Agent captured after a user
/// manually completes Cloudflare verification in the built-in browser.
@immutable
class AnimeVerifiedOriginSession {
  const AnimeVerifiedOriginSession({
    required this.origin,
    required this.cookieHeader,
    this.userAgent,
    required this.capturedAt,
  });

  final String origin;
  final String cookieHeader;
  final String? userAgent;
  final DateTime capturedAt;
}

/// Ported Kazumi `PluginSiteClient` powered by `Dio` + `CookieJar`, enhanced
/// with origin-scoped verified browser session cookies & matching User-Agent.
class KazumiDioClient {
  KazumiDioClient._()
    : _cookieJar = CookieJar(),
      _dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 12),
          followRedirects: false,
          maxRedirects: 0,
          responseType: ResponseType.bytes,
          validateStatus: (status) => status != null && status < 600,
        ),
      );

  static final KazumiDioClient instance = KazumiDioClient._();

  final CookieJar _cookieJar;
  final Dio _dio;
  final Map<String, AnimeVerifiedOriginSession> _verifiedSessions = {};

  /// Stores origin-scoped cookies (`cf_clearance`, etc.) and matching
  /// `User-Agent` returned after the user manually completes verification in
  /// the built-in browser. Never leaks cookies to unrelated origins.
  Future<void> saveVerifiedSession({
    required String url,
    String? secondaryUrl,
    required String cookieHeader,
    String? userAgent,
  }) async {
    final cleanCookies = cookieHeader.trim();
    final cleanUa = userAgent?.trim();
    final urls = <String>{
      if (url.trim().isNotEmpty) url.trim(),
      if (secondaryUrl != null && secondaryUrl.trim().isNotEmpty)
        secondaryUrl.trim(),
    };
    final now = DateTime.now();
    for (final raw in urls) {
      final origin = normalizeAnimeOrigin(raw);
      if (origin.isEmpty) continue;
      final existing = _verifiedSessions[origin];
      final mergedCookies = _mergeCookiePairs(
        existing?.cookieHeader ?? '',
        cleanCookies,
      );
      final effectiveUa = (cleanUa != null && cleanUa.isNotEmpty)
          ? cleanUa
          : existing?.userAgent;
      if (mergedCookies.isEmpty && (effectiveUa == null || effectiveUa.isEmpty)) {
        continue;
      }
      _verifiedSessions[origin] = AnimeVerifiedOriginSession(
        origin: origin,
        cookieHeader: mergedCookies,
        userAgent: effectiveUa,
        capturedAt: now,
      );

      final uri = Uri.tryParse(raw);
      if (uri != null && mergedCookies.isNotEmpty) {
        final cookies = _parseCookieHeaderToCookies(mergedCookies);
        if (cookies.isNotEmpty) {
          try {
            await _cookieJar.saveFromResponse(uri, cookies);
          } catch (_) {}
        }
      }
    }
  }

  /// Looks up a previously verified session strictly scoped to [url]'s origin
  /// (with safe `www.` alias matching on the exact same scheme/port/host).
  AnimeVerifiedOriginSession? getVerifiedSession(String url) {
    final origin = normalizeAnimeOrigin(url);
    if (origin.isEmpty) return null;
    final direct = _verifiedSessions[origin];
    if (direct != null) return direct;
    final uri = Uri.tryParse(origin);
    if (uri == null || uri.host.isEmpty) return null;
    final altHost = uri.host.startsWith('www.')
        ? uri.host.substring(4)
        : 'www.${uri.host}';
    final altOrigin = normalizeAnimeOrigin(
      uri.replace(host: altHost).toString(),
    );
    return _verifiedSessions[altOrigin];
  }

  /// Returns HTTP headers merged with any verified origin-scoped `Cookie` and
  /// matching `User-Agent` for [url]. Does NOT attach cookies for other hosts.
  Map<String, String> headersForOrigin(
    String url, {
    Map<String, String> baseHeaders = const {},
  }) {
    final out = Map<String, String>.from(baseHeaders);
    final session = getVerifiedSession(url);
    if (session == null) return out;

    if (session.userAgent != null && session.userAgent!.isNotEmpty) {
      out.removeWhere((k, _) => k.toLowerCase() == 'user-agent');
      out['User-Agent'] = session.userAgent!;
    }
    if (session.cookieHeader.isNotEmpty) {
      String existingCookie = '';
      out.removeWhere((k, v) {
        if (k.toLowerCase() == 'cookie') {
          existingCookie = v;
          return true;
        }
        return false;
      });
      out['Cookie'] = _mergeCookiePairs(existingCookie, session.cookieHeader);
    }
    return out;
  }

  /// Clears all in-memory verified origin sessions (and Dio CookieJar).
  Future<void> clearVerifiedSessions() async {
    _verifiedSessions.clear();
    try {
      await _cookieJar.deleteAll();
    } catch (_) {}
  }

  static String _mergeCookiePairs(String base, String incoming) {
    final pairs = <String, String>{};
    void ingest(String raw) {
      if (raw.trim().isEmpty) return;
      for (final part in raw.split(';')) {
        final token = part.trim();
        final eq = token.indexOf('=');
        if (eq <= 0) continue;
        final name = token.substring(0, eq).trim();
        final val = token.substring(eq + 1).trim();
        if (name.isEmpty) continue;
        pairs[name] = val;
      }
    }

    ingest(base);
    ingest(incoming);
    return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static List<Cookie> _parseCookieHeaderToCookies(String header) {
    final out = <Cookie>[];
    for (final part in header.split(';')) {
      final token = part.trim();
      final eq = token.indexOf('=');
      if (eq <= 0) continue;
      final name = token.substring(0, eq).trim();
      final val = token.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      try {
        out.add(Cookie(name, val));
      } catch (_) {}
    }
    return out;
  }

  static bool isBlockedAnimeSsrfHost(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final zoneIdx = host.indexOf('%');
    if (zoneIdx >= 0) {
      host = host.substring(0, zoneIdx);
    }
    if (host.isEmpty ||
        host == '0.0.0.0' ||
        host == '::' ||
        host == '0:0:0:0:0:0:0:0' ||
        host == 'metadata' ||
        host == 'metadata.google.internal' ||
        host == 'metadata.goog' ||
        host.endsWith('.metadata.google.internal') ||
        host == 'instance-data') {
      return true;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip != null) {
      final b = ip.rawAddress;
      if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
        return _isBlockedAnimeSsrfIpv4(b);
      } else if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
        final mappedV4 = _unwrapIpv4MappedBytes(b);
        if (mappedV4 != null) return _isBlockedAnimeSsrfIpv4(mappedV4);
        if (b.every((x) => x == 0)) return true;
        if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true;
        if (b[0] == 0xff) return true;
        if (b[0] == 0xfd && b[1] == 0x00 && b[2] == 0x0e && b[3] == 0xc2) {
          return true;
        }
      }
    }
    return false;
  }

  static List<int>? _unwrapIpv4MappedBytes(List<int> b) {
    if (b.length != 16) return null;
    for (var i = 0; i < 10; i++) {
      if (b[i] != 0) return null;
    }
    if (b[10] != 0xff || b[11] != 0xff) return null;
    return b.sublist(12, 16);
  }

  static bool _isBlockedAnimeSsrfIpv4(List<int> b) =>
      b[0] == 0 || (b[0] == 169 && b[1] == 254) || b[0] >= 224;

  /// Strips sensitive auth/cookie/referer headers when redirecting across origins.
  static Map<String, dynamic> filterHeadersForRedirectHop({
    required Map<String, String> callerHeaders,
    required String initialOrigin,
    required String currentOrigin,
    required int hop,
  }) {
    final crossOrigin =
        hop > 0 &&
        (initialOrigin.isEmpty ||
            currentOrigin.isEmpty ||
            initialOrigin != currentOrigin);
    final out = <String, dynamic>{};
    callerHeaders.forEach((k, v) {
      final lowerK = k.toLowerCase();
      if (hop > 0 && lowerK == 'cookie') return;
      if (crossOrigin &&
          const {
            'authorization',
            'x-api-key',
            'x-token',
            'referer',
            'origin',
          }.contains(lowerK)) {
        return;
      }
      out[lowerK] = v;
    });
    return out;
  }

  /// Fetches text via Dio with Kazumi's browser headers, CookieJar persistence,
  /// origin-scoped verified session forwarding, POST->302->GET redirect
  /// following, UTF-8/Latin-1 decoding, and Cloudflare challenge detection.
  Future<String> fetch(
    String url, {
    bool usePost = false,
    Map<String, String> headers = const {},
    String? body,
    CancelToken? cancelToken,
  }) async {
    var currentUri = Uri.parse(url);
    if ((currentUri.scheme != 'http' && currentUri.scheme != 'https') ||
        isBlockedAnimeSsrfHost(currentUri.host)) {
      throw FormatException('Blocked unsafe/non-HTTP(S) URL: $url');
    }
    final initialOrigin = normalizeAnimeOrigin(currentUri.toString());
    var currentPost = usePost;
    String? currentBody = body;

    for (var hop = 0; hop < 6; hop++) {
      String requestUrl = currentUri.toString();
      Object? requestData = currentBody;
      String? explicitContentType;

      // Kazumi XPath `usePost: true` sends query parameters as form POST body
      // to the queryless endpoint (construct explicit Uri because Uri.replace(query: null) retains query).
      if (currentPost && currentBody == null && currentUri.hasQuery) {
        requestUrl = Uri(
          scheme: currentUri.scheme,
          userInfo: currentUri.userInfo,
          host: currentUri.host,
          port: currentUri.hasPort ? currentUri.port : null,
          path: currentUri.path,
        ).toString();
        requestData = currentUri.queryParameters;
        explicitContentType = Headers.formUrlEncodedContentType;
      }

      final currentOrigin = normalizeAnimeOrigin(currentUri.toString());
      final verifiedSession = getVerifiedSession(currentUri.toString());
      final reqHeaders = <String, dynamic>{
        'user-agent':
            (verifiedSession?.userAgent != null &&
                verifiedSession!.userAgent!.isNotEmpty)
            ? verifiedSession.userAgent!
            : getKazumiRandomUA(),
        'accept-language': getKazumiRandomAcceptLanguage(),
        'accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,application/json,*/*;q=0.8',
        'connection': 'keep-alive',
      };
      reqHeaders.addAll(
        filterHeadersForRedirectHop(
          callerHeaders: headers,
          initialOrigin: initialOrigin,
          currentOrigin: currentOrigin,
          hop: hop,
        ),
      );
      if (verifiedSession != null) {
        if (verifiedSession.userAgent != null &&
            verifiedSession.userAgent!.isNotEmpty) {
          reqHeaders['user-agent'] = verifiedSession.userAgent!;
        }
        if (verifiedSession.cookieHeader.isNotEmpty) {
          reqHeaders['cookie'] = _mergeCookiePairs(
            reqHeaders['cookie']?.toString() ?? '',
            verifiedSession.cookieHeader,
          );
        }
      }
      if (explicitContentType != null) {
        reqHeaders.putIfAbsent('content-type', () => explicitContentType);
      }

      // Attach stored CookieJar cookies for this host.
      try {
        final cookies = await _cookieJar.loadForRequest(currentUri);
        if (cookies.isNotEmpty) {
          final jarHeader = cookies
              .map((c) => '${c.name}=${c.value}')
              .join('; ');
          reqHeaders['cookie'] = _mergeCookiePairs(
            jarHeader,
            reqHeaders['cookie']?.toString() ?? '',
          );
        }
      } catch (_) {}

      try {
        final resp = await _dio.request<List<int>>(
          requestUrl,
          data: currentPost ? requestData : null,
          options: Options(
            method: currentPost ? 'POST' : 'GET',
            headers: reqHeaders,
            followRedirects: false,
            responseType: ResponseType.bytes,
          ),
          cancelToken: cancelToken,
        );

        // Save any Set-Cookie headers back into the cookie jar.
        try {
          final rawCookies = resp.headers[HttpHeaders.setCookieHeader];
          if (rawCookies != null && rawCookies.isNotEmpty) {
            final parsed = <Cookie>[];
            for (final raw in rawCookies) {
              try {
                parsed.add(Cookie.fromSetCookieValue(raw));
              } catch (_) {}
            }
            if (parsed.isNotEmpty) {
              await _cookieJar.saveFromResponse(currentUri, parsed);
            }
          }
        } catch (_) {}

        final status = resp.statusCode ?? 0;
        if (const {301, 302, 303, 307, 308}.contains(status)) {
          final loc = resp.headers.value(HttpHeaders.locationHeader)?.trim();
          if (loc == null || loc.isEmpty) {
            throw HttpException('Redirect without Location', uri: currentUri);
          }
          currentUri = currentUri.resolve(loc);
          if ((currentUri.scheme != 'http' && currentUri.scheme != 'https') ||
              isBlockedAnimeSsrfHost(currentUri.host)) {
            throw FormatException('Blocked redirect URL: $currentUri');
          }
          if (status != 307 && status != 308) {
            currentPost = false;
            currentBody = null;
          }
          continue;
        }

        final flatHeaders = <String, String>{};
        resp.headers.forEach((name, values) {
          if (values.isNotEmpty) flatHeaders[name] = values.join(', ');
        });
        final bytes = resp.data ?? const <int>[];
        final text = _decodeBytes(bytes);

        if (isCloudflareChallengeResponse(
          statusCode: status,
          headers: flatHeaders,
          body: text,
        )) {
          throw AnimeCloudflareChallengeException(
            url: currentUri.toString(),
            statusCode: status > 0 ? status : 403,
          );
        }
        if (status >= 400) {
          throw HttpException('HTTP $status', uri: currentUri);
        }
        return text;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.sendTimeout) {
          throw TimeoutException(e.message ?? 'Request timed out');
        }
        final status = e.response?.statusCode;
        if (status != null) {
          final flatHeaders = <String, String>{};
          e.response?.headers.forEach((name, values) {
            if (values.isNotEmpty) flatHeaders[name] = values.join(', ');
          });
          final respData = e.response?.data;
          final bodyText = respData is List<int>
              ? _decodeBytes(respData)
              : (respData?.toString() ?? '');
          if (isCloudflareChallengeResponse(
                statusCode: status,
                headers: flatHeaders,
                body: bodyText,
              ) ||
              status == 403) {
            throw AnimeCloudflareChallengeException(
              url: currentUri.toString(),
              statusCode: status,
            );
          }
          throw HttpException('HTTP $status', uri: currentUri);
        }
        throw HttpException(e.message ?? '$e', uri: currentUri);
      }
    }
    throw HttpException('Too many redirects', uri: currentUri);
  }

  static String _decodeBytes(List<int> bytes) {
    if (bytes.isEmpty) return '';
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }
}

/// Real XPath 1.0 HTML parser ported from Kazumi `XPathRuleStrategy` using
/// `package:html` + `package:xpath_selector_html_parser`.
abstract final class KazumiPortedXPathParser {
  static List<KazumiSearchItem> parseSearchResults(
    KazumiRuleModel rule,
    String html, {
    String? pageUrl,
  }) {
    final root = html_parser.parse(html).documentElement;
    if (root == null) return const [];

    final base = pageUrl ?? rule.baseURL;
    final cardNodes = _safeQueryNodes(root, rule.searchList);
    final out = <KazumiSearchItem>[];
    final seenUrls = <String>{};

    for (final card in cardNodes) {
      final title = _extractText(card, rule.searchName);
      final rawHref = _extractHref(card, rule.searchResult);
      if (title.isEmpty || rawHref.isEmpty) continue;

      final detailUrl = normalizeKazumiEpisodeUrl(base, rawHref);
      if (!isValidKazumiHttpUrl(detailUrl) || !seenUrls.add(detailUrl)) {
        continue;
      }

      final cover = _extractCoverUrl(card.node, base);
      out.add(
        KazumiSearchItem(
          ruleName: rule.name,
          title: title,
          detailUrl: detailUrl,
          coverUrl: cover,
        ),
      );
    }
    return out;
  }

  static List<KazumiRoad> parseRoads(
    KazumiRuleModel rule,
    String html, {
    required String detailUrl,
  }) {
    final root = html_parser.parse(html).documentElement;
    if (root == null) return const [];

    final roadNodes = rule.chapterRoads.trim().isNotEmpty
        ? _safeQueryNodes(root, rule.chapterRoads)
        : [HtmlNodeTree(root)];
    final roads = <KazumiRoad>[];
    final effectiveEpExpr = rule.chapterResult.trim().isNotEmpty
        ? rule.chapterResult.trim()
        : './/a';

    for (final roadNode in roadNodes) {
      final epNodes = _safeQueryNodesFromTree(roadNode, effectiveEpExpr);
      final episodes = <KazumiEpisode>[];
      final seen = <String>{};

      for (var j = 0; j < epNodes.length; j++) {
        final epTree = epNodes[j];
        final rawHref = _readHrefFromTree(epTree);
        if (rawHref.isEmpty) continue;
        final url = normalizeKazumiEpisodeUrl(detailUrl, rawHref);
        if (!isValidKazumiHttpUrl(url) || !seen.add(url)) continue;

        final rawText = (epTree.text ?? '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        episodes.add(
          KazumiEpisode(
            name: rawText.isEmpty ? 'EP ${j + 1}' : rawText,
            url: url,
          ),
        );
      }
      if (episodes.isNotEmpty) {
        roads.add(KazumiRoad(name: 'Route ${roads.length + 1}', episodes: episodes));
      }
    }
    return roads;
  }

  static List<XPathNode<dom.Node>> _safeQueryNodes(
    dom.Element root,
    String expr,
  ) {
    final trimmed = expr.trim();
    if (trimmed.isEmpty) return const [];
    try {
      return root.queryXPath(trimmed).nodes;
    } catch (_) {
      return const [];
    }
  }

  static List<XPathNode<dom.Node>> _safeQueryNodesFromTree(
    XPathNode<dom.Node> node,
    String expr,
  ) {
    final trimmed = expr.trim();
    if (trimmed.isEmpty) return const [];
    try {
      return node.queryXPath(trimmed).nodes;
    } catch (_) {
      return const [];
    }
  }

  static String _extractText(XPathNode<dom.Node> node, String expr) {
    final trimmed = expr.trim();
    if (trimmed.isEmpty) return '';
    try {
      final res = node.queryXPath(trimmed);
      final attrOrText = res.attr?.trim() ?? res.node?.text?.trim() ?? '';
      return attrOrText.replaceAll(RegExp(r'\s+'), ' ').trim();
    } catch (_) {
      return '';
    }
  }

  static String _extractHref(XPathNode<dom.Node> node, String expr) {
    final trimmed = expr.trim();
    if (trimmed.isEmpty) return '';
    try {
      final res = node.queryXPath(trimmed);
      // Supports both Kazumi's element XPath (e.g. `.//a`) AND explicit `/@href`.
      final directAttr = res.attr?.trim();
      if (directAttr != null && directAttr.isNotEmpty) return directAttr;
      final target = res.node;
      if (target != null) {
        return _readHrefFromTree(target);
      }
    } catch (_) {}
    return '';
  }

  static String _readHrefFromTree(XPathNode<dom.Node> node) {
    final attrs = node.attributes;
    final direct = attrs['href']?.trim() ?? '';
    if (direct.isNotEmpty) return direct;
    final rawNode = node.node;
    if (rawNode is dom.Element) {
      final own = rawNode.attributes['href']?.trim() ?? '';
      if (own.isNotEmpty) return own;
      final nested = rawNode.querySelector('a[href]');
      if (nested != null) {
        return nested.attributes['href']?.trim() ?? '';
      }
    }
    return '';
  }

  static String? _extractCoverUrl(dom.Node node, String base) {
    if (node is! dom.Element) return null;
    for (final img in node.querySelectorAll('img')) {
      for (final attr in const [
        'data-original',
        'data-src',
        'data-lazy-src',
        'src',
      ]) {
        final raw = img.attributes[attr]?.trim() ?? '';
        if (raw.isEmpty || raw.startsWith('data:')) continue;
        final resolved = normalizeKazumiEpisodeUrl(base, raw);
        if (isValidKazumiHttpUrl(resolved)) return resolved;
      }
    }
    final bgRe = RegExp(
      r'''background(?:-image)?\s*:\s*url\(\s*['"]?([^'")\s]+)['"]?\s*\)''',
      caseSensitive: false,
    );
    for (final el in [node, ...node.querySelectorAll('[style]')]) {
      final style = el.attributes['style'];
      if (style == null) continue;
      final m = bgRe.firstMatch(style);
      if (m != null) {
        final resolved = normalizeKazumiEpisodeUrl(base, m.group(1)!);
        if (isValidKazumiHttpUrl(resolved)) return resolved;
      }
    }
    return null;
  }
}

/// Real `package:json_path` evaluator ported from Kazumi `ApiRuleStrategy`.
abstract final class KazumiPortedJsonPath {
  static List<Object?> read(dynamic document, String expression) {
    final expr = expression.trim();
    if (expr.isEmpty || expr == r'$') {
      return document == null ? const [] : [document];
    }
    try {
      return JsonPath(expr).readValues(document).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Object? readFirst(dynamic document, String expression) {
    final values = read(document, expression);
    return values.isEmpty ? null : values.first;
  }

  static String? readFirstString(dynamic document, String expression) {
    for (final value in read(document, expression)) {
      if (value == null) continue;
      final s = value is String ? value.trim() : value.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return null;
  }
}

/// Single entry listed in a Kazumi Rule Shop `index.json` catalog.
class KazumiRuleShopEntry {
  const KazumiRuleShopEntry({
    required this.name,
    required this.version,
    required this.ruleUrl,
    this.author = '',
    this.useNativePlayer = true,
    this.api = '1',
  });

  final String name;
  final String version;
  final String ruleUrl;
  final String author;
  final bool useNativePlayer;
  final String api;
}

/// Fetches the browsable Kazumi Rule Shop catalog from `index.json`.
Future<List<KazumiRuleShopEntry>> fetchKazumiRuleShopCatalog(
  String indexUrl, {
  Future<String> Function(String url)? fetcher,
}) async {
  if (!isValidKazumiHttpUrl(indexUrl)) return const [];
  final raw = stripKazumiBom(
    await (fetcher?.call(indexUrl) ?? KazumiDioClient.instance.fetch(indexUrl)),
  );
  final decoded = jsonDecode(raw);
  final list = decoded is List
      ? decoded
      : (decoded is Map
            ? (decoded['rules'] ?? decoded['plugins'] ?? decoded['list'])
                  as List?
            : null);
  if (list == null) return const [];
  final baseUri = Uri.parse(indexUrl);
  final out = <KazumiRuleShopEntry>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    final map = entry.cast<String, dynamic>();
    final name = map['name']?.toString().trim() ?? '';
    if (name.isEmpty) continue;
    final version = map['version']?.toString().trim() ?? '1.0';
    final author = map['author']?.toString().trim() ?? '';
    final api = map['api']?.toString().trim() ?? '1';
    final explicit =
        (map['rule_url'] ?? map['ruleUrl'] ?? map['url'])?.toString().trim() ??
        '';
    final fileName = name.toLowerCase().endsWith('.json') ? name : '$name.json';
    final resolvedUrl = isValidKazumiHttpUrl(explicit)
        ? explicit
        : baseUri.resolve(Uri.encodeComponent(fileName)).toString();
    if (!isValidKazumiHttpUrl(resolvedUrl)) continue;
    out.add(
      KazumiRuleShopEntry(
        name: name,
        version: version,
        ruleUrl: resolvedUrl,
        author: author,
        useNativePlayer: map['useNativePlayer'] != false,
        api: api,
      ),
    );
  }
  return out;
}
