// Clean-room MPL-2.0 data models for Kazumi JSON rules, search results,
// multi-route episode lists, stream resolution, watch history, and Bangumi schedule.

import 'package:flutter/foundation.dart' show immutable;

bool isValidKazumiHttpUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// Strips a leading UTF-8 BOM (common in Windows-saved rule/playlist files)
/// and surrounding whitespace before JSON decoding.
String stripKazumiBom(String raw) =>
    (raw.startsWith('\uFEFF') ? raw.substring(1) : raw).trim();

/// Standard Kazumi JSON rule model (accepting both `muliSources` and `multiSources`).
@immutable
class KazumiRuleModel {
  const KazumiRuleModel({
    this.api = '1',
    this.type = 'anime',
    required this.name,
    this.version = '1.0',
    this.multiSources = true,
    this.useWebview = false,
    this.useNativePlayer = true,
    this.usePost = false,
    this.useLegacyParser = false,
    this.adBlocker = false,
    this.userAgent = '',
    required this.baseURL,
    required this.searchURL,
    required this.searchList,
    required this.searchName,
    required this.searchResult,
    required this.chapterRoads,
    this.chapterResult = '',
    this.referer = '',
    this.searchMode = 'xpath',
    this.chapterMode = 'xpath',
    this.searchApiConfig,
    this.chapterApiConfig,
    this.antiCrawlerConfig,
    this.enabled = true,
  });

  final String api;
  final String type;
  final String name;
  final String version;
  final bool multiSources;
  final bool useWebview;
  final bool useNativePlayer;
  final bool usePost;
  final bool useLegacyParser;
  final bool adBlocker;
  final String userAgent;
  final String baseURL;
  final String searchURL;
  final String searchList;
  final String searchName;
  final String searchResult;
  final String chapterRoads;
  final String chapterResult;
  final String referer;
  final String searchMode;
  final String chapterMode;
  final Map<String, dynamic>? searchApiConfig;
  final Map<String, dynamic>? chapterApiConfig;
  final Map<String, dynamic>? antiCrawlerConfig;
  final bool enabled;

  bool get isApiSearch => searchMode.toLowerCase() == 'api' && searchApiConfig != null;
  bool get isApiChapter => chapterMode.toLowerCase() == 'api' && chapterApiConfig != null;

  /// Detects legacy pre-v10 rules saved on disk before API-mode fields existed
  /// (e.g., `api >= 9` with stripped `searchApiConfig`, or missing `searchURL`).
  bool get isStaleLegacyRule {
    final apiNum = int.tryParse(api.trim()) ?? 1;
    if (isApiSearch || isApiChapter) return false;
    if (searchURL.trim().isEmpty) return true;
    return apiNum >= 9 && searchApiConfig == null && chapterApiConfig == null;
  }

  /// Compliant public-domain example rule targeting archive.org (zero pirate sources).
  factory KazumiRuleModel.publicDomainSample() => const KazumiRuleModel(
    api: '1',
    type: 'anime',
    name: 'Internet Archive (Public Domain Sample)',
    version: '1.0',
    multiSources: false,
    useWebview: false,
    useNativePlayer: true,
    usePost: false,
    userAgent: 'FiraPlayer/0.1',
    baseURL: 'https://archive.org',
    searchURL: 'https://archive.org/search?query=@keyword',
    searchList: '//div[contains(@class,"item-ia")]',
    searchName: './/div[contains(@class,"ttl")]',
    searchResult: './/a/@href',
    chapterRoads: '//div[contains(@class,"download-pill")]',
    chapterResult: './/a',
    referer: 'https://archive.org/',
  );

  factory KazumiRuleModel.fromJson(Map<String, dynamic> json) {
    bool readBool(Object? v, bool fallback) {
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) {
        final s = v.trim().toLowerCase();
        if (s == 'true' || s == '1') return true;
        if (s == 'false' || s == '0') return false;
      }
      return fallback;
    }

    String readStr(String key, [String fallback = '']) =>
        json[key]?.toString().trim() ?? fallback;

    Map<String, dynamic>? readMap(Object? v) =>
        v is Map ? v.cast<String, dynamic>() : null;

    final searchApi = readMap(json['searchApiConfig']);
    final chapterApi = readMap(json['chapterApiConfig']);
    final antiCrawler = readMap(json['antiCrawlerConfig']);

    final rawSearchMode = readStr('searchMode');
    final rawChapterMode = readStr('chapterMode');
    return KazumiRuleModel(
      api: readStr('api', '1'),
      type: readStr('type', 'anime'),
      name: readStr('name'),
      version: readStr('version', '1.0'),
      multiSources: readBool(
        json.containsKey('multiSources')
            ? json['multiSources']
            : json['muliSources'],
        true,
      ),
      useWebview: readBool(json['useWebview'], false),
      useNativePlayer: readBool(json['useNativePlayer'], true),
      usePost: readBool(json['usePost'], false),
      useLegacyParser: readBool(json['useLegacyParser'], false),
      adBlocker: readBool(json['adBlocker'], false),
      userAgent: readStr('userAgent'),
      baseURL: readStr('baseURL'),
      searchURL: readStr('searchURL'),
      searchList: readStr('searchList'),
      searchName: readStr('searchName'),
      searchResult: readStr('searchResult'),
      chapterRoads: readStr('chapterRoads'),
      chapterResult: readStr('chapterResult'),
      referer: readStr('referer'),
      searchMode: rawSearchMode.isNotEmpty
          ? rawSearchMode
          : (searchApi != null ? 'api' : 'xpath'),
      chapterMode: rawChapterMode.isNotEmpty
          ? rawChapterMode
          : (chapterApi != null ? 'api' : 'xpath'),
      searchApiConfig: searchApi,
      chapterApiConfig: chapterApi,
      antiCrawlerConfig: antiCrawler,
      enabled: readBool(json['enabled'], true),
    );
  }

  Map<String, dynamic> toJson({bool includeLocalEnabled = true}) => {
    'api': api,
    'type': type,
    'name': name,
    'version': version,
    'muliSources': multiSources,
    'useWebview': useWebview,
    'useNativePlayer': useNativePlayer,
    'usePost': usePost,
    'useLegacyParser': useLegacyParser,
    'adBlocker': adBlocker,
    'userAgent': userAgent,
    'baseURL': baseURL,
    'searchURL': searchURL,
    'searchList': searchList,
    'searchName': searchName,
    'searchResult': searchResult,
    'chapterRoads': chapterRoads,
    'chapterResult': chapterResult,
    'referer': referer,
    if (searchMode != 'xpath') 'searchMode': searchMode,
    if (chapterMode != 'xpath') 'chapterMode': chapterMode,
    if (searchApiConfig != null) 'searchApiConfig': searchApiConfig,
    if (chapterApiConfig != null) 'chapterApiConfig': chapterApiConfig,
    if (antiCrawlerConfig != null) 'antiCrawlerConfig': antiCrawlerConfig,
    if (includeLocalEnabled) 'enabled': enabled,
  };

  KazumiRuleModel copyWith({bool? enabled}) => KazumiRuleModel(
    api: api,
    type: type,
    name: name,
    version: version,
    multiSources: multiSources,
    useWebview: useWebview,
    useNativePlayer: useNativePlayer,
    usePost: usePost,
    useLegacyParser: useLegacyParser,
    adBlocker: adBlocker,
    userAgent: userAgent,
    baseURL: baseURL,
    searchURL: searchURL,
    searchList: searchList,
    searchName: searchName,
    searchResult: searchResult,
    chapterRoads: chapterRoads,
    chapterResult: chapterResult,
    referer: referer,
    searchMode: searchMode,
    chapterMode: chapterMode,
    searchApiConfig: searchApiConfig,
    chapterApiConfig: chapterApiConfig,
    antiCrawlerConfig: antiCrawlerConfig,
    enabled: enabled ?? this.enabled,
  );

  /// Validates required fields and enforces http/https URL scheme safety
  /// for both classic XPath rules and Kazumi API v9/v10 JSON rules.
  void validate() {
    if (name.isEmpty) throw const FormatException('Rule "name" is required.');
    if (!isValidKazumiHttpUrl(baseURL)) {
      throw FormatException('Rule "$name" has invalid http(s) baseURL.');
    }
    if (isApiChapter) {
      final req = chapterApiConfig?['request'];
      final reqUrl = req is Map ? req['url']?.toString().trim() ?? '' : '';
      if (reqUrl.isEmpty) {
        throw FormatException('API rule "$name" requires chapterApiConfig.request.url.');
      }
    }
    if (isApiSearch) {
      final req = searchApiConfig?['request'];
      final reqUrl = req is Map ? req['url']?.toString().trim() ?? '' : '';
      if (reqUrl.isEmpty) {
        throw FormatException('API rule "$name" requires searchApiConfig.request.url.');
      }
      return;
    }
    if (!isValidKazumiHttpUrl(searchURL.replaceAll('@keyword', 'test'))) {
      throw FormatException('Rule "$name" has invalid http(s) searchURL.');
    }
    if (searchList.isEmpty || searchName.isEmpty || searchResult.isEmpty) {
      throw FormatException(
        'Rule "$name" requires searchList, searchName, and searchResult XPaths.',
      );
    }
  }

  Map<String, String> buildRequestHeaders() {
    final headers = <String, String>{
      'User-Agent': userAgent.isNotEmpty
          ? userAgent
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
    };
    final effectiveReferer = referer.isNotEmpty ? referer : baseURL;
    if (isValidKazumiHttpUrl(effectiveReferer)) {
      headers['Referer'] = effectiveReferer;
    }
    return headers;
  }
}

/// Kazumi search match returned by a single rule.
@immutable
class KazumiSearchItem {
  const KazumiSearchItem({
    required this.ruleName,
    required this.title,
    required this.detailUrl,
    this.coverUrl,
  });

  final String ruleName;
  final String title;
  final String detailUrl;
  final String? coverUrl;
}

/// Grouped multi-rule search outcome for UI display.
@immutable
class KazumiRuleSearchGroup {
  const KazumiRuleSearchGroup({
    required this.rule,
    this.items = const [],
    this.error,
    this.latencyMs,
  });

  final KazumiRuleModel rule;
  final List<KazumiSearchItem> items;
  final String? error;

  /// Measured wall-clock response duration in milliseconds for this rule search.
  final int? latencyMs;
}

/// Single playable episode link inside a Kazumi route ("线路").
@immutable
class KazumiEpisode {
  const KazumiEpisode({required this.name, required this.url});

  final String name;
  final String url;
}

/// Playback route ("线路 1", "线路 2", ...) containing an ordered list of episodes.
@immutable
class KazumiRoad {
  const KazumiRoad({required this.name, required this.episodes});

  final String name;
  final List<KazumiEpisode> episodes;
}

/// Resolved direct stream result from an episode page.
@immutable
class KazumiResolvedStream {
  const KazumiResolvedStream({
    required this.pageUrl,
    required this.httpHeaders,
    this.streamUrl,
    this.needsWebviewSniff = false,
  });

  final String? streamUrl;
  final String pageUrl;
  final Map<String, String> httpHeaders;
  final bool needsWebviewSniff;

  bool get isPlayable => streamUrl != null && streamUrl!.isNotEmpty;
}

/// User watchlist status for an online anime entry (matches Kazumi's 4 statuses).
enum KazumiWatchStatus {
  watching,
  planToWatch,
  completed,
  onHold;

  static KazumiWatchStatus fromString(String? raw) => switch (raw) {
    'planToWatch' => KazumiWatchStatus.planToWatch,
    'completed' => KazumiWatchStatus.completed,
    'onHold' => KazumiWatchStatus.onHold,
    _ => KazumiWatchStatus.watching,
  };
}

/// Persistent online anime favorite ("追番收藏") and watch resume record.
@immutable
class KazumiWatchRecord {
  const KazumiWatchRecord({
    required this.ruleName,
    required this.title,
    required this.detailUrl,
    this.coverUrl,
    this.isFavorite = false,
    this.watchStatus = KazumiWatchStatus.watching,
    this.lastRoadIndex = 0,
    this.lastEpisodeIndex = 0,
    this.lastEpisodeName = '',
    this.lastPositionMs = 0,
    required this.updatedAtMs,
  });

  final String ruleName;
  final String title;
  final String detailUrl;
  final String? coverUrl;
  final bool isFavorite;
  final KazumiWatchStatus watchStatus;
  final int lastRoadIndex;
  final int lastEpisodeIndex;
  final String lastEpisodeName;
  final int lastPositionMs;
  final int updatedAtMs;

  String get key => '$ruleName::$detailUrl';

  factory KazumiWatchRecord.fromJson(Map<String, dynamic> j) =>
      KazumiWatchRecord(
        ruleName: j['ruleName']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        detailUrl: j['detailUrl']?.toString() ?? '',
        coverUrl: j['coverUrl']?.toString(),
        isFavorite: j['isFavorite'] == true,
        watchStatus: KazumiWatchStatus.fromString(j['watchStatus']?.toString()),
        lastRoadIndex: (j['lastRoadIndex'] as num?)?.toInt() ?? 0,
        lastEpisodeIndex: (j['lastEpisodeIndex'] as num?)?.toInt() ?? 0,
        lastEpisodeName: j['lastEpisodeName']?.toString() ?? '',
        lastPositionMs: (j['lastPositionMs'] as num?)?.toInt() ?? 0,
        updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
    'ruleName': ruleName,
    'title': title,
    'detailUrl': detailUrl,
    'coverUrl': coverUrl,
    'isFavorite': isFavorite,
    'watchStatus': watchStatus.name,
    'lastRoadIndex': lastRoadIndex,
    'lastEpisodeIndex': lastEpisodeIndex,
    'lastEpisodeName': lastEpisodeName,
    'lastPositionMs': lastPositionMs,
    'updatedAtMs': updatedAtMs,
  };

  KazumiWatchRecord copyWith({
    bool? isFavorite,
    KazumiWatchStatus? watchStatus,
    int? lastRoadIndex,
    int? lastEpisodeIndex,
    String? lastEpisodeName,
    int? lastPositionMs,
    int? updatedAtMs,
  }) => KazumiWatchRecord(
    ruleName: ruleName,
    title: title,
    detailUrl: detailUrl,
    coverUrl: coverUrl,
    isFavorite: isFavorite ?? this.isFavorite,
    watchStatus: watchStatus ?? this.watchStatus,
    lastRoadIndex: lastRoadIndex ?? this.lastRoadIndex,
    lastEpisodeIndex: lastEpisodeIndex ?? this.lastEpisodeIndex,
    lastEpisodeName: lastEpisodeName ?? this.lastEpisodeName,
    lastPositionMs: lastPositionMs ?? this.lastPositionMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );
}

/// Bangumi daily airing schedule item (`https://api.bgm.tv/calendar`).
@immutable
class BangumiAiringItem {
  const BangumiAiringItem({
    required this.id,
    required this.title,
    this.originalTitle,
    this.coverUrl,
    this.score,
    this.episodeCount,
    required this.weekday,
  });

  final int id;
  final String title;
  final String? originalTitle;
  final String? coverUrl;
  final double? score;
  final int? episodeCount;

  /// 1 = Monday .. 7 = Sunday.
  final int weekday;
}
