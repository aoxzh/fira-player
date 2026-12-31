// Zero-FRB JSON RPC extensions for Multi-Person Search (`library:search_persons`).

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'fira_core_service.dart';

/// Zero-FRB query prefix matching Rust `rpc_registry.rs` (`library` namespace).
const String kQueryLibrarySearchPersonsPrefix =
    '__fira_query__:library:search_persons:';

const List<String> _kPersonRolePriority = <String>[
  'director',
  'actor',
  'writer',
  'producer',
  'studio',
  'crew',
];

String _normalizeRoleToken(String raw) => switch (raw.trim().toLowerCase()) {
  'director' => 'director',
  'actor' || 'actress' || 'cast' || 'voice' => 'actor',
  'writer' || 'screenplay' || 'author' => 'writer',
  'producer' || 'executive producer' => 'producer',
  'studio' || 'company' || 'production' => 'studio',
  _ => 'crew',
};

int _rolePriorityIndex(String role) {
  final idx = _kPersonRolePriority.indexOf(role);
  return idx < 0 ? _kPersonRolePriority.length : idx;
}

List<String> _orderedUniqueRoles(Iterable<String> rawRoles) {
  final seen = <String>{};
  final normalized = <String>[];
  for (final raw in rawRoles) {
    final token = _normalizeRoleToken(raw);
    if (seen.add(token)) normalized.add(token);
  }
  normalized.sort((a, b) => _rolePriorityIndex(a).compareTo(_rolePriorityIndex(b)));
  return normalized;
}

/// Lightweight person search result item returned by `library:search_persons`.
@immutable
class FiraPersonSearchItem {
  const FiraPersonSearchItem({
    required this.id,
    required this.name,
    this.originalName,
    this.tmdbId,
    this.profileImagePath,
    this.roles = const [],
    this.primaryRole,
    this.mediaCount = 0,
  });

  final int id;
  final String name;
  final String? originalName;
  final int? tmdbId;
  final String? profileImagePath;
  final List<String> roles;
  final String? primaryRole;
  final int mediaCount;

  /// Normalized primary role token for badge display (`director` | `actor` |
  /// `writer` | `producer` | `studio` | `crew`).
  String get effectivePrimaryRole {
    final raw = primaryRole?.trim();
    if (raw != null && raw.isNotEmpty) return _normalizeRoleToken(raw);
    if (roles.isNotEmpty) return _normalizeRoleToken(roles.first);
    return 'crew';
  }

  /// Parses one JSON object from `library:search_persons`.
  factory FiraPersonSearchItem.fromJson(Map<String, dynamic> json) {
    final rawRoles = json['roles'];
    final roles = rawRoles is List
        ? _orderedUniqueRoles(
            rawRoles.where((e) => e != null).map((e) => e.toString()),
          )
        : const <String>[];
    final rawPrimary = json['primary_role']?.toString().trim();
    final primaryRole = (rawPrimary != null && rawPrimary.isNotEmpty)
        ? _normalizeRoleToken(rawPrimary)
        : (roles.isNotEmpty ? roles.first : null);
    final rawOriginal = json['original_name']?.toString().trim();
    final rawAvatar = json['profile_image_path']?.toString().trim();
    final rawMediaCount = (json['media_count'] as num?)?.toInt() ?? 0;

    return FiraPersonSearchItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? '',
      originalName: (rawOriginal != null && rawOriginal.isNotEmpty)
          ? rawOriginal
          : null,
      tmdbId: (json['tmdb_id'] as num?)?.toInt(),
      profileImagePath: (rawAvatar != null && rawAvatar.isNotEmpty)
          ? rawAvatar
          : null,
      roles: roles,
      primaryRole: primaryRole,
      mediaCount: rawMediaCount < 0 ? 0 : rawMediaCount,
    );
  }

  /// Adapts a full [FiraPersonDetail] (e.g. legacy fallback or `initialPeople`).
  factory FiraPersonSearchItem.fromDetail(FiraPersonDetail detail) {
    final orderedRoles = _orderedUniqueRoles([
      ...detail.roles,
      for (final c in detail.credits) c.role,
    ]);
    final uniqueMediaIds = <int>{
      for (final c in detail.credits) c.item.id,
    };
    return FiraPersonSearchItem(
      id: detail.id,
      name: detail.name,
      originalName: detail.originalName,
      tmdbId: detail.tmdbId,
      profileImagePath: detail.profileImagePath,
      roles: orderedRoles,
      primaryRole: orderedRoles.isNotEmpty ? orderedRoles.first : null,
      mediaCount: uniqueMediaIds.isNotEmpty
          ? uniqueMediaIds.length
          : detail.credits.length,
    );
  }

  /// Serializes this item using the canonical snake_case RPC wire schema.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'original_name': originalName,
    'tmdb_id': tmdbId,
    'profile_image_path': profileImagePath,
    'roles': roles,
    'primary_role': primaryRole,
    'media_count': mediaCount,
  };
}

/// Zero-FRB multi-person search extensions on [FiraCoreService].
extension FiraSearchRpcExt on FiraCoreService {
  /// Searches people across `name`, OpenCC-normalized `norm_name`, and
  /// `original_name`, ranked by exact > prefix > substring and credit count.
  ///
  /// Falls back to legacy `findPersonByName` + `getPersonDetail` when the
  /// underlying `getSetting` returns `null` (e.g. older unit-test mocks).
  /// Malformed non-null JSON payloads return an empty list safely.
  Future<List<FiraPersonSearchItem>> searchPersons(
    String query, {
    int limit = 16,
    int? profileId,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final clampedLimit = limit.clamp(1, 50);
    final payload = jsonEncode(<String, dynamic>{
      'query': trimmed,
      'limit': clampedLimit,
      'profile_id': profileId,
    });
    final raw = await getSetting('$kQueryLibrarySearchPersonsPrefix$payload');
    if (raw != null) {
      if (raw.trim().isEmpty) return const [];
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) return const [];
        final out = <FiraPersonSearchItem>[];
        for (final entry in decoded) {
          if (entry is! Map) continue;
          final map = entry is Map<String, dynamic>
              ? entry
              : entry.map((k, v) => MapEntry(k.toString(), v));
          final item = FiraPersonSearchItem.fromJson(map);
          if (item.id > 0 && item.name.trim().isNotEmpty) {
            out.add(item);
          }
        }
        return out;
      } on FormatException {
        return const [];
      }
    }

    // Legacy fallback for mocks implementing only `findPersonByName`.
    try {
      final personId = await findPersonByName(trimmed);
      if (personId == null || personId <= 0) return const [];
      final detail = await getPersonDetail(personId);
      if (detail == null) return const [];
      return [FiraPersonSearchItem.fromDetail(detail)];
    } catch (_) {
      return const [];
    }
  }
}
