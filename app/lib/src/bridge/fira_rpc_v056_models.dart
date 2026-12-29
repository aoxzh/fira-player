// Zero-FRB JSON RPC constants and immutable models introduced in v0.5.6:
// - Cooperative scan & enrich cancellation (`__fira_cmd__:scan:cancel`, `__fira_cmd__:enrich:cancel`)
// - Rich source connection diagnostics (`__fira_query__:source:diagnose:<json>`)
// - Item external IDs lookup (`__fira_query__:media:external_ids:<item_id>`)
// - Scrobbler Bangumi watching sync & Simkl history sync

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Cancel active source scan(s): payload `{"source_id": int|null}` (null = cancel all).
const String kFiraCmdScanCancel = '__fira_cmd__:scan:cancel';

/// Cancel active library/batch metadata enrichment: payload `{}`.
const String kFiraCmdEnrichCancel = '__fira_cmd__:enrich:cancel';

/// Source diagnostics query prefix: payload `{"source_id": int}` OR `{"config": {...}, "password"?: String}`.
const String kFiraQuerySourceDiagnosePrefix = '__fira_query__:source:diagnose:';

/// Item external IDs query prefix (`__fira_query__:media:external_ids:<item_id>`).
const String kFiraQueryMediaExternalIdsPrefix =
    '__fira_query__:media:external_ids:';

/// Bangumi watching anime list query (`__fira_query__:scrobbler:bangumi_watching`).
const String kFiraQueryScrobblerBangumiWatching =
    '__fira_query__:scrobbler:bangumi_watching';

/// Simkl manual sync / verification command (`__fira_cmd__:scrobbler:simkl_sync`).
const String kFiraCmdScrobblerSimklSync = '__fira_cmd__:scrobbler:simkl_sync';

/// Simkl sync result JSON key (`__fira_cmd_result__:scrobbler:simkl_sync`).
const String kFiraCmdResultScrobblerSimklSync =
    '__fira_cmd_result__:scrobbler:simkl_sync';

/// Rich source diagnostics payload returned by `__fira_query__:source:diagnose:<json>`.
@immutable
class FiraSourceDiagnoseResult {
  const FiraSourceDiagnoseResult({
    required this.ok,
    this.latencyMs = 0,
    this.stage = 'done',
    this.entryCount,
    this.writable,
    this.serverInfo,
    this.errorCode,
    this.errorDetail,
  });

  final bool ok;
  final int latencyMs;

  /// One of `"connect"`, `"auth"`, `"tls"`, `"list_dir"`, `"done"`.
  final String stage;
  final int? entryCount;
  final bool? writable;
  final String? serverInfo;
  final String? errorCode;
  final String? errorDetail;

  bool get isTlsFailure =>
      !ok &&
      (stage.toLowerCase() == 'tls' ||
          (errorCode?.toLowerCase().contains('tls') ?? false) ||
          (errorCode?.toLowerCase().contains('cert') ?? false));

  factory FiraSourceDiagnoseResult.fromJson(Map<String, dynamic> json) {
    String? clean(Object? v) {
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    return FiraSourceDiagnoseResult(
      ok: json['ok'] == true,
      latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
      stage: clean(json['stage']) ?? (json['ok'] == true ? 'done' : 'connect'),
      entryCount: (json['entry_count'] as num?)?.toInt(),
      writable: json['writable'] is bool ? json['writable'] as bool : null,
      serverInfo: clean(json['server_info']),
      errorCode: clean(json['error_code']),
      errorDetail: clean(json['error_detail']),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'ok': ok,
    'latency_ms': latencyMs,
    'stage': stage,
    'entry_count': entryCount,
    'writable': writable,
    'server_info': serverInfo,
    'error_code': errorCode,
    'error_detail': errorDetail,
  };
}

/// Watching anime collection item returned by `__fira_query__:scrobbler:bangumi_watching`.
@immutable
class FiraBangumiWatchingItem {
  const FiraBangumiWatchingItem({
    required this.subjectId,
    required this.name,
    this.nameCn = '',
    this.epStatus = 0,
    this.totalEpisodes = 0,
    this.updatedAt = '',
  });

  final int subjectId;
  final String name;
  final String nameCn;
  final int epStatus;
  final int totalEpisodes;
  final String updatedAt;

  String get displayName => nameCn.trim().isNotEmpty ? nameCn.trim() : name;

  factory FiraBangumiWatchingItem.fromJson(Map<String, dynamic> json) =>
      FiraBangumiWatchingItem(
        subjectId: (json['subject_id'] as num?)?.toInt() ?? 0,
        name: (json['name'] ?? '').toString(),
        nameCn: (json['name_cn'] ?? '').toString(),
        epStatus: (json['ep_status'] as num?)?.toInt() ?? 0,
        totalEpisodes: (json['total_episodes'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updated_at'] ?? '').toString(),
      );

  static List<FiraBangumiWatchingItem> decodeList(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return const <FiraBangumiWatchingItem>[];
    final decoded = jsonDecode(trimmed);
    final List<dynamic> list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map && decoded['items'] is List) {
      list = decoded['items'] as List<dynamic>;
    } else {
      return const <FiraBangumiWatchingItem>[];
    }
    return <FiraBangumiWatchingItem>[
      for (final entry in list)
        if (entry is Map)
          FiraBangumiWatchingItem.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }
}

/// Summary returned by `__fira_cmd__:scrobbler:simkl_sync` via `__fira_cmd_result__:scrobbler:simkl_sync`.
@immutable
class FiraSimklSyncResult {
  const FiraSimklSyncResult({
    this.ok = true,
    this.pulled = 0,
    this.matched = 0,
    this.updated = 0,
    this.pushed = 0,
    this.error,
    this.hasCounts = false,
  });

  final bool ok;
  final int pulled;
  final int matched;
  final int updated;
  final int pushed;
  final String? error;
  final bool hasCounts;

  factory FiraSimklSyncResult.fromJson(Map<String, dynamic> json) {
    final errRaw = json['error']?.toString().trim();
    final hasCounts =
        json.containsKey('pulled') ||
        json.containsKey('matched') ||
        json.containsKey('updated');
    return FiraSimklSyncResult(
      ok: json['ok'] != false && (errRaw == null || errRaw.isEmpty),
      pulled: (json['pulled'] as num?)?.toInt() ?? 0,
      matched: (json['matched'] as num?)?.toInt() ?? 0,
      updated: (json['updated'] as num?)?.toInt() ?? 0,
      pushed: (json['pushed'] as num?)?.toInt() ?? 0,
      error: (errRaw == null || errRaw.isEmpty) ? null : errRaw,
      hasCounts: hasCounts,
    );
  }
}

/// Persisted external metadata provider IDs for a library media item.
@immutable
class FiraItemExternalIds {
  const FiraItemExternalIds({
    this.tmdbId,
    this.imdbId,
    this.bangumiId,
    this.tvdbId,
  });

  static const FiraItemExternalIds empty = FiraItemExternalIds();

  final int? tmdbId;
  final String? imdbId;
  final int? bangumiId;
  final int? tvdbId;

  bool get isEmpty =>
      tmdbId == null &&
      (imdbId == null || imdbId!.isEmpty) &&
      bangumiId == null &&
      tvdbId == null;

  FiraItemExternalIds mergeFallback(FiraItemExternalIds fallback) =>
      FiraItemExternalIds(
        tmdbId: tmdbId ?? fallback.tmdbId,
        imdbId: (imdbId != null && imdbId!.isNotEmpty)
            ? imdbId
            : fallback.imdbId,
        bangumiId: bangumiId ?? fallback.bangumiId,
        tvdbId: tvdbId ?? fallback.tvdbId,
      );

  static int? _parsePosInt(Object? v) {
    final n = switch (v) {
      int i => i,
      num x => x.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };
    return (n != null && n > 0) ? n : null;
  }

  static String? _parseImdb(Object? v) {
    if (v == null) return null;
    final s = v.toString().trim().toLowerCase();
    return RegExp(r'^tt\d{5,12}$').hasMatch(s) ? s : null;
  }

  factory FiraItemExternalIds.fromJson(Map<String, dynamic> json) =>
      FiraItemExternalIds(
        tmdbId: _parsePosInt(json['tmdb_id'] ?? json['tmdbId']),
        imdbId: _parseImdb(json['imdb_id'] ?? json['imdbId']),
        bangumiId: _parsePosInt(json['bangumi_id'] ?? json['bangumiId']),
        tvdbId: _parsePosInt(json['tvdb_id'] ?? json['tvdbId']),
      );

  /// Best-effort fallback parsing from a media item `uid` (e.g. `tmdb:movie:27205`,
  /// `imdb:tt1375666`, `bgm:400602`, `bangumi:400602`).
  factory FiraItemExternalIds.fromUid(String? uid) {
    final raw = uid?.trim() ?? '';
    if (raw.isEmpty) return FiraItemExternalIds.empty;
    int? tmdbId;
    String? imdbId;
    int? bangumiId;
    final tmdbMatch = RegExp(
      r'^tmdb:(?:movie|tv|series|anime):(\d+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (tmdbMatch != null) {
      tmdbId = _parsePosInt(tmdbMatch.group(1));
    }
    final imdbMatch = RegExp(
      r'\b(tt\d{5,12})\b',
      caseSensitive: false,
    ).firstMatch(raw);
    if (imdbMatch != null) {
      imdbId = imdbMatch.group(1)?.toLowerCase();
    }
    final bgmMatch = RegExp(
      r'^(?:bgm|bangumi):(?:subject:)?(\d+)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (bgmMatch != null) {
      bangumiId = _parsePosInt(bgmMatch.group(1));
    }
    return FiraItemExternalIds(
      tmdbId: tmdbId,
      imdbId: imdbId,
      bangumiId: bangumiId,
    );
  }
}
