// Pure search helpers: recent-query persistence, responsive grid sizing,
// and active-profile-aware local search execution.

import 'dart:convert';

import '../../bridge/fira_library_bridge_ext.dart';
import '../../layout/adaptive_layout.dart';

/// SQLite setting key storing recent search queries (max 10).
const String searchRecentQueriesSettingKey = 'search.recent_queries';
const int kMaxRecentSearchQueries = 10;

/// 平板/桌面搜索框最大宽度（居中悬浮 Liquid Glass 搜索条）。
const double kSearchBarMaxWidth = 680.0;

/// 根据自适应窗口分级计算搜索结果网格卡片最大列宽。
double resolveSearchGridMaxExtent(FiraAdaptiveInfo adaptive) =>
    switch (adaptive.widthClass) {
      WindowWidthClass.compact => 164.0,
      WindowWidthClass.medium => 176.0,
      WindowWidthClass.expanded => 186.0,
      WindowWidthClass.large || WindowWidthClass.extraLarge => 196.0,
    };

/// Decodes a JSON list of recent search queries safely.
List<String> decodeRecentSearchQueries(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final entry in decoded) {
      final q = entry?.toString().trim() ?? '';
      if (q.isNotEmpty && seen.add(q.toLowerCase())) {
        out.add(q);
        if (out.length >= kMaxRecentSearchQueries) break;
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Prepends [query] into [existing], deduplicating case-insensitively and capping at 10.
List<String> recordRecentSearchQuery(List<String> existing, String query) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return existing;
  final needle = trimmed.toLowerCase();
  return <String>[
    trimmed,
    for (final q in existing)
      if (q.toLowerCase() != needle) q,
  ].take(kMaxRecentSearchQueries).toList(growable: false);
}

/// Evaluates whether [profile] requires profile-scoped search and/or content-rating
/// filtering (Kids Mode or explicit maxRating).
({bool isProfileScoped, bool hasContentRatingRestriction})
classifySearchProfileScope(FiraUserProfile? profile) {
  if (profile == null) {
    return (isProfileScoped: false, hasContentRatingRestriction: false);
  }
  return (
    isProfileScoped:
        !profile.isOwner || profile.isKids || profile.maxRating != null,
    hasContentRatingRestriction: profile.isKids || profile.maxRating != null,
  );
}
