// Custom Media Libraries JSON RPC bridge extension & Riverpod state.
//
// Communicates over the existing `getSetting` / `setSetting` FFI channel using
// the frozen `__fira_query__:custom_libraries:*`, `__fira_cmd__:custom_libraries:*`,
// and `__fira_cmd_result__:custom_libraries:*` contract (zero `frb_generated.*`
// changes required).

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'fira_core_service.dart';
import 'fira_library_bridge_ext.dart';

/// Frozen JSON RPC query prefixes (read via `getSetting`).
const String kFiraQueryCustomLibrariesList =
    '__fira_query__:custom_libraries:list';
const String kFiraQueryCustomLibrariesItemsPrefix =
    '__fira_query__:custom_libraries:items:';
const String kFiraQueryCustomLibrariesGenresPrefix =
    '__fira_query__:custom_libraries:genres:';

/// Frozen JSON RPC mutation command keys (sent via `setSetting`).
const String kFiraCmdCustomLibrariesCreate =
    '__fira_cmd__:custom_libraries:create';
const String kFiraCmdCustomLibrariesUpdate =
    '__fira_cmd__:custom_libraries:update';
const String kFiraCmdCustomLibrariesDelete =
    '__fira_cmd__:custom_libraries:delete';
const String kFiraCmdCustomLibrariesReorder =
    '__fira_cmd__:custom_libraries:reorder';
const String kFiraCmdCustomLibrariesRescan =
    '__fira_cmd__:custom_libraries:rescan';

/// Frozen JSON RPC command result prefix (read & popped via `getSetting`).
const String kFiraCmdResultCustomLibrariesPrefix =
    '__fira_cmd_result__:custom_libraries:';

/// Supported custom library content types.
const List<String> kCustomLibraryContentTypes = <String>[
  'mixed',
  'movie',
  'tv',
  'anime',
  'home_video',
];

/// Supported icon preset keys for custom libraries.
const List<String> kCustomLibraryIconPresets = <String>[
  'video_library',
  'movie',
  'tv',
  'animation',
  'home_video',
  'folder',
  'star',
  'child_care',
  'high_quality',
  'collections',
  'music_video',
  'auto_awesome',
];

/// Curated accent color presets (`#RRGGBB`) for custom library badges & cards.
const List<String> kCustomLibraryAccentPresets = <String>[
  '#FF6B1A',
  '#FFC14D',
  '#6CE3FF',
  '#AA7BFF',
  '#34C759',
  '#FF4D6D',
  '#3B82F6',
  '#EC4899',
];

/// Resolves an icon preset key to its Material [IconData].
IconData resolveCustomLibraryIcon(String? key) => switch (key?.trim()) {
  'movie' => Icons.movie_outlined,
  'tv' => Icons.tv_rounded,
  'animation' || 'anime' => Icons.animation_rounded,
  'home_video' => Icons.videocam_outlined,
  'folder' => Icons.folder_special_outlined,
  'star' => Icons.star_outline_rounded,
  'child_care' => Icons.child_care_rounded,
  'high_quality' => Icons.hd_outlined,
  'collections' => Icons.collections_bookmark_outlined,
  'music_video' => Icons.music_video_outlined,
  'auto_awesome' => Icons.auto_awesome_outlined,
  'video_library' || _ => Icons.video_library_outlined,
};

/// Parses an optional `#RRGGBB` / `#AARRGGBB` hex string into a [Color].
Color? parseCustomLibraryHexColor(String? raw) {
  final cleaned = raw?.trim().replaceFirst('#', '') ?? '';
  if (cleaned.length == 6) {
    final v = int.tryParse('FF$cleaned', radix: 16);
    return v == null ? null : Color(v);
  }
  if (cleaned.length == 8) {
    final v = int.tryParse(cleaned, radix: 16);
    return v == null ? null : Color(v);
  }
  return null;
}

/// Normalizes a VFS folder path identically to Rust (`/` separators, no leading
/// or trailing `/`, `""` represents the whole source).
String normalizeCustomLibraryFolderPath(String raw) => raw
    .replaceAll('\\', '/')
    .split('/')
    .map((segment) => segment.trim())
    .where((segment) => segment.isNotEmpty && segment != '.' && segment != '..')
    .join('/');

/// Bound folder (or whole source when [folderPath] is empty) belonging to a
/// [FiraCustomLibrary].
@immutable
class FiraCustomLibraryFolder {
  const FiraCustomLibraryFolder({
    this.id = 0,
    required this.sourceId,
    this.sourceName = '',
    this.sourceKind = '',
    this.folderPath = '',
  });

  final int id;
  final int sourceId;
  final String sourceName;
  final String sourceKind;
  final String folderPath;

  bool get isWholeSource => normalizeCustomLibraryFolderPath(folderPath).isEmpty;

  String get normalizedFolderPath => normalizeCustomLibraryFolderPath(folderPath);

  FiraCustomLibraryFolder copyWith({
    int? id,
    int? sourceId,
    String? sourceName,
    String? sourceKind,
    String? folderPath,
  }) => FiraCustomLibraryFolder(
    id: id ?? this.id,
    sourceId: sourceId ?? this.sourceId,
    sourceName: sourceName ?? this.sourceName,
    sourceKind: sourceKind ?? this.sourceKind,
    folderPath: folderPath ?? this.folderPath,
  );

  Map<String, dynamic> toRequestJson() => <String, dynamic>{
    'source_id': sourceId,
    'folder_path': normalizedFolderPath,
  };

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'source_id': sourceId,
    'source_name': sourceName,
    'source_kind': sourceKind,
    'folder_path': normalizedFolderPath,
  };

  factory FiraCustomLibraryFolder.fromJson(Map<String, dynamic> json) =>
      FiraCustomLibraryFolder(
        id: _asInt(json['id']) ?? 0,
        sourceId: _asInt(json['source_id']) ?? 0,
        sourceName: _asString(json['source_name']) ?? '',
        sourceKind: _asString(json['source_kind']) ?? '',
        folderPath: normalizeCustomLibraryFolderPath(
          _asString(json['folder_path']) ?? '',
        ),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraCustomLibraryFolder &&
          sourceId == other.sourceId &&
          normalizedFolderPath == other.normalizedFolderPath;

  @override
  int get hashCode => Object.hash(sourceId, normalizedFolderPath);
}

/// Custom Media Library summary returned by Rust Core (`CustomLibrarySummary`).
@immutable
class FiraCustomLibrary {
  const FiraCustomLibrary({
    required this.id,
    this.uid = '',
    required this.name,
    this.contentType = 'mixed',
    this.icon = 'video_library',
    this.accentColor,
    this.coverMode = 'auto_collage',
    this.customCoverPath,
    this.defaultViewMode,
    this.sortOrder = 0,
    this.showOnHome = true,
    this.strictKind = false,
    this.hideForKids = false,
    this.lastScannedAt,
    this.folders = const <FiraCustomLibraryFolder>[],
    this.allowedProfileIds = const <int>[],
    this.itemCount = 0,
    this.previewPosters = const <String>[],
  });

  final int id;
  final String uid;
  final String name;

  /// `'movie' | 'tv' | 'anime' | 'mixed' | 'home_video'`.
  final String contentType;
  final String icon;
  final String? accentColor;

  /// `'auto_collage' | 'custom'`.
  final String coverMode;
  final String? customCoverPath;

  /// `null | 'grid' | 'backdrop' | 'list' | 'folder'`.
  final String? defaultViewMode;
  final int sortOrder;
  final bool showOnHome;
  final bool strictKind;
  final bool hideForKids;
  final int? lastScannedAt;
  final List<FiraCustomLibraryFolder> folders;
  final List<int> allowedProfileIds;
  final int itemCount;
  final List<String> previewPosters;

  FiraCustomLibrary copyWith({
    int? id,
    String? uid,
    String? name,
    String? contentType,
    String? icon,
    String? accentColor,
    bool clearAccentColor = false,
    String? coverMode,
    String? customCoverPath,
    bool clearCustomCoverPath = false,
    String? defaultViewMode,
    bool clearDefaultViewMode = false,
    int? sortOrder,
    bool? showOnHome,
    bool? strictKind,
    bool? hideForKids,
    int? lastScannedAt,
    List<FiraCustomLibraryFolder>? folders,
    List<int>? allowedProfileIds,
    int? itemCount,
    List<String>? previewPosters,
  }) => FiraCustomLibrary(
    id: id ?? this.id,
    uid: uid ?? this.uid,
    name: name ?? this.name,
    contentType: contentType ?? this.contentType,
    icon: icon ?? this.icon,
    accentColor: clearAccentColor ? null : (accentColor ?? this.accentColor),
    coverMode: coverMode ?? this.coverMode,
    customCoverPath: clearCustomCoverPath
        ? null
        : (customCoverPath ?? this.customCoverPath),
    defaultViewMode: clearDefaultViewMode
        ? null
        : (defaultViewMode ?? this.defaultViewMode),
    sortOrder: sortOrder ?? this.sortOrder,
    showOnHome: showOnHome ?? this.showOnHome,
    strictKind: strictKind ?? this.strictKind,
    hideForKids: hideForKids ?? this.hideForKids,
    lastScannedAt: lastScannedAt ?? this.lastScannedAt,
    folders: folders ?? this.folders,
    allowedProfileIds: allowedProfileIds ?? this.allowedProfileIds,
    itemCount: itemCount ?? this.itemCount,
    previewPosters: previewPosters ?? this.previewPosters,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'uid': uid,
    'name': name,
    'content_type': contentType,
    'icon': icon,
    'accent_color': accentColor,
    'cover_mode': coverMode,
    'custom_cover_path': customCoverPath,
    'default_view_mode': defaultViewMode,
    'sort_order': sortOrder,
    'show_on_home': showOnHome,
    'strict_kind': strictKind,
    'hide_for_kids': hideForKids,
    'last_scanned_at': lastScannedAt,
    'folders': [for (final f in folders) f.toJson()],
    'allowed_profile_ids': allowedProfileIds,
    'item_count': itemCount,
    'preview_posters': previewPosters,
  };

  factory FiraCustomLibrary.fromJson(Map<String, dynamic> json) {
    final rawFolders = json['folders'];
    final folders = rawFolders is List
        ? [
            for (final entry in rawFolders)
              if (entry is Map)
                FiraCustomLibraryFolder.fromJson(
                  Map<String, dynamic>.from(entry),
                ),
          ]
        : const <FiraCustomLibraryFolder>[];

    final rawProfiles = json['allowed_profile_ids'];
    final allowedProfileIds = rawProfiles is List
        ? [
            for (final p in rawProfiles)
              if (_asInt(p) != null) _asInt(p)!,
          ]
        : const <int>[];

    final rawPosters = json['preview_posters'];
    final previewPosters = rawPosters is List
        ? [
            for (final p in rawPosters)
              if (p != null && p.toString().trim().isNotEmpty)
                p.toString().trim(),
          ]
        : const <String>[];

    return FiraCustomLibrary(
      id: _asInt(json['id']) ?? 0,
      uid: _asString(json['uid']) ?? '',
      name: _asString(json['name']) ?? '',
      contentType: _asString(json['content_type']) ?? 'mixed',
      icon: _asString(json['icon']) ?? 'video_library',
      accentColor: _asNonEmptyString(json['accent_color']),
      coverMode: _asString(json['cover_mode']) ?? 'auto_collage',
      customCoverPath: _asNonEmptyString(json['custom_cover_path']),
      defaultViewMode: _asNonEmptyString(json['default_view_mode']),
      sortOrder: _asInt(json['sort_order']) ?? 0,
      showOnHome: _asBool(json['show_on_home'], fallback: true),
      strictKind: _asBool(json['strict_kind'], fallback: false),
      hideForKids: _asBool(json['hide_for_kids'], fallback: false),
      lastScannedAt: _asInt(json['last_scanned_at']),
      folders: List<FiraCustomLibraryFolder>.unmodifiable(folders),
      allowedProfileIds: List<int>.unmodifiable(allowedProfileIds),
      itemCount: _asInt(json['item_count']) ?? 0,
      previewPosters: List<String>.unmodifiable(previewPosters),
    );
  }
}

/// Create/update input payload for a custom media library.
@immutable
class FiraCustomLibraryInput {
  const FiraCustomLibraryInput({
    required this.name,
    this.contentType = 'mixed',
    this.icon = 'video_library',
    this.accentColor,
    this.coverMode = 'auto_collage',
    this.customCoverPath,
    this.defaultViewMode,
    this.showOnHome = true,
    this.strictKind = false,
    this.hideForKids = false,
    this.allowedProfileIds = const <int>[],
    this.folders = const <FiraCustomLibraryFolder>[],
  });

  final String name;
  final String contentType;
  final String icon;
  final String? accentColor;
  final String coverMode;
  final String? customCoverPath;
  final String? defaultViewMode;
  final bool showOnHome;
  final bool strictKind;
  final bool hideForKids;
  final List<int> allowedProfileIds;
  final List<FiraCustomLibraryFolder> folders;

  Map<String, dynamic> toJson({int? id, String? reqId}) => <String, dynamic>{
    'req_id': ?reqId,
    'id': ?id,
    'name': name.trim(),
    'content_type': contentType,
    'icon': icon,
    'accent_color': _asNonEmptyString(accentColor),
    'cover_mode': coverMode,
    'custom_cover_path': coverMode == 'custom'
        ? _asNonEmptyString(customCoverPath)
        : null,
    'default_view_mode': _asNonEmptyString(defaultViewMode),
    'show_on_home': showOnHome,
    'strict_kind': strictKind,
    'hide_for_kids': hideForKids,
    'allowed_profile_ids': allowedProfileIds,
    'folders': [for (final f in folders) f.toRequestJson()],
  };
}

/// Rescan summary returned by `__fira_cmd__:custom_libraries:rescan`.
@immutable
class FiraCustomLibraryRescanReport {
  const FiraCustomLibraryRescanReport({
    required this.libraryId,
    this.sourcesScanned = 0,
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
  });

  final int libraryId;
  final int sourcesScanned;
  final int added;
  final int updated;
  final int removed;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'library_id': libraryId,
    'sources_scanned': sourcesScanned,
    'added': added,
    'updated': updated,
    'removed': removed,
  };

  factory FiraCustomLibraryRescanReport.fromJson(Map<String, dynamic> json) =>
      FiraCustomLibraryRescanReport(
        libraryId: _asInt(json['library_id']) ?? 0,
        sourcesScanned: _asInt(json['sources_scanned']) ?? 0,
        added: _asInt(json['added']) ?? 0,
        updated: _asInt(json['updated']) ?? 0,
        removed: _asInt(json['removed']) ?? 0,
      );
}

/// Decodes a `MediaItemSummary` JSON object from the custom libraries RPC.
FiraMediaItem firaMediaItemFromJson(Map<String, dynamic> json) => FiraMediaItem(
  id: _asInt(json['id']) ?? 0,
  uid: _asString(json['uid']) ?? '',
  kind: _asString(json['kind']) ?? 'movie',
  parentId: _asInt(json['parent_id']),
  seasonNo: _asInt(json['season_no']),
  episodeNo: _asInt(json['episode_no']),
  title: _asString(json['title']) ?? '',
  originalTitle: _asNonEmptyString(json['original_title']),
  year: _asInt(json['year']),
  overview: _asNonEmptyString(json['overview']),
  rating: _asDouble(json['rating']),
  durationMs: _asInt(json['duration_ms']) ?? 0,
  posterPath: _asNonEmptyString(json['poster_path']),
  backdropPath: _asNonEmptyString(json['backdrop_path']),
  resolutionBadge: _asNonEmptyString(json['resolution_badge']),
  hdrBadge: _asNonEmptyString(json['hdr_badge']),
  videoCodec: _asNonEmptyString(json['video_codec']),
  positionMs: _asInt(json['position_ms']) ?? 0,
  isWatched: _asBool(json['is_watched'], fallback: false),
  isFavorite: _asBool(json['is_favorite'], fallback: false),
  childCount: _asInt(json['child_count']) ?? 0,
);

/// Encodes a [FiraMediaItem] to snake_case `MediaItemSummary` JSON.
Map<String, dynamic> firaMediaItemToJson(FiraMediaItem item) =>
    <String, dynamic>{
      'id': item.id,
      'uid': item.uid,
      'kind': item.kind,
      'parent_id': item.parentId,
      'season_no': item.seasonNo,
      'episode_no': item.episodeNo,
      'title': item.title,
      'original_title': item.originalTitle,
      'year': item.year,
      'overview': item.overview,
      'rating': item.rating,
      'duration_ms': item.durationMs,
      'poster_path': item.posterPath,
      'backdrop_path': item.backdropPath,
      'resolution_badge': item.resolutionBadge,
      'hdr_badge': item.hdrBadge,
      'video_codec': item.videoCodec,
      'position_ms': item.positionMs,
      'is_watched': item.isWatched,
      'is_favorite': item.isFavorite,
      'child_count': item.childCount,
    };

/// Decodes a `GenreCount` JSON object from `__fira_query__:custom_libraries:genres:*`.
FiraGenreCount firaGenreCountFromJson(Map<String, dynamic> json) =>
    FiraGenreCount(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']) ?? '',
      itemCount: _asInt(json['item_count']) ?? 0,
    );

/// Encodes a [FiraLibraryFilter] into the frozen snake_case RPC filter object.
Map<String, dynamic> firaLibraryFilterToRpcJson(FiraLibraryFilter filter) =>
    <String, dynamic>{
      'kind': filter.kind,
      'genre': filter.genre,
      'year_min': filter.yearMin,
      'year_max': filter.yearMax,
      'hdr_only': filter.hdrOnly,
      'min_resolution_height': filter.minResolutionHeight,
      'watched_state': filter.watchedState,
      'favorites_only': filter.favoritesOnly,
      'sort_by': filter.sortBy,
      'limit': filter.limit,
      'offset': filter.offset,
    };

/// Pure-Dart test hooks for stubbing custom library bridge operations without
/// loading the native Rust library.
mixin FiraCustomLibraryBridgeHooks {
  Future<List<FiraCustomLibrary>>? onListCustomLibraries({int? profileId}) =>
      null;

  Future<List<FiraMediaItem>>? onListCustomLibraryItems(
    int libraryId,
    FiraLibraryFilter filter, {
    int? profileId,
  }) => null;

  Future<List<FiraGenreCount>>? onListCustomLibraryGenres(int libraryId) =>
      null;

  Future<FiraCustomLibrary>? onCreateCustomLibrary(
    FiraCustomLibraryInput input,
  ) => null;

  Future<FiraCustomLibrary>? onUpdateCustomLibrary(
    int id,
    FiraCustomLibraryInput input,
  ) => null;

  Future<bool>? onDeleteCustomLibrary(int id) => null;

  Future<void>? onReorderCustomLibraries(List<int> ids) => null;

  Future<FiraCustomLibraryRescanReport>? onRescanCustomLibrary(
    int id, {
    bool probeHeaders = true,
  }) => null;
}

int _customLibraryReqSeq = 0;

String _nextCustomLibraryReqId() {
  _customLibraryReqSeq++;
  return 'cl_${DateTime.now().microsecondsSinceEpoch}_$_customLibraryReqSeq';
}

/// Extension exposing Custom Media Libraries RPC operations on [FiraCoreService].
extension FiraCustomLibraryBridgeExt on FiraCoreService {
  FiraCustomLibraryBridgeHooks? get _customLibraryHooks =>
      this is FiraCustomLibraryBridgeHooks
          ? this as FiraCustomLibraryBridgeHooks
          : null;

  Future<Object?> _sendCustomLibraryCommand(
    String commandKey,
    Map<String, dynamic> payload,
  ) async {
    final reqId = (payload['req_id'] as String?) ?? _nextCustomLibraryReqId();
    final body = <String, dynamic>{...payload, 'req_id': reqId};
    await setSetting(commandKey, jsonEncode(body));
    var raw = await getSetting('$kFiraCmdResultCustomLibrariesPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      raw = await getSetting('${kFiraCmdResultCustomLibrariesPrefix}last');
    }
    if (raw == null || raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is Map && decoded['error'] != null) {
      throw StateError(decoded['error'].toString());
    }
    return decoded;
  }

  /// Lists all custom libraries (optionally scoped to [profileId]).
  Future<List<FiraCustomLibrary>> listCustomLibraries({int? profileId}) async {
    final hooked = _customLibraryHooks?.onListCustomLibraries(
      profileId: profileId,
    );
    if (hooked != null) return hooked;
    final key = profileId != null
        ? '$kFiraQueryCustomLibrariesList:$profileId'
        : kFiraQueryCustomLibrariesList;
    final raw = await getSetting(key);
    if (raw == null || raw.trim().isEmpty) return const <FiraCustomLibrary>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <FiraCustomLibrary>[];
    return [
      for (final entry in decoded)
        if (entry is Map)
          FiraCustomLibrary.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Queries media items belonging to [libraryId] with full [FiraLibraryFilter]
  /// support (and optional [profileId] parental scoping).
  Future<List<FiraMediaItem>> listCustomLibraryItems(
    int libraryId, {
    FiraLibraryFilter filter = const FiraLibraryFilter(),
    int? profileId,
  }) async {
    final hooked = _customLibraryHooks?.onListCustomLibraryItems(
      libraryId,
      filter,
      profileId: profileId,
    );
    if (hooked != null) return hooked;
    final reqJson = jsonEncode(<String, dynamic>{
      'library_id': libraryId,
      'profile_id': ?profileId,
      'filter': firaLibraryFilterToRpcJson(filter),
    });
    final raw = await getSetting('$kFiraQueryCustomLibrariesItemsPrefix$reqJson');
    if (raw == null || raw.trim().isEmpty) return const <FiraMediaItem>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <FiraMediaItem>[];
    return [
      for (final entry in decoded)
        if (entry is Map)
          firaMediaItemFromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Lists genre counts scoped to [libraryId].
  Future<List<FiraGenreCount>> listCustomLibraryGenres(int libraryId) async {
    final hooked = _customLibraryHooks?.onListCustomLibraryGenres(libraryId);
    if (hooked != null) return hooked;
    final raw = await getSetting(
      '$kFiraQueryCustomLibrariesGenresPrefix$libraryId',
    );
    if (raw == null || raw.trim().isEmpty) return const <FiraGenreCount>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <FiraGenreCount>[];
    return [
      for (final entry in decoded)
        if (entry is Map)
          firaGenreCountFromJson(Map<String, dynamic>.from(entry)),
    ];
  }

  /// Creates a new custom library and returns the persisted summary.
  Future<FiraCustomLibrary> createCustomLibrary(
    FiraCustomLibraryInput input,
  ) async {
    final hooked = _customLibraryHooks?.onCreateCustomLibrary(input);
    if (hooked != null) return hooked;
    final reqId = _nextCustomLibraryReqId();
    final decoded = await _sendCustomLibraryCommand(
      kFiraCmdCustomLibrariesCreate,
      input.toJson(reqId: reqId),
    );
    if (decoded is Map) {
      return FiraCustomLibrary.fromJson(Map<String, dynamic>.from(decoded));
    }
    throw StateError('Failed to create custom library: empty RPC response');
  }

  /// Updates an existing custom library and returns the updated summary.
  Future<FiraCustomLibrary> updateCustomLibrary(
    int id,
    FiraCustomLibraryInput input,
  ) async {
    final hooked = _customLibraryHooks?.onUpdateCustomLibrary(id, input);
    if (hooked != null) return hooked;
    final reqId = _nextCustomLibraryReqId();
    final decoded = await _sendCustomLibraryCommand(
      kFiraCmdCustomLibrariesUpdate,
      input.toJson(id: id, reqId: reqId),
    );
    if (decoded is Map) {
      return FiraCustomLibrary.fromJson(Map<String, dynamic>.from(decoded));
    }
    throw StateError('Failed to update custom library: empty RPC response');
  }

  /// Deletes a custom library grouping (never deletes source files or media).
  Future<bool> deleteCustomLibrary(int id) async {
    final hooked = _customLibraryHooks?.onDeleteCustomLibrary(id);
    if (hooked != null) return hooked;
    final decoded = await _sendCustomLibraryCommand(
      kFiraCmdCustomLibrariesDelete,
      <String, dynamic>{'id': id},
    );
    if (decoded is Map) {
      return _asBool(decoded['deleted'], fallback: true);
    }
    return true;
  }

  /// Persists a new display order for custom libraries.
  Future<void> reorderCustomLibraries(List<int> ids) async {
    final hooked = _customLibraryHooks?.onReorderCustomLibraries(ids);
    if (hooked != null) return hooked;
    await _sendCustomLibraryCommand(
      kFiraCmdCustomLibrariesReorder,
      <String, dynamic>{'ids': ids},
    );
  }

  /// Rescans only the sources/folders bound to custom library [id].
  Future<FiraCustomLibraryRescanReport> rescanCustomLibrary(
    int id, {
    bool probeHeaders = true,
  }) async {
    final hooked = _customLibraryHooks?.onRescanCustomLibrary(
      id,
      probeHeaders: probeHeaders,
    );
    if (hooked != null) return hooked;
    final decoded = await _sendCustomLibraryCommand(
      kFiraCmdCustomLibrariesRescan,
      <String, dynamic>{'id': id, 'probe_headers': probeHeaders},
    );
    if (decoded is Map) {
      return FiraCustomLibraryRescanReport.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    }
    return FiraCustomLibraryRescanReport(libraryId: id);
  }
}

// -----------------------------------------------------------------------------
// Riverpod Providers & Invalidation Helpers
// -----------------------------------------------------------------------------

/// Request key for [customLibraryItemsProvider].
@immutable
class CustomLibraryItemsRequest {
  const CustomLibraryItemsRequest({
    required this.libraryId,
    this.filter = const FiraLibraryFilter(),
  });

  final int libraryId;
  final FiraLibraryFilter filter;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomLibraryItemsRequest &&
          libraryId == other.libraryId &&
          filter == other.filter;

  @override
  int get hashCode => Object.hash(libraryId, filter);
}

/// All custom libraries visible to the active family profile.
final customLibrariesProvider = FutureProvider<List<FiraCustomLibrary>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  final core = ref.read(firaCoreProvider);
  final restricted = await resolveRestrictedActiveProfile(ref);
  return core.listCustomLibraries(profileId: restricted?.id);
});

/// Currently selected custom library ID in `LibraryPage` (`null` = All).
final activeCustomLibraryIdProvider =
    NotifierProvider<ActiveCustomLibraryIdNotifier, int?>(
      ActiveCustomLibraryIdNotifier.new,
    );

class ActiveCustomLibraryIdNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void setActive(int? libraryId) => state = libraryId;

  void clear() => state = null;
}

/// Scoped media items for a custom library & [FiraLibraryFilter].
final customLibraryItemsProvider =
    FutureProvider.family<List<FiraMediaItem>, CustomLibraryItemsRequest>((
      ref,
      request,
    ) async {
      ref.watch(libraryRefreshTickProvider);
      final core = ref.read(firaCoreProvider);
      final restricted = await resolveRestrictedActiveProfile(ref);
      return core.listCustomLibraryItems(
        request.libraryId,
        filter: request.filter,
        profileId: restricted?.id,
      );
    });

/// Scoped genre counts for a custom library.
final customLibraryGenresProvider =
    FutureProvider.family<List<FiraGenreCount>, int>((ref, libraryId) async {
      ref.watch(libraryRefreshTickProvider);
      return ref.read(firaCoreProvider).listCustomLibraryGenres(libraryId);
    });

/// Invalidates custom library providers and standard library/home providers
/// after create/update/delete/reorder/rescan mutations.
void invalidateCustomLibraryProviders(WidgetRef ref) {
  ref.read(libraryRefreshTickProvider.notifier).bump();
  ref.invalidate(customLibrariesProvider);
  ref.invalidate(customLibraryItemsProvider);
  ref.invalidate(customLibraryGenresProvider);
  ref.invalidate(filteredLibraryMediaProvider);
  ref.invalidate(libraryGenresProvider);
  ref.invalidate(libraryMediaProvider);
  ref.invalidate(homeRecentMediaProvider);
  ref.invalidate(continueWatchingProvider);
  ref.invalidate(nextUpEpisodesProvider);
  ref.invalidate(sourcesProvider);
}

int? _asInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

double? _asDouble(Object? v) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

String? _asString(Object? v) => v?.toString();

String? _asNonEmptyString(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

bool _asBool(Object? v, {required bool fallback}) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
  }
  return fallback;
}
