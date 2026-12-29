// Zero-FRB JSON query & typed model for v0.5.3 local NFO / Emby rich metadata
// stored in `media_item.overlay_json` via `__fira_query__:media:overlay:<id>`.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';

/// Zero-FRB query prefix handled by `FiraCore::get_setting`.
const String kFiraQueryMediaOverlayPrefix = '__fira_query__:media:overlay:';

/// Per-season rich metadata parsed from `season.nfo` and `seasonXX-poster.*`.
@immutable
class FiraSeasonExtraMetadata {
  const FiraSeasonExtraMetadata({
    required this.seasonNo,
    this.title,
    this.sortTitle,
    this.overview,
    this.premiered,
    this.year,
    this.posterPath,
  });

  final int seasonNo;
  final String? title;
  final String? sortTitle;
  final String? overview;
  final String? premiered;
  final int? year;
  final String? posterPath;

  bool get hasDisplayContent =>
      (title != null && title!.trim().isNotEmpty) ||
      (overview != null && overview!.trim().isNotEmpty) ||
      (posterPath != null && posterPath!.trim().isNotEmpty);

  FiraSeasonExtraMetadata copyWith({
    String? title,
    String? sortTitle,
    String? overview,
    String? premiered,
    int? year,
    String? posterPath,
  }) => FiraSeasonExtraMetadata(
    seasonNo: seasonNo,
    title: title ?? this.title,
    sortTitle: sortTitle ?? this.sortTitle,
    overview: overview ?? this.overview,
    premiered: premiered ?? this.premiered,
    year: year ?? this.year,
    posterPath: posterPath ?? this.posterPath,
  );
}

/// Rich local NFO / Emby overlay metadata for a single media item.
@immutable
class FiraMediaExtraMetadata {
  const FiraMediaExtraMetadata({
    this.localNfo = false,
    this.lockData = false,
    this.localClearlogo,
    this.seasonPosters = const <int, String>{},
    this.seasons = const <int, FiraSeasonExtraMetadata>{},
    this.tagline,
    this.premiered,
    this.mpaa,
    this.studios = const <String>[],
    this.tags = const <String>[],
    this.setName,
    this.collectionId,
    this.isNsfw = false,
    this.recognitionStatus,
    this.contentRating,
    this.posterWidth,
    this.posterHeight,
  });

  static const FiraMediaExtraMetadata empty = FiraMediaExtraMetadata();

  final bool localNfo;
  final bool lockData;
  final String? localClearlogo;
  final Map<int, String> seasonPosters;
  final Map<int, FiraSeasonExtraMetadata> seasons;
  final String? tagline;
  final String? premiered;
  final String? mpaa;
  final List<String> studios;
  final List<String> tags;
  final String? setName;
  final String? collectionId;
  final bool isNsfw;
  final String? recognitionStatus;
  final String? contentRating;
  final int? posterWidth;
  final int? posterHeight;

  bool get hasClearlogo =>
      localClearlogo != null && localClearlogo!.trim().isNotEmpty;

  /// Returns merged season metadata (including `season_posters[seasonNo]`), or
  /// `null` when no rich metadata exists for [seasonNo].
  FiraSeasonExtraMetadata? seasonFor(int seasonNo) {
    final entry = seasons[seasonNo];
    final poster = seasonPosters[seasonNo];
    if (entry == null && poster == null) return null;
    if (entry == null) {
      return FiraSeasonExtraMetadata(seasonNo: seasonNo, posterPath: poster);
    }
    if ((entry.posterPath == null || entry.posterPath!.isEmpty) &&
        poster != null &&
        poster.isNotEmpty) {
      return entry.copyWith(posterPath: poster);
    }
    return entry;
  }

  static String? _cleanString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static List<String> _cleanStringList(Object? value) {
    if (value is! List) return const <String>[];
    final out = <String>[];
    for (final item in value) {
      final s = _cleanString(item);
      if (s != null) out.add(s);
    }
    return List<String>.unmodifiable(out);
  }

  static int? _parseInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  factory FiraMediaExtraMetadata.fromJsonString(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == '{}') return FiraMediaExtraMetadata.empty;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return FiraMediaExtraMetadata.empty;
      return FiraMediaExtraMetadata.fromJson(decoded);
    } catch (_) {
      return FiraMediaExtraMetadata.empty;
    }
  }

  factory FiraMediaExtraMetadata.fromJson(Map<String, dynamic> json) {
    final seasonPosters = <int, String>{};
    final rawPosters = json['season_posters'];
    if (rawPosters is Map) {
      for (final entry in rawPosters.entries) {
        final sno = int.tryParse(entry.key.toString().trim());
        final path = _cleanString(entry.value);
        if (sno != null && path != null) {
          seasonPosters[sno] = path;
        }
      }
    }

    final seasons = <int, FiraSeasonExtraMetadata>{};
    final rawSeasons = json['seasons'];
    if (rawSeasons is Map) {
      for (final entry in rawSeasons.entries) {
        final sno = int.tryParse(entry.key.toString().trim());
        final val = entry.value;
        if (sno == null || val is! Map) continue;
        final poster =
            _cleanString(val['poster_path']) ?? seasonPosters[sno];
        final meta = FiraSeasonExtraMetadata(
          seasonNo: sno,
          title: _cleanString(val['title']),
          sortTitle: _cleanString(val['sort_title']),
          overview: _cleanString(val['overview']),
          premiered: _cleanString(val['premiered']),
          year: _parseInt(val['year']),
          posterPath: poster,
        );
        if (meta.hasDisplayContent ||
            meta.year != null ||
            meta.premiered != null) {
          seasons[sno] = meta;
        }
      }
    }
    for (final entry in seasonPosters.entries) {
      seasons.putIfAbsent(
        entry.key,
        () => FiraSeasonExtraMetadata(
          seasonNo: entry.key,
          posterPath: entry.value,
        ),
      );
    }

    return FiraMediaExtraMetadata(
      localNfo: json['local_nfo'] == true,
      lockData: json['lock_data'] == true,
      localClearlogo:
          _cleanString(json['local_clearlogo']) ??
          _cleanString(json['clearlogo_url']),
      seasonPosters: Map<int, String>.unmodifiable(seasonPosters),
      seasons: Map<int, FiraSeasonExtraMetadata>.unmodifiable(seasons),
      tagline: _cleanString(json['tagline']),
      premiered: _cleanString(json['premiered']),
      mpaa: _cleanString(json['mpaa']),
      studios: _cleanStringList(json['studios']),
      tags: _cleanStringList(json['tags']),
      setName: _cleanString(json['set_name']),
      collectionId: _cleanString(json['collection_id']),
      isNsfw: json['is_nsfw'] == true || json['adult'] == true,
      recognitionStatus: _cleanString(json['recognition_status']),
      contentRating: _cleanString(json['content_rating']),
      posterWidth: _parseInt(json['poster_width']),
      posterHeight: _parseInt(json['poster_height']),
    );
  }
}

/// Extension on [FiraCoreService] for zero-FRB overlay metadata lookup.
extension FiraMediaExtraMetadataBridgeExt on FiraCoreService {
  Future<FiraMediaExtraMetadata> getMediaExtraMetadata(int itemId) async {
    if (itemId <= 0) return FiraMediaExtraMetadata.empty;
    try {
      final raw = await getSetting('$kFiraQueryMediaOverlayPrefix$itemId');
      return FiraMediaExtraMetadata.fromJsonString(raw);
    } catch (_) {
      return FiraMediaExtraMetadata.empty;
    }
  }
}

/// Reactive provider supplying local NFO / Emby rich overlay metadata per item.
final mediaExtraMetadataProvider =
    FutureProvider.family<FiraMediaExtraMetadata, int>((ref, itemId) async {
      ref.watch(libraryRefreshTickProvider);
      if (itemId <= 0) return FiraMediaExtraMetadata.empty;
      return ref.watch(firaCoreProvider).getMediaExtraMetadata(itemId);
    });
