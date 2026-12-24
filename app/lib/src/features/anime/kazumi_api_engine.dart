// Clean-room MPL-2.0 Kazumi API v9/v10 JSONPath & API-mode executor
// supporting `searchMode: "api"` (`searchApiConfig`) and `chapterMode: "api"`
// (`chapterApiConfig` with both `delimited` and `nested` formats + `episodePage`).

import 'dart:convert';

import 'kazumi_models.dart';
import 'kazumi_stream_extractor.dart';
import 'kazumi_xpath.dart';

/// HTTP fetcher supporting GET/POST plus optional raw request body (JSON or form).
typedef KazumiApiHttpFetcher =
    Future<String> Function(
      String url, {
      bool usePost,
      Map<String, String> headers,
      String? body,
    });

/// Evaluates a Kazumi JSONPath expression (`$.a.b[*]`, `$.list[0].vod_play_from`,
/// `$.data[*]`, `$`) against a decoded JSON value.
List<dynamic> evaluateKazumiJsonPath(dynamic root, String rawPath) {
  final expr = rawPath.trim();
  if (expr.isEmpty || expr == r'$') return root == null ? const [] : [root];
  var path = expr.startsWith(r'$') ? expr.substring(1) : expr;
  if (path.startsWith('.')) path = path.substring(1);

  final tokens = _tokenizeJsonPath(path);
  var current = <dynamic>[root];
  for (final token in tokens) {
    final next = <dynamic>[];
    for (final node in current) {
      if (token == '*') {
        if (node is List) {
          next.addAll(node);
        } else if (node is Map) {
          next.addAll(node.values);
        }
      } else if (token.startsWith('#')) {
        final idx = int.tryParse(token.substring(1));
        if (idx != null && node is List && idx >= 0 && idx < node.length) {
          next.add(node[idx]);
        }
      } else if (node is Map) {
        if (node.containsKey(token) && node[token] != null) {
          next.add(node[token]);
        }
      }
    }
    current = next;
    if (current.isEmpty) break;
  }
  return current;
}

String? evaluateKazumiJsonPathFirstString(dynamic root, String rawPath) {
  for (final item in evaluateKazumiJsonPath(root, rawPath)) {
    if (item == null) continue;
    final s = item.toString().trim();
    if (s.isNotEmpty) return s;
  }
  return null;
}

List<String> _tokenizeJsonPath(String path) {
  final tokens = <String>[];
  var i = 0;
  final len = path.length;
  while (i < len) {
    final ch = path[i];
    if (ch == '.') {
      i++;
      continue;
    }
    if (ch == '[') {
      final end = path.indexOf(']', i + 1);
      if (end < 0) break;
      final inside = path.substring(i + 1, end).trim();
      if (inside == '*') {
        tokens.add('*');
      } else if (int.tryParse(inside) != null) {
        tokens.add('#$inside');
      } else {
        tokens.add(inside.replaceAll(RegExp(r'''^['"]|['"]$'''), ''));
      }
      i = end + 1;
      continue;
    }
    final start = i;
    while (i < len && path[i] != '.' && path[i] != '[') {
      i++;
    }
    final seg = path.substring(start, i).trim();
    if (seg.isNotEmpty) tokens.add(seg);
  }
  return tokens;
}

/// Replaces `@keyword`, `@source`, etc. recursively inside strings, maps, and lists.
dynamic _substitutePlaceholders(
  dynamic input,
  Map<String, String> vars, {
  bool encodeForUrl = false,
}) {
  if (input is String) {
    var out = input;
    vars.forEach((key, val) {
      out = out.replaceAll(key, encodeForUrl ? Uri.encodeComponent(val) : val);
    });
    return out;
  }
  if (input is Map) {
    return <String, dynamic>{
      for (final e in input.entries)
        e.key.toString(): _substitutePlaceholders(
          e.value,
          vars,
          encodeForUrl: encodeForUrl,
        ),
    };
  }
  if (input is List) {
    return [
      for (final item in input)
        _substitutePlaceholders(item, vars, encodeForUrl: encodeForUrl),
    ];
  }
  return input;
}

/// Executes a Kazumi `request` object (`method`, `url`, `headers`, `query`,
/// `bodyType`, `body`) with placeholder substitution.
Future<String> executeKazumiApiRequest({
  required KazumiRuleModel rule,
  required Map<String, dynamic> requestSpec,
  required Map<String, String> vars,
  required KazumiApiHttpFetcher fetcher,
}) async {
  final String rawUrl = _substitutePlaceholders(
    requestSpec['url']?.toString() ?? '',
    vars,
    encodeForUrl: true,
  ).toString();
  final resolvedUrl = resolveKazumiUrl(
    normalizeKazumiBaseUrl(rule.baseURL),
    rawUrl,
  );
  var uri = Uri.parse(resolvedUrl);

  final queryRaw = requestSpec['query'];
  if (queryRaw is Map && queryRaw.isNotEmpty) {
    final qp = Map<String, String>.from(uri.queryParameters);
    for (final entry in queryRaw.entries) {
      final val = _substitutePlaceholders(entry.value, vars).toString();
      qp[entry.key.toString()] = val;
    }
    uri = uri.replace(queryParameters: qp);
  }

  final headers = Map<String, String>.from(rule.buildRequestHeaders());
  headers.putIfAbsent('Accept', () => 'application/json, text/plain, */*');
  final extraHeaders = requestSpec['headers'];
  if (extraHeaders is Map) {
    for (final entry in extraHeaders.entries) {
      headers[entry.key.toString()] = _substitutePlaceholders(
        entry.value,
        vars,
      ).toString();
    }
  }

  final method = (requestSpec['method']?.toString() ?? 'GET')
      .trim()
      .toUpperCase();
  final usePost = method == 'POST';
  String? encodedBody;

  if (usePost && requestSpec['body'] != null) {
    final bodyType = (requestSpec['bodyType']?.toString() ?? 'json')
        .trim()
        .toLowerCase();
    final subBody = _substitutePlaceholders(requestSpec['body'], vars);
    if (bodyType == 'form' && subBody is Map) {
      headers['Content-Type'] =
          'application/x-www-form-urlencoded; charset=utf-8';
      encodedBody = subBody.entries
          .map(
            (e) =>
                '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value.toString())}',
          )
          .join('&');
    } else {
      headers['Content-Type'] = 'application/json; charset=utf-8';
      encodedBody = subBody is String ? subBody : jsonEncode(subBody);
    }
  }

  return fetcher(
    uri.toString(),
    usePost: usePost,
    headers: headers,
    body: encodedBody,
  );
}

/// Parses JSON search results for Kazumi `searchMode: "api"` rules.
List<KazumiSearchItem> parseKazumiApiSearchResponse({
  required KazumiRuleModel rule,
  required Map<String, dynamic> config,
  required String rawJson,
}) {
  final decoded = jsonDecode(stripKazumiBom(rawJson));
  final listPath = config['listPath']?.toString() ?? r'$.list[*]';
  final namePath = config['namePath']?.toString() ?? r'$.name';
  final sourcePath = config['sourcePath']?.toString() ?? r'$.id';
  final coverPath = config['coverPath']?.toString() ??
      config['picPath']?.toString() ??
      '';
  final sourceTemplate = config['sourceTemplate']?.toString().trim() ?? '';

  final items = evaluateKazumiJsonPath(decoded, listPath);
  final effectiveItems = items.isNotEmpty
      ? items
      : (decoded is List
            ? decoded
            : (decoded is Map && decoded['data'] is List
                  ? decoded['data'] as List
                  : const <dynamic>[]));
  final out = <KazumiSearchItem>[];
  final seen = <String>{};

  for (final item in effectiveItems) {
    final title = evaluateKazumiJsonPathFirstString(item, namePath);
    final rawSource = evaluateKazumiJsonPathFirstString(item, sourcePath);
    if (title == null || rawSource == null) continue;

    final detailUrl = sourceTemplate.isNotEmpty
        ? resolveKazumiUrl(
            normalizeKazumiBaseUrl(rule.baseURL),
            sourceTemplate.replaceAll('@source', Uri.encodeComponent(rawSource)),
          )
        : rawSource;
    if (detailUrl.isEmpty || !seen.add(detailUrl)) continue;

    String? coverUrl;
    for (final candidatePath in [
      if (coverPath.isNotEmpty) coverPath,
      r'$.vod_pic',
      r'$.cover',
      r'$.pic',
      r'$.images.common',
    ]) {
      final rawCover = evaluateKazumiJsonPathFirstString(item, candidatePath);
      if (rawCover != null) {
        final resolved = resolveKazumiUrl(
          normalizeKazumiBaseUrl(rule.baseURL),
          rawCover,
        );
        if (isValidKazumiHttpUrl(resolved)) {
          coverUrl = resolved;
          break;
        }
      }
    }

    out.add(
      KazumiSearchItem(
        ruleName: rule.name,
        title: title,
        detailUrl: detailUrl,
        coverUrl: coverUrl,
      ),
    );
  }
  return out;
}

/// Parses JSON routes & episodes for Kazumi `chapterMode: "api"` rules
/// (`format: "delimited"` and `format: "nested"` + optional `episodePage`).
List<KazumiRoad> parseKazumiApiChapterResponse({
  required KazumiRuleModel rule,
  required Map<String, dynamic> config,
  required String sourceId,
  required String rawJson,
}) {
  final decoded = jsonDecode(stripKazumiBom(rawJson));
  final format = (config['format']?.toString() ?? 'delimited')
      .trim()
      .toLowerCase();
  final episodePage = config['episodePage'] is Map
      ? (config['episodePage'] as Map).cast<String, dynamic>()
      : null;

  String buildEpUrl({
    required String rawEpUrl,
    required int roadNumber1,
    required int epNumber1,
  }) {
    if (episodePage == null) {
      return isValidKazumiHttpUrl(rawEpUrl)
          ? rawEpUrl
          : resolveKazumiUrl(rule.baseURL, rawEpUrl);
    }
    final vars = <String, String>{
      '@source': sourceId,
      '@episodeUrl': rawEpUrl,
      '@episodeNumber': '$epNumber1',
      '@roadNumber': '$roadNumber1',
    };
    final base = resolveKazumiUrl(
      rule.baseURL,
      _substitutePlaceholders(
        episodePage['url']?.toString() ?? '',
        vars,
        encodeForUrl: true,
      ).toString(),
    );
    var uri = Uri.parse(base);
    final qRaw = episodePage['query'];
    if (qRaw is Map && qRaw.isNotEmpty) {
      final qp = Map<String, String>.from(uri.queryParameters);
      for (final e in qRaw.entries) {
        qp[e.key.toString()] = _substitutePlaceholders(e.value, vars).toString();
      }
      uri = uri.replace(queryParameters: qp);
    }
    return uri.toString();
  }

  final roads = <KazumiRoad>[];
  if (format == 'nested') {
    final roadsPath = config['roadsPath']?.toString().trim() ?? '';
    final roadNamePath = config['roadNamePath']?.toString().trim() ?? '';
    final episodesPath = config['episodesPath']?.toString().trim() ?? r'$.data[*]';
    final epNamePath = config['episodeNamePath']?.toString().trim() ?? r'$.name';
    final epUrlPath = config['episodeUrlPath']?.toString().trim() ?? r'$.url';

    final roadContainers = roadsPath.isEmpty
        ? <dynamic>[decoded]
        : evaluateKazumiJsonPath(decoded, roadsPath);
    for (var rIdx = 0; rIdx < roadContainers.length; rIdx++) {
      final container = roadContainers[rIdx];
      final roadName = roadNamePath.isNotEmpty
          ? (evaluateKazumiJsonPathFirstString(container, roadNamePath) ??
                'Route ${rIdx + 1}')
          : 'Route ${rIdx + 1}';
      final epNodes = evaluateKazumiJsonPath(container, episodesPath);
      final episodes = <KazumiEpisode>[];
      for (var eIdx = 0; eIdx < epNodes.length; eIdx++) {
        final node = epNodes[eIdx];
        final rawName = evaluateKazumiJsonPathFirstString(node, epNamePath);
        final rawUrl = evaluateKazumiJsonPathFirstString(node, epUrlPath);
        if (rawUrl == null || rawUrl.isEmpty) continue;
        final fullUrl = buildEpUrl(
          rawEpUrl: rawUrl,
          roadNumber1: rIdx + 1,
          epNumber1: eIdx + 1,
        );
        if (!isValidKazumiHttpUrl(fullUrl)) continue;
        episodes.add(
          KazumiEpisode(
            name: (rawName != null && rawName.isNotEmpty)
                ? rawName
                : 'EP ${eIdx + 1}',
            url: fullUrl,
          ),
        );
      }
      if (episodes.isNotEmpty) {
        roads.add(KazumiRoad(name: roadName, episodes: episodes));
      }
    }
    return roads;
  }

  // Default: `delimited` (MacCMS `vod_play_from` + `vod_play_url`, `$$$`, `#`, `$`).
  final roadNamesPath =
      config['roadNamesPath']?.toString().trim() ?? r'$.data.vod_play_from';
  final roadEpisodesPath =
      config['roadEpisodesPath']?.toString().trim() ?? r'$.data.vod_play_url';
  final roadSep = config['roadSeparator']?.toString() ?? r'$$$';
  final epSep = config['episodeSeparator']?.toString() ?? '#';
  final fieldSep = config['fieldSeparator']?.toString() ?? r'$';

  final rawRoadNames =
      evaluateKazumiJsonPathFirstString(decoded, roadNamesPath) ?? '';
  final rawRoadEps =
      evaluateKazumiJsonPathFirstString(decoded, roadEpisodesPath) ?? '';
  if (rawRoadEps.isEmpty) return const [];

  final nameParts = rawRoadNames.isEmpty
      ? const <String>[]
      : rawRoadNames.split(roadSep);
  final roadBlocks = rawRoadEps.split(roadSep);

  for (var rIdx = 0; rIdx < roadBlocks.length; rIdx++) {
    final block = roadBlocks[rIdx].trim();
    if (block.isEmpty) continue;
    final roadName = (rIdx < nameParts.length && nameParts[rIdx].trim().isNotEmpty)
        ? nameParts[rIdx].trim()
        : 'Route ${rIdx + 1}';
    final episodes = <KazumiEpisode>[];
    final rawEpisodes = block.split(epSep);
    for (var eIdx = 0; eIdx < rawEpisodes.length; eIdx++) {
      final token = rawEpisodes[eIdx].trim();
      if (token.isEmpty) continue;
      final sepIdx = token.indexOf(fieldSep);
      final epName = sepIdx > 0
          ? token.substring(0, sepIdx).trim()
          : 'EP ${eIdx + 1}';
      final rawUrl = sepIdx >= 0 ? token.substring(sepIdx + fieldSep.length).trim() : token;
      if (rawUrl.isEmpty) continue;
      final fullUrl = buildEpUrl(
        rawEpUrl: rawUrl,
        roadNumber1: rIdx + 1,
        epNumber1: eIdx + 1,
      );
      if (!isValidKazumiHttpUrl(fullUrl)) continue;
      episodes.add(KazumiEpisode(name: epName, url: fullUrl));
    }
    if (episodes.isNotEmpty) {
      roads.add(KazumiRoad(name: roadName, episodes: episodes));
    }
  }
  if (roads.length > 1) {
    // Prefer direct-stream roads (e.g. MacCMS `lzm3u8` road with direct `.m3u8`/`.mp4`
    // URLs over web `/share/` wrapper roads that often 404 or need JS sniffing).
    roads.sort((a, b) {
      final aDirect = _roadDirectStreamScore(a);
      final bDirect = _roadDirectStreamScore(b);
      return bDirect.compareTo(aDirect);
    });
  }
  return roads;
}

int _roadDirectStreamScore(KazumiRoad road) {
  if (road.episodes.isEmpty) return 0;
  var score = 0;
  final lowerName = road.name.toLowerCase();
  if (lowerName.contains('m3u8') || lowerName.contains('mp4')) score += 2;
  final firstUrl = road.episodes.first.url;
  final uri = Uri.tryParse(firstUrl);
  if (uri != null && isDirectPlayableMediaUri(uri)) score += 10;
  return score;
}
