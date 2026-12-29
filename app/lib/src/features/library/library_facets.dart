// Expanded Library filter facets & Smart Collection / Saved Filter Rule Builder
// engine (Infuse P1 #8 / FNTV P2 #13).
//
// Maps every facet strictly to real metadata present in Dart models:
// - Resolution tier (`4K`, `1080p`, `720p`, `SD`) -> `FiraMediaItem.resolutionBadge`
// - Dynamic Range (`Dolby Vision`, `HDR10+`, `HDR10`, `HLG`, `SDR`) -> `FiraMediaItem.hdrBadge`
// - Video Codec (`HEVC`, `AV1`, `H.264`, `VP9`) -> `FiraMediaItem.videoCodec`
// - Audio Specs (`Atmos`, `TrueHD`, `DTS-HD`, `DTS`, `5.1/7.1`) -> `FiraMediaDetail.streams`
// - Match Status (`Matched`, `Unmatched`) -> workbench unmatched IDs + `FiraMediaItem` metadata/UID
// - Watch Status (`Unwatched`, `In Progress`, `Watched`) -> `isWatched` / `positionMs`
// - Rating (`minRating`) -> `FiraMediaItem.rating`
//
// Persists user-created Smart Collection rule sets under SQLite setting key
// `library.smart_collections_json`.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import 'library_state.dart';

/// SQLite setting key storing serialized Smart Collection rule sets.
const String kLibrarySmartCollectionsSettingKey =
    'library.smart_collections_json';

/// Normalized resolution tiers derived from [FiraMediaItem.resolutionBadge].
enum LibraryResolutionTier {
  uhd4k('4k', '4K'),
  fhd1080p('1080p', '1080p'),
  hd720p('720p', '720p'),
  sd('sd', 'SD');

  const LibraryResolutionTier(this.id, this.label);
  final String id;
  final String label;

  static LibraryResolutionTier? fromId(String? raw) {
    final norm = raw?.trim().toLowerCase();
    for (final v in values) {
      if (v.id == norm) return v;
    }
    return null;
  }
}

/// Normalized dynamic range tiers derived from [FiraMediaItem.hdrBadge].
enum LibraryDynamicRange {
  dolbyVision('dv', 'Dolby Vision'),
  hdr10Plus('hdr10plus', 'HDR10+'),
  hdr10('hdr10', 'HDR10'),
  hlg('hlg', 'HLG'),
  sdr('sdr', 'SDR');

  const LibraryDynamicRange(this.id, this.label);
  final String id;
  final String label;

  static LibraryDynamicRange? fromId(String? raw) {
    final norm = raw?.trim().toLowerCase();
    for (final v in values) {
      if (v.id == norm) return v;
    }
    return null;
  }
}

/// Normalized audio specifications derived from real [FiraMediaStream] tracks.
enum LibraryAudioSpec {
  atmos('atmos', 'Atmos'),
  truehd('truehd', 'TrueHD'),
  dtsHd('dts_hd', 'DTS-HD'),
  dts('dts', 'DTS'),
  surround('surround', '5.1 / 7.1');

  const LibraryAudioSpec(this.id, this.label);
  final String id;
  final String label;

  static LibraryAudioSpec? fromId(String? raw) {
    final norm = raw?.trim().toLowerCase();
    for (final v in values) {
      if (v.id == norm) return v;
    }
    return null;
  }
}

/// Normalized video codecs derived from [FiraMediaItem.videoCodec].
enum LibraryVideoCodec {
  hevc('hevc', 'HEVC'),
  av1('av1', 'AV1'),
  h264('h264', 'H.264'),
  vp9('vp9', 'VP9');

  const LibraryVideoCodec(this.id, this.label);
  final String id;
  final String label;

  static LibraryVideoCodec? fromId(String? raw) {
    final norm = raw?.trim().toLowerCase();
    for (final v in values) {
      if (v.id == norm) return v;
    }
    return null;
  }
}

/// Match status filter (`all` / `matched` / `unmatched`).
enum LibraryMatchStatusFilter {
  all('all'),
  matched('matched'),
  unmatched('unmatched');

  const LibraryMatchStatusFilter(this.id);
  final String id;

  static LibraryMatchStatusFilter fromId(String? raw) => switch (raw
      ?.trim()
      .toLowerCase()) {
    'matched' => LibraryMatchStatusFilter.matched,
    'unmatched' => LibraryMatchStatusFilter.unmatched,
    _ => LibraryMatchStatusFilter.all,
  };
}

/// Backend-backed recognition status filter matching `library:items_filtered`.
enum LibraryRecognitionStatusFilter {
  all('all'),
  unmatched('unmatched'),
  onlineMatched('online_matched'),
  nfoMatched('nfo_matched'),
  locked('locked');

  const LibraryRecognitionStatusFilter(this.id);
  final String id;

  static LibraryRecognitionStatusFilter fromId(String? raw) => switch (raw
      ?.trim()
      .toLowerCase()) {
    'unmatched' => LibraryRecognitionStatusFilter.unmatched,
    'online_matched' => LibraryRecognitionStatusFilter.onlineMatched,
    'nfo_matched' => LibraryRecognitionStatusFilter.nfoMatched,
    'locked' => LibraryRecognitionStatusFilter.locked,
    _ => LibraryRecognitionStatusFilter.all,
  };
}

/// Watch status filter (`all` / `unwatched` / `in_progress` / `watched`).
enum LibraryWatchStatusFilter {
  all('all'),
  unwatched('unwatched'),
  inProgress('in_progress'),
  watched('watched');

  const LibraryWatchStatusFilter(this.id);
  final String id;

  static LibraryWatchStatusFilter fromId(String? raw) => switch (raw
      ?.trim()
      .toLowerCase()) {
    'unwatched' => LibraryWatchStatusFilter.unwatched,
    'in_progress' => LibraryWatchStatusFilter.inProgress,
    'watched' => LibraryWatchStatusFilter.watched,
    _ => LibraryWatchStatusFilter.all,
  };
}

/// Classifies a [FiraMediaItem.resolutionBadge] string into a resolution tier.
LibraryResolutionTier? classifyResolutionTier(String? raw) {
  final norm = raw?.trim().toLowerCase() ?? '';
  if (norm.isEmpty) return null;
  if (norm.contains('4k') ||
      norm.contains('2160') ||
      norm.contains('uhd') ||
      norm.contains('8k') ||
      norm.contains('4320')) {
    return LibraryResolutionTier.uhd4k;
  }
  if (norm.contains('1080') || norm.contains('fhd')) {
    return LibraryResolutionTier.fhd1080p;
  }
  if (norm.contains('720') || norm == 'hd') {
    return LibraryResolutionTier.hd720p;
  }
  if (norm.contains('480') ||
      norm.contains('576') ||
      norm.contains('360') ||
      norm == 'sd' ||
      norm.contains('dvd')) {
    return LibraryResolutionTier.sd;
  }
  return null;
}

/// Classifies a [FiraMediaItem.hdrBadge] string into a specific dynamic range.
LibraryDynamicRange classifyDynamicRange(String? raw) {
  final norm = raw?.trim().toLowerCase() ?? '';
  if (norm.isEmpty || norm == 'sdr') return LibraryDynamicRange.sdr;
  if (norm == 'dv' ||
      norm.contains('dolby') ||
      norm.contains('dovi') ||
      norm.contains('dv/')) {
    return LibraryDynamicRange.dolbyVision;
  }
  if (norm.contains('hdr10+') ||
      norm.contains('hdr10plus') ||
      norm.contains('hdr10 plus')) {
    return LibraryDynamicRange.hdr10Plus;
  }
  if (norm.contains('hlg')) {
    return LibraryDynamicRange.hlg;
  }
  if (norm.contains('hdr')) {
    return LibraryDynamicRange.hdr10;
  }
  return LibraryDynamicRange.sdr;
}

/// Classifies a [FiraMediaItem.videoCodec] string into a video codec facet.
LibraryVideoCodec? classifyVideoCodec(String? raw) {
  final norm = raw?.trim().toLowerCase() ?? '';
  if (norm.isEmpty) return null;
  if (norm.contains('hevc') ||
      norm.contains('h265') ||
      norm.contains('h.265') ||
      norm.contains('x265') ||
      norm.contains('hvc1') ||
      norm.contains('hev1')) {
    return LibraryVideoCodec.hevc;
  }
  if (norm.contains('av1') || norm.contains('av01')) {
    return LibraryVideoCodec.av1;
  }
  if (norm.contains('h264') ||
      norm.contains('h.264') ||
      norm.contains('avc') ||
      norm.contains('x264')) {
    return LibraryVideoCodec.h264;
  }
  if (norm.contains('vp9') || norm.contains('vp09')) {
    return LibraryVideoCodec.vp9;
  }
  return null;
}

/// Extracts normalized audio specification facets from real [FiraMediaStream]
/// audio tracks returned by `getMediaDetail`.
Set<LibraryAudioSpec> extractAudioSpecsFromStreams(
  List<FiraMediaStream> streams,
) {
  final specs = <LibraryAudioSpec>{};
  for (final s in streams) {
    if (s.kind.toLowerCase() != 'audio') continue;
    final codec = s.codec.trim().toLowerCase();
    final title = (s.title ?? '').trim().toLowerCase();
    final combined = '$codec $title';

    if (combined.contains('atmos') ||
        combined.contains('joc') ||
        combined.contains('ec-3+joc')) {
      specs.add(LibraryAudioSpec.atmos);
    }
    if (combined.contains('truehd') || combined.contains('mlp')) {
      specs.add(LibraryAudioSpec.truehd);
    }
    if (combined.contains('dts-hd') ||
        combined.contains('dts_hd') ||
        combined.contains('dtshd') ||
        combined.contains('dts-ma') ||
        combined.contains('dts hd') ||
        combined.contains('dts:x') ||
        combined.contains('dtsx')) {
      specs.add(LibraryAudioSpec.dtsHd);
      specs.add(LibraryAudioSpec.dts);
    } else if (combined.contains('dts') || combined.contains('dca')) {
      specs.add(LibraryAudioSpec.dts);
    }
    if ((s.channels ?? 0) >= 6 ||
        combined.contains('5.1') ||
        combined.contains('7.1')) {
      specs.add(LibraryAudioSpec.surround);
    }
  }
  return specs;
}

/// Determines whether [item] has matched metadata using authoritative unmatched
/// IDs when available, falling back to real `uid` prefix and metadata fields.
bool isMediaItemMatched(
  FiraMediaItem item, {
  Set<int>? knownUnmatchedIds,
}) {
  if (knownUnmatchedIds != null && knownUnmatchedIds.contains(item.id)) {
    return false;
  }
  final uid = item.uid.trim().toLowerCase();
  if (uid.startsWith('tmdb:') ||
      uid.startsWith('imdb:') ||
      uid.startsWith('bangumi:') ||
      uid.startsWith('bgm:')) {
    return true;
  }
  final hasPoster = (item.posterPath?.trim().isNotEmpty ?? false);
  final hasBackdrop = (item.backdropPath?.trim().isNotEmpty ?? false);
  final hasOverview = (item.overview?.trim().isNotEmpty ?? false);
  final hasRating = item.rating != null && item.rating! > 0;
  if (uid.startsWith('local:') ||
      uid.startsWith('file:') ||
      uid.startsWith('unmatched:')) {
    return hasPoster || hasOverview || hasRating;
  }
  return hasPoster || hasBackdrop || hasOverview || hasRating;
}

/// Immutable bundle of expanded client-side Library filter facets.
@immutable
class LibraryFacetFilter {
  const LibraryFacetFilter({
    this.resolutions = const <LibraryResolutionTier>{},
    this.dynamicRanges = const <LibraryDynamicRange>{},
    this.audioSpecs = const <LibraryAudioSpec>{},
    this.videoCodecs = const <LibraryVideoCodec>{},
    this.matchStatus = LibraryMatchStatusFilter.all,
    this.recognitionStatus = LibraryRecognitionStatusFilter.all,
    this.watchStatus = LibraryWatchStatusFilter.all,
    this.minRating,
  });

  final Set<LibraryResolutionTier> resolutions;
  final Set<LibraryDynamicRange> dynamicRanges;
  final Set<LibraryAudioSpec> audioSpecs;
  final Set<LibraryVideoCodec> videoCodecs;
  final LibraryMatchStatusFilter matchStatus;
  final LibraryRecognitionStatusFilter recognitionStatus;
  final LibraryWatchStatusFilter watchStatus;
  final double? minRating;

  bool get isEmpty =>
      resolutions.isEmpty &&
      dynamicRanges.isEmpty &&
      audioSpecs.isEmpty &&
      videoCodecs.isEmpty &&
      matchStatus == LibraryMatchStatusFilter.all &&
      recognitionStatus == LibraryRecognitionStatusFilter.all &&
      watchStatus == LibraryWatchStatusFilter.all &&
      minRating == null;

  int get activeCount =>
      resolutions.length +
      dynamicRanges.length +
      audioSpecs.length +
      videoCodecs.length +
      (matchStatus != LibraryMatchStatusFilter.all ? 1 : 0) +
      (recognitionStatus != LibraryRecognitionStatusFilter.all ? 1 : 0) +
      (watchStatus != LibraryWatchStatusFilter.all ? 1 : 0) +
      (minRating != null ? 1 : 0);

  LibraryFacetFilter copyWith({
    Set<LibraryResolutionTier>? resolutions,
    Set<LibraryDynamicRange>? dynamicRanges,
    Set<LibraryAudioSpec>? audioSpecs,
    Set<LibraryVideoCodec>? videoCodecs,
    LibraryMatchStatusFilter? matchStatus,
    LibraryRecognitionStatusFilter? recognitionStatus,
    LibraryWatchStatusFilter? watchStatus,
    Object? minRating = _facetSentinel,
  }) => LibraryFacetFilter(
    resolutions: resolutions ?? this.resolutions,
    dynamicRanges: dynamicRanges ?? this.dynamicRanges,
    audioSpecs: audioSpecs ?? this.audioSpecs,
    videoCodecs: videoCodecs ?? this.videoCodecs,
    matchStatus: matchStatus ?? this.matchStatus,
    recognitionStatus: recognitionStatus ?? this.recognitionStatus,
    watchStatus: watchStatus ?? this.watchStatus,
    minRating: identical(minRating, _facetSentinel)
        ? this.minRating
        : minRating as double?,
  );

  /// Evaluates whether a single [FiraMediaItem] satisfies all active facets.
  bool matchesItem(
    FiraMediaItem item, {
    Set<int>? knownUnmatchedIds,
    Map<int, Set<LibraryAudioSpec>>? audioSpecsByItemId,
    Set<LibraryAudioSpec>? itemAudioSpecs,
    Map<int, String>? recognitionStatusByItemId,
  }) {
    if (resolutions.isNotEmpty) {
      final tier = classifyResolutionTier(item.resolutionBadge);
      if (tier == null || !resolutions.contains(tier)) return false;
    }
    if (dynamicRanges.isNotEmpty) {
      final dr = classifyDynamicRange(item.hdrBadge);
      if (!dynamicRanges.contains(dr)) return false;
    }
    if (videoCodecs.isNotEmpty) {
      final codec = classifyVideoCodec(item.videoCodec);
      if (codec == null || !videoCodecs.contains(codec)) return false;
    }
    if (audioSpecs.isNotEmpty) {
      final resolvedAudio = itemAudioSpecs ?? audioSpecsByItemId?[item.id];
      if (resolvedAudio == null ||
          !audioSpecs.any(resolvedAudio.contains)) {
        return false;
      }
    }
    if (recognitionStatus != LibraryRecognitionStatusFilter.all) {
      final knownStatus = recognitionStatusByItemId?[item.id]?.trim().toLowerCase();
      if (knownStatus != null && knownStatus.isNotEmpty) {
        if (knownStatus != recognitionStatus.id) return false;
      } else if (recognitionStatus == LibraryRecognitionStatusFilter.unmatched &&
          recognitionStatusByItemId == null) {
        if (isMediaItemMatched(item, knownUnmatchedIds: knownUnmatchedIds)) {
          return false;
        }
      }
    }
    if (matchStatus != LibraryMatchStatusFilter.all) {
      final matched = isMediaItemMatched(
        item,
        knownUnmatchedIds: knownUnmatchedIds,
      );
      if (matchStatus == LibraryMatchStatusFilter.matched && !matched) {
        return false;
      }
      if (matchStatus == LibraryMatchStatusFilter.unmatched && matched) {
        return false;
      }
    }
    switch (watchStatus) {
      case LibraryWatchStatusFilter.all:
        break;
      case LibraryWatchStatusFilter.unwatched:
        if (item.isWatched) return false;
      case LibraryWatchStatusFilter.inProgress:
        if (item.isWatched || item.positionMs <= 0) return false;
      case LibraryWatchStatusFilter.watched:
        if (!item.isWatched) return false;
    }
    if (minRating != null) {
      final r = item.rating;
      if (r == null || r < minRating!) return false;
    }
    return true;
  }

  /// Filters [items] by all active facets.
  List<FiraMediaItem> applyToItems(
    List<FiraMediaItem> items, {
    Set<int>? knownUnmatchedIds,
    Map<int, Set<LibraryAudioSpec>>? audioSpecsByItemId,
  }) {
    if (isEmpty) return items;
    return items
        .where(
          (item) => matchesItem(
            item,
            knownUnmatchedIds: knownUnmatchedIds,
            itemAudioSpecs: audioSpecsByItemId?[item.id],
          ),
        )
        .toList(growable: false);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'resolutions': [for (final r in resolutions) r.id],
    'dynamicRanges': [for (final d in dynamicRanges) d.id],
    'audioSpecs': [for (final a in audioSpecs) a.id],
    'videoCodecs': [for (final v in videoCodecs) v.id],
    'matchStatus': matchStatus.id,
    'recognitionStatus': recognitionStatus.id,
    'watchStatus': watchStatus.id,
    if (minRating != null) 'minRating': minRating,
  };

  factory LibraryFacetFilter.fromJson(Map<String, Object?> json) {
    Set<T> parseSet<T>(Object? raw, T? Function(String?) parser) {
      if (raw is! List) return <T>{};
      final out = <T>{};
      for (final entry in raw) {
        final parsed = parser(entry?.toString());
        if (parsed != null) out.add(parsed);
      }
      return out;
    }

    final rawRating = json['minRating'];
    return LibraryFacetFilter(
      resolutions: parseSet(json['resolutions'], LibraryResolutionTier.fromId),
      dynamicRanges: parseSet(
        json['dynamicRanges'],
        LibraryDynamicRange.fromId,
      ),
      audioSpecs: parseSet(json['audioSpecs'], LibraryAudioSpec.fromId),
      videoCodecs: parseSet(json['videoCodecs'], LibraryVideoCodec.fromId),
      matchStatus: LibraryMatchStatusFilter.fromId(
        json['matchStatus']?.toString(),
      ),
      recognitionStatus: LibraryRecognitionStatusFilter.fromId(
        json['recognitionStatus']?.toString() ??
            json['recognition_status']?.toString(),
      ),
      watchStatus: LibraryWatchStatusFilter.fromId(
        json['watchStatus']?.toString(),
      ),
      minRating: rawRating is num ? rawRating.toDouble() : null,
    );
  }

  String signature() {
    final res = resolutions.map((e) => e.id).toList()..sort();
    final dr = dynamicRanges.map((e) => e.id).toList()..sort();
    final au = audioSpecs.map((e) => e.id).toList()..sort();
    final vc = videoCodecs.map((e) => e.id).toList()..sort();
    return '${res.join(',')}|${dr.join(',')}|${au.join(',')}|${vc.join(',')}|'
        '${matchStatus.id}|${recognitionStatus.id}|${watchStatus.id}|${minRating ?? ''}';
  }

  /// Builds a backend [FiraLibraryFilter] pushing all SQL-queryable facets
  /// (`videoCodecs`, `resolutions`, `dynamicRanges`, `watchStatus`, `minRating`,
  /// `recognitionStatus`) before pagination (`LIMIT`/`OFFSET`).
  FiraLibraryFilter toLibraryFilter(
    LibraryPreferencesState prefs, {
    String? genre,
    LibraryYearRange yearRange = LibraryYearRange.all,
    int limit = kLibraryPageSize,
    int offset = 0,
  }) => prefs.toFilter(
    genre: genre,
    yearRange: yearRange,
    videoCodecs: videoCodecs.map((c) => c.id).toList(growable: false),
    resolutions: resolutions.map((r) => r.id).toList(growable: false),
    dynamicRanges: dynamicRanges.map((d) => d.id).toList(growable: false),
    watchedStateOverride:
        watchStatus == LibraryWatchStatusFilter.all ? null : watchStatus.id,
    minRating: minRating,
    recognitionStatus: recognitionStatus == LibraryRecognitionStatusFilter.all
        ? null
        : recognitionStatus.id,
    limit: limit,
    offset: offset,
  );

  /// Stable signature of all backend-pushed query parameters for pagination reset.
  String querySignature(
    LibraryPreferencesState prefs, {
    int? activeCustomId,
    String? genre,
    LibraryYearRange yearRange = LibraryYearRange.all,
  }) {
    final codecs = (videoCodecs.map((c) => c.id).toList()..sort()).join(',');
    final res = (resolutions.map((r) => r.id).toList()..sort()).join(',');
    final dr = (dynamicRanges.map((d) => d.id).toList()..sort()).join(',');
    final rating = minRating?.toStringAsFixed(2) ?? '';
    return '${activeCustomId ?? 0}|${prefs.kind ?? 'all'}|${genre ?? ''}|'
        '${yearRange.name}|${prefs.uhdOnly}|${prefs.hdrOnly}|'
        '${prefs.hideWatched}|${prefs.favoritesOnly}|${prefs.sortBy}|'
        '$codecs|$res|$dr|${recognitionStatus.id}|${watchStatus.id}|$rating';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibraryFacetFilter &&
          setEquals(resolutions, other.resolutions) &&
          setEquals(dynamicRanges, other.dynamicRanges) &&
          setEquals(audioSpecs, other.audioSpecs) &&
          setEquals(videoCodecs, other.videoCodecs) &&
          matchStatus == other.matchStatus &&
          recognitionStatus == other.recognitionStatus &&
          watchStatus == other.watchStatus &&
          minRating == other.minRating;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(resolutions),
    Object.hashAllUnordered(dynamicRanges),
    Object.hashAllUnordered(audioSpecs),
    Object.hashAllUnordered(videoCodecs),
    matchStatus,
    recognitionStatus,
    watchStatus,
    minRating,
  );
}

const Object _facetSentinel = Object();

/// Named Smart Collection / Saved Filter Rule Set persisted in SQLite settings
/// under [kLibrarySmartCollectionsSettingKey].
@immutable
class LibrarySmartCollectionRule {
  const LibrarySmartCollectionRule({
    required this.id,
    required this.name,
    this.kind,
    this.genre,
    this.yearRange = LibraryYearRange.all,
    this.favoritesOnly = false,
    this.facets = const LibraryFacetFilter(),
  });

  final String id;
  final String name;

  /// `null` for All, or `'movie'` | `'series'` | `'anime'`.
  final String? kind;
  final String? genre;
  final LibraryYearRange yearRange;
  final bool favoritesOnly;
  final LibraryFacetFilter facets;

  factory LibrarySmartCollectionRule.seedDraft({
    required LibraryPreferencesState prefs,
    required LibraryFacetFilter facets,
    String? genre,
    LibraryYearRange yearRange = LibraryYearRange.all,
  }) {
    final seededResolutions = <LibraryResolutionTier>{
      ...facets.resolutions,
      if (prefs.uhdOnly) LibraryResolutionTier.uhd4k,
    };
    final seededDynamicRanges =
        prefs.hdrOnly && facets.dynamicRanges.isEmpty
        ? const <LibraryDynamicRange>{
            LibraryDynamicRange.dolbyVision,
            LibraryDynamicRange.hdr10Plus,
            LibraryDynamicRange.hdr10,
            LibraryDynamicRange.hlg,
          }
        : facets.dynamicRanges;
    final seededWatch =
        facets.watchStatus != LibraryWatchStatusFilter.all
        ? facets.watchStatus
        : (prefs.hideWatched
              ? LibraryWatchStatusFilter.unwatched
              : LibraryWatchStatusFilter.all);
    return LibrarySmartCollectionRule(
      id: 'sc_${DateTime.now().microsecondsSinceEpoch}',
      name: '',
      kind: prefs.kind,
      genre: genre,
      yearRange: yearRange,
      favoritesOnly: prefs.favoritesOnly,
      facets: facets.copyWith(
        resolutions: seededResolutions,
        dynamicRanges: seededDynamicRanges,
        watchStatus: seededWatch,
      ),
    );
  }

  LibrarySmartCollectionRule copyWith({
    String? id,
    String? name,
    Object? kind = _facetSentinel,
    Object? genre = _facetSentinel,
    LibraryYearRange? yearRange,
    bool? favoritesOnly,
    LibraryFacetFilter? facets,
  }) => LibrarySmartCollectionRule(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: identical(kind, _facetSentinel) ? this.kind : kind as String?,
    genre: identical(genre, _facetSentinel) ? this.genre : genre as String?,
    yearRange: yearRange ?? this.yearRange,
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    facets: facets ?? this.facets,
  );

  /// Evaluates all rule criteria against a [FiraMediaItem].
  bool matchesItem(
    FiraMediaItem item, {
    Set<int>? knownUnmatchedIds,
    Set<LibraryAudioSpec>? itemAudioSpecs,
  }) {
    if (kind != null && kind!.isNotEmpty && kind != 'all') {
      if (item.kind.toLowerCase() != kind!.toLowerCase()) return false;
    }
    if (favoritesOnly && !item.isFavorite) return false;
    final minY = yearRange.minYear;
    final maxY = yearRange.maxYear;
    if (minY != null && (item.year == null || item.year! < minY)) return false;
    if (maxY != null && (item.year == null || item.year! > maxY)) return false;
    return facets.matchesItem(
      item,
      knownUnmatchedIds: knownUnmatchedIds,
      itemAudioSpecs: itemAudioSpecs,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    if (kind != null) 'kind': kind,
    if (genre != null) 'genre': genre,
    'yearRange': yearRange.name,
    'favoritesOnly': favoritesOnly,
    'facets': facets.toJson(),
  };

  factory LibrarySmartCollectionRule.fromJson(Map<String, Object?> json) {
    final rawYear = json['yearRange']?.toString();
    final yearRange = LibraryYearRange.values.firstWhere(
      (y) => y.name == rawYear,
      orElse: () => LibraryYearRange.all,
    );
    final rawFacets = json['facets'];
    final facets = rawFacets is Map
        ? LibraryFacetFilter.fromJson(
            rawFacets.map((k, v) => MapEntry(k.toString(), v)),
          )
        : const LibraryFacetFilter();
    final rawKind = json['kind']?.toString().trim();
    final rawGenre = json['genre']?.toString().trim();
    return LibrarySmartCollectionRule(
      id: (json['id']?.toString().trim().isNotEmpty ?? false)
          ? json['id'].toString().trim()
          : 'rule_${DateTime.now().microsecondsSinceEpoch}',
      name: json['name']?.toString().trim() ?? 'Smart Collection',
      kind: (rawKind == null || rawKind.isEmpty || rawKind == 'all')
          ? null
          : rawKind,
      genre: (rawGenre == null || rawGenre.isEmpty) ? null : rawGenre,
      yearRange: yearRange,
      favoritesOnly: json['favoritesOnly'] == true,
      facets: facets,
    );
  }

  static String encodeListJson(List<LibrarySmartCollectionRule> rules) =>
      jsonEncode([for (final r in rules) r.toJson()]);

  static List<LibrarySmartCollectionRule> decodeListJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <LibrarySmartCollectionRule>[];
      for (final entry in decoded) {
        if (entry is Map) {
          final map = entry.map((k, v) => MapEntry(k.toString(), v));
          final rule = LibrarySmartCollectionRule.fromJson(map);
          if (rule.name.isNotEmpty) out.add(rule);
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LibrarySmartCollectionRule &&
          id == other.id &&
          name == other.name &&
          kind == other.kind &&
          genre == other.genre &&
          yearRange == other.yearRange &&
          favoritesOnly == other.favoritesOnly &&
          facets == other.facets;

  @override
  int get hashCode =>
      Object.hash(id, name, kind, genre, yearRange, favoritesOnly, facets);
}

/// Quick-start templates available inside the Smart Collection Rule Builder.
const List<LibrarySmartCollectionRule> kSmartCollectionRuleTemplates = [
  LibrarySmartCollectionRule(
    id: 'tpl_4k_dv',
    name: '4K Dolby Vision',
    facets: LibraryFacetFilter(
      resolutions: {LibraryResolutionTier.uhd4k},
      dynamicRanges: {LibraryDynamicRange.dolbyVision},
    ),
  ),
  LibrarySmartCollectionRule(
    id: 'tpl_unwatched_top',
    name: 'Unwatched 8.0+',
    facets: LibraryFacetFilter(
      watchStatus: LibraryWatchStatusFilter.unwatched,
      minRating: 8.0,
    ),
  ),
  LibrarySmartCollectionRule(
    id: 'tpl_atmos_cinema',
    name: 'Atmos Cinema',
    kind: 'movie',
    facets: LibraryFacetFilter(
      audioSpecs: {LibraryAudioSpec.atmos},
    ),
  ),
  LibrarySmartCollectionRule(
    id: 'tpl_needs_match',
    name: 'Unmatched Items',
    facets: LibraryFacetFilter(
      matchStatus: LibraryMatchStatusFilter.unmatched,
    ),
  ),
];

/// Persists user Smart Collection rules under `library.smart_collections_json`.
final librarySmartCollectionsProvider =
    NotifierProvider<
      LibrarySmartCollectionsNotifier,
      List<LibrarySmartCollectionRule>
    >(LibrarySmartCollectionsNotifier.new);

class LibrarySmartCollectionsNotifier
    extends Notifier<List<LibrarySmartCollectionRule>> {
  bool _hydrated = false;

  @override
  List<LibrarySmartCollectionRule> build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrate());
    }
    return const [];
  }

  Future<void> _hydrate() async {
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(kLibrarySmartCollectionsSettingKey);
      if (!ref.mounted || state.isNotEmpty) return;
      final parsed = LibrarySmartCollectionRule.decodeListJson(raw);
      if (parsed.isNotEmpty) {
        state = parsed;
      }
    } catch (_) {}
  }

  Future<void> saveRule(LibrarySmartCollectionRule rule) async {
    final idx = state.indexWhere((r) => r.id == rule.id);
    final next = List<LibrarySmartCollectionRule>.of(state);
    if (idx >= 0) {
      next[idx] = rule;
    } else {
      next.add(rule);
    }
    state = List.unmodifiable(next);
    await _persist(state);
  }

  Future<void> deleteRule(String id) async {
    final next = state.where((r) => r.id != id).toList(growable: false);
    state = next;
    await _persist(next);
  }

  Future<void> _persist(List<LibrarySmartCollectionRule> rules) async {
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            kLibrarySmartCollectionsSettingKey,
            LibrarySmartCollectionRule.encodeListJson(rules),
          );
    } catch (_) {}
  }
}

/// Authoritative set of unmatched item IDs from the library match workbench
/// when available (`null` when native core/hook is unavailable).
final libraryUnmatchedItemIdsProvider = FutureProvider<Set<int>?>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  try {
    final items = await ref
        .read(firaCoreProvider)
        .listUnmatchedOrLowConfidenceItems(filter: 'unmatched', limit: 500);
    if (items.isEmpty) return null;
    return {for (final m in items) m.itemId};
  } catch (_) {
    return null;
  }
});
