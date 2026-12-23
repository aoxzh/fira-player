// Public Bangumi.tv metadata enricher for Kazumi online anime results:
// fetches 2:3 anime poster covers, ratings, tags, synopses, and per-episode
// Chinese titles & plot summaries with in-memory + disk caching.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../settings/app_updater.dart';
import 'kazumi_rule_service.dart';

const Map<String, String> kBangumiApiHeaders = {
  'User-Agent': 'FiraPlayer/$kFiraAppVersion (MPL-2.0)',
  'Accept': 'application/json',
};

/// Enriched Bangumi anime subject summary (cover, rating, air date, synopsis, tags).
@immutable
class BangumiSubjectDetail {
  const BangumiSubjectDetail({
    required this.id,
    required this.title,
    this.originalTitle,
    this.coverUrl,
    this.rating,
    this.airDate,
    this.summary,
    this.tags = const [],
    this.totalEpisodes,
  });

  final int id;
  final String title;
  final String? originalTitle;
  final String? coverUrl;
  final double? rating;
  final String? airDate;
  final String? summary;
  final List<String> tags;
  final int? totalEpisodes;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    if (originalTitle != null) 'originalTitle': originalTitle,
    if (coverUrl != null) 'coverUrl': coverUrl,
    if (rating != null) 'rating': rating,
    if (airDate != null) 'airDate': airDate,
    if (summary != null) 'summary': summary,
    'tags': tags,
    if (totalEpisodes != null) 'totalEpisodes': totalEpisodes,
  };

  factory BangumiSubjectDetail.fromJson(Map<String, dynamic> json) =>
      BangumiSubjectDetail(
        id: (json['id'] as num?)?.toInt() ?? 0,
        title: json['title']?.toString() ?? '',
        originalTitle: json['originalTitle']?.toString(),
        coverUrl: json['coverUrl']?.toString(),
        rating: (json['rating'] as num?)?.toDouble(),
        airDate: json['airDate']?.toString(),
        summary: json['summary']?.toString(),
        tags: [
          for (final t in (json['tags'] as List? ?? const [])) t.toString(),
        ],
        totalEpisodes: (json['totalEpisodes'] as num?)?.toInt(),
      );
}

/// Per-episode Bangumi metadata (Chinese title, air date, duration, plot summary).
@immutable
class BangumiEpisodeMeta {
  const BangumiEpisodeMeta({
    required this.id,
    required this.sort,
    required this.ep,
    required this.title,
    this.originalTitle,
    this.airDate,
    this.duration,
    this.summary,
  });

  final int id;
  final int sort;
  final int ep;
  final String title;
  final String? originalTitle;
  final String? airDate;
  final String? duration;
  final String? summary;

  /// Canonical 1-based episode index for matching against Kazumi episode lists.
  int get episodeNumber => ep > 0 ? ep : sort;

  String formattedHeadline() {
    final numStr = episodeNumber.toString().padLeft(2, '0');
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return '第 $numStr 话';
    return '第 $numStr 话 $cleanTitle';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sort': sort,
    'ep': ep,
    'title': title,
    if (originalTitle != null) 'originalTitle': originalTitle,
    if (airDate != null) 'airDate': airDate,
    if (duration != null) 'duration': duration,
    if (summary != null) 'summary': summary,
  };

  factory BangumiEpisodeMeta.fromJson(Map<String, dynamic> json) =>
      BangumiEpisodeMeta(
        id: (json['id'] as num?)?.toInt() ?? 0,
        sort: (json['sort'] as num?)?.toInt() ?? 0,
        ep: (json['ep'] as num?)?.toInt() ?? 0,
        title: json['title']?.toString() ?? '',
        originalTitle: json['originalTitle']?.toString(),
        airDate: json['airDate']?.toString(),
        duration: json['duration']?.toString(),
        summary: json['summary']?.toString(),
      );
}

/// Combined subject + episode plot map for a Kazumi online anime detail page.
@immutable
class BangumiAnimeEnrichment {
  const BangumiAnimeEnrichment({
    required this.subject,
    this.episodesByNumber = const {},
  });

  final BangumiSubjectDetail subject;
  final Map<int, BangumiEpisodeMeta> episodesByNumber;

  BangumiEpisodeMeta? matchEpisode(String rawLabel, int zeroBasedIndex) {
    final num = extractKazumiEpisodeNumber(rawLabel, zeroBasedIndex);
    return episodesByNumber[num] ?? episodesByNumber[zeroBasedIndex + 1];
  }

  Map<String, dynamic> toJson() => {
    'subject': subject.toJson(),
    'episodes': [for (final e in episodesByNumber.values) e.toJson()],
  };

  factory BangumiAnimeEnrichment.fromJson(Map<String, dynamic> json) {
    final subj = BangumiSubjectDetail.fromJson(
      (json['subject'] as Map).cast<String, dynamic>(),
    );
    final eps = <int, BangumiEpisodeMeta>{};
    for (final raw in (json['episodes'] as List? ?? const [])) {
      if (raw is Map) {
        final ep = BangumiEpisodeMeta.fromJson(raw.cast<String, dynamic>());
        if (ep.episodeNumber > 0) eps[ep.episodeNumber] = ep;
      }
    }
    return BangumiAnimeEnrichment(subject: subj, episodesByNumber: eps);
  }
}

/// Extracts a 1-based episode number from Kazumi episode labels such as
/// `"第01集"`, `"第 12 话"`, `"EP 03"`, `"E05"`, or `"04 HD"`.
int extractKazumiEpisodeNumber(String rawLabel, int fallbackZeroBasedIndex) {
  final clean = rawLabel.trim();
  for (final pattern in [
    RegExp(r'第\s*0*(\d{1,4})\s*[集话話回期]?'),
    RegExp(r'(?:^|[\s_\-\[])(?:ep|e)\s*\.?\s*0*(\d{1,4})(?:$|[^0-9])', caseSensitive: false),
    RegExp(r'^0*(\d{1,4})(?:$|[\s_\-\.a-zA-Z])'),
  ]) {
    final m = pattern.firstMatch(clean);
    if (m != null) {
      final parsed = int.tryParse(m.group(1)!);
      if (parsed != null && parsed > 0) return parsed;
    }
  }
  return fallbackZeroBasedIndex + 1;
}

/// Bangumi public metadata enricher with in-memory + disk JSON cache.
class BangumiAnimeEnricher {
  BangumiAnimeEnricher({
    KazumiHttpFetcher? fetcher,
    this.cacheDir,
    this.memoryOnly = false,
  }) : _fetcher = fetcher ?? defaultKazumiHttpFetch;

  final KazumiHttpFetcher _fetcher;
  final Directory? cacheDir;
  final bool memoryOnly;

  final Map<String, BangumiSubjectDetail?> _searchCache = {};
  final Map<int, BangumiAnimeEnrichment?> _detailCache = {};
  final Map<String, List<BangumiSubjectDetail>> _trendingCache = {};

  /// Curated Bangumi discovery genre tags for the Trending / Ranking tab.
  static const List<String> discoveryTags = [
    '奇幻',
    '科幻',
    '热血',
    '治愈',
    '悬疑',
    '日常',
  ];

  /// Fetches Bangumi trending/top-ranked anime subjects, optionally filtered by [tag].
  Future<List<BangumiSubjectDetail>> fetchTrendingSubjects({
    String? tag,
    int limit = 24,
  }) async {
    final cleanTag = tag?.trim() ?? '';
    final cacheKey = '${cleanTag.isEmpty ? "_all_" : cleanTag}_$limit';
    if (_trendingCache.containsKey(cacheKey)) {
      return _trendingCache[cacheKey]!;
    }
    final diskHit = await _readDiskTrending(cacheKey);
    if (diskHit != null && diskHit.isNotEmpty) {
      _trendingCache[cacheKey] = diskHit;
      return diskHit;
    }

    final out = <BangumiSubjectDetail>[];
    try {
      if (cleanTag.isEmpty) {
        final raw = await _fetcher(
          'https://api.bgm.tv/v0/subjects?type=2&sort=rank&limit=$limit',
          headers: kBangumiApiHeaders,
        );
        final decoded = jsonDecode(raw);
        final data = decoded is Map
            ? (decoded['data'] as List? ?? const [])
            : const [];
        for (final entry in data.whereType<Map>()) {
          final item = _parseV0Subject(entry.cast<String, dynamic>());
          if (item.id > 0 && item.title.isNotEmpty) out.add(item);
        }
      } else {
        final raw = await _fetcher(
          'https://api.bgm.tv/search/subject/${Uri.encodeComponent(cleanTag)}'
          '?type=2&responseGroup=small&max_results=$limit',
          headers: kBangumiApiHeaders,
        );
        final decoded = jsonDecode(raw);
        final list = decoded is Map
            ? (decoded['list'] as List? ??
                  decoded['data'] as List? ??
                  const [])
            : const [];
        for (final entry in list.whereType<Map>()) {
          final map = entry.cast<String, dynamic>();
          final item = map.containsKey('date')
              ? _parseV0Subject(map)
              : _parseSearchSubject(map);
          if (item.id > 0 && item.title.isNotEmpty) out.add(item);
        }
      }
    } catch (_) {
      // Return empty gracefully when offline or rate-limited.
    }

    if (out.isNotEmpty) {
      _trendingCache[cacheKey] = out;
      await _writeDiskTrending(cacheKey, out);
    }
    return out;
  }

  /// Searches Bangumi for the best-matching anime subject by keyword.
  Future<BangumiSubjectDetail?> searchSubject(String rawTitle) async {
    final clean = _cleanSearchTitle(rawTitle);
    if (clean.isEmpty) return null;
    final key = clean.toLowerCase();
    if (_searchCache.containsKey(key)) return _searchCache[key];

    final diskHit = await _readDiskSearch(key);
    if (diskHit != null) {
      _searchCache[key] = diskHit;
      return diskHit;
    }

    try {
      final url =
          'https://api.bgm.tv/search/subject/${Uri.encodeComponent(clean)}'
          '?type=2&responseGroup=small';
      final raw = await _fetcher(url, headers: kBangumiApiHeaders);
      final decoded = jsonDecode(raw);
      final list = decoded is Map<String, dynamic>
          ? (decoded['list'] as List? ?? const [])
          : const [];
      if (list.isEmpty) {
        _searchCache[key] = null;
        return null;
      }

      BangumiSubjectDetail? best;
      var bestScore = -1;
      for (final entry in list.whereType<Map>()) {
        final map = entry.cast<String, dynamic>();
        final candidate = _parseSearchSubject(map);
        if (candidate.id <= 0 || candidate.title.isEmpty) continue;
        final score = _titleMatchScore(clean, candidate);
        if (score > bestScore) {
          bestScore = score;
          best = candidate;
        }
      }

      _searchCache[key] = best;
      if (best != null) await _writeDiskSearch(key, best);
      return best;
    } catch (_) {
      return null;
    }
  }

  /// Fetches full Bangumi subject details + episode Chinese titles & plot summaries.
  Future<BangumiAnimeEnrichment?> fetchEnrichment({
    required String title,
    int? subjectId,
  }) async {
    var resolvedId = subjectId;
    if (resolvedId == null || resolvedId <= 0) {
      final hit = await searchSubject(title);
      resolvedId = hit?.id;
    }
    if (resolvedId == null || resolvedId <= 0) return null;

    if (_detailCache.containsKey(resolvedId)) return _detailCache[resolvedId];
    final diskHit = await _readDiskDetail(resolvedId);
    if (diskHit != null) {
      _detailCache[resolvedId] = diskHit;
      return diskHit;
    }

    try {
      final results = await Future.wait<String?>([
        _fetcher(
          'https://api.bgm.tv/v0/subjects/$resolvedId',
          headers: kBangumiApiHeaders,
        ).then<String?>((v) => v).catchError((_) => null),
        _fetcher(
          'https://api.bgm.tv/v0/episodes?subject_id=$resolvedId&type=0&limit=100',
          headers: kBangumiApiHeaders,
        ).then<String?>((v) => v).catchError((_) => null),
      ]);

      final subjectRaw = results[0];
      if (subjectRaw == null || subjectRaw.trim().isEmpty) return null;
      final subjectJson = jsonDecode(subjectRaw);
      if (subjectJson is! Map) return null;
      final subject = _parseV0Subject(subjectJson.cast<String, dynamic>());

      final episodesMap = <int, BangumiEpisodeMeta>{};
      final epRaw = results[1];
      if (epRaw != null && epRaw.trim().isNotEmpty) {
        final epDecoded = jsonDecode(epRaw);
        final data = epDecoded is Map
            ? (epDecoded['data'] as List? ?? const [])
            : const [];
        for (final entry in data.whereType<Map>()) {
          final ep = _parseV0Episode(entry.cast<String, dynamic>());
          if (ep.episodeNumber > 0) {
            episodesMap[ep.episodeNumber] = ep;
          }
        }
      }

      final enrichment = BangumiAnimeEnrichment(
        subject: subject,
        episodesByNumber: episodesMap,
      );
      _detailCache[resolvedId] = enrichment;
      await _writeDiskDetail(resolvedId, enrichment);
      return enrichment;
    } catch (_) {
      return null;
    }
  }

  String _cleanSearchTitle(String raw) {
    var s = raw.trim();
    s = s.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
    s = s.replaceAll(RegExp(r'【[^】]*】'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  int _titleMatchScore(String query, BangumiSubjectDetail candidate) {
    final q = query.toLowerCase();
    final t = candidate.title.toLowerCase();
    final o = (candidate.originalTitle ?? '').toLowerCase();
    var score = 0;
    if (t == q || o == q) {
      score += 100;
    } else if (t.contains(q) || q.contains(t) || (o.isNotEmpty && o.contains(q))) {
      score += 50;
    }
    if (candidate.coverUrl != null && candidate.coverUrl!.isNotEmpty) score += 10;
    if (candidate.rating != null && candidate.rating! > 0) score += 5;
    return score;
  }

  BangumiSubjectDetail _parseSearchSubject(Map<String, dynamic> map) {
    final cn = map['name_cn']?.toString().trim() ?? '';
    final orig = map['name']?.toString().trim() ?? '';
    final title = cn.isNotEmpty ? cn : orig;
    final imgs = map['images'];
    final cover = imgs is Map
        ? (imgs['large'] ?? imgs['common'] ?? imgs['medium'])?.toString()
        : null;
    final ratingObj = map['rating'];
    final score = ratingObj is Map ? (ratingObj['score'] as num?)?.toDouble() : null;
    final summary = map['summary']?.toString().trim();
    final airDate = map['air_date']?.toString().trim();
    return BangumiSubjectDetail(
      id: (map['id'] as num?)?.toInt() ?? 0,
      title: title,
      originalTitle: orig.isNotEmpty && orig != title ? orig : null,
      coverUrl: (cover != null && isValidKazumiHttpUrl(cover)) ? cover : null,
      rating: score,
      airDate: (airDate != null && airDate.isNotEmpty) ? airDate : null,
      summary: (summary != null && summary.isNotEmpty) ? summary : null,
      totalEpisodes: (map['eps'] as num?)?.toInt(),
    );
  }

  BangumiSubjectDetail _parseV0Subject(Map<String, dynamic> map) {
    final cn = map['name_cn']?.toString().trim() ?? '';
    final orig = map['name']?.toString().trim() ?? '';
    final title = cn.isNotEmpty ? cn : orig;
    final imgs = map['images'];
    final cover = imgs is Map
        ? (imgs['large'] ?? imgs['common'] ?? imgs['medium'])?.toString()
        : null;
    final ratingObj = map['rating'];
    final score = ratingObj is Map ? (ratingObj['score'] as num?)?.toDouble() : null;
    final summary = map['summary']?.toString().trim();
    final date = map['date']?.toString().trim();
    final rawTags = map['tags'] as List? ?? const [];
    final tags = <String>[
      for (final t in rawTags.take(6))
        if (t is Map && (t['name']?.toString().trim().isNotEmpty ?? false))
          t['name'].toString().trim(),
    ];
    final eps = (map['total_episodes'] as num?)?.toInt() ??
        (map['eps'] as num?)?.toInt();
    return BangumiSubjectDetail(
      id: (map['id'] as num?)?.toInt() ?? 0,
      title: title,
      originalTitle: orig.isNotEmpty && orig != title ? orig : null,
      coverUrl: (cover != null && isValidKazumiHttpUrl(cover)) ? cover : null,
      rating: score,
      airDate: (date != null && date.isNotEmpty) ? date : null,
      summary: (summary != null && summary.isNotEmpty) ? summary : null,
      tags: tags,
      totalEpisodes: eps,
    );
  }

  BangumiEpisodeMeta _parseV0Episode(Map<String, dynamic> map) {
    final cn = map['name_cn']?.toString().trim() ?? '';
    final orig = map['name']?.toString().trim() ?? '';
    final title = cn.isNotEmpty ? cn : orig;
    final desc = map['desc']?.toString().trim();
    final airdate = map['airdate']?.toString().trim();
    final duration = map['duration']?.toString().trim();
    return BangumiEpisodeMeta(
      id: (map['id'] as num?)?.toInt() ?? 0,
      sort: (map['sort'] as num?)?.round() ?? 0,
      ep: (map['ep'] as num?)?.round() ?? 0,
      title: title,
      originalTitle: orig.isNotEmpty && orig != title ? orig : null,
      airDate: (airdate != null && airdate.isNotEmpty) ? airdate : null,
      duration: (duration != null && duration.isNotEmpty) ? duration : null,
      summary: (desc != null && desc.isNotEmpty) ? desc : null,
    );
  }

  Future<File?> _cacheFile(String fileName) async {
    if (memoryOnly) return null;
    try {
      final root = cacheDir ?? await getApplicationSupportDirectory();
      final dir = Directory(
        '${root.path}${Platform.pathSeparator}fira_kazumi${Platform.pathSeparator}bangumi_cache',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$fileName');
    } catch (_) {
      return null;
    }
  }

  String _hashKey(String input) =>
      input.codeUnits.fold<int>(0x811c9dc5, (h, c) => ((h ^ c) * 0x01000193) & 0xffffffff).toRadixString(16);

  Future<BangumiSubjectDetail?> _readDiskSearch(String key) async {
    try {
      final f = await _cacheFile('s_${_hashKey(key)}.json');
      if (f == null || !f.existsSync()) return null;
      final map = jsonDecode(f.readAsStringSync());
      if (map is! Map<String, dynamic>) return null;
      return BangumiSubjectDetail.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDiskSearch(String key, BangumiSubjectDetail detail) async {
    try {
      final f = await _cacheFile('s_${_hashKey(key)}.json');
      f?.writeAsStringSync(jsonEncode(detail.toJson()), flush: true);
    } catch (_) {}
  }

  Future<BangumiAnimeEnrichment?> _readDiskDetail(int subjectId) async {
    try {
      final f = await _cacheFile('d_$subjectId.json');
      if (f == null || !f.existsSync()) return null;
      final map = jsonDecode(f.readAsStringSync());
      if (map is! Map<String, dynamic>) return null;
      return BangumiAnimeEnrichment.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDiskDetail(
    int subjectId,
    BangumiAnimeEnrichment enrichment,
  ) async {
    try {
      final f = await _cacheFile('d_$subjectId.json');
      f?.writeAsStringSync(jsonEncode(enrichment.toJson()), flush: true);
    } catch (_) {}
  }

  Future<List<BangumiSubjectDetail>?> _readDiskTrending(String key) async {
    try {
      final f = await _cacheFile('t_${_hashKey(key)}.json');
      if (f == null || !f.existsSync()) return null;
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return null;
      return [
        for (final e in decoded.whereType<Map>())
          BangumiSubjectDetail.fromJson(e.cast<String, dynamic>()),
      ];
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDiskTrending(
    String key,
    List<BangumiSubjectDetail> items,
  ) async {
    try {
      final f = await _cacheFile('t_${_hashKey(key)}.json');
      f?.writeAsStringSync(
        jsonEncode([for (final e in items) e.toJson()]),
        flush: true,
      );
    } catch (_) {}
  }
}

final bangumiEnricherProvider = Provider<BangumiAnimeEnricher>(
  (ref) => BangumiAnimeEnricher(
    fetcher: ref.read(kazumiEngineProvider).fetcher,
    memoryOnly: ref.read(kazumiStoreProvider).memoryOnly,
  ),
);

final bangumiTrendingProvider =
    FutureProvider.family<List<BangumiSubjectDetail>, String?>(
      (ref, tag) =>
          ref.watch(bangumiEnricherProvider).fetchTrendingSubjects(tag: tag),
    );

final bangumiSearchSubjectProvider =
    FutureProvider.family<BangumiSubjectDetail?, String>(
      (ref, title) => ref.watch(bangumiEnricherProvider).searchSubject(title),
    );

typedef BangumiEnrichKey = ({String title, int? subjectId});

final bangumiAnimeEnrichmentProvider =
    FutureProvider.family<BangumiAnimeEnrichment?, BangumiEnrichKey>(
      (ref, key) => ref
          .watch(bangumiEnricherProvider)
          .fetchEnrichment(title: key.title, subjectId: key.subjectId),
    );
