// Pure-Dart Kazumi JSON rule execution engine, Bangumi airing schedule fetcher,
// and local persistence for zero-source online anime watching.
//
// Compliance redline: Clean-room MPL-2.0 ONLY; ZERO unofficial third-party anime
// site rules or URLs are bundled. Users import their own Kazumi JSON rules.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'kazumi_models.dart';
import 'kazumi_xpath.dart';

export 'kazumi_models.dart';

/// Injectable HTTP fetcher signature for clean offline unit/widget testing.
typedef KazumiHttpFetcher =
    Future<String> Function(
      String url, {
      bool usePost,
      Map<String, String> headers,
    });

/// Default pure-Dart HTTP fetcher using `dart:io` [HttpClient].
Future<String> defaultKazumiHttpFetch(
  String url, {
  bool usePost = false,
  Map<String, String> headers = const {},
}) async {
  final uri = Uri.parse(url);
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw FormatException('Blocked non-HTTP(S) URL: $url');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final req = usePost ? await client.postUrl(uri) : await client.getUrl(uri);
    headers.forEach(req.headers.set);
    if (usePost && uri.hasQuery) {
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      req.write(uri.query);
    }
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode >= 400) {
      throw HttpException('HTTP ${resp.statusCode}', uri: uri);
    }
    final bytes = await resp.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    return utf8.decode(bytes, allowMalformed: true);
  } finally {
    client.close(force: true);
  }
}

/// Parses a single Kazumi rule JSON object or an array of rule JSON objects.
List<KazumiRuleModel> parseKazumiRulesJson(String rawJson) {
  final decoded = jsonDecode(rawJson.trim());
  final out = <KazumiRuleModel>[];
  if (decoded is Map<String, dynamic>) {
    out.add(KazumiRuleModel.fromJson(decoded)..validate());
  } else if (decoded is List) {
    for (final entry in decoded) {
      if (entry is Map<String, dynamic> &&
          entry.containsKey('baseURL') &&
          entry.containsKey('searchURL')) {
        out.add(KazumiRuleModel.fromJson(entry)..validate());
      }
    }
  }
  if (out.isEmpty) {
    throw const FormatException('No valid Kazumi rule objects found in JSON.');
  }
  return out;
}

/// Extracts candidate direct media URLs (`.m3u8` / `.mp4` / `<video src>`) from HTML.
KazumiResolvedStream extractDirectVideoStreamFromHtml({
  required String html,
  required String pageUrl,
  required Map<String, String> headers,
}) {
  final doc = parseKazumiHtml(html);

  // 1) Decode common JS player config blocks (e.g. `var player_aaaa = {...}`).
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

  // 3) JSON / JS `url: "https://...m3u8"` or escaped `https:\/\/...m3u8`.
  final normalized = html.replaceAll(r'\/', '/');
  final jsUrlMatch = RegExp(
    r'''["']?url["']?\s*[:=]\s*["'](https?://[^\s"'<>\\]+?(?:\.(?:m3u8|mp4|flv|webm)|/hls/|/m3u8)[^\s"'<>\\]*)["']''',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (jsUrlMatch != null) {
    final raw = decodeHtmlEntities(jsUrlMatch.group(1)!);
    if (isValidKazumiHttpUrl(raw)) {
      return KazumiResolvedStream(
        streamUrl: raw,
        pageUrl: pageUrl,
        httpHeaders: headers,
      );
    }
  }

  final mediaMatch = RegExp(
    r'''https?://[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?''',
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

  final encodedMatch = RegExp(
    r'https?%3A%2F%2F[^\s"&<>]+?\.m3u8(?:%3F[^\s"&<>]*)?',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (encodedMatch != null) {
    final decoded = Uri.decodeComponent(encodedMatch.group(0)!);
    if (isValidKazumiHttpUrl(decoded)) {
      return KazumiResolvedStream(
        streamUrl: decoded,
        pageUrl: pageUrl,
        httpHeaders: headers,
      );
    }
  }

  return KazumiResolvedStream(
    pageUrl: pageUrl,
    httpHeaders: headers,
    needsWebviewSniff: true,
  );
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
    if (isValidKazumiHttpUrl(resolved)) {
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

/// Clean-room Kazumi rule execution engine (`search`, `fetchRoads`, `resolveEpisodeStream`).
class KazumiRuleEngine {
  const KazumiRuleEngine({this.fetcher = defaultKazumiHttpFetch});

  final KazumiHttpFetcher fetcher;

  Future<List<KazumiSearchItem>> search(
    KazumiRuleModel rule,
    String keyword,
  ) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    final url = rule.searchURL.replaceAll(
      '@keyword',
      Uri.encodeQueryComponent(q),
    );
    final html = await fetcher(
      url,
      usePost: rule.usePost,
      headers: rule.buildRequestHeaders(),
    );
    return parseSearchResults(rule, html, pageUrl: url);
  }

  List<KazumiSearchItem> parseSearchResults(
    KazumiRuleModel rule,
    String html, {
    String? pageUrl,
  }) {
    final doc = parseKazumiHtml(html);
    final cards = evaluateKazumiXPathNodes(doc, rule.searchList);
    final out = <KazumiSearchItem>[];
    final seenUrls = <String>{};
    final base = pageUrl ?? rule.baseURL;

    for (final card in cards) {
      final names = evaluateKazumiXPathStrings(card, rule.searchName);
      final links = evaluateKazumiXPathStrings(card, rule.searchResult);
      if (names.isEmpty || links.isEmpty) continue;
      final title = names.first.trim();
      final detailUrl = resolveKazumiUrl(base, links.first);
      if (title.isEmpty ||
          !isValidKazumiHttpUrl(detailUrl) ||
          !seenUrls.add(detailUrl)) {
        continue;
      }
      final imgs = evaluateKazumiXPathStrings(
        card,
        './/img/@data-original|.//img/@data-src|.//img/@data-lazy-src|.//img/@src',
      );
      String? rawCover = imgs.isNotEmpty ? imgs.first : null;
      if (rawCover == null || rawCover.trim().isEmpty) {
        final styles = evaluateKazumiXPathStrings(card, './/@style');
        for (final style in styles) {
          final bg = RegExp(
            r'''background(?:-image)?\s*:\s*url\(\s*['"]?([^'")\s]+)['"]?\s*\)''',
            caseSensitive: false,
          ).firstMatch(style);
          if (bg != null) {
            rawCover = bg.group(1);
            break;
          }
        }
      }
      final cover = rawCover != null ? resolveKazumiUrl(base, rawCover) : null;
      out.add(
        KazumiSearchItem(
          ruleName: rule.name,
          title: title,
          detailUrl: detailUrl,
          coverUrl: (cover != null && isValidKazumiHttpUrl(cover))
              ? cover
              : null,
        ),
      );
    }
    return out;
  }

  Future<List<KazumiRuleSearchGroup>> searchAllEnabled(
    List<KazumiRuleModel> rules,
    String keyword,
  ) async {
    final enabled = rules.where((r) => r.enabled).toList(growable: false);
    if (enabled.isEmpty || keyword.trim().isEmpty) return const [];
    return Future.wait(
      enabled.map((rule) async {
        try {
          return KazumiRuleSearchGroup(
            rule: rule,
            items: await search(rule, keyword),
          );
        } catch (e) {
          return KazumiRuleSearchGroup(rule: rule, error: '$e');
        }
      }),
    );
  }

  Future<List<KazumiRoad>> fetchRoads(
    KazumiRuleModel rule,
    String detailUrl,
  ) async {
    final html = await fetcher(detailUrl, headers: rule.buildRequestHeaders());
    return parseRoads(rule, html, detailUrl: detailUrl);
  }

  List<KazumiRoad> parseRoads(
    KazumiRuleModel rule,
    String html, {
    required String detailUrl,
  }) {
    final doc = parseKazumiHtml(html);
    final roadNodes = rule.chapterRoads.isNotEmpty
        ? evaluateKazumiXPathNodes(doc, rule.chapterRoads)
        : <KazumiHtmlNode>[doc];
    final roads = <KazumiRoad>[];

    for (var i = 0; i < roadNodes.length; i++) {
      final epNodes = rule.chapterResult.isNotEmpty
          ? evaluateKazumiXPathNodes(roadNodes[i], rule.chapterResult)
          : evaluateKazumiXPathNodes(roadNodes[i], './/a');
      final episodes = <KazumiEpisode>[];
      final seen = <String>{};

      for (var j = 0; j < epNodes.length; j++) {
        final node = epNodes[j];
        final rawHref =
            node.attr('href') ??
            evaluateKazumiXPathStrings(node, './/a/@href').firstOrNull ??
            '';
        final url = resolveKazumiUrl(detailUrl, rawHref);
        if (!isValidKazumiHttpUrl(url) || !seen.add(url)) continue;
        final epName = node.textContent.replaceAll(RegExp(r'\s+'), ' ').trim();
        episodes.add(
          KazumiEpisode(name: epName.isEmpty ? 'EP ${j + 1}' : epName, url: url),
        );
      }
      if (episodes.isNotEmpty) {
        roads.add(KazumiRoad(name: 'Route ${i + 1}', episodes: episodes));
      }
    }
    return roads;
  }

  Future<KazumiResolvedStream> resolveEpisodeStream(
    KazumiRuleModel rule,
    String episodeUrl,
  ) async {
    final headers = rule.buildRequestHeaders();
    final html = await fetcher(episodeUrl, headers: headers);
    final direct = extractDirectVideoStreamFromHtml(
      html: html,
      pageUrl: episodeUrl,
      headers: headers,
    );
    if (direct.isPlayable) return direct;

    final originUri = Uri.tryParse(episodeUrl);
    final visited = <String>{episodeUrl};
    final nested = await _followIframes(
      html: html,
      currentUrl: episodeUrl,
      originUri: originUri,
      baseHeaders: headers,
      remainingHops: 2,
      visited: visited,
    );
    return nested ?? direct;
  }

  Future<KazumiResolvedStream?> _followIframes({
    required String html,
    required String currentUrl,
    required Uri? originUri,
    required Map<String, String> baseHeaders,
    required int remainingHops,
    required Set<String> visited,
  }) async {
    if (remainingHops <= 0) return null;
    final doc = parseKazumiHtml(html);
    for (final rawSrc in evaluateKazumiXPathStrings(doc, '//iframe/@src').take(2)) {
      final iframeUrl = resolveKazumiUrl(currentUrl, rawSrc);
      if (!isValidKazumiHttpUrl(iframeUrl) || !visited.add(iframeUrl)) {
        continue;
      }
      // Enforce same-origin when following nested hops (> 1) to stay safe.
      final iframeUri = Uri.tryParse(iframeUrl);
      if (remainingHops < 2 &&
          originUri != null &&
          iframeUri != null &&
          iframeUri.host != originUri.host) {
        continue;
      }
      try {
        final iframeHtml = await fetcher(
          iframeUrl,
          headers: {...baseHeaders, 'Referer': currentUrl},
        );
        final resolved = extractDirectVideoStreamFromHtml(
          html: iframeHtml,
          pageUrl: iframeUrl,
          headers: {...baseHeaders, 'Referer': iframeUrl},
        );
        if (resolved.isPlayable) return resolved;
        final deeper = await _followIframes(
          html: iframeHtml,
          currentUrl: iframeUrl,
          originUri: originUri,
          baseHeaders: baseHeaders,
          remainingHops: remainingHops - 1,
          visited: visited,
        );
        if (deeper != null && deeper.isPlayable) return deeper;
      } catch (_) {}
    }
    return null;
  }

  Future<List<KazumiRuleModel>> fetchRulesFromUrl(String url) async {
    if (!isValidKazumiHttpUrl(url)) {
      throw FormatException('Invalid HTTP(S) rule URL: $url');
    }
    final raw = await fetcher(url);
    final decoded = jsonDecode(raw.trim());
    List<dynamic>? entries;
    if (decoded is Map<String, dynamic>) {
      if (decoded.containsKey('baseURL') && decoded.containsKey('searchURL')) {
        return parseKazumiRulesJson(raw);
      }
      final nested = decoded['rules'] ?? decoded['plugins'] ?? decoded['list'];
      if (nested is List) entries = nested;
    } else if (decoded is List) {
      entries = decoded;
    }
    if (entries != null) {
      final direct = <KazumiRuleModel>[
        for (final e in entries)
          if (e is Map<String, dynamic> &&
              e.containsKey('baseURL') &&
              e.containsKey('searchURL'))
            KazumiRuleModel.fromJson(e)..validate(),
      ];
      if (direct.isNotEmpty) return direct;

      final baseUri = Uri.parse(url);
      final candidateUrls = <String>[];
      for (final entry in entries.take(40)) {
        String? ruleUrl;
        if (entry is String && isValidKazumiHttpUrl(entry)) {
          ruleUrl = entry;
        } else if (entry is Map<String, dynamic>) {
          final explicit =
              (entry['rule_url'] ?? entry['ruleUrl'] ?? entry['url'])
                  ?.toString()
                  .trim() ??
              '';
          if (isValidKazumiHttpUrl(explicit)) {
            ruleUrl = explicit;
          } else if (explicit.isNotEmpty && !explicit.contains(':')) {
            ruleUrl = baseUri.resolve(explicit).toString();
          } else {
            final name = entry['name']?.toString().trim() ?? '';
            if (name.isNotEmpty) {
              ruleUrl = baseUri
                  .resolve('${Uri.encodeComponent(name)}.json')
                  .toString();
            }
          }
        }
        if (ruleUrl != null && isValidKazumiHttpUrl(ruleUrl)) {
          candidateUrls.add(ruleUrl);
        }
      }

      // Bounded concurrency (6 parallel fetches) with graceful per-rule error skipping.
      final out = <KazumiRuleModel>[];
      const batchSize = 6;
      for (var i = 0; i < candidateUrls.length; i += batchSize) {
        final slice = candidateUrls.sublist(
          i,
          (i + batchSize).clamp(0, candidateUrls.length),
        );
        final results = await Future.wait(
          slice.map((ruleUrl) async {
            try {
              return parseKazumiRulesJson(await fetcher(ruleUrl));
            } catch (_) {
              return const <KazumiRuleModel>[];
            }
          }),
        );
        for (final group in results) {
          out.addAll(group);
        }
      }
      if (out.isNotEmpty) return out;
    }
    throw const FormatException('URL did not return valid Kazumi rules.');
  }
}

/// Fetches Bangumi public daily airing calendar (`https://api.bgm.tv/calendar`).
Future<List<BangumiAiringItem>> fetchBangumiCalendar({
  KazumiHttpFetcher fetcher = defaultKazumiHttpFetch,
}) async {
  try {
    final raw = await fetcher(
      'https://api.bgm.tv/calendar',
      headers: const {'User-Agent': 'FiraPlayer/0.1 (MPL-2.0)'},
    );
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <BangumiAiringItem>[];
    for (final day in decoded) {
      if (day is! Map<String, dynamic>) continue;
      final weekday = (day['weekday']?['id'] as num?)?.toInt() ?? 1;
      final items = day['items'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final cn = item['name_cn']?.toString().trim() ?? '';
        final orig = item['name']?.toString().trim() ?? '';
        final title = cn.isNotEmpty ? cn : orig;
        if (title.isEmpty) continue;
        final imgs = item['images'];
        out.add(
          BangumiAiringItem(
            id: (item['id'] as num?)?.toInt() ?? 0,
            title: title,
            originalTitle: orig != title ? orig : null,
            coverUrl: imgs is Map
                ? (imgs['common'] ?? imgs['large'] ?? imgs['medium'])
                      ?.toString()
                : null,
            score: (item['rating']?['score'] as num?)?.toDouble(),
            weekday: weekday.clamp(1, 7),
          ),
        );
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Local JSON persistence helper under `<appSupportDir>/fira_kazumi/`.
class KazumiLocalStore {
  const KazumiLocalStore({this.overrideDir, this.memoryOnly = false});

  final Directory? overrideDir;
  final bool memoryOnly;

  Future<File?> _file(String name) async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory('${root.path}${Platform.pathSeparator}fira_kazumi');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$name');
    } catch (_) {
      return null;
    }
  }

  Future<List<KazumiRuleModel>> loadRules() async {
    try {
      final f = await _file('rules.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(KazumiRuleModel.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveRules(List<KazumiRuleModel> rules) async {
    try {
      final f = await _file('rules.json');
      if (f == null) return;
      f.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          rules.map((r) => r.toJson()).toList(growable: false),
        ),
        flush: true,
      );
    } catch (_) {}
  }

  Future<List<KazumiWatchRecord>> loadHistory() async {
    try {
      final f = await _file('history.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(KazumiWatchRecord.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveHistory(List<KazumiWatchRecord> items) async {
    try {
      final f = await _file('history.json');
      if (f == null) return;
      f.writeAsStringSync(
        jsonEncode(items.map((r) => r.toJson()).toList(growable: false)),
        flush: true,
      );
    } catch (_) {}
  }
}

final kazumiStoreProvider = Provider<KazumiLocalStore>(
  (_) => const KazumiLocalStore(),
);

final kazumiEngineProvider = Provider<KazumiRuleEngine>(
  (_) => const KazumiRuleEngine(),
);

class KazumiRulesNotifier extends Notifier<List<KazumiRuleModel>> {
  @override
  List<KazumiRuleModel> build() {
    unawaited(_hydrate());
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(kazumiStoreProvider).loadRules();
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<int> importFromJsonString(String rawJson) =>
      _mergeRules(parseKazumiRulesJson(rawJson));

  Future<int> importFromUrl(String url) async =>
      _mergeRules(await ref.read(kazumiEngineProvider).fetchRulesFromUrl(url));

  Future<int> addPublicDomainSample() =>
      _mergeRules([KazumiRuleModel.publicDomainSample()]);

  Future<int> _mergeRules(List<KazumiRuleModel> incoming) async {
    final byName = <String, KazumiRuleModel>{for (final r in state) r.name: r};
    for (final r in incoming) {
      byName[r.name] = r;
    }
    state = byName.values.toList(growable: false);
    await ref.read(kazumiStoreProvider).saveRules(state);
    return incoming.length;
  }

  Future<void> toggleEnabled(String name, bool enabled) async {
    state = [
      for (final r in state) r.name == name ? r.copyWith(enabled: enabled) : r,
    ];
    await ref.read(kazumiStoreProvider).saveRules(state);
  }

  Future<void> deleteRule(String name) async {
    state = state.where((r) => r.name != name).toList(growable: false);
    await ref.read(kazumiStoreProvider).saveRules(state);
  }

  String exportRuleJson(KazumiRuleModel rule) =>
      const JsonEncoder.withIndent('  ').convert(
        rule.toJson(includeLocalEnabled: false),
      );
}

final kazumiRulesProvider =
    NotifierProvider<KazumiRulesNotifier, List<KazumiRuleModel>>(
      KazumiRulesNotifier.new,
    );

class KazumiHistoryNotifier extends Notifier<List<KazumiWatchRecord>> {
  @override
  List<KazumiWatchRecord> build() {
    unawaited(_hydrate());
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(kazumiStoreProvider).loadHistory();
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> upsertWatchProgress({
    required String ruleName,
    required String title,
    required String detailUrl,
    String? coverUrl,
    required int roadIndex,
    required int episodeIndex,
    required String episodeName,
    int positionMs = 0,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '$ruleName::$detailUrl';
    final existing = state.where((e) => e.key == key).firstOrNull;
    final updated = KazumiWatchRecord(
      ruleName: ruleName,
      title: title,
      detailUrl: detailUrl,
      coverUrl: coverUrl ?? existing?.coverUrl,
      isFavorite: existing?.isFavorite ?? false,
      watchStatus: existing?.watchStatus ?? KazumiWatchStatus.watching,
      lastRoadIndex: roadIndex,
      lastEpisodeIndex: episodeIndex,
      lastEpisodeName: episodeName,
      lastPositionMs: positionMs,
      updatedAtMs: now,
    );
    state = [updated, ...state.where((e) => e.key != key)]
        .take(80)
        .toList(growable: false);
    await ref.read(kazumiStoreProvider).saveHistory(state);
  }

  Future<void> toggleFavorite({
    required String ruleName,
    required String title,
    required String detailUrl,
    String? coverUrl,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '$ruleName::$detailUrl';
    final existing = state.where((e) => e.key == key).firstOrNull;
    final updated = existing != null
        ? existing.copyWith(isFavorite: !existing.isFavorite, updatedAtMs: now)
        : KazumiWatchRecord(
            ruleName: ruleName,
            title: title,
            detailUrl: detailUrl,
            coverUrl: coverUrl,
            isFavorite: true,
            updatedAtMs: now,
          );
    state = [updated, ...state.where((e) => e.key != key)]
        .take(80)
        .toList(growable: false);
    await ref.read(kazumiStoreProvider).saveHistory(state);
  }

  Future<void> setWatchStatus({
    required String ruleName,
    required String title,
    required String detailUrl,
    required KazumiWatchStatus status,
    String? coverUrl,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '$ruleName::$detailUrl';
    final existing = state.where((e) => e.key == key).firstOrNull;
    final updated = existing != null
        ? existing.copyWith(
            isFavorite: true,
            watchStatus: status,
            updatedAtMs: now,
          )
        : KazumiWatchRecord(
            ruleName: ruleName,
            title: title,
            detailUrl: detailUrl,
            coverUrl: coverUrl,
            isFavorite: true,
            watchStatus: status,
            updatedAtMs: now,
          );
    state = [updated, ...state.where((e) => e.key != key)]
        .take(80)
        .toList(growable: false);
    await ref.read(kazumiStoreProvider).saveHistory(state);
  }
}

final kazumiHistoryProvider =
    NotifierProvider<KazumiHistoryNotifier, List<KazumiWatchRecord>>(
      KazumiHistoryNotifier.new,
    );

final bangumiCalendarProvider = FutureProvider<List<BangumiAiringItem>>(
  (ref) => fetchBangumiCalendar(
    fetcher: ref.read(kazumiEngineProvider).fetcher,
  ),
);
