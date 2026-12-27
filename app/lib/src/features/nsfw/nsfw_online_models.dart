// Entity-first Peach-Mitao NSFW Online Hub data models.
//
// Compliance invariants:
// - ZERO bundled adult domains, URLs, or catalogs.
// - Per-source secrets (`NsfwSourceSecret`) are modeled separately from
//   `NsfwSourceConfig` so exported/shared configs NEVER contain tokens/cookies.

import 'package:flutter/foundation.dart';

/// Supported pluggable source adapters for the Peach-Mitao NSFW Online Hub.
enum NsfwSourceAdapterType {
  maccmsJson('maccms_json'),
  peachServer('peach_server'),
  customJson('custom_json'),
  directFeed('direct_feed'),
  iwaraApi('iwara_api');

  const NsfwSourceAdapterType(this.wireValue);

  final String wireValue;

  static NsfwSourceAdapterType fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.wireValue == normalized || v.name.toLowerCase() == normalized) {
        return v;
      }
    }
    return switch (normalized) {
      'maccms' || 'applecms' || 'cms' => NsfwSourceAdapterType.maccmsJson,
      'peach' || 'peach_mitao' => NsfwSourceAdapterType.peachServer,
      'custom' || 'json' => NsfwSourceAdapterType.customJson,
      'direct' || 'm3u' || 'rss' || 'feed' => NsfwSourceAdapterType.directFeed,
      'iwara' || 'iwaraapi' || 'iwaratool' => NsfwSourceAdapterType.iwaraApi,
      _ => NsfwSourceAdapterType.maccmsJson,
    };
  }
}

/// Structured failure taxonomy inspired by Peach-Mitao (`PARSER_CONTRACT.md`).
enum NsfwSourceFailureCode {
  cloudflareChallenge,
  authRequired,
  rateLimited,
  geoRestricted,
  notFound,
  gone,
  emptyStream,
  parseError,
  dnsError,
  tlsError,
  timeout,
  serverError,
  ssrfBlocked,
  network,
}

/// Typed source failure with classification code and optional HTTP metadata.
@immutable
class NsfwSourceFailure implements Exception {
  const NsfwSourceFailure({
    required this.code,
    required this.message,
    this.statusCode,
    this.host,
    this.challengeUrl,
    this.cause,
  });

  final NsfwSourceFailureCode code;
  final String message;
  final int? statusCode;
  final String? host;
  final String? challengeUrl;
  final Object? cause;

  bool get isCloudflareChallenge =>
      code == NsfwSourceFailureCode.cloudflareChallenge;

  @override
  String toString() =>
      'NsfwSourceFailure(${code.name}${statusCode != null ? ' HTTP $statusCode' : ''}: $message)';
}

/// Sensitive header names stripped on export and cross-host redirects.
const Set<String> kSensitiveNsfwHeaderNames = {
  'authorization',
  'cookie',
  'x-token',
  'x-api-key',
  'api-key',
  'proxy-authorization',
};

/// Non-secret configuration for a user-supplied NSFW online source.
@immutable
class NsfwSourceConfig {
  const NsfwSourceConfig({
    required this.id,
    required this.name,
    required this.adapterType,
    required this.baseUrl,
    this.enabled = true,
    this.allowLan = false,
    this.customHeaders = const {},
    this.listUrl,
    this.searchUrl,
    this.detailUrl,
    this.categoriesUrl,
    this.fieldMap = const {},
    this.lastStatus,
    this.lastError,
    this.lastCheckedAtMs,
  });

  final String id;
  final String name;
  final NsfwSourceAdapterType adapterType;
  final String baseUrl;
  final bool enabled;

  /// Allows private LAN / localhost connections (e.g., self-hosted Peach server).
  /// Cloud metadata (`169.254.0.0/16`), `0.0.0.0`, and userinfo remain blocked.
  final bool allowLan;
  final Map<String, String> customHeaders;
  final String? listUrl;
  final String? searchUrl;
  final String? detailUrl;
  final String? categoriesUrl;

  /// Dot-path or JSONPath mapping used by `CustomJsonFeedAdapter`.
  final Map<String, String> fieldMap;
  final String? lastStatus;
  final String? lastError;
  final int? lastCheckedAtMs;

  NsfwSourceConfig copyWith({
    String? id,
    String? name,
    NsfwSourceAdapterType? adapterType,
    String? baseUrl,
    bool? enabled,
    bool? allowLan,
    Map<String, String>? customHeaders,
    String? listUrl,
    String? searchUrl,
    String? detailUrl,
    String? categoriesUrl,
    Map<String, String>? fieldMap,
    String? lastStatus,
    String? lastError,
    int? lastCheckedAtMs,
    bool clearLastError = false,
  }) => NsfwSourceConfig(
    id: id ?? this.id,
    name: name ?? this.name,
    adapterType: adapterType ?? this.adapterType,
    baseUrl: baseUrl ?? this.baseUrl,
    enabled: enabled ?? this.enabled,
    allowLan: allowLan ?? this.allowLan,
    customHeaders: customHeaders ?? this.customHeaders,
    listUrl: listUrl ?? this.listUrl,
    searchUrl: searchUrl ?? this.searchUrl,
    detailUrl: detailUrl ?? this.detailUrl,
    categoriesUrl: categoriesUrl ?? this.categoriesUrl,
    fieldMap: fieldMap ?? this.fieldMap,
    lastStatus: lastStatus ?? this.lastStatus,
    lastError: clearLastError ? null : (lastError ?? this.lastError),
    lastCheckedAtMs: lastCheckedAtMs ?? this.lastCheckedAtMs,
  );

  /// Serializes source config. When [redactedForExport] is true, local runtime
  /// health fields and any sensitive headers are stripped.
  Map<String, dynamic> toJson({bool redactedForExport = false}) {
    final safeHeaders = <String, String>{};
    for (final entry in customHeaders.entries) {
      final lower = entry.key.trim().toLowerCase();
      if (kSensitiveNsfwHeaderNames.contains(lower)) continue;
      safeHeaders[entry.key] = entry.value;
    }
    return {
      'id': id,
      'name': name,
      'adapterType': adapterType.wireValue,
      'baseUrl': baseUrl,
      if (!redactedForExport) 'enabled': enabled,
      'allowLan': allowLan,
      if (safeHeaders.isNotEmpty) 'customHeaders': safeHeaders,
      if (listUrl != null && listUrl!.trim().isNotEmpty) 'listUrl': listUrl,
      if (searchUrl != null && searchUrl!.trim().isNotEmpty)
        'searchUrl': searchUrl,
      if (detailUrl != null && detailUrl!.trim().isNotEmpty)
        'detailUrl': detailUrl,
      if (categoriesUrl != null && categoriesUrl!.trim().isNotEmpty)
        'categoriesUrl': categoriesUrl,
      if (fieldMap.isNotEmpty) 'fieldMap': fieldMap,
      if (!redactedForExport && lastStatus != null) 'lastStatus': lastStatus,
      if (!redactedForExport && lastError != null) 'lastError': lastError,
      if (!redactedForExport && lastCheckedAtMs != null)
        'lastCheckedAtMs': lastCheckedAtMs,
    };
  }

  static NsfwSourceConfig fromJson(Map<String, dynamic> json) {
    final rawName = (json['name'] ?? '').toString().trim();
    final rawBaseUrl = (json['baseUrl'] ?? json['base_url'] ?? '')
        .toString()
        .trim();
    final rawId = (json['id'] ?? '').toString().trim();
    final adapter = NsfwSourceAdapterType.fromWire(
      (json['adapterType'] ?? json['adapter_type'] ?? json['type'])?.toString(),
    );
    final rawHeaders = json['customHeaders'] ?? json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        final k = e.key.toString().trim();
        final v = e.value?.toString().trim() ?? '';
        if (k.isEmpty || v.isEmpty) continue;
        if (kSensitiveNsfwHeaderNames.contains(k.toLowerCase())) continue;
        headers[k] = v;
      }
    }
    final rawFieldMap = json['fieldMap'] ?? json['field_map'];
    final fieldMap = <String, String>{};
    if (rawFieldMap is Map) {
      for (final e in rawFieldMap.entries) {
        final k = e.key.toString().trim();
        final v = e.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) fieldMap[k] = v;
      }
    }
    final defaultAllowLan = adapter == NsfwSourceAdapterType.peachServer;
    final id = rawId.isNotEmpty
        ? rawId
        : generateSourceId(rawName.isNotEmpty ? rawName : rawBaseUrl);
    return NsfwSourceConfig(
      id: id,
      name: rawName,
      adapterType: adapter,
      baseUrl: rawBaseUrl,
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
      allowLan: json['allowLan'] is bool
          ? json['allowLan'] as bool
          : (json['allow_lan'] is bool
                ? json['allow_lan'] as bool
                : defaultAllowLan),
      customHeaders: Map.unmodifiable(headers),
      listUrl: _optStr(json['listUrl'] ?? json['list_url']),
      searchUrl: _optStr(json['searchUrl'] ?? json['search_url']),
      detailUrl: _optStr(json['detailUrl'] ?? json['detail_url']),
      categoriesUrl: _optStr(json['categoriesUrl'] ?? json['categories_url']),
      fieldMap: Map.unmodifiable(fieldMap),
      lastStatus: _optStr(json['lastStatus']),
      lastError: _optStr(json['lastError']),
      lastCheckedAtMs: (json['lastCheckedAtMs'] as num?)?.toInt(),
    );
  }

  static String generateSourceId(String seed) {
    final slug = seed
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final suffix = seed.hashCode.toUnsigned(32).toRadixString(36);
    return slug.isEmpty ? 'src_$suffix' : '${slug}_$suffix';
  }
}

/// Isolated local credentials for a source, persisted ONLY in `source_secrets.json`.
@immutable
class NsfwSourceSecret {
  const NsfwSourceSecret({
    required this.sourceId,
    this.token,
    this.refreshToken,
    this.cookie,
    this.apiKey,
    this.tokenHeaderName = 'X-Token',
  });

  final String sourceId;
  final String? token;
  final String? refreshToken;
  final String? cookie;
  final String? apiKey;
  final String tokenHeaderName;

  bool get isEmpty =>
      (token == null || token!.trim().isEmpty) &&
      (refreshToken == null || refreshToken!.trim().isEmpty) &&
      (cookie == null || cookie!.trim().isEmpty) &&
      (apiKey == null || apiKey!.trim().isEmpty);

  /// Builds credential headers to be injected ONLY for the configured origin host.
  Map<String, String> buildCredentialHeaders() {
    final map = <String, String>{};
    final t = token?.trim();
    if (t != null && t.isNotEmpty) {
      final header = tokenHeaderName.trim().isEmpty
          ? 'X-Token'
          : tokenHeaderName.trim();
      final formattedAuth = t.toLowerCase().startsWith('bearer ')
          ? t
          : 'Bearer $t';
      if (header.toLowerCase() == 'authorization') {
        map['Authorization'] = formattedAuth;
      } else {
        map[header] = t;
        map['Authorization'] = formattedAuth;
      }
    }
    final k = apiKey?.trim();
    if (k != null && k.isNotEmpty) {
      map['X-Api-Key'] = k;
    }
    final c = cookie?.trim();
    if (c != null && c.isNotEmpty) {
      map['Cookie'] = c;
    }
    return map;
  }

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    if (token != null && token!.trim().isNotEmpty) 'token': token!.trim(),
    if (refreshToken != null && refreshToken!.trim().isNotEmpty)
      'refreshToken': refreshToken!.trim(),
    if (cookie != null && cookie!.trim().isNotEmpty) 'cookie': cookie!.trim(),
    if (apiKey != null && apiKey!.trim().isNotEmpty) 'apiKey': apiKey!.trim(),
    'tokenHeaderName': tokenHeaderName,
  };

  static NsfwSourceSecret fromJson(Map<String, dynamic> json) =>
      NsfwSourceSecret(
        sourceId: (json['sourceId'] ?? '').toString().trim(),
        token: _optStr(json['token']),
        refreshToken: _optStr(json['refreshToken']),
        cookie: _optStr(json['cookie']),
        apiKey: _optStr(json['apiKey']),
        tokenHeaderName:
            _optStr(json['tokenHeaderName']) ?? 'X-Token',
      );
}

@immutable
class NsfwCategory {
  const NsfwCategory({required this.id, required this.name, this.count});

  final String id;
  final String name;
  final int? count;
}

@immutable
class NsfwVideoSummary {
  const NsfwVideoSummary({
    required this.sourceId,
    required this.itemId,
    required this.title,
    this.code,
    this.coverUrl,
    this.posterUrl,
    this.durationSec,
    this.releaseDate,
    this.actors = const [],
    this.tags = const [],
    this.studio,
    this.series,
    this.qualityBadge,
    this.detailUrl,
    this.webUrl,
    this.streamUrl,
    this.creatorId,
    this.creatorUsername,
    this.creatorName,
    this.rating,
    this.likesCount,
    this.viewsCount,
  });

  final String sourceId;
  final String itemId;
  final String title;
  final String? code;
  final String? coverUrl;
  final String? posterUrl;
  final int? durationSec;
  final String? releaseDate;
  final List<String> actors;
  final List<String> tags;
  final String? studio;
  final String? series;
  final String? qualityBadge;
  final String? detailUrl;
  final String? webUrl;
  final String? streamUrl;
  final String? creatorId;
  final String? creatorUsername;
  final String? creatorName;
  final String? rating;
  final int? likesCount;
  final int? viewsCount;

  String get key => '$sourceId::$itemId';

  String? get bestArtworkUrl =>
      (coverUrl != null && coverUrl!.trim().isNotEmpty)
      ? coverUrl!.trim()
      : ((posterUrl != null && posterUrl!.trim().isNotEmpty)
            ? posterUrl!.trim()
            : null);

  String? get formattedDuration {
    final sec = durationSec;
    if (sec == null || sec <= 0) return null;
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

@immutable
class NsfwStreamOption {
  const NsfwStreamOption({
    required this.label,
    required this.url,
    this.height,
    this.format = 'mp4',
    this.headers = const {},
    this.isPreview = false,
    this.lineName,
  });

  final String label;
  final String url;
  final int? height;
  final String format;
  final Map<String, String> headers;
  final bool isPreview;
  final String? lineName;

  String get displayLabel {
    if (lineName != null &&
        lineName!.trim().isNotEmpty &&
        !label.toLowerCase().contains(lineName!.trim().toLowerCase())) {
      return '${lineName!.trim()} · $label';
    }
    return label;
  }
}

@immutable
class NsfwVideoDetail {
  const NsfwVideoDetail({
    required this.summary,
    this.streams = const [],
    this.previewStreams = const [],
    this.sampleImages = const [],
    this.description,
    this.webUrl,
    this.actors = const [],
    this.tags = const [],
    this.studio,
    this.series,
    this.releaseDate,
    this.durationSec,
    this.fileUrl,
    this.creatorId,
    this.creatorUsername,
    this.creatorName,
    this.liked = false,
    this.likesCount,
    this.viewsCount,
  });

  final NsfwVideoSummary summary;
  final List<NsfwStreamOption> streams;
  final List<NsfwStreamOption> previewStreams;
  final List<String> sampleImages;
  final String? description;
  final String? webUrl;
  final List<String> actors;
  final List<String> tags;
  final String? studio;
  final String? series;
  final String? releaseDate;
  final int? durationSec;
  final String? fileUrl;
  final String? creatorId;
  final String? creatorUsername;
  final String? creatorName;
  final bool liked;
  final int? likesCount;
  final int? viewsCount;

  List<String> get mergedActors =>
      actors.isNotEmpty ? actors : summary.actors;
  List<String> get mergedTags => tags.isNotEmpty ? tags : summary.tags;
  String? get mergedStudio => studio ?? summary.studio;
  String? get mergedSeries => series ?? summary.series;
  String? get mergedReleaseDate => releaseDate ?? summary.releaseDate;
  int? get mergedDurationSec => durationSec ?? summary.durationSec;
  String? get mergedCreatorId => creatorId ?? summary.creatorId;
  String? get mergedCreatorUsername =>
      creatorUsername ?? summary.creatorUsername;
  String? get mergedCreatorName => creatorName ?? summary.creatorName;
  int? get mergedLikesCount => likesCount ?? summary.likesCount;
  int? get mergedViewsCount => viewsCount ?? summary.viewsCount;
}

@immutable
class NsfwPageResult {
  const NsfwPageResult({
    this.items = const [],
    this.page = 1,
    this.hasMore = false,
    this.total,
    this.categories = const [],
  });

  final List<NsfwVideoSummary> items;
  final int page;
  final bool hasMore;
  final int? total;
  final List<NsfwCategory> categories;
}

@immutable
class NsfwEntityCount {
  const NsfwEntityCount({required this.name, required this.count});

  final String name;
  final int count;
}

@immutable
class NsfwEntityIndex {
  const NsfwEntityIndex({
    this.actors = const [],
    this.tags = const [],
    this.studios = const [],
    this.series = const [],
  });

  final List<NsfwEntityCount> actors;
  final List<NsfwEntityCount> tags;
  final List<NsfwEntityCount> studios;
  final List<NsfwEntityCount> series;

  bool get isEmpty =>
      actors.isEmpty && tags.isEmpty && studios.isEmpty && series.isEmpty;
}

@immutable
class NsfwConnectionTestResult {
  const NsfwConnectionTestResult({
    required this.ok,
    required this.latencyMs,
    this.categoryCount = 0,
    this.sampleItemCount = 0,
    this.failure,
    this.message,
  });

  final bool ok;
  final int latencyMs;
  final int categoryCount;
  final int sampleItemCount;
  final NsfwSourceFailure? failure;
  final String? message;
}

/// Isolated online NSFW favorite, wanted-code, and playback progress record.
@immutable
class NsfwWatchEntry {
  const NsfwWatchEntry({
    required this.sourceId,
    required this.itemId,
    required this.title,
    this.code,
    this.coverUrl,
    this.detailUrl,
    this.actors = const [],
    this.tags = const [],
    this.isFavorite = false,
    this.isWanted = false,
    this.lastStreamLabel,
    this.lastPositionMs = 0,
    this.durationMs = 0,
    required this.updatedAtMs,
  });

  final String sourceId;
  final String itemId;
  final String title;
  final String? code;
  final String? coverUrl;
  final String? detailUrl;
  final List<String> actors;
  final List<String> tags;
  final bool isFavorite;
  final bool isWanted;
  final String? lastStreamLabel;
  final int lastPositionMs;
  final int durationMs;
  final int updatedAtMs;

  String get key => '$sourceId::$itemId';

  bool get hasWatchHistory =>
      lastPositionMs > 0 || (lastStreamLabel?.trim().isNotEmpty ?? false);

  double get progressRatio {
    if (durationMs <= 0 || lastPositionMs <= 0) return 0;
    return (lastPositionMs / durationMs).clamp(0.0, 1.0);
  }

  NsfwWatchEntry copyWith({
    String? title,
    String? code,
    String? coverUrl,
    String? detailUrl,
    List<String>? actors,
    List<String>? tags,
    bool? isFavorite,
    bool? isWanted,
    String? lastStreamLabel,
    bool clearLastStreamLabel = false,
    int? lastPositionMs,
    int? durationMs,
    int? updatedAtMs,
  }) => NsfwWatchEntry(
    sourceId: sourceId,
    itemId: itemId,
    title: title ?? this.title,
    code: code ?? this.code,
    coverUrl: coverUrl ?? this.coverUrl,
    detailUrl: detailUrl ?? this.detailUrl,
    actors: actors ?? this.actors,
    tags: tags ?? this.tags,
    isFavorite: isFavorite ?? this.isFavorite,
    isWanted: isWanted ?? this.isWanted,
    lastStreamLabel: clearLastStreamLabel
        ? null
        : (lastStreamLabel ?? this.lastStreamLabel),
    lastPositionMs: lastPositionMs ?? this.lastPositionMs,
    durationMs: durationMs ?? this.durationMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'itemId': itemId,
    'title': title,
    if (code != null && code!.trim().isNotEmpty) 'code': code,
    if (coverUrl != null && coverUrl!.trim().isNotEmpty) 'coverUrl': coverUrl,
    if (detailUrl != null && detailUrl!.trim().isNotEmpty)
      'detailUrl': detailUrl,
    if (actors.isNotEmpty) 'actors': actors,
    if (tags.isNotEmpty) 'tags': tags,
    'isFavorite': isFavorite,
    'isWanted': isWanted,
    if (lastStreamLabel != null && lastStreamLabel!.trim().isNotEmpty)
      'lastStreamLabel': lastStreamLabel,
    'lastPositionMs': lastPositionMs,
    'durationMs': durationMs,
    'updatedAtMs': updatedAtMs,
  };

  static NsfwWatchEntry fromJson(Map<String, dynamic> json) => NsfwWatchEntry(
    sourceId: (json['sourceId'] ?? '').toString().trim(),
    itemId: (json['itemId'] ?? '').toString().trim(),
    title: (json['title'] ?? '').toString().trim(),
    code: _optStr(json['code']),
    coverUrl: _optStr(json['coverUrl']),
    detailUrl: _optStr(json['detailUrl']),
    actors: _stringList(json['actors']),
    tags: _stringList(json['tags']),
    isFavorite: json['isFavorite'] == true,
    isWanted: json['isWanted'] == true,
    lastStreamLabel: _optStr(json['lastStreamLabel']),
    lastPositionMs: (json['lastPositionMs'] as num?)?.toInt() ?? 0,
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
    updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
  );
}

/// Detects standard JAV / creator release codes (e.g. `ABC-123`, `FC2-PPV-123456`).
abstract final class NsfwReleaseCodeDetector {
  static final RegExp _fc2Pattern = RegExp(
    r'\b(FC2[\s_-]*PPV[\s_-]*\d{5,8})\b',
    caseSensitive: false,
  );
  static final RegExp _standardPattern = RegExp(
    r'\b([A-Z]{2,6}-\d{2,6}(?:-[A-Z])?)\b',
    caseSensitive: false,
  );
  static final RegExp _dateCodePattern = RegExp(
    r'\b(\d{6}[_-]\d{2,4})\b',
  );

  /// Extracts a normalized uppercase release code from a query or title, or null.
  static String? detect(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    final fc2 = _fc2Pattern.firstMatch(trimmed);
    if (fc2 != null) {
      return fc2
          .group(1)!
          .toUpperCase()
          .replaceAll(RegExp(r'[\s_]+'), '-');
    }
    final std = _standardPattern.firstMatch(trimmed);
    if (std != null) {
      return std.group(1)!.toUpperCase();
    }
    final date = _dateCodePattern.firstMatch(trimmed);
    if (date != null) {
      return date.group(1)!;
    }
    return null;
  }
}

String? _optStr(Object? raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  return s.isEmpty ? null : s;
}

List<String> _stringList(Object? raw) {
  if (raw is List) {
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }
  return const [];
}
