// Pure-Dart Kazumi JSON rule execution engine, Bangumi airing schedule fetcher,
// and local persistence for zero-source online anime watching.
//
// Compliance redline: Clean-room MPL-2.0 ONLY; ZERO unofficial third-party anime
// site rules or URLs are bundled. Users import their own Kazumi JSON rules.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'kazumi_api_engine.dart';
import 'kazumi_local_store.dart';
import 'kazumi_models.dart';
import 'kazumi_stream_extractor.dart';
import 'kazumi_xpath.dart';

export 'kazumi_api_engine.dart';
export 'kazumi_local_store.dart';
export 'kazumi_models.dart';
export 'kazumi_stream_extractor.dart';

/// Injectable HTTP fetcher signature for clean offline unit/widget testing.
typedef KazumiHttpFetcher =
    Future<String> Function(
      String url, {
      bool usePost,
      Map<String, String> headers,
    });

/// Progress callback for multi-rule community index imports.
typedef KazumiSyncProgressCallback = void Function(int completed, int total);

/// Decodes HTTP response bytes as UTF-8, falling back cleanly to Latin-1
/// instead of throwing [FormatException] on legacy/misconfigured servers.
String decodeKazumiHttpBytes(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Resolves a single `Predidit/KazumiRules` `index.json` entry into a safe
/// percent-encoded HTTP(S) rule URL (handles CJK names, spaces, and relative
/// `rule_url` paths cleanly).
String? resolveKazumiIndexEntryUrl(Uri baseUri, dynamic entry) {
  if (entry is String) {
    final trimmed = entry.trim();
    if (isValidKazumiHttpUrl(trimmed)) return trimmed;
    if (trimmed.isNotEmpty && !trimmed.contains(':')) {
      final segs = trimmed
          .split('/')
          .where((s) => s.isNotEmpty)
          .map(Uri.encodeComponent)
          .join('/');
      final resolved = baseUri.resolve(segs).toString();
      return isValidKazumiHttpUrl(resolved) ? resolved : null;
    }
    return null;
  }
  if (entry is Map) {
    final map = entry.cast<String, dynamic>();
    final explicit =
        (map['rule_url'] ?? map['ruleUrl'] ?? map['url'])?.toString().trim() ??
        '';
    if (isValidKazumiHttpUrl(explicit)) return explicit;
    if (explicit.isNotEmpty && !explicit.contains(':')) {
      final segs = explicit
          .split('/')
          .where((s) => s.isNotEmpty)
          .map(Uri.encodeComponent)
          .join('/');
      final resolved = baseUri.resolve(segs).toString();
      return isValidKazumiHttpUrl(resolved) ? resolved : null;
    }
    final name = map['name']?.toString().trim() ?? '';
    if (name.isNotEmpty) {
      final fileName = name.toLowerCase().endsWith('.json')
          ? name
          : '$name.json';
      final resolved = baseUri
          .resolve(Uri.encodeComponent(fileName))
          .toString();
      return isValidKazumiHttpUrl(resolved) ? resolved : null;
    }
  }
  return null;
}

/// Default pure-Dart HTTP fetcher using `dart:io` [HttpClient]:
/// - Follows 301/302/303/307/308 redirects safely (up to 5 hops).
/// - Sends `usePost: true` search query params as `application/x-www-form-urlencoded`
///   POST body to the queryless endpoint.
/// - Decodes UTF-8 with graceful Latin-1 fallback.
Future<String> defaultKazumiHttpFetch(
  String url, {
  bool usePost = false,
  Map<String, String> headers = const {},
  String? body,
}) async {
  var currentUri = Uri.parse(url);
  if (currentUri.scheme != 'http' && currentUri.scheme != 'https') {
    throw FormatException('Blocked non-HTTP(S) URL: $url');
  }
  var currentPost = usePost;
  var explicitBody = body;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    for (var hop = 0; hop < 6; hop++) {
      final postBody = explicitBody ??
          ((currentPost && currentUri.hasQuery) ? currentUri.query : null);
      final reqUri = (explicitBody == null && postBody != null)
          ? Uri(
              scheme: currentUri.scheme,
              userInfo: currentUri.userInfo,
              host: currentUri.host,
              port: currentUri.hasPort ? currentUri.port : null,
              path: currentUri.path,
            )
          : currentUri;
      final req = currentPost
          ? await client.postUrl(reqUri)
          : await client.getUrl(reqUri);
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      if (postBody != null) {
        final bodyBytes = utf8.encode(postBody);
        req.headers.contentType ??= ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        req.headers.contentLength = bodyBytes.length;
        req.add(bodyBytes);
      }
      final resp = await req.close().timeout(const Duration(seconds: 15));
      if (const {301, 302, 303, 307, 308}.contains(resp.statusCode)) {
        final loc = resp.headers.value(HttpHeaders.locationHeader);
        await resp.drain<void>();
        if (loc == null || loc.trim().isEmpty) {
          throw HttpException('Redirect without Location', uri: currentUri);
        }
        currentUri = currentUri.resolve(loc.trim());
        if (currentUri.scheme != 'http' && currentUri.scheme != 'https') {
          throw FormatException('Blocked redirect URL: $currentUri');
        }
        if (resp.statusCode != 307 && resp.statusCode != 308) {
          currentPost = false;
          explicitBody = null;
        }
        continue;
      }
      if (resp.statusCode >= 400) {
        await resp.drain<void>();
        throw HttpException('HTTP ${resp.statusCode}', uri: currentUri);
      }
      final bytes = await resp.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      return decodeKazumiHttpBytes(bytes);
    }
    throw HttpException('Too many redirects', uri: currentUri);
  } finally {
    client.close(force: true);
  }
}

/// Encodes a [KazumiRuleModel] into a Kazumi-compatible Base64 share string.
String encodeKazumiRuleBase64(KazumiRuleModel rule) {
  final jsonStr = jsonEncode(rule.toJson(includeLocalEnabled: false));
  return base64Encode(utf8.encode(jsonStr));
}

/// Decodes a raw JSON object/array OR a Kazumi Base64-encoded rule share string
/// (with optional `kazumi://` or `base64:` prefix) into validated rules.
List<KazumiRuleModel> parseKazumiRulesJson(String rawInput) {
  var cleaned = stripKazumiBom(rawInput);
  if (cleaned.isEmpty) {
    throw const FormatException('Empty Kazumi rule input.');
  }
  if (!cleaned.startsWith('{') && !cleaned.startsWith('[')) {
    final maybeB64 = cleaned
        .replaceFirst(RegExp(r'^(?:kazumi://|base64:)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), '');
    try {
      final padded = base64.normalize(maybeB64);
      final decodedBytes = base64Decode(padded);
      final decodedText = stripKazumiBom(utf8.decode(decodedBytes));
      if (decodedText.startsWith('{') || decodedText.startsWith('[')) {
        cleaned = decodedText;
      }
    } catch (_) {
      // Fall through so jsonDecode raises a clear FormatException.
    }
  }
  final decoded = jsonDecode(cleaned);
  final out = <KazumiRuleModel>[];
  if (decoded is Map<String, dynamic>) {
    out.add(KazumiRuleModel.fromJson(decoded)..validate());
  } else if (decoded is List) {
    for (final entry in decoded) {
      if (entry is Map<String, dynamic> &&
          entry.containsKey('baseURL') &&
          (entry.containsKey('searchURL') ||
              entry.containsKey('searchApiConfig'))) {
        out.add(KazumiRuleModel.fromJson(entry)..validate());
      }
    }
  }
  if (out.isEmpty) {
    throw const FormatException('No valid Kazumi rule objects found in JSON.');
  }
  return out;
}

/// Clean-room Kazumi rule execution engine (`search`, `fetchRoads`, `resolveEpisodeStream`).
class KazumiRuleEngine {
  const KazumiRuleEngine({
    this.fetcher = defaultKazumiHttpFetch,
    this.apiFetcher,
  });

  final KazumiHttpFetcher fetcher;
  final KazumiApiHttpFetcher? apiFetcher;

  KazumiApiHttpFetcher get _effectiveApiFetcher =>
      apiFetcher ??
      (url, {usePost = false, headers = const {}, body}) =>
          identical(fetcher, defaultKazumiHttpFetch)
          ? defaultKazumiHttpFetch(
              url,
              usePost: usePost,
              headers: headers,
              body: body,
            )
          : fetcher(url, usePost: usePost, headers: headers);

  Future<List<KazumiSearchItem>> search(
    KazumiRuleModel rule,
    String keyword,
  ) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    if (rule.isApiSearch) {
      final cfg = rule.searchApiConfig!;
      final reqSpec = (cfg['request'] as Map).cast<String, dynamic>();
      final raw = await executeKazumiApiRequest(
        rule: rule,
        requestSpec: reqSpec,
        vars: {'@keyword': q},
        fetcher: _effectiveApiFetcher,
      );
      return parseKazumiApiSearchResponse(rule: rule, config: cfg, rawJson: raw);
    }
    final url = rule.searchURL.replaceAll(
      '@keyword',
      Uri.encodeComponent(q),
    );
    final html = await fetcher(
      url,
      usePost: rule.usePost,
      headers: rule.buildRequestHeaders(),
    );
    if (isLikelyCloudflareOrBotWall(html)) {
      throw const HttpException('HTTP 403 Cloudflare anti-bot challenge');
    }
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
      final links = evaluateKazumiXPathLinks(card, rule.searchResult);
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
            items: await search(
              rule,
              keyword,
            ).timeout(const Duration(seconds: 25)),
          );
        } on TimeoutException {
          return KazumiRuleSearchGroup(rule: rule, error: 'Timeout (25s)');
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
    if (rule.isApiChapter) {
      final cfg = rule.chapterApiConfig!;
      final reqSpec = (cfg['request'] as Map).cast<String, dynamic>();
      final raw = await executeKazumiApiRequest(
        rule: rule,
        requestSpec: reqSpec,
        vars: {'@source': detailUrl},
        fetcher: _effectiveApiFetcher,
      );
      return parseKazumiApiChapterResponse(
        rule: rule,
        config: cfg,
        sourceId: detailUrl,
        rawJson: raw,
      );
    }
    final raw = await fetcher(
      detailUrl,
      headers: rule.buildRequestHeaders(),
    );
    if (isLikelyCloudflareOrBotWall(raw)) {
      throw const HttpException('HTTP 403 Cloudflare anti-bot challenge');
    }
    return parseRoads(rule, raw, detailUrl: detailUrl);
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
    // API rules (e.g. `useWebview: false` MacCMS APIs) often return direct
    // `.m3u8` / `.mp4` stream URLs straight from `chapterApiConfig`.
    final lowerEp = episodeUrl.toLowerCase();
    if (RegExp(r'\.(m3u8|mp4|flv|mkv|mpd|webm)(\?|$|#)').hasMatch(lowerEp)) {
      return KazumiResolvedStream(
        streamUrl: episodeUrl,
        pageUrl: episodeUrl,
        httpHeaders: headers,
      );
    }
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
      remainingHops: 3,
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

  Future<List<KazumiRuleModel>> fetchRulesFromUrl(
    String url, {
    KazumiSyncProgressCallback? onProgress,
  }) async {
    if (!isValidKazumiHttpUrl(url)) {
      throw FormatException('Invalid HTTP(S) rule URL: $url');
    }
    final raw = stripKazumiBom(await fetcher(url));
    final decoded = jsonDecode(raw);
    List<dynamic>? entries;
    if (decoded is Map<String, dynamic>) {
      if (decoded.containsKey('baseURL') &&
          (decoded.containsKey('searchURL') ||
              decoded.containsKey('searchApiConfig'))) {
        final rules = parseKazumiRulesJson(raw);
        onProgress?.call(rules.length, rules.length);
        return rules;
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
              (e.containsKey('searchURL') ||
                  e.containsKey('searchApiConfig')))
            KazumiRuleModel.fromJson(e)..validate(),
      ];
      if (direct.isNotEmpty) {
        onProgress?.call(direct.length, direct.length);
        return direct;
      }

      final baseUri = Uri.parse(url);
      final candidateUrls = <String>[
        for (final entry in entries.take(200))
          ?resolveKazumiIndexEntryUrl(baseUri, entry),
      ];

      // Bounded concurrency (6 parallel fetches) with live progress & graceful skip.
      final out = <KazumiRuleModel>[];
      final total = candidateUrls.length;
      var completed = 0;
      onProgress?.call(0, total);
      const batchSize = 6;
      for (var i = 0; i < total; i += batchSize) {
        final slice = candidateUrls.sublist(
          i,
          (i + batchSize).clamp(0, total),
        );
        final results = await Future.wait(
          slice.map((ruleUrl) async {
            try {
              return parseKazumiRulesJson(await fetcher(ruleUrl));
            } catch (_) {
              return const <KazumiRuleModel>[];
            } finally {
              completed++;
              onProgress?.call(completed, total);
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

  Future<int> importFromUrl(
    String url, {
    KazumiSyncProgressCallback? onProgress,
  }) async => _mergeRules(
    await ref
        .read(kazumiEngineProvider)
        .fetchRulesFromUrl(url, onProgress: onProgress),
  );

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

  String exportRuleBase64(KazumiRuleModel rule) =>
      encodeKazumiRuleBase64(rule);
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
