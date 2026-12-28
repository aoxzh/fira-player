// F3: Per-Profile Watch History Timeline & Rich Viewing Analytics Models + Zero-FRB RPC.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';

/// Zero-FRB query prefix for profile-scoped detailed viewing stats & history.
const String kFiraQueryStatsDetailedPrefix = '__fira_query__:stats:detailed:';

/// Zero-FRB command key for removing a single entry from watch history.
const String kFiraCmdStatsRemoveHistory = '__fira_cmd__:stats:remove_history';

int _readInt(Object? v, [int fallback = 0]) =>
    v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? fallback);

double _readDouble(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? fallback);

String? _readOptStr(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

FiraMediaItem _mediaItemFromStatsJson(Map<String, dynamic> m) => FiraMediaItem(
  id: _readInt(m['id']),
  uid: (m['uid'] ?? '').toString(),
  kind: (m['kind'] ?? 'other').toString(),
  parentId: m['parent_id'] == null ? null : _readInt(m['parent_id']),
  seasonNo: m['season_no'] == null ? null : _readInt(m['season_no']),
  episodeNo: m['episode_no'] == null ? null : _readInt(m['episode_no']),
  title: (m['title'] ?? '').toString(),
  originalTitle: _readOptStr(m['original_title']),
  year: m['year'] == null ? null : _readInt(m['year']),
  overview: _readOptStr(m['overview']),
  rating: m['rating'] == null ? null : _readDouble(m['rating']),
  durationMs: _readInt(m['duration_ms']),
  posterPath: _readOptStr(m['poster_path']),
  backdropPath: _readOptStr(m['backdrop_path']),
  resolutionBadge: _readOptStr(m['resolution_badge']),
  hdrBadge: _readOptStr(m['hdr_badge']),
  videoCodec: _readOptStr(m['video_codec']),
  positionMs: _readInt(m['position_ms']),
  isWatched: m['is_watched'] == true || m['is_watched'] == 1,
  isFavorite: m['is_favorite'] == true || m['is_favorite'] == 1,
  childCount: _readInt(m['child_count']),
);

FiraViewingStats _viewingStatsFromJson(Map<String, dynamic> m) {
  final rawRecent = m['recent_watched'];
  return FiraViewingStats(
    totalMovies: _readInt(m['total_movies']),
    totalSeries: _readInt(m['total_series']),
    totalEpisodes: _readInt(m['total_episodes']),
    watchedCount: _readInt(m['watched_count']),
    favoriteCount: _readInt(m['favorite_count']),
    totalWatchMs: _readInt(m['total_watch_ms']),
    totalLibraryBytes: _readInt(m['total_library_bytes']),
    uhd4kCount: _readInt(m['uhd_4k_count']),
    hdrCount: _readInt(m['hdr_count']),
    recentWatched: rawRecent is List
        ? [
            for (final entry in rawRecent)
              if (entry is Map)
                _mediaItemFromStatsJson(Map<String, dynamic>.from(entry)),
          ]
        : const [],
  );
}

/// One UTC day bucket for the 12-week Watch Activity Heatmap.
@immutable
class FiraDailyWatchActivity {
  const FiraDailyWatchActivity({
    required this.date,
    required this.watchMs,
    required this.itemsCount,
  });

  final String date;
  final int watchMs;
  final int itemsCount;

  factory FiraDailyWatchActivity.fromJson(Map<String, dynamic> m) =>
      FiraDailyWatchActivity(
        date: (m['date'] ?? '').toString(),
        watchMs: _readInt(m['watch_ms']),
        itemsCount: _readInt(m['items_count']),
      );
}

/// One calendar month bucket for the Monthly Watch-Time Bar Chart.
@immutable
class StatsMonthlyWatchBucket {
  const StatsMonthlyWatchBucket({
    required this.month,
    required this.watchMs,
    required this.itemsCount,
  });

  final String month;
  final int watchMs;
  final int itemsCount;

  factory StatsMonthlyWatchBucket.fromJson(Map<String, dynamic> m) =>
      StatsMonthlyWatchBucket(
        month: (m['month'] ?? '').toString(),
        watchMs: _readInt(m['watch_ms']),
        itemsCount: _readInt(m['items_count']),
      );
}

/// Generic ranked distribution bucket (genre / decade / codec / HDR).
@immutable
class FiraStatBreakdownBucket {
  const FiraStatBreakdownBucket({required this.label, required this.count});

  final String label;
  final int count;

  factory FiraStatBreakdownBucket.fromJson(Map<String, dynamic> m) =>
      FiraStatBreakdownBucket(
        label: (m['label'] ?? '').toString(),
        count: _readInt(m['count']),
      );
}

/// One timestamped watch history timeline entry.
@immutable
class FiraWatchHistoryEntry {
  const FiraWatchHistoryEntry({
    required this.item,
    required this.lastPlayedAt,
    required this.playCount,
    required this.progressPercent,
  });

  final FiraMediaItem item;
  final int lastPlayedAt;
  final int playCount;
  final double progressPercent;

  DateTime? get playedAt => lastPlayedAt > 0
      ? DateTime.fromMillisecondsSinceEpoch(lastPlayedAt)
      : null;

  factory FiraWatchHistoryEntry.fromJson(Map<String, dynamic> m) {
    final itemMap = m['item'] is Map
        ? Map<String, dynamic>.from(m['item'] as Map)
        : const <String, dynamic>{};
    return FiraWatchHistoryEntry(
      item: _mediaItemFromStatsJson(itemMap),
      lastPlayedAt: _readInt(m['last_played_at']),
      playCount: _readInt(m['play_count']),
      progressPercent: _readDouble(m['progress_percent']).clamp(0.0, 100.0),
    );
  }
}

/// Complete profile-scoped analytics & watch history snapshot (F3).
@immutable
class FiraDetailedViewingStats {
  const FiraDetailedViewingStats({
    this.profileId = 0,
    this.profileName = 'Owner',
    required this.summary,
    this.dailyActivity = const [],
    this.monthlyWatchMs = const [],
    this.topGenres = const [],
    this.decades = const [],
    this.codecs = const [],
    this.hdrFormats = const [],
    this.watchHistory = const [],
    this.currentStreakDays = 0,
    this.longestStreakDays = 0,
  });

  final int profileId;
  final String profileName;
  final FiraViewingStats summary;
  final List<FiraDailyWatchActivity> dailyActivity;
  final List<StatsMonthlyWatchBucket> monthlyWatchMs;
  final List<FiraStatBreakdownBucket> topGenres;
  final List<FiraStatBreakdownBucket> decades;
  final List<FiraStatBreakdownBucket> codecs;
  final List<FiraStatBreakdownBucket> hdrFormats;
  final List<FiraWatchHistoryEntry> watchHistory;
  final int currentStreakDays;
  final int longestStreakDays;

  factory FiraDetailedViewingStats.fromLegacySummary(
    FiraViewingStats summary, {
    int profileId = 0,
    String profileName = 'Owner',
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return FiraDetailedViewingStats(
      profileId: profileId,
      profileName: profileName,
      summary: summary,
      watchHistory: [
        for (var i = 0; i < summary.recentWatched.length; i++)
          FiraWatchHistoryEntry(
            item: summary.recentWatched[i],
            lastPlayedAt: nowMs - i * 3600 * 1000,
            playCount: summary.recentWatched[i].isWatched ? 1 : 0,
            progressPercent: summary.recentWatched[i].isWatched
                ? 100.0
                : (summary.recentWatched[i].durationMs > 0
                      ? ((summary.recentWatched[i].positionMs /
                                    summary.recentWatched[i].durationMs) *
                                100.0)
                            .clamp(0.0, 100.0)
                      : 0.0),
          ),
      ],
    );
  }

  factory FiraDetailedViewingStats.fromJson(Map<String, dynamic> m) {
    List<T> readList<T>(
      Object? raw,
      T Function(Map<String, dynamic>) mapper,
    ) {
      if (raw is! List) return const [];
      return [
        for (final entry in raw)
          if (entry is Map) mapper(Map<String, dynamic>.from(entry)),
      ];
    }

    final summaryMap = m['summary'] is Map
        ? Map<String, dynamic>.from(m['summary'] as Map)
        : const <String, dynamic>{};

    return FiraDetailedViewingStats(
      profileId: _readInt(m['profile_id']),
      profileName: (m['profile_name'] ?? 'Owner').toString(),
      summary: _viewingStatsFromJson(summaryMap),
      dailyActivity: readList(
        m['daily_activity'],
        FiraDailyWatchActivity.fromJson,
      ),
      monthlyWatchMs: readList(
        m['monthly_watch_ms'],
        StatsMonthlyWatchBucket.fromJson,
      ),
      topGenres: readList(m['top_genres'], FiraStatBreakdownBucket.fromJson),
      decades: readList(m['decades'], FiraStatBreakdownBucket.fromJson),
      codecs: readList(m['codecs'], FiraStatBreakdownBucket.fromJson),
      hdrFormats: readList(m['hdr_formats'], FiraStatBreakdownBucket.fromJson),
      watchHistory: readList(
        m['watch_history'],
        FiraWatchHistoryEntry.fromJson,
      ),
      currentStreakDays: _readInt(m['current_streak_days']),
      longestStreakDays: _readInt(m['longest_streak_days']),
    );
  }
}

/// Zero-FRB bridge extension for detailed viewing stats & watch history removal.
extension FiraViewingStatsBridgeExt on FiraCoreService {
  Future<FiraDetailedViewingStats?> viewingStatsDetailed({
    int? profileId,
    int days = 84,
    int historyLimit = 80,
  }) async {
    final payload = <String, Object?>{
      if (profileId != null && profileId > 0) 'profile_id': profileId,
      'days': days,
      'history_limit': historyLimit,
    };
    final raw = await getSetting(
      '$kFiraQueryStatsDetailedPrefix${jsonEncode(payload)}',
    );
    if (raw == null || raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    return FiraDetailedViewingStats.fromJson(
      Map<String, dynamic>.from(decoded),
    );
  }

  Future<void> removeWatchHistoryEntry(
    String itemUid, {
    int? profileId,
  }) async {
    final payload = <String, Object?>{
      'item_uid': itemUid,
      if (profileId != null && profileId > 0) 'profile_id': profileId,
    };
    await setSetting(kFiraCmdStatsRemoveHistory, jsonEncode(payload));
  }
}

/// Profile-scoped detailed viewing analytics provider with graceful legacy fallback.
final detailedViewingStatsProvider = FutureProvider<FiraDetailedViewingStats>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  final active = await ref.watch(activeFamilyProfileProvider.future);
  final core = ref.read(firaCoreProvider);
  try {
    final detailed = await core.viewingStatsDetailed(
      profileId: active.id,
      days: 84,
      historyLimit: 80,
    );
    if (detailed != null) return detailed;
  } catch (_) {}
  final legacy = await core.viewingStats(recentLimit: 30);
  return FiraDetailedViewingStats.fromLegacySummary(
    legacy,
    profileId: active.id,
    profileName: active.name,
  );
});
