// Pure-Dart clean-room parser for generic community-authored VOD feeds
// (JSON & XML) and generic community subscription manifests.
//
// Compliance: ZERO hardcoded streaming sites, domains, or bundled playlists.
// All playback and feed URLs are strictly validated to http/https schemes and
// bounded to prevent memory exhaustion on untrusted remote payloads.

import 'dart:convert';
import 'dart:math' as math;

import 'community_source_http.dart';

/// Maximum number of sources accepted from a single subscription manifest.
const int kCommunityMaxManifestSources = 200;

/// Maximum number of VOD items accepted from a single feed page.
const int kCommunityMaxItemsPerPage = 500;

/// Maximum number of episodes accepted per playback route.
const int kCommunityMaxEpisodesPerRoute = 2000;

/// Maximum number of playback routes accepted per VOD item.
const int kCommunityMaxRoutesPerItem = 32;

/// Maximum number of categories accepted per feed page.
const int kCommunityMaxCategories = 200;

/// Supported feed payload wire formats for a user-supplied community source.
enum CommunitySourceFormat {
  auto,
  json,
  xml;

  static CommunitySourceFormat fromString(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'json' => CommunitySourceFormat.json,
      'xml' => CommunitySourceFormat.xml,
      _ => CommunitySourceFormat.auto,
    };
  }
}

/// A single user-supplied third-party community source definition.
class CommunitySourceDefinition {
  const CommunitySourceDefinition({
    required this.id,
    required this.name,
    required this.apiUrl,
    this.format = CommunitySourceFormat.auto,
    this.description,
    this.author,
    this.enabled = true,
  });

  final String id;
  final String name;
  final String apiUrl;
  final CommunitySourceFormat format;
  final String? description;
  final String? author;
  final bool enabled;

  /// Structural marker: every source bridged here is strictly community-owned
  /// and unofficial.
  bool get isCommunityUnofficial => true;

  CommunitySourceDefinition copyWith({
    String? id,
    String? name,
    String? apiUrl,
    CommunitySourceFormat? format,
    String? description,
    String? author,
    bool? enabled,
  }) {
    return CommunitySourceDefinition(
      id: id ?? this.id,
      name: name ?? this.name,
      apiUrl: apiUrl ?? this.apiUrl,
      format: format ?? this.format,
      description: description ?? this.description,
      author: author ?? this.author,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'apiUrl': apiUrl,
    'format': format.name,
    if (description != null && description!.isNotEmpty)
      'description': description,
    if (author != null && author!.isNotEmpty) 'author': author,
    'enabled': enabled,
  };

  factory CommunitySourceDefinition.fromJson(Map<String, dynamic> json) {
    final rawUrl = (json['apiUrl'] ?? json['url'] ?? '').toString().trim();
    final rawName = (json['name'] ?? json['title'] ?? '').toString().trim();
    final rawId = (json['id'] ?? json['key'] ?? '').toString().trim();
    final effectiveId = rawId.isNotEmpty
        ? rawId
        : CommunityVodFeedParser.deriveSourceId(rawName, rawUrl);
    final effectiveName = rawName.isNotEmpty ? rawName : effectiveId;
    final rawDesc = json['description']?.toString().trim();
    final rawAuthor = json['author']?.toString().trim();
    return CommunitySourceDefinition(
      id: effectiveId,
      name: effectiveName,
      apiUrl: rawUrl,
      format: CommunitySourceFormat.fromString(json['format']?.toString()),
      description: (rawDesc == null || rawDesc.isEmpty) ? null : rawDesc,
      author: (rawAuthor == null || rawAuthor.isEmpty) ? null : rawAuthor,
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
    );
  }
}

/// Parsed community subscription manifest containing user-supplied sources.
class CommunitySubscriptionManifest {
  const CommunitySubscriptionManifest({
    required this.name,
    required this.sources,
    this.description,
    this.author,
    this.truncated = false,
  });

  final String name;
  final List<CommunitySourceDefinition> sources;
  final String? description;
  final String? author;
  final bool truncated;
}

/// Category entry parsed from a VOD feed.
class CommunityVodCategory {
  const CommunityVodCategory({
    required this.id,
    required this.name,
    this.parentId,
  });

  final String id;
  final String name;
  final String? parentId;
}

/// Single playable episode within a playback route.
class CommunityVodEpisode {
  const CommunityVodEpisode({
    required this.title,
    required this.url,
  });

  final String title;
  final String url;
}

/// Named playback route containing an ordered list of playable episodes.
class CommunityVodRoute {
  const CommunityVodRoute({
    required this.name,
    required this.episodes,
  });

  final String name;
  final List<CommunityVodEpisode> episodes;
}

/// A VOD media item returned by a community feed.
class CommunityVodItem {
  const CommunityVodItem({
    required this.id,
    required this.title,
    this.posterUrl,
    this.remarks,
    this.description,
    this.year,
    this.area,
    this.categoryName,
    this.categoryId,
    this.updatedAt,
    this.routes = const [],
  });

  final String id;
  final String title;
  final String? posterUrl;
  final String? remarks;
  final String? description;
  final String? year;
  final String? area;
  final String? categoryName;
  final String? categoryId;
  final String? updatedAt;
  final List<CommunityVodRoute> routes;

  bool get hasPlayableRoutes =>
      routes.any((route) => route.episodes.isNotEmpty);
}

/// Paginated VOD feed response containing optional categories and items.
class CommunityVodPage {
  const CommunityVodPage({
    required this.page,
    required this.pageCount,
    required this.total,
    this.pageSize = 20,
    this.categories = const [],
    this.items = const [],
  });

  final int page;
  final int pageCount;
  final int total;
  final int pageSize;
  final List<CommunityVodCategory> categories;
  final List<CommunityVodItem> items;
}

/// Pure-Dart clean-room parser for generic JSON/XML VOD feeds and subscription
/// manifests.
abstract final class CommunityVodFeedParser {
  /// Validates that [raw] is a well-formed `http` or `https` URL with a host.
  static bool isValidHttpUrl(String? raw) {
    if (raw == null) return false;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    return uri.hasAuthority && uri.host.trim().isNotEmpty;
  }

  /// Validates that [raw] is a well-formed `http`/`https` URL that also passes
  /// static SSRF checks (no embedded credentials, no zone IDs, no obfuscated IP
  /// literals, no loopback/LAN/metadata/reserved addresses or `.local`/`.internal`).
  static bool isSafePublicHttpUrl(String? raw) =>
      CommunitySsrfGuard.isStaticSafePublicUrl(raw);

  /// Derives a stable, filesystem-safe identifier from [name] and [apiUrl].
  static String deriveSourceId(String name, String apiUrl) {
    final seed = '${name.trim()}|${apiUrl.trim()}';
    var hash = 0x811c9dc5;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'src_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// Parses either a JSON or XML VOD feed based on [format] or payload sniffing.
  static CommunityVodPage parseFeed(
    String rawBody, {
    CommunitySourceFormat format = CommunitySourceFormat.auto,
  }) {
    final cleaned = _stripBom(rawBody).trim();
    if (cleaned.isEmpty) {
      throw const FormatException('VOD feed payload is empty.');
    }
    return switch (format) {
      CommunitySourceFormat.json => parseJsonFeed(cleaned),
      CommunitySourceFormat.xml => parseXmlFeed(cleaned),
      CommunitySourceFormat.auto =>
        cleaned.startsWith('<')
            ? parseXmlFeed(cleaned)
            : parseJsonFeed(cleaned),
    };
  }

  /// Parses a generic JSON VOD feed (`code`/`page`/`pagecount`/`total`,
  /// `class` categories, and `list` items with multi-route `$$$` playlists).
  static CommunityVodPage parseJsonFeed(String rawJson) {
    final cleaned = _stripBom(rawJson).trim();
    if (cleaned.isEmpty) {
      throw const FormatException('JSON VOD feed payload is empty.');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } on FormatException catch (e) {
      throw FormatException('Invalid JSON VOD feed: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON VOD feed root must be a JSON object.');
    }

    final page = _parsePositiveInt(decoded['page'], fallback: 1);
    final pageCount = _parsePositiveInt(decoded['pagecount'], fallback: 1);
    final pageSize = _parsePositiveInt(
      decoded['limit'] ?? decoded['pagesize'],
      fallback: 20,
    );
    final total = _parseNonNegativeInt(decoded['total'], fallback: 0);

    final categories = <CommunityVodCategory>[];
    final rawClass = decoded['class'];
    if (rawClass is List) {
      for (final entry in rawClass) {
        if (categories.length >= kCommunityMaxCategories) break;
        if (entry is! Map) continue;
        final id = (entry['type_id'] ?? entry['id'] ?? '').toString().trim();
        final name =
            (entry['type_name'] ?? entry['name'] ?? '').toString().trim();
        if (id.isEmpty || name.isEmpty) continue;
        final pid = (entry['type_pid'] ?? entry['pid'])?.toString().trim();
        categories.add(
          CommunityVodCategory(
            id: id,
            name: name,
            parentId: (pid == null || pid.isEmpty || pid == '0') ? null : pid,
          ),
        );
      }
    }

    final items = <CommunityVodItem>[];
    final rawList = decoded['list'];
    if (rawList is List) {
      for (final entry in rawList) {
        if (items.length >= kCommunityMaxItemsPerPage) break;
        if (entry is! Map) continue;
        final id = (entry['vod_id'] ?? entry['id'] ?? '').toString().trim();
        final title =
            (entry['vod_name'] ?? entry['name'] ?? '').toString().trim();
        if (id.isEmpty || title.isEmpty) continue;

        final rawPic = (entry['vod_pic'] ?? entry['pic'])?.toString().trim();
        final posterUrl = isSafePublicHttpUrl(rawPic) ? rawPic : null;
        final remarks = _nonEmptyOrNull(
          (entry['vod_remarks'] ?? entry['note'] ?? entry['remarks'])
              ?.toString(),
        );
        final rawDesc =
            (entry['vod_content'] ?? entry['vod_blurb'] ?? entry['des'])
                ?.toString();
        final description = _sanitizeDescription(rawDesc);
        final year = _nonEmptyOrNull(
          (entry['vod_year'] ?? entry['year'])?.toString(),
        );
        final area = _nonEmptyOrNull(
          (entry['vod_area'] ?? entry['area'])?.toString(),
        );
        final categoryName = _nonEmptyOrNull(
          (entry['type_name'] ?? entry['type'])?.toString(),
        );
        final categoryId = _nonEmptyOrNull(
          (entry['type_id'] ?? entry['tid'])?.toString(),
        );
        final updatedAt = _nonEmptyOrNull(
          (entry['vod_time'] ?? entry['last'])?.toString(),
        );

        final playFrom = (entry['vod_play_from'] ?? '').toString();
        final playUrl = (entry['vod_play_url'] ?? '').toString();
        final routes = parsePlayRoutes(playFrom: playFrom, playUrl: playUrl);

        items.add(
          CommunityVodItem(
            id: id,
            title: title,
            posterUrl: posterUrl,
            remarks: remarks,
            description: description,
            year: year,
            area: area,
            categoryName: categoryName,
            categoryId: categoryId,
            updatedAt: updatedAt,
            routes: routes,
          ),
        );
      }
    }

    return CommunityVodPage(
      page: page,
      pageCount: math.max(pageCount, 1),
      total: total > 0 ? total : items.length,
      pageSize: pageSize,
      categories: List.unmodifiable(categories),
      items: List.unmodifiable(items),
    );
  }

  /// Parses a generic XML VOD feed (`<rss><class><ty>` + `<list><video>...`).
  static CommunityVodPage parseXmlFeed(String rawXml) {
    final cleaned = _stripBom(rawXml).trim();
    if (cleaned.isEmpty || !cleaned.contains('<')) {
      throw const FormatException('Invalid XML VOD feed payload.');
    }

    final categories = <CommunityVodCategory>[];
    final classBlock = _extractFirstTagContent(cleaned, 'class');
    if (classBlock != null) {
      for (final ty in _extractTags(classBlock, 'ty')) {
        if (categories.length >= kCommunityMaxCategories) break;
        final id = (ty.attributes['id'] ?? '').trim();
        final name = _decodeXmlText(ty.body).trim();
        if (id.isEmpty || name.isEmpty) continue;
        categories.add(CommunityVodCategory(id: id, name: name));
      }
    }

    final listTags = _extractTags(cleaned, 'list');
    final listTag = listTags.isNotEmpty ? listTags.first : null;
    if (listTag == null && classBlock == null) {
      throw const FormatException(
        'XML VOD feed does not contain <list> or <class> elements.',
      );
    }

    final page = _parsePositiveInt(listTag?.attributes['page'], fallback: 1);
    final pageCount = _parsePositiveInt(
      listTag?.attributes['pagecount'],
      fallback: 1,
    );
    final pageSize = _parsePositiveInt(
      listTag?.attributes['pagesize'],
      fallback: 20,
    );
    final total = _parseNonNegativeInt(
      listTag?.attributes['recordcount'],
      fallback: 0,
    );

    final items = <CommunityVodItem>[];
    final videoScope = listTag?.body ?? cleaned;
    for (final video in _extractTags(videoScope, 'video')) {
      if (items.length >= kCommunityMaxItemsPerPage) break;
      final body = video.body;
      final id = _firstChildText(body, 'id');
      final title = _firstChildText(body, 'name');
      if (id.isEmpty || title.isEmpty) continue;

      final rawPic = _firstChildText(body, 'pic');
      final posterUrl = isSafePublicHttpUrl(rawPic) ? rawPic : null;
      final remarks = _nonEmptyOrNull(_firstChildText(body, 'note'));
      final description = _sanitizeDescription(_firstChildText(body, 'des'));
      final year = _nonEmptyOrNull(_firstChildText(body, 'year'));
      final area = _nonEmptyOrNull(_firstChildText(body, 'area'));
      final categoryName = _nonEmptyOrNull(_firstChildText(body, 'type'));
      final categoryId = _nonEmptyOrNull(_firstChildText(body, 'tid'));
      final updatedAt = _nonEmptyOrNull(_firstChildText(body, 'last'));

      final routes = <CommunityVodRoute>[];
      final dlContent = _extractFirstTagContent(body, 'dl');
      if (dlContent != null) {
        var routeIndex = 0;
        for (final dd in _extractTags(dlContent, 'dd')) {
          if (routes.length >= kCommunityMaxRoutesPerItem) break;
          routeIndex++;
          final flag = (dd.attributes['flag'] ?? '').trim();
          final routeName = flag.isNotEmpty ? flag : 'Route $routeIndex';
          final rawRouteData = _decodeXmlText(dd.body).trim();
          final episodes = _parseEpisodeList(rawRouteData);
          if (episodes.isNotEmpty) {
            routes.add(
              CommunityVodRoute(
                name: routeName,
                episodes: List.unmodifiable(episodes),
              ),
            );
          }
        }
      }

      items.add(
        CommunityVodItem(
          id: id,
          title: title,
          posterUrl: posterUrl,
          remarks: remarks,
          description: description,
          year: year,
          area: area,
          categoryName: categoryName,
          categoryId: categoryId,
          updatedAt: updatedAt,
          routes: List.unmodifiable(routes),
        ),
      );
    }

    return CommunityVodPage(
      page: page,
      pageCount: math.max(pageCount, 1),
      total: total > 0 ? total : items.length,
      pageSize: pageSize,
      categories: List.unmodifiable(categories),
      items: List.unmodifiable(items),
    );
  }

  /// Parses multi-route `vod_play_from` (`routeA$$$routeB`) paired with
  /// `vod_play_url` (`ep1$url1#ep2$url2$$$ep1$url3`).
  static List<CommunityVodRoute> parsePlayRoutes({
    required String playFrom,
    required String playUrl,
  }) {
    final trimmedUrl = playUrl.trim();
    if (trimmedUrl.isEmpty) return const [];

    final routeNames = playFrom
        .split(r'$$$')
        .map((s) => s.trim())
        .toList(growable: false);
    final routePayloads = trimmedUrl.split(r'$$$');
    final routes = <CommunityVodRoute>[];

    for (var i = 0; i < routePayloads.length; i++) {
      if (routes.length >= kCommunityMaxRoutesPerItem) break;
      final episodes = _parseEpisodeList(routePayloads[i]);
      if (episodes.isEmpty) continue;
      final rawName = i < routeNames.length ? routeNames[i] : '';
      final routeName = rawName.isNotEmpty ? rawName : 'Route ${i + 1}';
      routes.add(
        CommunityVodRoute(
          name: routeName,
          episodes: List.unmodifiable(episodes),
        ),
      );
    }
    return List.unmodifiable(routes);
  }

  /// Parses a generic community subscription manifest JSON (either an object
  /// with `{"name":..., "sources":[...]}` or a plain JSON array of sources).
  ///
  /// Enforces [kCommunityMaxManifestSources] and strips non-`http`/`https`
  /// source URLs.
  static CommunitySubscriptionManifest parseSubscriptionManifest(
    String rawJson,
  ) {
    final cleaned = _stripBom(rawJson).trim();
    if (cleaned.isEmpty) {
      throw const FormatException('Subscription manifest payload is empty.');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } on FormatException catch (e) {
      throw FormatException('Invalid subscription manifest JSON: ${e.message}');
    }

    String manifestName = 'Community Subscription';
    String? manifestDescription;
    String? manifestAuthor;
    List<dynamic> rawSources;

    if (decoded is List) {
      rawSources = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final rawName = decoded['name']?.toString().trim();
      if (rawName != null && rawName.isNotEmpty) manifestName = rawName;
      manifestDescription = _nonEmptyOrNull(decoded['description']?.toString());
      manifestAuthor = _nonEmptyOrNull(decoded['author']?.toString());
      final candidate = decoded['sources'];
      if (candidate is! List) {
        throw const FormatException(
          'Subscription manifest object must contain a "sources" array.',
        );
      }
      rawSources = candidate;
    } else {
      throw const FormatException(
        'Subscription manifest must be a JSON object or JSON array.',
      );
    }

    final sources = <CommunitySourceDefinition>[];
    final seenIds = <String>{};
    var truncated = false;

    for (final rawEntry in rawSources) {
      if (sources.length >= kCommunityMaxManifestSources) {
        truncated = true;
        break;
      }
      if (rawEntry is! Map) continue;
      final map = rawEntry.map((k, v) => MapEntry(k.toString(), v));
      final parsed = CommunitySourceDefinition.fromJson(map);
      if (!isValidHttpUrl(parsed.apiUrl)) continue;
      if (!seenIds.add(parsed.id)) continue;
      sources.add(parsed);
    }

    if (sources.isEmpty) {
      throw const FormatException(
        'Subscription manifest contains no valid http/https sources.',
      );
    }

    return CommunitySubscriptionManifest(
      name: manifestName,
      description: manifestDescription,
      author: manifestAuthor,
      sources: List.unmodifiable(sources),
      truncated: truncated,
    );
  }

  static List<CommunityVodEpisode> _parseEpisodeList(String rawRoutePayload) {
    final trimmed = rawRoutePayload.trim();
    if (trimmed.isEmpty) return const [];

    // Split on newlines FIRST so multiline playlists with '#' in episode titles
    // (e.g. "Ep #1$https://...") are not corrupted by '#' splitting.
    final nonEmptyLines = trimmed
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList(growable: false);
    final tokens = nonEmptyLines.length > 1
        ? nonEmptyLines
        : trimmed.split('#');

    final episodes = <CommunityVodEpisode>[];
    for (final rawToken in tokens) {
      if (episodes.length >= kCommunityMaxEpisodesPerRoute) break;
      final token = rawToken.trim();
      if (token.isEmpty) continue;

      String title;
      String url;
      final dollarIndex = token.indexOf(r'$');
      if (dollarIndex >= 0) {
        title = token.substring(0, dollarIndex).trim();
        url = token.substring(dollarIndex + 1).trim();
        // Some feeds append a trailing `$flag` segment after the URL; trim it.
        final extraDollar = url.indexOf(r'$');
        if (extraDollar > 0) {
          url = url.substring(0, extraDollar).trim();
        }
      } else {
        title = '';
        url = token;
      }

      if (!isSafePublicHttpUrl(url)) continue;
      final effectiveTitle = title.isNotEmpty
          ? title
          : 'Episode ${episodes.length + 1}';
      episodes.add(CommunityVodEpisode(title: effectiveTitle, url: url));
    }
    return episodes;
  }

  static String _stripBom(String value) =>
      value.startsWith('\uFEFF') ? value.substring(1) : value;

  static int _parsePositiveInt(Object? raw, {required int fallback}) {
    if (raw is int) return raw > 0 ? raw : fallback;
    if (raw is num) {
      final n = raw.toInt();
      return n > 0 ? n : fallback;
    }
    final parsed = int.tryParse(raw?.toString().trim() ?? '');
    return (parsed != null && parsed > 0) ? parsed : fallback;
  }

  static int _parseNonNegativeInt(Object? raw, {required int fallback}) {
    if (raw is int) return raw >= 0 ? raw : fallback;
    if (raw is num) {
      final n = raw.toInt();
      return n >= 0 ? n : fallback;
    }
    final parsed = int.tryParse(raw?.toString().trim() ?? '');
    return (parsed != null && parsed >= 0) ? parsed : fallback;
  }

  static String? _nonEmptyOrNull(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _sanitizeDescription(String? raw) {
    if (raw == null) return null;
    final decoded = _decodeXmlEntities(raw);
    final stripped = decoded
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return stripped.isEmpty ? null : stripped;
  }

  static String _firstChildText(String xmlScope, String tagName) {
    final content = _extractFirstTagContent(xmlScope, tagName);
    if (content == null) return '';
    return _decodeXmlText(content).trim();
  }

  static String? _extractFirstTagContent(String xml, String tagName) {
    final tags = _extractTags(xml, tagName, limit: 1);
    return tags.isEmpty ? null : tags.first.body;
  }

  /// Linear-time clean-room XML tag extractor that respects CDATA sections and
  /// XML comments without backtracking regexes.
  static List<_XmlTagMatch> _extractTags(
    String xml,
    String tagName, {
    int? limit,
  }) {
    final matches = <_XmlTagMatch>[];
    final lowerXml = xml.toLowerCase();
    final lowerTag = tagName.toLowerCase();
    final openNeedle = '<$lowerTag';
    final closeNeedle = '</$lowerTag>';

    var pos = 0;
    final len = xml.length;
    while (pos < len) {
      if (limit != null && matches.length >= limit) break;
      final openIdx = _findOpeningTagSkippingCdata(
        xml,
        lowerXml,
        pos,
        openNeedle,
      );
      if (openIdx < 0) break;

      final afterNameIdx = openIdx + openNeedle.length;
      if (afterNameIdx < len) {
        final boundary = xml.codeUnitAt(afterNameIdx);
        final isBoundary =
            boundary == 0x3E /* > */ ||
            boundary == 0x2F /* / */ ||
            boundary == 0x20 /* space */ ||
            boundary == 0x09 /* \t */ ||
            boundary == 0x0A /* \n */ ||
            boundary == 0x0D /* \r */;
        if (!isBoundary) {
          pos = afterNameIdx;
          continue;
        }
      }

      final startTagEnd = _findTagCloseOutsideQuotes(xml, afterNameIdx);
      if (startTagEnd < 0) break;

      final rawAttrs = xml.substring(afterNameIdx, startTagEnd).trim();
      final isSelfClosing = rawAttrs.endsWith('/');
      final attrText = isSelfClosing
          ? rawAttrs.substring(0, rawAttrs.length - 1)
          : rawAttrs;
      final attrs = _parseAttributes(attrText);

      if (isSelfClosing) {
        matches.add(_XmlTagMatch(attributes: attrs, body: ''));
        pos = startTagEnd + 1;
        continue;
      }

      final bodyStart = startTagEnd + 1;
      final closeIdx = _findClosingTagSkippingCdata(
        xml,
        lowerXml,
        bodyStart,
        closeNeedle,
      );
      if (closeIdx < 0) break;

      matches.add(
        _XmlTagMatch(
          attributes: attrs,
          body: xml.substring(bodyStart, closeIdx),
        ),
      );
      pos = closeIdx + closeNeedle.length;
    }
    return matches;
  }

  static int _findOpeningTagSkippingCdata(
    String xml,
    String lowerXml,
    int start,
    String openNeedle,
  ) {
    var i = start;
    final len = xml.length;
    while (i < len) {
      final lt = xml.indexOf('<', i);
      if (lt < 0) return -1;
      if (xml.startsWith('<![CDATA[', lt)) {
        final endCdata = xml.indexOf(']]>', lt + 9);
        if (endCdata < 0) return -1;
        i = endCdata + 3;
        continue;
      }
      if (xml.startsWith('<!--', lt)) {
        final endComment = xml.indexOf('-->', lt + 4);
        if (endComment < 0) return -1;
        i = endComment + 3;
        continue;
      }
      if (lowerXml.startsWith(openNeedle, lt)) {
        return lt;
      }
      i = lt + 1;
    }
    return -1;
  }

  static int _findTagCloseOutsideQuotes(String xml, int start) {
    var quote = 0;
    for (var i = start; i < xml.length; i++) {
      final ch = xml.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
      } else if (ch == 0x22 /* " */ || ch == 0x27 /* ' */) {
        quote = ch;
      } else if (ch == 0x3E /* > */) {
        return i;
      }
    }
    return -1;
  }

  static int _findClosingTagSkippingCdata(
    String xml,
    String lowerXml,
    int start,
    String closeNeedle,
  ) {
    var i = start;
    while (i < xml.length) {
      if (xml.startsWith('<![CDATA[', i)) {
        final endCdata = xml.indexOf(']]>', i + 9);
        if (endCdata < 0) return -1;
        i = endCdata + 3;
        continue;
      }
      if (xml.startsWith('<!--', i)) {
        final endComment = xml.indexOf('-->', i + 4);
        if (endComment < 0) return -1;
        i = endComment + 3;
        continue;
      }
      if (lowerXml.startsWith(closeNeedle, i)) {
        return i;
      }
      final nextLt = xml.indexOf('<', i + 1);
      if (nextLt < 0) return -1;
      i = nextLt;
    }
    return -1;
  }

  static Map<String, String> _parseAttributes(String raw) {
    final attrs = <String, String>{};
    if (raw.trim().isEmpty) return attrs;
    final regex = RegExp(
      r'''([A-Za-z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
    );
    for (final m in regex.allMatches(raw)) {
      final key = m.group(1)!.toLowerCase();
      final value = _decodeXmlEntities(m.group(2) ?? m.group(3) ?? '');
      attrs[key] = value;
    }
    return attrs;
  }

  static String _decodeXmlText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final buffer = StringBuffer();
    var i = 0;
    while (i < trimmed.length) {
      if (trimmed.startsWith('<![CDATA[', i)) {
        final end = trimmed.indexOf(']]>', i + 9);
        if (end < 0) {
          buffer.write(trimmed.substring(i + 9));
          break;
        }
        buffer.write(trimmed.substring(i + 9, end));
        i = end + 3;
      } else {
        final nextCdata = trimmed.indexOf('<![CDATA[', i);
        if (nextCdata < 0) {
          buffer.write(_decodeXmlEntities(trimmed.substring(i)));
          break;
        }
        buffer.write(_decodeXmlEntities(trimmed.substring(i, nextCdata)));
        i = nextCdata;
      }
    }
    return buffer.toString();
  }

  static String _decodeXmlEntities(String input) {
    if (!input.contains('&')) return input;
    return input.replaceAllMapped(
      RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'),
      (m) {
        final token = m.group(1)!;
        if (token.startsWith('#x') || token.startsWith('#X')) {
          final code = int.tryParse(token.substring(2), radix: 16);
          return (code != null && code > 0 && code <= 0x10FFFF)
              ? String.fromCharCode(code)
              : m.group(0)!;
        }
        if (token.startsWith('#')) {
          final code = int.tryParse(token.substring(1));
          return (code != null && code > 0 && code <= 0x10FFFF)
              ? String.fromCharCode(code)
              : m.group(0)!;
        }
        return switch (token) {
          'amp' => '&',
          'lt' => '<',
          'gt' => '>',
          'quot' => '"',
          'apos' => "'",
          'nbsp' => ' ',
          _ => m.group(0)!,
        };
      },
    );
  }
}

class _XmlTagMatch {
  const _XmlTagMatch({required this.attributes, required this.body});

  final Map<String, String> attributes;
  final String body;
}
