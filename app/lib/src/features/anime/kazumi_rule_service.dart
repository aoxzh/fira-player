// Pure-Dart Kazumi JSON rule execution engine, Bangumi airing schedule fetcher,
// and local persistence for zero-source online anime watching.
//
// Compliance redline: Clean-room MPL-2.0 ONLY; ZERO unofficial third-party anime
// site rules or URLs are bundled. Users import their own Kazumi JSON rules.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'anime_source_diagnostics.dart';
import 'kazumi_api_engine.dart';
import 'kazumi_local_store.dart';
import 'kazumi_models.dart';
import 'kazumi_ported_engine.dart';
import 'kazumi_stream_extractor.dart';
import 'kazumi_xpath.dart';

export 'anime_source_diagnostics.dart';
export 'kazumi_api_engine.dart';
export 'kazumi_local_store.dart';
export 'kazumi_models.dart';
export 'kazumi_ported_engine.dart';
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

/// Default HTTP fetcher backed by ported Kazumi `Dio` + `CookieJar` client
/// (randomized Chrome UA, Accept-Language, cookie persistence, Cloudflare
/// `cf-mitigated` detection, and UTF-8/Latin-1 decoding).
Future<String> defaultKazumiHttpFetch(
  String url, {
  bool usePost = false,
  Map<String, String> headers = const {},
  String? body,
}) => KazumiDioClient.instance.fetch(
  url,
  usePost: usePost,
  headers: headers,
  body: body,
);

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
      (url, {usePost = false, headers = const {}, body}) {
        final mergedHeaders = KazumiDioClient.instance.headersForOrigin(
          url,
          baseHeaders: headers,
        );
        return identical(fetcher, defaultKazumiHttpFetch)
            ? defaultKazumiHttpFetch(
                url,
                usePost: usePost,
                headers: mergedHeaders,
                body: body,
              )
            : fetcher(url, usePost: usePost, headers: mergedHeaders);
      };

  Future<List<KazumiSearchItem>> search(
    KazumiRuleModel rule,
    String keyword,
  ) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    if (rule.isApiSearch) {
      final cfg = rule.searchApiConfig!;
      final rawReq = cfg['request'];
      if (rawReq is! Map) {
        throw FormatException('API rule "${rule.name}" missing searchApiConfig.request.');
      }
      final reqSpec = rawReq.cast<String, dynamic>();
      final raw = await executeKazumiApiRequest(
        rule: rule,
        requestSpec: reqSpec,
        vars: {'@keyword': q},
        fetcher: _effectiveApiFetcher,
      );
      if (isLikelyCloudflareOrBotWall(raw)) {
        throw AnimeCloudflareChallengeException(
          url: rule.baseURL,
          statusCode: 403,
        );
      }
      return parseKazumiApiSearchResponse(rule: rule, config: cfg, rawJson: raw);
    }
    final url = rule.searchURL.replaceAll(
      '@keyword',
      Uri.encodeComponent(q),
    );
    final reqHeaders = KazumiDioClient.instance.headersForOrigin(
      url,
      baseHeaders: rule.buildRequestHeaders(),
    );
    final html = await fetcher(
      url,
      usePost: rule.usePost,
      headers: reqHeaders,
    );
    if (isLikelyCloudflareOrBotWall(html)) {
      throw AnimeCloudflareChallengeException(url: url, statusCode: 403);
    }
    return parseSearchResults(rule, html, pageUrl: url);
  }

  List<KazumiSearchItem> parseSearchResults(
    KazumiRuleModel rule,
    String html, {
    String? pageUrl,
  }) {
    // Primary: real Kazumi XPath 1.0 parser (`package:html` + `xpath_selector_html_parser`).
    final ported = KazumiPortedXPathParser.parseSearchResults(
      rule,
      html,
      pageUrl: pageUrl,
    );
    if (ported.isNotEmpty) return ported;

    // Fallback to legacy evaluator for synthetic edge-case expressions.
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
      final detailUrl = normalizeKazumiEpisodeUrl(base, links.first);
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
      final cover = rawCover != null ? normalizeKazumiEpisodeUrl(base, rawCover) : null;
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

  /// Streams per-rule search outcomes live the instant each plugin completes
  /// (ported from Kazumi `PluginSearchService.queryAllSource`), cancelling all
  /// per-rule timeout timers cleanly if the caller cancels the subscription.
  Stream<KazumiRuleSearchGroup> searchAllEnabledStream(
    List<KazumiRuleModel> rules,
    String keyword, {
    Duration perRuleTimeout = const Duration(seconds: 15),
  }) {
    final enabled = rules.where((r) => r.enabled).toList(growable: false);
    final timers = <Timer>[];
    var cancelled = false;
    late final StreamController<KazumiRuleSearchGroup> controller;
    controller = StreamController<KazumiRuleSearchGroup>(
      onCancel: () {
        cancelled = true;
        for (final t in timers) {
          t.cancel();
        }
        timers.clear();
      },
    );
    if (enabled.isEmpty || keyword.trim().isEmpty) {
      unawaited(controller.close());
      return controller.stream;
    }

    var remaining = enabled.length;
    void finishOne(KazumiRuleSearchGroup outcome) {
      if (cancelled || controller.isClosed) return;
      controller.add(outcome);
      remaining--;
      if (remaining <= 0 && !controller.isClosed) {
        for (final t in timers) {
          t.cancel();
        }
        timers.clear();
        unawaited(controller.close());
      }
    }

    for (final rule in enabled) {
      var settled = false;
      final sw = Stopwatch()..start();
      final timer = Timer(perRuleTimeout, () {
        if (settled || cancelled) return;
        settled = true;
        sw.stop();
        finishOne(
          KazumiRuleSearchGroup(
            rule: rule,
            error: 'Timeout (${perRuleTimeout.inSeconds}s)',
            latencyMs: sw.elapsedMilliseconds,
          ),
        );
      });
      timers.add(timer);

      unawaited(() async {
        try {
          final items = await search(rule, keyword);
          timer.cancel();
          if (settled || cancelled) return;
          settled = true;
          sw.stop();
          finishOne(
            KazumiRuleSearchGroup(
              rule: rule,
              items: items,
              latencyMs: sw.elapsedMilliseconds,
            ),
          );
        } catch (e) {
          timer.cancel();
          if (settled || cancelled) return;
          settled = true;
          sw.stop();
          finishOne(
            KazumiRuleSearchGroup(
              rule: rule,
              error: '$e',
              latencyMs: sw.elapsedMilliseconds,
            ),
          );
        }
      }());
    }
    return controller.stream;
  }

  Future<List<KazumiRuleSearchGroup>> searchAllEnabled(
    List<KazumiRuleModel> rules,
    String keyword,
  ) async {
    final enabled = rules.where((r) => r.enabled).toList(growable: false);
    if (enabled.isEmpty || keyword.trim().isEmpty) return const [];
    return Future.wait(
      enabled.map((rule) async {
        final sw = Stopwatch()..start();
        try {
          final items = await search(
            rule,
            keyword,
          ).timeout(const Duration(seconds: 25));
          sw.stop();
          return KazumiRuleSearchGroup(
            rule: rule,
            items: items,
            latencyMs: sw.elapsedMilliseconds,
          );
        } on TimeoutException {
          sw.stop();
          return KazumiRuleSearchGroup(
            rule: rule,
            error: 'Timeout (25s)',
            latencyMs: sw.elapsedMilliseconds,
          );
        } catch (e) {
          sw.stop();
          return KazumiRuleSearchGroup(
            rule: rule,
            error: '$e',
            latencyMs: sw.elapsedMilliseconds,
          );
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
      final rawReq = cfg['request'];
      if (rawReq is! Map) {
        throw FormatException('API rule "${rule.name}" missing chapterApiConfig.request.');
      }
      final reqSpec = rawReq.cast<String, dynamic>();
      final raw = await executeKazumiApiRequest(
        rule: rule,
        requestSpec: reqSpec,
        vars: {'@source': detailUrl},
        fetcher: _effectiveApiFetcher,
      );
      if (isLikelyCloudflareOrBotWall(raw)) {
        throw AnimeCloudflareChallengeException(
          url: isValidKazumiHttpUrl(detailUrl) ? detailUrl : rule.baseURL,
          statusCode: 403,
        );
      }
      return parseKazumiApiChapterResponse(
        rule: rule,
        config: cfg,
        sourceId: detailUrl,
        rawJson: raw,
      );
    }
    final reqHeaders = KazumiDioClient.instance.headersForOrigin(
      detailUrl,
      baseHeaders: rule.buildRequestHeaders(),
    );
    final raw = await fetcher(
      detailUrl,
      headers: reqHeaders,
    );
    if (isLikelyCloudflareOrBotWall(raw)) {
      throw AnimeCloudflareChallengeException(url: detailUrl, statusCode: 403);
    }
    return parseRoads(rule, raw, detailUrl: detailUrl);
  }

  List<KazumiRoad> parseRoads(
    KazumiRuleModel rule,
    String html, {
    required String detailUrl,
  }) {
    final ported = KazumiPortedXPathParser.parseRoads(
      rule,
      html,
      detailUrl: detailUrl,
    );
    if (ported.isNotEmpty) return ported;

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
        final url = normalizeKazumiEpisodeUrl(detailUrl, rawHref);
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
    final headers = KazumiDioClient.instance.headersForOrigin(
      episodeUrl,
      baseHeaders: rule.buildRequestHeaders(),
    );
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
    if (isLikelyCloudflareOrBotWall(html)) {
      throw AnimeCloudflareChallengeException(
        url: episodeUrl,
        statusCode: 403,
      );
    }
    final direct = extractDirectVideoStreamFromHtml(
      html: html,
      pageUrl: episodeUrl,
      headers: headers,
    );
    if (direct.isPlayable) {
      final streamHeaders = KazumiDioClient.instance.headersForOrigin(
        direct.streamUrl!,
        baseHeaders: rule.buildRequestHeaders(),
      );
      return KazumiResolvedStream(
        streamUrl: direct.streamUrl,
        pageUrl: direct.pageUrl,
        httpHeaders: streamHeaders,
      );
    }

    final originUri = Uri.tryParse(episodeUrl);
    final visited = <String>{episodeUrl};
    final nested = await _followIframes(
      html: html,
      currentUrl: episodeUrl,
      originUri: originUri,
      baseHeaders: rule.buildRequestHeaders(),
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
        final iframeHeaders = KazumiDioClient.instance.headersForOrigin(
          iframeUrl,
          baseHeaders: {...baseHeaders, 'Referer': currentUrl},
        );
        final iframeHtml = await fetcher(
          iframeUrl,
          headers: iframeHeaders,
        );
        if (isLikelyCloudflareOrBotWall(iframeHtml)) {
          throw AnimeCloudflareChallengeException(
            url: iframeUrl,
            statusCode: 403,
          );
        }
        final resolved = extractDirectVideoStreamFromHtml(
          html: iframeHtml,
          pageUrl: iframeUrl,
          headers: {...baseHeaders, 'Referer': iframeUrl},
        );
        if (resolved.isPlayable) {
          return KazumiResolvedStream(
            streamUrl: resolved.streamUrl,
            pageUrl: resolved.pageUrl,
            httpHeaders: KazumiDioClient.instance.headersForOrigin(
              resolved.streamUrl!,
              baseHeaders: resolved.httpHeaders,
            ),
          );
        }
        final deeper = await _followIframes(
          html: iframeHtml,
          currentUrl: iframeUrl,
          originUri: originUri,
          baseHeaders: baseHeaders,
          remainingHops: remainingHops - 1,
          visited: visited,
        );
        if (deeper != null && deeper.isPlayable) return deeper;
      } on AnimeCloudflareChallengeException {
        rethrow;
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
  Future<void>? _hydrateFuture;

  @override
  List<KazumiRuleModel> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(kazumiStoreProvider).loadRules();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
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
    await _ensureHydrated();
    if (!ref.mounted) return 0;
    final byName = <String, KazumiRuleModel>{for (final r in state) r.name: r};
    for (final r in incoming) {
      byName[r.name] = r;
    }
    state = byName.values.toList(growable: false);
    await ref.read(kazumiStoreProvider).saveRules(state);
    return incoming.length;
  }

  Future<void> toggleEnabled(String name, bool enabled) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = [
      for (final r in state) r.name == name ? r.copyWith(enabled: enabled) : r,
    ];
    await ref.read(kazumiStoreProvider).saveRules(state);
  }

  Future<void> deleteRule(String name) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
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
  Future<void>? _hydrateFuture;

  @override
  List<KazumiWatchRecord> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(kazumiStoreProvider).loadHistory();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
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
    await _ensureHydrated();
    if (!ref.mounted) return;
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
    await _ensureHydrated();
    if (!ref.mounted) return;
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
    await _ensureHydrated();
    if (!ref.mounted) return;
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
