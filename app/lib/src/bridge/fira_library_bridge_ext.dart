// Library / Downloads / Sources / Settings / Plugins Rust FRB bridge extension.
//
// Wraps already-generated `rust_api` functions as clean methods on
// `FiraCoreService` without modifying `fira_core_service.dart`, plus Riverpod
// providers and pure-Dart test hooks (`FiraLibraryBridgeHooks`).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;

import '../rust/api.dart' as rust_api;
import '../rust/frb_generated.dart';
import 'fira_core_service.dart';

export 'fira_core_service.dart'
    show activeFamilyProfileProvider, homeRecentMediaLimit, homeRecentMediaProvider;

/// Genre count entry from `list_genres` (LIB-06).
@immutable
class FiraGenreCount {
  const FiraGenreCount({
    required this.id,
    required this.name,
    required this.itemCount,
  });

  final int id;
  final String name;
  final int itemCount;

  factory FiraGenreCount.fromDto(rust_api.GenreCountDto dto) => FiraGenreCount(
    id: dto.id,
    name: dto.name,
    itemCount: dto.itemCount.toInt(),
  );
}

/// Zero-FRB JSON RPC query prefix for standard filtered library items with
/// extended SQL-pushed facets (`video_codecs`, `resolutions`, `dynamic_ranges`,
/// `min_rating`, `recognition_status`).
const String kFiraQueryLibraryItemsFilteredPrefix =
    '__fira_query__:library:items_filtered:';

/// Zero-FRB query prefix for a profile's blocked (hidden) source IDs.
const String kFiraQueryProfileBlockedSourcesPrefix =
    '__fira_query__:profile:blocked_sources:';

/// Zero-FRB command prefix for updating a profile's blocked source IDs.
const String kFiraCmdProfileSetBlockedSourcesPrefix =
    '__fira_cmd__:profile:set_blocked_sources:';

/// Encodes the JSON payload for `__fira_cmd__:profile:set_blocked_sources:<json>`.
String encodeProfileBlockedSourcesPayload({
  required int profileId,
  required Iterable<int> blockedSourceIds,
}) {
  final ids = blockedSourceIds.where((id) => id > 0).toSet().toList()..sort();
  return jsonEncode(<String, Object>{
    'profile_id': profileId,
    'blocked_source_ids': ids,
  });
}

/// Parses the JSON array (e.g. `[1, 2]`) returned by
/// `__fira_query__:profile:blocked_sources:<profile_id>`.
Set<int> parseBlockedSourceIdsJson(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return const <int>{};
  try {
    final decoded = jsonDecode(trimmed);
    final Iterable<Object?>? list = switch (decoded) {
      final List<dynamic> l => l,
      final Map<dynamic, dynamic> m when m['blocked_source_ids'] is List =>
        m['blocked_source_ids'] as List<dynamic>,
      _ => null,
    };
    if (list == null) return const <int>{};
    final out = <int>{};
    for (final entry in list) {
      final parsed = entry is int
          ? entry
          : (entry is num ? entry.toInt() : int.tryParse('$entry'));
      if (parsed != null && parsed > 0) out.add(parsed);
    }
    return Set<int>.unmodifiable(out);
  } catch (_) {
    return const <int>{};
  }
}

/// Multi-dimensional library filter query (LIB-06).
@immutable
class FiraLibraryFilter {
  const FiraLibraryFilter({
    this.kind = 'all',
    this.genre,
    this.yearMin,
    this.yearMax,
    this.hdrOnly = false,
    this.minResolutionHeight,
    this.videoCodecs = const <String>[],
    this.resolutions = const <String>[],
    this.dynamicRanges = const <String>[],
    this.minRating,
    this.recognitionStatus,
    this.watchedState = 'all',
    this.favoritesOnly = false,
    this.sortBy = 'added_desc',
    this.limit = 200,
    this.offset = 0,
  });

  /// `"all"` | `"movie"` | `"series"` | `"anime"` | `"other"`.
  final String kind;
  final String? genre;
  final int? yearMin;
  final int? yearMax;
  final bool hdrOnly;
  final int? minResolutionHeight;
  final List<String> videoCodecs;
  final List<String> resolutions;
  final List<String> dynamicRanges;
  final double? minRating;

  /// Optional recognition status filter:
  /// `"all"` | `"unmatched"` | `"online_matched"` | `"nfo_matched"` | `"locked"`.
  final String? recognitionStatus;

  /// `"all"` | `"unwatched"` | `"in_progress"` | `"watched"`.
  final String watchedState;
  final bool favoritesOnly;

  /// `"added_desc"` | `"added_asc"` | `"title_asc"` | `"title_desc"` |
  /// `"year_desc"` | `"year_asc"` | `"rating_desc"` | `"rating_asc"`.
  final String sortBy;
  final int limit;
  final int offset;

  bool get hasExtendedSqlFilters =>
      videoCodecs.isNotEmpty ||
      resolutions.isNotEmpty ||
      dynamicRanges.isNotEmpty ||
      minRating != null ||
      (recognitionStatus != null &&
          recognitionStatus!.trim().isNotEmpty &&
          recognitionStatus != 'all');

  Map<String, dynamic> toRpcJson() => <String, dynamic>{
    'kind': kind,
    'genre': genre,
    'year_min': yearMin,
    'year_max': yearMax,
    'hdr_only': hdrOnly,
    'min_resolution_height': minResolutionHeight,
    if (videoCodecs.isNotEmpty) 'video_codecs': videoCodecs,
    if (resolutions.isNotEmpty) 'resolutions': resolutions,
    if (dynamicRanges.isNotEmpty) 'dynamic_ranges': dynamicRanges,
    if (minRating != null) 'min_rating': minRating,
    if (recognitionStatus != null &&
        recognitionStatus!.trim().isNotEmpty &&
        recognitionStatus != 'all')
      'recognition_status': recognitionStatus!.trim(),
    'watched_state': watchedState,
    'favorites_only': favoritesOnly,
    'sort_by': sortBy,
    'limit': limit,
    'offset': offset,
  };

  rust_api.LibraryFilterDto toDto() => rust_api.LibraryFilterDto(
    kind: kind,
    genre: genre,
    yearMin: yearMin,
    yearMax: yearMax,
    hdrOnly: hdrOnly,
    minResolutionHeight: minResolutionHeight,
    watchedState: watchedState,
    favoritesOnly: favoritesOnly,
    sortBy: sortBy,
    limit: limit,
    offset: offset,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraLibraryFilter &&
          kind == other.kind &&
          genre == other.genre &&
          yearMin == other.yearMin &&
          yearMax == other.yearMax &&
          hdrOnly == other.hdrOnly &&
          minResolutionHeight == other.minResolutionHeight &&
          listEquals(videoCodecs, other.videoCodecs) &&
          listEquals(resolutions, other.resolutions) &&
          listEquals(dynamicRanges, other.dynamicRanges) &&
          minRating == other.minRating &&
          recognitionStatus == other.recognitionStatus &&
          watchedState == other.watchedState &&
          favoritesOnly == other.favoritesOnly &&
          sortBy == other.sortBy &&
          limit == other.limit &&
          offset == other.offset;

  @override
  int get hashCode => Object.hash(
    kind,
    genre,
    yearMin,
    yearMax,
    hdrOnly,
    minResolutionHeight,
    Object.hashAll(videoCodecs),
    Object.hashAll(resolutions),
    Object.hashAll(dynamicRanges),
    minRating,
    recognitionStatus,
    watchedState,
    favoritesOnly,
    sortBy,
    limit,
    offset,
  );
}

/// Result of writing a standard Kodi/Jellyfin/TMM `.nfo` sidecar (ENR-03).
@immutable
class FiraNfoWriteReport {
  const FiraNfoWriteReport({required this.path, required this.outcome});

  final String path;

  /// `"written"` | `"skipped_existing"`.
  final String outcome;

  bool get isWritten => outcome == 'written';
  bool get isSkippedExisting => outcome == 'skipped_existing';

  factory FiraNfoWriteReport.fromDto(rust_api.NfoWriteReportDto dto) =>
      FiraNfoWriteReport(path: dto.path, outcome: dto.outcome);
}

/// Inspected UPnP DLNA MediaServer description (SRC-07).
@immutable
class FiraDlnaMediaServer {
  const FiraDlnaMediaServer({
    required this.udn,
    required this.friendlyName,
    this.manufacturer,
    this.modelName,
    required this.baseUrl,
    required this.contentDirectoryControlUrl,
  });

  final String udn;
  final String friendlyName;
  final String? manufacturer;
  final String? modelName;
  final String baseUrl;
  final String contentDirectoryControlUrl;

  factory FiraDlnaMediaServer.fromDto(rust_api.DlnaMediaServerDto dto) =>
      FiraDlnaMediaServer(
        udn: dto.udn,
        friendlyName: dto.friendlyName,
        manufacturer: dto.manufacturer,
        modelName: dto.modelName,
        baseUrl: dto.baseUrl,
        contentDirectoryControlUrl: dto.contentDirectoryControlUrl,
      );
}

/// Single DLNA ContentDirectory container or media item (SRC-07).
@immutable
class FiraDlnaBrowseItem {
  const FiraDlnaBrowseItem({
    required this.objectId,
    required this.parentId,
    required this.title,
    required this.isContainer,
    this.childCount,
    this.upnpClass,
    this.streamUrl,
    this.mimeType,
    this.sizeBytes,
    this.durationMs,
    this.width,
    this.height,
    this.albumArtUrl,
  });

  final String objectId;
  final String parentId;
  final String title;
  final bool isContainer;
  final int? childCount;
  final String? upnpClass;
  final String? streamUrl;
  final String? mimeType;
  final int? sizeBytes;
  final int? durationMs;
  final int? width;
  final int? height;
  final String? albumArtUrl;

  factory FiraDlnaBrowseItem.fromDto(rust_api.DlnaBrowseItemDto dto) =>
      FiraDlnaBrowseItem(
        objectId: dto.objectId,
        parentId: dto.parentId,
        title: dto.title,
        isContainer: dto.isContainer,
        childCount: dto.childCount?.toInt(),
        upnpClass: dto.upnpClass,
        streamUrl: dto.streamUrl,
        mimeType: dto.mimeType,
        sizeBytes: dto.sizeBytes?.toInt(),
        durationMs: dto.durationMs?.toInt(),
        width: dto.width,
        height: dto.height,
        albumArtUrl: dto.albumArtUrl,
      );
}

/// Paginated DLNA browse result (SRC-07).
@immutable
class FiraDlnaBrowsePage {
  const FiraDlnaBrowsePage({
    required this.items,
    required this.numberReturned,
    required this.totalMatches,
    this.updateId,
  });

  final List<FiraDlnaBrowseItem> items;
  final int numberReturned;
  final int totalMatches;
  final String? updateId;

  factory FiraDlnaBrowsePage.fromDto(rust_api.DlnaBrowsePageDto dto) =>
      FiraDlnaBrowsePage(
        items: dto.items.map(FiraDlnaBrowseItem.fromDto).toList(),
        numberReturned: dto.numberReturned.toInt(),
        totalMatches: dto.totalMatches.toInt(),
        updateId: dto.updateId,
      );
}

/// Trakt.tv OAuth2 Device Code response (SYN-05).
@immutable
class FiraTraktDeviceCode {
  const FiraTraktDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUrl,
    required this.expiresIn,
    required this.interval,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUrl;
  final int expiresIn;
  final int interval;

  factory FiraTraktDeviceCode.fromDto(rust_api.TraktDeviceCodeDto dto) =>
      FiraTraktDeviceCode(
        deviceCode: dto.deviceCode,
        userCode: dto.userCode,
        verificationUrl: dto.verificationUrl,
        expiresIn: dto.expiresIn.toInt(),
        interval: dto.interval.toInt(),
      );
}

/// Trakt.tv Device Code poll result (SYN-05).
@immutable
class FiraTraktDevicePoll {
  const FiraTraktDevicePoll({required this.status, required this.authorized});

  /// `"pending"` | `"slow_down"` | `"authorized"` | `"expired"` | `"denied"`.
  final String status;
  final bool authorized;

  factory FiraTraktDevicePoll.fromDto(rust_api.TraktDevicePollDto dto) =>
      FiraTraktDevicePoll(status: dto.status, authorized: dto.authorized);
}

/// Result of benchmarking throughput on a network share or media server source.
@immutable
class FiraSourceSpeedTest {
  const FiraSourceSpeedTest({
    required this.sourceId,
    required this.testedPath,
    required this.bytesRead,
    required this.latencyMs,
    required this.elapsedMs,
    required this.mbps,
    required this.mbPerSec,
  });

  final int sourceId;
  final String testedPath;
  final int bytesRead;
  final int latencyMs;
  final int elapsedMs;
  final double mbps;
  final double mbPerSec;

  factory FiraSourceSpeedTest.fromDto(rust_api.SourceSpeedTestDto dto) =>
      FiraSourceSpeedTest(
        sourceId: dto.sourceId,
        testedPath: dto.testedPath,
        bytesRead: dto.bytesRead.toInt(),
        latencyMs: dto.latencyMs.toInt(),
        elapsedMs: dto.elapsedMs.toInt(),
        mbps: dto.mbps,
        mbPerSec: dto.mbPerSec,
      );
}

/// Summary returned by Trakt 2-way watched history sync.
@immutable
class FiraTraktSyncReport {
  const FiraTraktSyncReport({
    required this.pulled,
    required this.matched,
    required this.updated,
  });

  final int pulled;
  final int matched;
  final int updated;

  factory FiraTraktSyncReport.fromDto(rust_api.TraktSyncReportDto dto) =>
      FiraTraktSyncReport(
        pulled: dto.pulled,
        matched: dto.matched,
        updated: dto.updated,
      );
}

/// Manual metadata & external ID override payload for editing a library item.
@immutable
class FiraManualMetadataOverride {
  const FiraManualMetadataOverride({
    this.title,
    this.originalTitle,
    this.year,
    this.overview,
    this.rating,
    this.tmdbId,
    this.clearTmdbId = false,
    this.bangumiId,
    this.clearBangumiId = false,
    this.imdbId,
    this.clearImdbId = false,
    this.overlayJson,
  });

  final String? title;
  final String? originalTitle;
  final int? year;
  final String? overview;
  final double? rating;
  final int? tmdbId;
  final bool clearTmdbId;
  final int? bangumiId;
  final bool clearBangumiId;
  final String? imdbId;
  final bool clearImdbId;
  final String? overlayJson;

  rust_api.ManualMetadataOverrideDto toDto() =>
      rust_api.ManualMetadataOverrideDto(
        title: title,
        originalTitle: originalTitle,
        year: year,
        overview: overview,
        rating: rating,
        tmdbId: tmdbId,
        clearTmdbId: clearTmdbId,
        bangumiId: bangumiId,
        clearBangumiId: clearBangumiId,
        imdbId: imdbId,
        clearImdbId: clearImdbId,
        overlayJson: overlayJson,
      );
}

/// Single paused playback progress item returned by Trakt `/sync/playback`.
@immutable
class FiraTraktPlaybackItem {
  const FiraTraktPlaybackItem({
    required this.id,
    required this.progress,
    required this.pausedAt,
    required this.title,
    this.year,
    this.tmdbId,
    this.imdbId,
    this.season,
    this.episode,
  });

  final int id;
  final double progress;
  final String pausedAt;
  final String title;
  final int? year;
  final int? tmdbId;
  final String? imdbId;
  final int? season;
  final int? episode;

  factory FiraTraktPlaybackItem.fromDto(rust_api.TraktPlaybackItemDto dto) =>
      FiraTraktPlaybackItem(
        id: dto.id.toInt(),
        progress: dto.progress,
        pausedAt: dto.pausedAt,
        title: dto.title,
        year: dto.year,
        tmdbId: dto.tmdbId?.toInt(),
        imdbId: dto.imdbId,
        season: dto.season,
        episode: dto.episode,
      );
}

/// Summary report returned by `traktSyncPlaybackProgress`.
@immutable
class FiraTraktPlaybackSyncReport {
  const FiraTraktPlaybackSyncReport({
    required this.pulled,
    required this.matched,
    required this.updated,
    required this.skipped,
  });

  final int pulled;
  final int matched;
  final int updated;
  final int skipped;

  factory FiraTraktPlaybackSyncReport.fromDto(
    rust_api.TraktPlaybackSyncReportDto dto,
  ) => FiraTraktPlaybackSyncReport(
    pulled: dto.pulled,
    matched: dto.matched,
    updated: dto.updated,
    skipped: dto.skipped,
  );
}

/// Family user profile model (never exposes `pin_hash`).
@immutable
class FiraUserProfile {
  const FiraUserProfile({
    required this.id,
    required this.uid,
    required this.name,
    required this.avatarColor,
    required this.isKids,
    this.maxRating,
    required this.hasPin,
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  static const FiraUserProfile defaultOwner = FiraUserProfile(
    id: 1,
    uid: 'owner',
    name: 'Owner',
    avatarColor: '#FF6B1A',
    isKids: false,
    maxRating: null,
    hasPin: false,
  );

  final int id;
  final String uid;
  final String name;
  final String avatarColor;
  final bool isKids;
  final String? maxRating;
  final bool hasPin;
  final int createdAt;
  final int updatedAt;

  bool get isOwner => uid == 'owner';

  /// Returns the 1-2 character avatar monogram derived from [name].
  String get initials {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return '${parts[0].substring(0, 1)}${parts[1].substring(0, 1)}'
          .toUpperCase();
    }
    return trimmed.substring(0, 1).toUpperCase();
  }

  factory FiraUserProfile.fromDto(rust_api.UserProfileDto dto) =>
      FiraUserProfile(
        id: dto.id,
        uid: dto.uid,
        name: dto.name,
        avatarColor: dto.avatarColor,
        isKids: dto.isKids,
        maxRating: dto.maxRating,
        hasPin: dto.hasPin,
        createdAt: dto.createdAt,
        updatedAt: dto.updatedAt,
      );
}

/// Isolated watch progress record scoped to a single [FiraUserProfile].
@immutable
class FiraProfileWatchProgress {
  const FiraProfileWatchProgress({
    required this.profileId,
    required this.mediaUid,
    required this.positionMs,
    required this.durationMs,
    required this.isWatched,
    required this.playCount,
    required this.lastPlayedAt,
  });

  final int profileId;
  final String mediaUid;
  final int positionMs;
  final int durationMs;
  final bool isWatched;
  final int playCount;
  final int lastPlayedAt;

  factory FiraProfileWatchProgress.fromDto(
    rust_api.ProfileWatchProgressDto dto,
  ) => FiraProfileWatchProgress(
    profileId: dto.profileId,
    mediaUid: dto.mediaUid,
    positionMs: dto.positionMs.toInt(),
    durationMs: dto.durationMs.toInt(),
    isWatched: dto.isWatched,
    playCount: dto.playCount,
    lastPlayedAt: dto.lastPlayedAt,
  );
}

/// Optional hooks that pure-Dart test fakes extending `FiraCoreService` can mix
/// in to intercept statically-dispatched [FiraLibraryBridgeExt] calls.
mixin FiraLibraryBridgeHooks {
  Future<List<FiraGenreCount>>? onListGenres() => null;
  Future<List<FiraMediaItem>>? onListItemsFiltered(FiraLibraryFilter filter) =>
      null;
  Future<FiraNfoWriteReport>? onWriteNfoForItem(
    int itemId, {
    required bool overwrite,
  }) => null;
  Future<List<int>>? onPlanNextUnwatchedEpisodes(
    int seriesOrEpisodeId, {
    required int count,
  }) => null;
  Future<List<int>>? onAutoCleanWatchedDownloads() => null;
  Future<FiraDlnaMediaServer>? onInspectDlnaMediaServer(
    String descriptionUrl,
  ) => null;
  Future<FiraDlnaBrowsePage>? onBrowseDlnaMediaServer({
    required String controlUrl,
    required String objectId,
    required int start,
    required int count,
  }) => null;
  Future<void>? onSetOpensubtitlesApiKey(String? apiKey) => null;
  Future<void>? onSetDandanplayCredentials({
    String? appId,
    String? appSecret,
  }) => null;
  Future<void>? onSetAiTranslatorApiKey(String? apiKey) => null;
  Future<FiraTraktDeviceCode>? onTraktRequestDeviceCode() => null;
  Future<FiraTraktDevicePoll>? onTraktPollDeviceToken(String deviceCode) =>
      null;
  Future<void>? onSetSimklCredentials({
    String? clientId,
    String? accessToken,
  }) => null;
  Future<List<FiraPluginInfo>>? onListPluginsForChannel(String channel) => null;
  Future<String>? onBuiltinPublicDomainRuleJson() => null;
  Future<void>? onSetItemWatched(int itemId, {required bool watched}) => null;
  Future<int>? onSetSeasonWatched(
    int seriesId, {
    required int seasonNumber,
    required bool watched,
  }) => null;
  Future<FiraOfflineDownload>? onOfflinePause(int itemId) => null;
  Future<FiraOfflineDownload>? onOfflineResume(int itemId) => null;
  Future<FiraSourceSpeedTest>? onBenchmarkSourceSpeed(
    int sourceId, {
    int? sampleBytes,
  }) => null;
  Future<FiraTraktSyncReport>? onTraktSyncWatchedHistory({int? limit}) => null;
  Future<void>? onClearWatchProgress(int itemId) => null;
  Future<List<FiraTraktPlaybackItem>>? onTraktPullPlaybackProgress({
    int? limit,
  }) => null;
  Future<void>? onTraktDeletePlaybackProgress(int playbackId) => null;
  Future<FiraTraktPlaybackSyncReport>? onTraktSyncPlaybackProgress({
    int? limit,
  }) => null;
  Future<List<FiraUserProfile>>? onListProfiles() => null;
  Future<FiraUserProfile>? onGetActiveProfile() => null;
  Future<FiraUserProfile>? onSetActiveProfile(int profileId) => null;
  Future<FiraUserProfile>? onCreateProfile({
    required String name,
    String? avatarColor,
    required bool isKids,
    String? maxRating,
    String? pin,
  }) => null;
  Future<FiraUserProfile>? onUpdateProfile({
    required int profileId,
    String? name,
    String? avatarColor,
    bool? isKids,
    String? maxRating,
    bool clearMaxRating = false,
    String? pin,
    bool clearPin = false,
  }) => null;
  Future<bool>? onDeleteProfile(int profileId) => null;
  Future<bool>? onVerifyProfilePin(int profileId, String pin) => null;
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) => null;
  Future<List<FiraMediaItem>>? onListContinueWatchingForProfile({
    required int profileId,
    int limit = 30,
  }) => null;
  Future<List<FiraProfileWatchProgress>>? onListProfileProgress({
    required int profileId,
    int limit = 100,
  }) => null;
  Future<FiraProfileWatchProgress>? onSaveProfileProgress({
    required int profileId,
    required String mediaUid,
    required int positionMs,
    required int durationMs,
    bool? isWatched,
  }) => null;
  Future<void>? onApplyManualMetadataOverride(
    int itemId,
    FiraManualMetadataOverride overrideData,
  ) => null;
  Future<void>? onSetSourceScanMode(int sourceId, String scanMode) => null;
  Future<String>? onGetSourceScanMode(int sourceId) => null;

  // v0.3.0: Direct Mode (Jellyfin / Emby / Plex zero-index live browsing & playback)
  Future<List<FiraDirectLibraryView>>? onDirectListLibraries(int sourceId) =>
      null;
  Future<FiraDirectHomeSections>? onDirectGetHomeSections(
    int sourceId, {
    int? limit,
  }) => null;
  Future<FiraDirectBrowsePage>? onDirectBrowseItems(
    int sourceId, {
    String? libraryId,
    String? parentId,
    String? searchTerm,
    String? sortBy,
    String? filter,
    int? limit,
    int? offset,
  }) => null;
  Future<FiraDirectItemDetail>? onDirectGetItemDetail(
    int sourceId,
    String remoteId,
  ) => null;
  Future<FiraDirectPlaybackSession>? onDirectResolvePlayback(
    int sourceId,
    String remoteId,
  ) => null;
  Future<void>? onDirectReportProgress(
    int sourceId,
    String remoteId, {
    required int positionMs,
    required int durationMs,
    required bool isPaused,
    required bool isStopped,
  }) => null;
  Future<void>? onDirectSetWatched(
    int sourceId,
    String remoteId, {
    required bool watched,
  }) => null;
  Future<void>? onDirectSetFavorite(
    int sourceId,
    String remoteId, {
    required bool favorite,
  }) => null;

  // TMM / fnOS Smart Recognition, Live Candidate Scraper & NFO Bundle Export
  Future<List<FiraSearchEnrichCandidate>>? onSearchEnrichCandidates(
    String query, {
    int? year,
    required String kind,
    String? provider,
    int limit = 15,
  }) => null;
  Future<FiraApplyEnrichResult>? onApplyEnrichCandidate(
    int itemId, {
    required String provider,
    required String externalId,
    String? targetKind,
    bool applyToSeries = true,
    bool writeNfo = false,
  }) => null;
  Future<List<FiraMatchWorkbenchItem>>? onListUnmatchedOrLowConfidenceItems({
    int? sourceId,
    String filter = 'all',
    int limit = 100,
    int offset = 0,
  }) => null;
  Future<FiraBatchScrapeResult>? onBatchAutoScrapeUnmatched({
    int? sourceId,
    bool writeNfo = false,
    int limit = 200,
  }) => null;
  Future<FiraNfoBundleReport>? onWriteNfoBundleForItem(
    int itemId, {
    bool overwrite = true,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) => null;
  Future<FiraBatchNfoExportReport>? onBatchWriteNfo({
    List<int> itemIds = const [],
    int? sourceId,
    bool overwrite = false,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) => null;
}

// -----------------------------------------------------------------------------
// TMM / fnOS Smart Recognition & Match Workbench DTOs
// -----------------------------------------------------------------------------

/// Live read-only candidate returned by `searchEnrichCandidates`.
@immutable
class FiraSearchEnrichCandidate {
  const FiraSearchEnrichCandidate({
    required this.provider,
    required this.providerId,
    required this.mediaKind,
    required this.title,
    this.originalTitle,
    this.year,
    this.overview,
    this.rating,
    this.posterUrl,
    this.backdropUrl,
    required this.confidence,
  });

  final String provider;
  final String providerId;
  final String mediaKind;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? overview;
  final double? rating;
  final String? posterUrl;
  final String? backdropUrl;
  final double confidence;

  factory FiraSearchEnrichCandidate.fromDto(
    rust_api.SearchEnrichCandidateDto dto,
  ) => FiraSearchEnrichCandidate(
    provider: dto.provider,
    providerId: dto.providerId,
    mediaKind: dto.mediaKind,
    title: dto.title,
    originalTitle: dto.originalTitle,
    year: dto.year,
    overview: dto.overview,
    rating: dto.rating,
    posterUrl: dto.posterUrl,
    backdropUrl: dto.backdropUrl,
    confidence: dto.confidence,
  );
}

/// Result returned after manually applying a scraped candidate.
@immutable
class FiraApplyEnrichResult {
  const FiraApplyEnrichResult({
    required this.itemId,
    required this.mediaKind,
    required this.title,
    this.originalTitle,
    this.year,
    this.episodesUpdated = 0,
    this.nfoWritten = false,
    this.nfoPath,
  });

  final int itemId;
  final String mediaKind;
  final String title;
  final String? originalTitle;
  final int? year;
  final int episodesUpdated;
  final bool nfoWritten;
  final String? nfoPath;

  factory FiraApplyEnrichResult.fromDto(rust_api.ApplyEnrichResultDto dto) =>
      FiraApplyEnrichResult(
        itemId: dto.itemId,
        mediaKind: dto.mediaKind,
        title: dto.title,
        originalTitle: dto.originalTitle,
        year: dto.year,
        episodesUpdated: dto.episodesUpdated,
        nfoWritten: dto.nfoWritten,
        nfoPath: dto.nfoPath,
      );
}

/// Row model for the TMM/fnOS Match Workbench with live `smart_parser` guess.
@immutable
class FiraMatchWorkbenchItem {
  const FiraMatchWorkbenchItem({
    required this.itemId,
    required this.mediaKind,
    required this.title,
    this.originalTitle,
    this.year,
    this.posterPath,
    this.sourceId,
    this.sourceName,
    this.filePath,
    required this.status,
    required this.parsedTitleGuess,
    this.parsedSecondaryTitle,
    this.parsedYearGuess,
    this.parsedSeason,
    this.parsedEpisode,
    required this.parseConfidence,
    this.topCandidate,
  });

  final int itemId;
  final String mediaKind;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? posterPath;
  final int? sourceId;
  final String? sourceName;
  final String? filePath;

  /// `"unmatched"` | `"pending_review"` | `"missing_poster"` | `"matched"`.
  final String status;
  final String parsedTitleGuess;
  final String? parsedSecondaryTitle;
  final int? parsedYearGuess;
  final int? parsedSeason;
  final int? parsedEpisode;
  final double parseConfidence;
  final FiraEnrichCandidate? topCandidate;

  factory FiraMatchWorkbenchItem.fromDto(rust_api.MatchWorkbenchItemDto dto) {
    final top = dto.topCandidate;
    return FiraMatchWorkbenchItem(
      itemId: dto.itemId,
      mediaKind: dto.mediaKind,
      title: dto.title,
      originalTitle: dto.originalTitle,
      year: dto.year,
      posterPath: dto.posterPath,
      sourceId: dto.sourceId,
      sourceName: dto.sourceName,
      filePath: dto.filePath,
      status: dto.status,
      parsedTitleGuess: dto.parsedTitleGuess,
      parsedSecondaryTitle: dto.parsedSecondaryTitle,
      parsedYearGuess: dto.parsedYearGuess,
      parsedSeason: dto.parsedSeason,
      parsedEpisode: dto.parsedEpisode,
      parseConfidence: dto.parseConfidence,
      topCandidate: top == null
          ? null
          : FiraEnrichCandidate(
              id: top.id,
              mediaItemId: top.mediaItemId,
              mediaTitle: top.mediaTitle,
              mediaKind: top.mediaKind,
              provider: top.provider,
              providerId: top.providerId,
              title: top.title,
              originalTitle: top.originalTitle,
              year: top.year,
              overview: top.overview,
              rating: top.rating,
              posterUrl: top.posterUrl,
              backdropUrl: top.backdropUrl,
              confidence: top.confidence,
              status: top.status,
            ),
    );
  }
}

/// Summary returned by `batchAutoScrapeUnmatched`.
@immutable
class FiraBatchScrapeResult {
  const FiraBatchScrapeResult({
    required this.processed,
    required this.autoApplied,
    required this.pendingReview,
    required this.noMatch,
    this.nfoWritten = 0,
  });

  final int processed;
  final int autoApplied;
  final int pendingReview;
  final int noMatch;
  final int nfoWritten;

  factory FiraBatchScrapeResult.fromDto(rust_api.BatchScrapeResultDto dto) =>
      FiraBatchScrapeResult(
        processed: dto.processed,
        autoApplied: dto.autoApplied,
        pendingReview: dto.pendingReview,
        noMatch: dto.noMatch,
        nfoWritten: dto.nfoWritten,
      );
}

/// Summary returned by `writeNfoBundleForItem`.
@immutable
class FiraNfoBundleReport {
  const FiraNfoBundleReport({
    required this.mainNfoPath,
    required this.mainOutcome,
    this.episodesWritten = 0,
    this.episodesSkipped = 0,
    this.artworkWritten = 0,
    this.artworkSkipped = 0,
  });

  final String mainNfoPath;

  /// `"written"` | `"skipped_existing"`.
  final String mainOutcome;
  final int episodesWritten;
  final int episodesSkipped;
  final int artworkWritten;
  final int artworkSkipped;

  bool get isWritten => mainOutcome == 'written';

  factory FiraNfoBundleReport.fromDto(rust_api.NfoBundleReportDto dto) =>
      FiraNfoBundleReport(
        mainNfoPath: dto.mainNfoPath,
        mainOutcome: dto.mainOutcome,
        episodesWritten: dto.episodesWritten,
        episodesSkipped: dto.episodesSkipped,
        artworkWritten: dto.artworkWritten,
        artworkSkipped: dto.artworkSkipped,
      );
}

/// Summary returned by `batchWriteNfo`.
@immutable
class FiraBatchNfoExportReport {
  const FiraBatchNfoExportReport({
    required this.written,
    required this.skipped,
    required this.failed,
    this.episodesWritten = 0,
    this.artworkWritten = 0,
    this.errors = const [],
  });

  final int written;
  final int skipped;
  final int failed;
  final int episodesWritten;
  final int artworkWritten;
  final List<String> errors;

  factory FiraBatchNfoExportReport.fromDto(
    rust_api.BatchNfoExportReportDto dto,
  ) => FiraBatchNfoExportReport(
    written: dto.written,
    skipped: dto.skipped,
    failed: dto.failed,
    episodesWritten: dto.episodesWritten,
    artworkWritten: dto.artworkWritten,
    errors: List<String>.unmodifiable(dto.errors),
  );
}

// -----------------------------------------------------------------------------
// v0.3.0 Direct Mode DTOs (Jellyfin / Emby / Plex Zero-Index)
// -----------------------------------------------------------------------------

/// Live server library/section view returned by `directListLibraries`.
@immutable
class FiraDirectLibraryView {
  const FiraDirectLibraryView({
    required this.sourceId,
    required this.libraryId,
    required this.name,
    required this.collectionType,
    this.itemCount,
    this.imageUrl,
  });

  final int sourceId;
  final String libraryId;
  final String name;

  /// Normalized type: `"movies"` | `"tvshows"` | `"boxsets"` | `"playlists"` | `"mixed"`.
  final String collectionType;
  final int? itemCount;

  /// Loopback proxy image URL (`http://127.0.0.1:...`), never containing raw tokens.
  final String? imageUrl;

  factory FiraDirectLibraryView.fromDto(rust_api.DirectLibraryViewDto dto) =>
      FiraDirectLibraryView(
        sourceId: dto.sourceId,
        libraryId: dto.libraryId,
        name: dto.name,
        collectionType: dto.collectionType,
        itemCount: dto.itemCount,
        imageUrl: dto.imageUrl,
      );
}

/// Live media server item card summary for Direct Mode hubs and browse grids.
@immutable
class FiraDirectMediaItem {
  const FiraDirectMediaItem({
    required this.sourceId,
    required this.remoteId,
    required this.kind,
    required this.title,
    this.originalTitle,
    this.subtitle,
    this.year,
    this.overview,
    this.rating,
    this.runtimeMs = 0,
    this.positionMs = 0,
    this.isWatched = false,
    this.isFavorite = false,
    this.seriesId,
    this.seriesName,
    this.seasonNo,
    this.episodeNo,
    this.childCount,
    this.resolutionBadge,
    this.hdrBadge,
    this.videoCodec,
    this.posterUrl,
    this.backdropUrl,
  });

  final int sourceId;
  final String remoteId;

  /// `"movie"` | `"series"` | `"season"` | `"episode"` | `"boxset"` | `"playlist"` | `"other"`.
  final String kind;
  final String title;
  final String? originalTitle;
  final String? subtitle;
  final int? year;
  final String? overview;
  final double? rating;
  final int runtimeMs;
  final int positionMs;
  final bool isWatched;
  final bool isFavorite;
  final String? seriesId;
  final String? seriesName;
  final int? seasonNo;
  final int? episodeNo;
  final int? childCount;
  final String? resolutionBadge;
  final String? hdrBadge;
  final String? videoCodec;
  final String? posterUrl;
  final String? backdropUrl;

  double get progressFraction =>
      runtimeMs > 0 ? (positionMs / runtimeMs).clamp(0.0, 1.0) : 0.0;

  factory FiraDirectMediaItem.fromDto(rust_api.DirectMediaItemDto dto) =>
      FiraDirectMediaItem(
        sourceId: dto.sourceId,
        remoteId: dto.remoteId,
        kind: dto.kind,
        title: dto.title,
        originalTitle: dto.originalTitle,
        subtitle: dto.subtitle,
        year: dto.year,
        overview: dto.overview,
        rating: dto.rating,
        runtimeMs: dto.runtimeMs.toInt(),
        positionMs: dto.positionMs.toInt(),
        isWatched: dto.isWatched,
        isFavorite: dto.isFavorite,
        seriesId: dto.seriesId,
        seriesName: dto.seriesName,
        seasonNo: dto.seasonNo,
        episodeNo: dto.episodeNo,
        childCount: dto.childCount,
        resolutionBadge: dto.resolutionBadge,
        hdrBadge: dto.hdrBadge,
        videoCodec: dto.videoCodec,
        posterUrl: dto.posterUrl,
        backdropUrl: dto.backdropUrl,
      );
}

/// Live server Home sections (Continue Watching / Next Up / Recently Added).
@immutable
class FiraDirectHomeSections {
  const FiraDirectHomeSections({
    this.continueWatching = const [],
    this.nextUp = const [],
    this.recentlyAdded = const [],
  });

  final List<FiraDirectMediaItem> continueWatching;
  final List<FiraDirectMediaItem> nextUp;
  final List<FiraDirectMediaItem> recentlyAdded;

  factory FiraDirectHomeSections.fromDto(rust_api.DirectHomeSectionsDto dto) =>
      FiraDirectHomeSections(
        continueWatching: dto.continueWatching
            .map(FiraDirectMediaItem.fromDto)
            .toList(growable: false),
        nextUp: dto.nextUp
            .map(FiraDirectMediaItem.fromDto)
            .toList(growable: false),
        recentlyAdded: dto.recentlyAdded
            .map(FiraDirectMediaItem.fromDto)
            .toList(growable: false),
      );
}

/// Paginated browse/search page returned by `directBrowseItems`.
@immutable
class FiraDirectBrowsePage {
  const FiraDirectBrowsePage({
    this.items = const [],
    this.totalCount = 0,
    this.offset = 0,
    this.limit = 50,
    this.hasMore = false,
  });

  final List<FiraDirectMediaItem> items;
  final int totalCount;
  final int offset;
  final int limit;
  final bool hasMore;

  factory FiraDirectBrowsePage.fromDto(rust_api.DirectBrowsePageDto dto) =>
      FiraDirectBrowsePage(
        items: dto.items
            .map(FiraDirectMediaItem.fromDto)
            .toList(growable: false),
        totalCount: dto.totalCount,
        offset: dto.offset,
        limit: dto.limit,
        hasMore: dto.hasMore,
      );
}

/// Cast or crew member in a Direct Mode item detail.
@immutable
class FiraDirectPerson {
  const FiraDirectPerson({
    required this.name,
    this.role,
    required this.kind,
    this.imageUrl,
  });

  final String name;
  final String? role;

  /// `"actor"` | `"director"` | `"writer"` | `"producer"` | `"other"`.
  final String kind;
  final String? imageUrl;

  factory FiraDirectPerson.fromDto(rust_api.DirectPersonDto dto) =>
      FiraDirectPerson(
        name: dto.name,
        role: dto.role,
        kind: dto.kind,
        imageUrl: dto.imageUrl,
      );
}

/// Chapter mark in a Direct Mode item detail or playback session.
@immutable
class FiraDirectChapter {
  const FiraDirectChapter({
    required this.title,
    required this.startMs,
    this.endMs,
  });

  final String title;
  final int startMs;
  final int? endMs;

  factory FiraDirectChapter.fromDto(rust_api.DirectChapterDto dto) =>
      FiraDirectChapter(
        title: dto.title,
        startMs: dto.startMs.toInt(),
        endMs: dto.endMs?.toInt(),
      );
}

/// Skip intro/outro segment in a Direct Mode item detail or playback session.
@immutable
class FiraDirectIntroSegment {
  const FiraDirectIntroSegment({
    required this.kind,
    required this.startMs,
    required this.endMs,
    required this.source,
  });

  /// `"intro"` | `"outro"` | `"recap"` | `"preview"`.
  final String kind;
  final int startMs;
  final int endMs;
  final String source;

  factory FiraDirectIntroSegment.fromDto(rust_api.DirectIntroSegmentDto dto) =>
      FiraDirectIntroSegment(
        kind: dto.kind,
        startMs: dto.startMs.toInt(),
        endMs: dto.endMs.toInt(),
        source: dto.source,
      );
}

/// Series season grouping with live episodes in Direct Mode.
@immutable
class FiraDirectSeason {
  const FiraDirectSeason({
    required this.remoteId,
    required this.title,
    required this.seasonNo,
    this.episodeCount,
    this.posterUrl,
    this.episodes = const [],
  });

  final String remoteId;
  final String title;
  final int seasonNo;
  final int? episodeCount;
  final String? posterUrl;
  final List<FiraDirectMediaItem> episodes;

  factory FiraDirectSeason.fromDto(rust_api.DirectSeasonDto dto) =>
      FiraDirectSeason(
        remoteId: dto.remoteId,
        title: dto.title,
        seasonNo: dto.seasonNo,
        episodeCount: dto.episodeCount,
        posterUrl: dto.posterUrl,
        episodes: dto.episodes
            .map(FiraDirectMediaItem.fromDto)
            .toList(growable: false),
      );
}

/// Full live item detail for Direct Mode (movie, series, episode, boxset, playlist).
@immutable
class FiraDirectItemDetail {
  const FiraDirectItemDetail({
    required this.sourceId,
    required this.remoteId,
    required this.kind,
    required this.title,
    this.originalTitle,
    this.year,
    this.overview,
    this.rating,
    this.genres = const [],
    this.runtimeMs = 0,
    this.positionMs = 0,
    this.isWatched = false,
    this.isFavorite = false,
    this.seriesId,
    this.seriesName,
    this.seasonNo,
    this.episodeNo,
    this.container = '',
    this.fileSize = 0,
    this.resolutionBadge,
    this.hdrBadge,
    this.videoCodec,
    this.posterUrl,
    this.backdropUrl,
    this.clearlogoUrl,
    this.streams = const [],
    this.castAndCrew = const [],
    this.seasons = const [],
    this.chapters = const [],
    this.segments = const [],
  });

  final int sourceId;
  final String remoteId;
  final String kind;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? overview;
  final double? rating;
  final List<String> genres;
  final int runtimeMs;
  final int positionMs;
  final bool isWatched;
  final bool isFavorite;
  final String? seriesId;
  final String? seriesName;
  final int? seasonNo;
  final int? episodeNo;
  final String container;
  final int fileSize;
  final String? resolutionBadge;
  final String? hdrBadge;
  final String? videoCodec;
  final String? posterUrl;
  final String? backdropUrl;
  final String? clearlogoUrl;
  final List<FiraMediaStream> streams;
  final List<FiraDirectPerson> castAndCrew;
  final List<FiraDirectSeason> seasons;
  final List<FiraDirectChapter> chapters;
  final List<FiraDirectIntroSegment> segments;

  factory FiraDirectItemDetail.fromDto(rust_api.DirectItemDetailDto dto) =>
      FiraDirectItemDetail(
        sourceId: dto.sourceId,
        remoteId: dto.remoteId,
        kind: dto.kind,
        title: dto.title,
        originalTitle: dto.originalTitle,
        year: dto.year,
        overview: dto.overview,
        rating: dto.rating,
        genres: List<String>.unmodifiable(dto.genres),
        runtimeMs: dto.runtimeMs.toInt(),
        positionMs: dto.positionMs.toInt(),
        isWatched: dto.isWatched,
        isFavorite: dto.isFavorite,
        seriesId: dto.seriesId,
        seriesName: dto.seriesName,
        seasonNo: dto.seasonNo,
        episodeNo: dto.episodeNo,
        container: dto.container,
        fileSize: dto.fileSize.toInt(),
        resolutionBadge: dto.resolutionBadge,
        hdrBadge: dto.hdrBadge,
        videoCodec: dto.videoCodec,
        posterUrl: dto.posterUrl,
        backdropUrl: dto.backdropUrl,
        clearlogoUrl: dto.clearlogoUrl,
        streams: dto.streams
            .map(FiraMediaStream.fromDto)
            .toList(growable: false),
        castAndCrew: dto.castAndCrew
            .map(FiraDirectPerson.fromDto)
            .toList(growable: false),
        seasons: dto.seasons
            .map(FiraDirectSeason.fromDto)
            .toList(growable: false),
        chapters: dto.chapters
            .map(FiraDirectChapter.fromDto)
            .toList(growable: false),
        segments: dto.segments
            .map(FiraDirectIntroSegment.fromDto)
            .toList(growable: false),
      );
}

const Set<String> _kTranscodableDirectSourceKinds = <String>{
  'jellyfin',
  'emby',
  'plex',
  'fnos',
};

String? _extractDirectSourceKind(String itemUid) {
  final trimmed = itemUid.trim();
  if (!trimmed.startsWith('direct:')) return null;
  final match = RegExp(r'^direct:([^:]+):(\d+):(.+)$').firstMatch(trimmed);
  if (match == null) return null;
  final kind = match.group(1)?.trim().toLowerCase();
  return (kind == null || kind.isEmpty) ? null : kind;
}

/// Extracts an opaque loopback stream proxy credential/session token from [uri]
/// when present (e.g. `http://127.0.0.1:<port>/stream/<token>` or `?token=...`).
String? extractLoopbackProxyCredentialToken(String uri) {
  final parsed = Uri.tryParse(uri.trim());
  if (parsed == null) return null;
  final host = parsed.host.trim().toLowerCase();
  if (host != '127.0.0.1' && host != 'localhost' && host != '::1') {
    return null;
  }
  final queryToken =
      parsed.queryParameters['token']?.trim() ??
      parsed.queryParameters['credential']?.trim();
  if (queryToken != null && queryToken.isNotEmpty) {
    return queryToken;
  }
  final segs = parsed.pathSegments;
  for (var i = 0; i < segs.length - 1; i++) {
    final seg = segs[i].toLowerCase();
    if (seg == 'stream' || seg == 'hls' || seg == 'proxy' || seg == 'sub') {
      final candidate = segs[i + 1].trim();
      if (candidate.isNotEmpty) return candidate;
    }
  }
  return null;
}

/// Explicit playback delivery and session context carried on [FiraPlaybackTarget]
/// and [PlaybackSession] so quality negotiation, proxy token release, and direct
/// playback stop reporting never have to guess session semantics from URIs.
@immutable
class PlaybackDeliveryContext {
  const PlaybackDeliveryContext({
    required this.deliveryMode,
    this.sourceKind = '',
    this.playSessionId,
    this.mediaSourceId,
    this.sourceId,
    this.remoteId,
    this.canTranscode = false,
    this.viaProxy = false,
    this.proxyCredentialToken,
    this.proxyStreamUri,
    this.isLegacyUriInferred = false,
    this.container = '',
    this.versionLabel,
    this.sourceBitrateBps,
    this.requestedBitrateBps,
    this.actualBitrateBps,
    this.requestedMaxHeight,
  });

  /// `"direct_play"` | `"hls_transcode"` | `"local_file"` | `"proxy_stream"`.
  final String deliveryMode;
  final String sourceKind;
  final String? playSessionId;
  final String? mediaSourceId;
  final int? sourceId;
  final String? remoteId;
  final bool canTranscode;
  final bool viaProxy;
  final String? proxyCredentialToken;
  final String? proxyStreamUri;

  /// `true` ONLY when this context was synthesized via legacy URI guessing
  /// rather than explicit session resolution.
  final bool isLegacyUriInferred;
  final String container;
  final String? versionLabel;
  final int? sourceBitrateBps;
  final int? requestedBitrateBps;
  final int? actualBitrateBps;
  final int? requestedMaxHeight;

  bool get isExplicit => !isLegacyUriInferred;
  bool get isTranscoding => deliveryMode == 'hls_transcode';
  bool get isDirectModeSession =>
      sourceId != null &&
      sourceId! > 0 &&
      (remoteId?.trim().isNotEmpty ?? false);

  /// Target URI/token key for releasing an active loopback proxy token on stop.
  String? get releasableProxyUri {
    if (!viaProxy) return null;
    final candidate = proxyStreamUri?.trim();
    if (candidate != null && candidate.isNotEmpty) return candidate;
    return null;
  }

  factory PlaybackDeliveryContext.fromDirectSession(
    FiraDirectPlaybackSession session,
  ) {
    final normalizedMode = session.deliveryMode.trim().isEmpty
        ? 'direct_play'
        : session.deliveryMode.trim();
    final inferredKind =
        (session.sourceKind?.trim().isNotEmpty ?? false)
            ? session.sourceKind!.trim().toLowerCase()
            : (_extractDirectSourceKind(session.itemUid) ?? 'direct');
    final canTranscode =
        session.canTranscode ??
        (normalizedMode == 'hls_transcode' ||
            _kTranscodableDirectSourceKinds.contains(inferredKind));
    final token =
        (session.proxyCredentialToken?.trim().isNotEmpty ?? false)
            ? session.proxyCredentialToken!.trim()
            : (session.viaProxy
                  ? extractLoopbackProxyCredentialToken(session.uri)
                  : null);
    return PlaybackDeliveryContext(
      deliveryMode: normalizedMode,
      sourceKind: inferredKind,
      playSessionId: session.playSessionId?.trim().isNotEmpty == true
          ? session.playSessionId!.trim()
          : null,
      mediaSourceId: session.mediaSourceId?.trim().isNotEmpty == true
          ? session.mediaSourceId!.trim()
          : null,
      sourceId: session.sourceId > 0 ? session.sourceId : null,
      remoteId: session.remoteId.trim().isNotEmpty
          ? session.remoteId.trim()
          : null,
      canTranscode: canTranscode,
      viaProxy: session.viaProxy,
      proxyCredentialToken: token,
      proxyStreamUri: session.viaProxy ? session.uri : null,
      isLegacyUriInferred: false,
      container: session.container,
      versionLabel: session.title.trim().isEmpty ? null : session.title.trim(),
    );
  }

  factory PlaybackDeliveryContext.fromLocalFile(
    String pathOrUri, {
    String container = '',
    String? versionLabel,
  }) {
    final lower = pathOrUri.trim().toLowerCase();
    final isRemoteHttp =
        lower.startsWith('http://') || lower.startsWith('https://');
    return PlaybackDeliveryContext(
      deliveryMode: isRemoteHttp ? 'direct_play' : 'local_file',
      sourceKind: isRemoteHttp ? 'http' : 'local',
      canTranscode: false,
      viaProxy: false,
      isLegacyUriInferred: false,
      container: container,
      versionLabel: versionLabel?.trim().isEmpty ?? true
          ? null
          : versionLabel!.trim(),
    );
  }

  factory PlaybackDeliveryContext.fromLegacyTarget(FiraPlaybackTarget target) {
    final existing = target.deliveryContext;
    if (existing != null) return existing;
    final token = target.viaProxy
        ? extractLoopbackProxyCredentialToken(target.uri)
        : null;
    final inferredKind = _extractDirectSourceKind(target.itemUid) ?? '';
    return PlaybackDeliveryContext(
      deliveryMode: target.viaProxy ? 'proxy_stream' : 'local_file',
      sourceKind: inferredKind,
      canTranscode: false,
      viaProxy: target.viaProxy,
      proxyCredentialToken: token,
      proxyStreamUri: target.viaProxy ? target.uri : null,
      isLegacyUriInferred: true,
      container: target.container,
      versionLabel: target.title.trim().isEmpty ? null : target.title.trim(),
    );
  }

  PlaybackDeliveryContext copyWith({
    String? deliveryMode,
    String? sourceKind,
    String? playSessionId,
    String? mediaSourceId,
    int? sourceId,
    String? remoteId,
    bool? canTranscode,
    bool? viaProxy,
    String? proxyCredentialToken,
    String? proxyStreamUri,
    bool? isLegacyUriInferred,
    String? container,
    String? versionLabel,
    int? sourceBitrateBps,
    int? requestedBitrateBps,
    int? actualBitrateBps,
    int? requestedMaxHeight,
  }) => PlaybackDeliveryContext(
    deliveryMode: deliveryMode ?? this.deliveryMode,
    sourceKind: sourceKind ?? this.sourceKind,
    playSessionId: playSessionId ?? this.playSessionId,
    mediaSourceId: mediaSourceId ?? this.mediaSourceId,
    sourceId: sourceId ?? this.sourceId,
    remoteId: remoteId ?? this.remoteId,
    canTranscode: canTranscode ?? this.canTranscode,
    viaProxy: viaProxy ?? this.viaProxy,
    proxyCredentialToken: proxyCredentialToken ?? this.proxyCredentialToken,
    proxyStreamUri: proxyStreamUri ?? this.proxyStreamUri,
    isLegacyUriInferred: isLegacyUriInferred ?? this.isLegacyUriInferred,
    container: container ?? this.container,
    versionLabel: versionLabel ?? this.versionLabel,
    sourceBitrateBps: sourceBitrateBps ?? this.sourceBitrateBps,
    requestedBitrateBps: requestedBitrateBps ?? this.requestedBitrateBps,
    actualBitrateBps: actualBitrateBps ?? this.actualBitrateBps,
    requestedMaxHeight: requestedMaxHeight ?? this.requestedMaxHeight,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'delivery_mode': deliveryMode,
    'source_kind': sourceKind,
    'play_session_id': ?playSessionId,
    'media_source_id': ?mediaSourceId,
    'source_id': ?sourceId,
    'remote_id': ?remoteId,
    'can_transcode': canTranscode,
    'via_proxy': viaProxy,
    'proxy_credential_token': ?proxyCredentialToken,
    'proxy_stream_uri': ?proxyStreamUri,
    'is_legacy_uri_inferred': isLegacyUriInferred,
    if (container.isNotEmpty) 'container': container,
    'version_label': ?versionLabel,
    'source_bitrate_bps': ?sourceBitrateBps,
    'requested_bitrate_bps': ?requestedBitrateBps,
    'actual_bitrate_bps': ?actualBitrateBps,
    'requested_max_height': ?requestedMaxHeight,
  };

  factory PlaybackDeliveryContext.fromJson(Map<String, dynamic> json) {
    String? optStr(dynamic raw) {
      final s = raw?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    int? optInt(dynamic raw) {
      if (raw is int) return raw > 0 ? raw : null;
      if (raw is num) {
        final v = raw.round();
        return v > 0 ? v : null;
      }
      return null;
    }

    return PlaybackDeliveryContext(
      deliveryMode: optStr(json['delivery_mode']) ?? 'proxy_stream',
      sourceKind: optStr(json['source_kind']) ?? '',
      playSessionId: optStr(json['play_session_id']),
      mediaSourceId: optStr(json['media_source_id']),
      sourceId: optInt(json['source_id']),
      remoteId: optStr(json['remote_id']),
      canTranscode:
          json['can_transcode'] == true || json['transcodable'] == true,
      viaProxy: json['via_proxy'] == true,
      proxyCredentialToken: optStr(json['proxy_credential_token']),
      proxyStreamUri: optStr(json['proxy_stream_uri']),
      isLegacyUriInferred: json['is_legacy_uri_inferred'] == true,
      container: optStr(json['container']) ?? '',
      versionLabel: optStr(json['version_label']),
      sourceBitrateBps: optInt(json['source_bitrate_bps']),
      requestedBitrateBps: optInt(json['requested_bitrate_bps']),
      actualBitrateBps: optInt(json['actual_bitrate_bps']),
      requestedMaxHeight: optInt(json['requested_max_height']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlaybackDeliveryContext &&
          other.deliveryMode == deliveryMode &&
          other.sourceKind == sourceKind &&
          other.playSessionId == playSessionId &&
          other.mediaSourceId == mediaSourceId &&
          other.sourceId == sourceId &&
          other.remoteId == remoteId &&
          other.canTranscode == canTranscode &&
          other.viaProxy == viaProxy &&
          other.proxyCredentialToken == proxyCredentialToken &&
          other.proxyStreamUri == proxyStreamUri &&
          other.isLegacyUriInferred == isLegacyUriInferred &&
          other.container == container &&
          other.versionLabel == versionLabel &&
          other.sourceBitrateBps == sourceBitrateBps &&
          other.requestedBitrateBps == requestedBitrateBps &&
          other.actualBitrateBps == actualBitrateBps &&
          other.requestedMaxHeight == requestedMaxHeight;

  @override
  int get hashCode => Object.hash(
    deliveryMode,
    sourceKind,
    playSessionId,
    mediaSourceId,
    sourceId,
    remoteId,
    canTranscode,
    viaProxy,
    proxyCredentialToken,
    proxyStreamUri,
    isLegacyUriInferred,
    container,
    versionLabel,
    sourceBitrateBps,
    requestedBitrateBps,
    actualBitrateBps,
    requestedMaxHeight,
  );
}

/// Resolved Direct Mode playback session (loopback Range/HLS proxy, zero SQLite item).
@immutable
class FiraDirectPlaybackSession {
  const FiraDirectPlaybackSession({
    required this.sourceId,
    required this.remoteId,
    required this.itemUid,
    required this.title,
    this.subtitle,
    required this.uri,
    this.viaProxy = true,
    this.container = '',
    this.sizeBytes = 0,
    this.resumePositionMs = 0,
    this.durationMs = 0,
    this.deliveryMode = 'direct_play',
    this.playSessionId,
    this.mediaSourceId,
    this.sourceKind,
    this.canTranscode,
    this.proxyCredentialToken,
    this.externalSubtitles = const [],
    this.chapters = const [],
    this.segments = const [],
  });

  final int sourceId;
  final String remoteId;
  final String itemUid;
  final String title;
  final String? subtitle;
  final String uri;
  final bool viaProxy;
  final String container;
  final int sizeBytes;
  final int resumePositionMs;
  final int durationMs;

  /// `"direct_play"` | `"hls_transcode"`.
  final String deliveryMode;
  final String? playSessionId;
  final String? mediaSourceId;
  final String? sourceKind;
  final bool? canTranscode;
  final String? proxyCredentialToken;
  final List<FiraExternalSubtitle> externalSubtitles;
  final List<FiraDirectChapter> chapters;
  final List<FiraDirectIntroSegment> segments;

  /// Builds an explicit [PlaybackDeliveryContext] preserving all Direct Mode
  /// session metadata without relying on URI guessing.
  PlaybackDeliveryContext toDeliveryContext() =>
      PlaybackDeliveryContext.fromDirectSession(this);

  /// Converts to [FiraPlaybackTarget] (`itemId = 0`) for direct player launch,
  /// preserving [deliveryMode], [playSessionId], [mediaSourceId], and proxy
  /// metadata via [FiraPlaybackTarget.deliveryContext].
  FiraPlaybackTarget toPlaybackTarget() => FiraPlaybackTarget(
    itemId: 0,
    itemUid: itemUid,
    title: title,
    subtitle: subtitle,
    uri: uri,
    viaProxy: viaProxy,
    container: container,
    sizeBytes: sizeBytes,
    resumePositionMs: resumePositionMs,
    durationMs: durationMs,
    externalSubtitles: externalSubtitles,
    deliveryContext: toDeliveryContext(),
  );

  factory FiraDirectPlaybackSession.fromDto(rust_api.PlaybackSessionDto dto) =>
      FiraDirectPlaybackSession(
        sourceId: dto.sourceId,
        remoteId: dto.remoteId,
        itemUid: dto.itemUid,
        title: dto.title,
        subtitle: dto.subtitle,
        uri: dto.uri,
        viaProxy: dto.viaProxy,
        container: dto.container,
        sizeBytes: dto.sizeBytes.toInt(),
        resumePositionMs: dto.resumePositionMs.toInt(),
        durationMs: dto.durationMs.toInt(),
        deliveryMode: dto.deliveryMode,
        playSessionId: dto.playSessionId,
        mediaSourceId: dto.mediaSourceId,
        externalSubtitles: dto.externalSubtitles
            .map(
              (s) => FiraExternalSubtitle(
                title: s.title,
                language: s.language,
                format: s.format,
                uri: s.uri,
              ),
            )
            .toList(growable: false),
        chapters: dto.chapters
            .map(FiraDirectChapter.fromDto)
            .toList(growable: false),
        segments: dto.segments
            .map(FiraDirectIntroSegment.fromDto)
            .toList(growable: false),
      );
}

String? _normalizeOptionalSecret(String? raw) {
  final trimmed = raw?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String? _normalizeClientVideoCodec(String? raw) {
  final norm = raw?.trim().toLowerCase() ?? '';
  if (norm.isEmpty) return null;
  if (norm.contains('hevc') ||
      norm.contains('h265') ||
      norm.contains('h.265') ||
      norm.contains('x265') ||
      norm.contains('hvc1') ||
      norm.contains('hev1')) {
    return 'hevc';
  }
  if (norm.contains('av1') || norm.contains('av01')) return 'av1';
  if (norm.contains('h264') ||
      norm.contains('h.264') ||
      norm.contains('avc') ||
      norm.contains('x264')) {
    return 'h264';
  }
  if (norm.contains('vp9') || norm.contains('vp09')) return 'vp9';
  return norm;
}

String? _normalizeClientResolution(String? raw) {
  final norm = raw?.trim().toLowerCase() ?? '';
  if (norm.isEmpty) return null;
  if (norm.contains('4k') ||
      norm.contains('2160') ||
      norm.contains('uhd') ||
      norm.contains('8k') ||
      norm.contains('4320')) {
    return '4k';
  }
  if (norm.contains('1080') || norm.contains('fhd')) return '1080p';
  if (norm.contains('720') || norm == 'hd') return '720p';
  if (norm.contains('480') ||
      norm.contains('576') ||
      norm.contains('360') ||
      norm == 'sd' ||
      norm.contains('dvd')) {
    return 'sd';
  }
  return null;
}

String _normalizeClientDynamicRange(String? raw) {
  final norm = raw?.trim().toLowerCase() ?? '';
  if (norm.isEmpty || norm == 'sdr') return 'sdr';
  if (norm == 'dv' ||
      norm.contains('dolby') ||
      norm.contains('dovi') ||
      norm.contains('dv/')) {
    return 'dv';
  }
  if (norm.contains('hdr10+') ||
      norm.contains('hdr10plus') ||
      norm.contains('hdr10 plus')) {
    return 'hdr10plus';
  }
  if (norm.contains('hlg')) return 'hlg';
  if (norm.contains('hdr')) return 'hdr10';
  return 'sdr';
}

FiraMediaItem _mediaItemFromRpcJson(Map<String, dynamic> json) {
  int? asInt(Object? v) => v is int
      ? v
      : (v is num ? v.toInt() : int.tryParse(v?.toString() ?? ''));
  double? asDouble(Object? v) => v is double
      ? v
      : (v is num ? v.toDouble() : double.tryParse(v?.toString() ?? ''));
  String? asNonEmpty(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }
  bool asBool(Object? v) =>
      v is bool ? v : (v is num ? v != 0 : v?.toString().toLowerCase() == 'true');
  return FiraMediaItem(
    id: asInt(json['id']) ?? 0,
    uid: json['uid']?.toString() ?? '',
    kind: json['kind']?.toString() ?? 'movie',
    parentId: asInt(json['parent_id']),
    seasonNo: asInt(json['season_no']),
    episodeNo: asInt(json['episode_no']),
    title: json['title']?.toString() ?? '',
    originalTitle: asNonEmpty(json['original_title']),
    year: asInt(json['year']),
    overview: asNonEmpty(json['overview']),
    rating: asDouble(json['rating']),
    durationMs: asInt(json['duration_ms']) ?? 0,
    posterPath: asNonEmpty(json['poster_path']),
    backdropPath: asNonEmpty(json['backdrop_path']),
    resolutionBadge: asNonEmpty(json['resolution_badge']),
    hdrBadge: asNonEmpty(json['hdr_badge']),
    videoCodec: asNonEmpty(json['video_codec']),
    positionMs: asInt(json['position_ms']) ?? 0,
    isWatched: asBool(json['is_watched']),
    isFavorite: asBool(json['is_favorite']),
    childCount: asInt(json['child_count']) ?? 0,
  );
}

/// Applies [FiraLibraryFilter] client-side when running in fallback/stub mode.
List<FiraMediaItem> applyClientLibraryFilter(
  List<FiraMediaItem> source,
  FiraLibraryFilter filter,
) {
  final wantedCodecs = filter.videoCodecs
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toSet();
  final wantedResolutions = filter.resolutions
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toSet();
  final wantedDynamicRanges = filter.dynamicRanges
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toSet();

  final filtered = source.where((item) {
    if (filter.kind != 'all') {
      if (filter.kind == 'anime') {
        if (item.kind != 'anime') return false;
      } else if (item.kind != filter.kind) {
        return false;
      }
    }
    if (filter.minResolutionHeight != null && filter.minResolutionHeight! > 0) {
      final minH = filter.minResolutionHeight!;
      final rawBadge = item.resolutionBadge?.trim().toLowerCase() ?? '';
      final is8k = rawBadge.contains('8k') || rawBadge.contains('4320');
      final resNorm = _normalizeClientResolution(item.resolutionBadge);
      final ok = switch (minH) {
        >= 4320 => is8k,
        >= 2160 => resNorm == '4k',
        >= 1080 => resNorm == '4k' || resNorm == '1080p',
        >= 720 => resNorm == '4k' || resNorm == '1080p' || resNorm == '720p',
        _ => true,
      };
      if (!ok) return false;
    }
    if (filter.hdrOnly &&
        (item.hdrBadge == null || item.hdrBadge!.trim().isEmpty)) {
      return false;
    }
    if (wantedCodecs.isNotEmpty) {
      final norm = _normalizeClientVideoCodec(item.videoCodec);
      if (norm == null || !wantedCodecs.contains(norm)) return false;
    }
    if (wantedResolutions.isNotEmpty) {
      final norm = _normalizeClientResolution(item.resolutionBadge);
      if (norm == null || !wantedResolutions.contains(norm)) return false;
    }
    if (wantedDynamicRanges.isNotEmpty) {
      final norm = _normalizeClientDynamicRange(item.hdrBadge);
      if (!wantedDynamicRanges.contains(norm)) return false;
    }
    if (filter.minRating != null) {
      final r = item.rating;
      if (r == null || r < filter.minRating!) return false;
    }
    if (filter.yearMin != null &&
        (item.year == null || item.year! < filter.yearMin!)) {
      return false;
    }
    if (filter.yearMax != null &&
        (item.year == null || item.year! > filter.yearMax!)) {
      return false;
    }
    switch (filter.watchedState) {
      case 'unwatched':
        if (item.isWatched) return false;
      case 'watched':
        if (!item.isWatched) return false;
      case 'in_progress':
        if (item.isWatched || item.positionMs <= 0) return false;
    }
    if (filter.favoritesOnly && !item.isFavorite) return false;
    return true;
  }).toList();

  switch (filter.sortBy) {
    case 'rating_desc':
      filtered.sort((a, b) {
        final cmp = (b.rating ?? 0).compareTo(a.rating ?? 0);
        if (cmp != 0) return cmp;
        final tCmp = a.title.compareTo(b.title);
        return tCmp != 0 ? tCmp : b.id.compareTo(a.id);
      });
    case 'rating_asc':
      filtered.sort((a, b) {
        final aNull = a.rating == null ? 1 : 0;
        final bNull = b.rating == null ? 1 : 0;
        if (aNull != bNull) return aNull.compareTo(bNull);
        final cmp = (a.rating ?? 0).compareTo(b.rating ?? 0);
        if (cmp != 0) return cmp;
        final tCmp = a.title.compareTo(b.title);
        return tCmp != 0 ? tCmp : a.id.compareTo(b.id);
      });
    case 'year_desc':
      filtered.sort((a, b) {
        final cmp = (b.year ?? 0).compareTo(a.year ?? 0);
        if (cmp != 0) return cmp;
        final tCmp = a.title.compareTo(b.title);
        return tCmp != 0 ? tCmp : b.id.compareTo(a.id);
      });
    case 'year_asc':
      filtered.sort((a, b) {
        final cmp = (a.year ?? 9999).compareTo(b.year ?? 9999);
        if (cmp != 0) return cmp;
        final tCmp = a.title.compareTo(b.title);
        return tCmp != 0 ? tCmp : a.id.compareTo(b.id);
      });
    case 'title_asc':
      filtered.sort((a, b) {
        final cmp = a.title.compareTo(b.title);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    case 'title_desc':
      filtered.sort((a, b) {
        final cmp = b.title.compareTo(a.title);
        return cmp != 0 ? cmp : b.id.compareTo(a.id);
      });
    case 'added_asc':
      filtered.sort((a, b) => a.id.compareTo(b.id));
    case 'added_desc':
    default:
      break;
  }
  return filtered;
}

/// Extension on [FiraCoreService] exposing already-generated v0.2.3 Rust APIs.
extension FiraLibraryBridgeExt on FiraCoreService {
  bool get _rustReady => nativeAvailable && RustLib.instance.initialized;

  FiraLibraryBridgeHooks? get _hooks =>
      this is FiraLibraryBridgeHooks ? this as FiraLibraryBridgeHooks : null;

  Future<void> _ensureRustBridge() async {
    await ensureInitialized();
    if (!_rustReady) {
      throw FiraCoreUnavailableException(
        initError ?? 'native bridge not loaded',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // LIB-06: Genres & Multi-dimensional Filtered Library
  // ---------------------------------------------------------------------------

  Future<List<FiraGenreCount>> listGenres() async {
    final hooked = _hooks?.onListGenres();
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_rustReady) return const [];
    final dtos = await rust_api.listGenres();
    return dtos.map(FiraGenreCount.fromDto).toList(growable: false);
  }

  Future<List<FiraMediaItem>> listItemsFiltered(
    FiraLibraryFilter filter, {
    int? profileId,
  }) async {
    final hooked = _hooks?.onListItemsFiltered(filter);
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_rustReady) {
      final raw = await listMedia(
        kind: filter.kind == 'all' ? null : filter.kind,
        limit: filter.limit,
        offset: filter.offset,
      );
      return applyClientLibraryFilter(raw, filter);
    }
    if (filter.hasExtendedSqlFilters || profileId != null) {
      final payload = Map<String, dynamic>.from(filter.toRpcJson());
      if (profileId != null) {
        payload['profile_id'] = profileId;
      }
      final raw = await getSetting(
        '$kFiraQueryLibraryItemsFilteredPrefix${jsonEncode(payload)}',
      );
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return [
            for (final entry in decoded)
              if (entry is Map)
                _mediaItemFromRpcJson(Map<String, dynamic>.from(entry)),
          ];
        }
      }
    }
    final dtos = await rust_api.listItemsFiltered(filter: filter.toDto());
    return dtos.map(FiraMediaItem.fromDto).toList(growable: false);
  }

  // ---------------------------------------------------------------------------
  // ENR-03: NFO Sidecar Write-Back
  // ---------------------------------------------------------------------------

  Future<FiraNfoWriteReport> writeNfoForItem(
    int itemId, {
    bool overwrite = false,
  }) async {
    final hooked = _hooks?.onWriteNfoForItem(itemId, overwrite: overwrite);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.writeNfoForItem(
      itemId: itemId,
      overwrite: overwrite,
    );
    return FiraNfoWriteReport.fromDto(dto);
  }

  // ---------------------------------------------------------------------------
  // OFF-01 / OFF-02: Next-N Unwatched Preload & Auto-Clean Watched
  // ---------------------------------------------------------------------------

  Future<List<int>> planNextUnwatchedEpisodes(
    int seriesOrEpisodeId, {
    int count = 3,
  }) async {
    final hooked = _hooks?.onPlanNextUnwatchedEpisodes(
      seriesOrEpisodeId,
      count: count,
    );
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_rustReady) return const [];
    final ids = await rust_api.planNextUnwatchedEpisodes(
      seriesOrEpisodeId: seriesOrEpisodeId,
      count: count,
    );
    return ids.map((e) => e.toInt()).toList(growable: false);
  }

  Future<List<int>> autoCleanWatchedDownloads() async {
    final hooked = _hooks?.onAutoCleanWatchedDownloads();
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_rustReady) return const [];
    final ids = await rust_api.autoCleanWatchedDownloads();
    return ids.map((e) => e.toInt()).toList(growable: false);
  }

  // ---------------------------------------------------------------------------
  // SRC-07: UPnP DLNA MediaServer Inspect & Browse
  // ---------------------------------------------------------------------------

  Future<FiraDlnaMediaServer> inspectDlnaMediaServer(
    String descriptionUrl,
  ) async {
    final hooked = _hooks?.onInspectDlnaMediaServer(descriptionUrl);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.inspectDlnaMediaServer(
      descriptionUrl: descriptionUrl,
    );
    return FiraDlnaMediaServer.fromDto(dto);
  }

  Future<FiraDlnaBrowsePage> browseDlnaMediaServer({
    required String controlUrl,
    String objectId = '0',
    int start = 0,
    int count = 50,
  }) async {
    final hooked = _hooks?.onBrowseDlnaMediaServer(
      controlUrl: controlUrl,
      objectId: objectId,
      start: start,
      count: count,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.browseDlnaMediaServer(
      controlUrl: controlUrl,
      objectId: objectId,
      start: start,
      count: count,
    );
    return FiraDlnaBrowsePage.fromDto(dto);
  }

  // ---------------------------------------------------------------------------
  // ENR-05 / ENR-06 / ENR-07: Keychain Credentials
  // ---------------------------------------------------------------------------

  Future<void> setOpensubtitlesApiKey(String? apiKey) async {
    final normalized = _normalizeOptionalSecret(apiKey);
    final hooked = _hooks?.onSetOpensubtitlesApiKey(normalized);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setOpensubtitlesApiKey(apiKey: normalized);
  }

  Future<void> setDandanplayCredentials({
    String? appId,
    String? appSecret,
  }) async {
    final normId = _normalizeOptionalSecret(appId);
    final normSecret = _normalizeOptionalSecret(appSecret);
    final hooked = _hooks?.onSetDandanplayCredentials(
      appId: normId,
      appSecret: normSecret,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setDandanplayCredentials(
      appId: normId,
      appSecret: normSecret,
    );
  }

  Future<void> setAiTranslatorApiKey(String? apiKey) async {
    final normalized = _normalizeOptionalSecret(apiKey);
    final hooked = _hooks?.onSetAiTranslatorApiKey(normalized);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setAiTranslatorApiKey(apiKey: normalized);
  }

  // ---------------------------------------------------------------------------
  // SYN-05: Trakt Device OAuth & Simkl Credentials
  // ---------------------------------------------------------------------------

  Future<FiraTraktDeviceCode> traktRequestDeviceCode() async {
    final hooked = _hooks?.onTraktRequestDeviceCode();
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.traktRequestDeviceCode();
    return FiraTraktDeviceCode.fromDto(dto);
  }

  Future<FiraTraktDevicePoll> traktPollDeviceToken(String deviceCode) async {
    final hooked = _hooks?.onTraktPollDeviceToken(deviceCode);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.traktPollDeviceToken(deviceCode: deviceCode);
    return FiraTraktDevicePoll.fromDto(dto);
  }

  Future<void> setSimklCredentials({
    String? clientId,
    String? accessToken,
  }) async {
    final normId = _normalizeOptionalSecret(clientId);
    final normToken = _normalizeOptionalSecret(accessToken);
    final hooked = _hooks?.onSetSimklCredentials(
      clientId: normId,
      accessToken: normToken,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setSimklCredentials(
      clientId: normId,
      accessToken: normToken,
    );
  }

  // ---------------------------------------------------------------------------
  // Plugins 4.8: Channel Filter & Built-in Public Domain Example
  // ---------------------------------------------------------------------------

  Future<List<FiraPluginInfo>> listPluginsForChannel(String channel) async {
    final hooked = _hooks?.onListPluginsForChannel(channel);
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_rustReady) {
      if (channel == 'app_store') return const [];
      return pluginList();
    }
    final dtos = await rust_api.listPluginsForChannel(channel: channel);
    return dtos.map(FiraPluginInfo.fromDto).toList(growable: false);
  }

  Future<String> builtinPublicDomainRuleJson() async {
    final hooked = _hooks?.onBuiltinPublicDomainRuleJson();
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    return rust_api.builtinPublicDomainRuleJson();
  }

  // ---------------------------------------------------------------------------
  // v0.2.6: Explicit Watched Toggle, Offline Pause/Resume, Speed Test,
  // Trakt 2-Way Sync, Manual Metadata Override & Source Scan Mode
  // ---------------------------------------------------------------------------

  /// Explicitly marks a movie, episode, or series watched or unwatched.
  Future<void> setItemWatched(int itemId, {required bool watched}) async {
    final hooked = _hooks?.onSetItemWatched(itemId, watched: watched);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setItemWatched(itemId: itemId, watched: watched);
  }

  /// Explicitly marks all episodes of a season watched or unwatched, returning updated count.
  Future<int> setSeasonWatched(
    int seriesId, {
    required int seasonNumber,
    required bool watched,
  }) async {
    final hooked = _hooks?.onSetSeasonWatched(
      seriesId,
      seasonNumber: seasonNumber,
      watched: watched,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    return rust_api.setSeasonWatched(
      seriesId: seriesId,
      seasonNumber: seasonNumber,
      watched: watched,
    );
  }

  /// Pauses an active offline download while preserving its `.part` file.
  Future<FiraOfflineDownload> offlinePause(int itemId) async {
    final hooked = _hooks?.onOfflinePause(itemId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.offlinePause(itemId: itemId);
    return FiraOfflineDownload.fromDto(dto);
  }

  /// Resumes a paused/failed offline download from its `.part` file (enforces Wi-Fi-only).
  Future<FiraOfflineDownload> offlineResume(int itemId) async {
    final hooked = _hooks?.onOfflineResume(itemId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.offlineResume(itemId: itemId);
    return FiraOfflineDownload.fromDto(dto);
  }

  /// Runs a sequential read throughput benchmark on a configured source.
  Future<FiraSourceSpeedTest> benchmarkSourceSpeed(
    int sourceId, {
    int? sampleBytes,
  }) async {
    final hooked = _hooks?.onBenchmarkSourceSpeed(
      sourceId,
      sampleBytes: sampleBytes,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.benchmarkSourceSpeed(
      sourceId: sourceId,
      sampleBytes: sampleBytes == null ? null : BigInt.from(sampleBytes),
    );
    return FiraSourceSpeedTest.fromDto(dto);
  }

  /// Pulls Trakt watched history (auto-refreshing expired/401 tokens) and reconciles into SQLite.
  Future<FiraTraktSyncReport> traktSyncWatchedHistory({int? limit}) async {
    final hooked = _hooks?.onTraktSyncWatchedHistory(limit: limit);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.traktSyncWatchedHistory(limit: limit);
    return FiraTraktSyncReport.fromDto(dto);
  }

  /// Clears a single item's Continue Watching resume point without marking it watched.
  Future<void> clearWatchProgress(int itemId) async {
    final hooked = _hooks?.onClearWatchProgress(itemId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.clearWatchProgress(itemId: itemId);
  }

  /// Pulls paused playback progress items from Trakt `/sync/playback`.
  Future<List<FiraTraktPlaybackItem>> traktPullPlaybackProgress({
    int? limit,
  }) async {
    final hooked = _hooks?.onTraktPullPlaybackProgress(limit: limit);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dtos = await rust_api.traktPullPlaybackProgress(limit: limit);
    return dtos.map(FiraTraktPlaybackItem.fromDto).toList(growable: false);
  }

  /// Deletes a paused playback record on Trakt (`DELETE /sync/playback/{id}`).
  Future<void> traktDeletePlaybackProgress(int playbackId) async {
    final hooked = _hooks?.onTraktDeletePlaybackProgress(playbackId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.traktDeletePlaybackProgress(
      playbackId: BigInt.from(playbackId),
    );
  }

  /// Pulls Trakt `/sync/playback` and reconciles resume timestamps into SQLite (LWW).
  Future<FiraTraktPlaybackSyncReport> traktSyncPlaybackProgress({
    int? limit,
  }) async {
    final hooked = _hooks?.onTraktSyncPlaybackProgress(limit: limit);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.traktSyncPlaybackProgress(limit: limit);
    return FiraTraktPlaybackSyncReport.fromDto(dto);
  }

  // ---------------------------------------------------------------------------
  // Family Profiles & Parental Controls (NOD-05)
  // ---------------------------------------------------------------------------

  /// Lists all family profiles (default `"owner"` profile first).
  Future<List<FiraUserProfile>> listProfiles() async {
    final hooked = _hooks?.onListProfiles();
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!nativeAvailable || !RustLib.instance.initialized) {
      return const [FiraUserProfile.defaultOwner];
    }
    final dtos = await rust_api.listProfiles();
    return dtos.map(FiraUserProfile.fromDto).toList(growable: false);
  }

  /// Gets the currently active family profile (defaults to `"owner"`).
  Future<FiraUserProfile> getActiveProfile() async {
    final hooked = _hooks?.onGetActiveProfile();
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!nativeAvailable || !RustLib.instance.initialized) {
      return FiraUserProfile.defaultOwner;
    }
    final dto = await rust_api.getActiveProfile();
    return FiraUserProfile.fromDto(dto);
  }

  /// Switches the active family profile and persists the selection.
  Future<FiraUserProfile> setActiveProfile(int profileId) async {
    final hooked = _hooks?.onSetActiveProfile(profileId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.setActiveProfile(profileId: profileId);
    return FiraUserProfile.fromDto(dto);
  }

  /// Creates a new family profile with optional Kids Mode, max rating, and PIN.
  Future<FiraUserProfile> createProfile({
    required String name,
    String? avatarColor,
    bool isKids = false,
    String? maxRating,
    String? pin,
  }) async {
    final hooked = _hooks?.onCreateProfile(
      name: name,
      avatarColor: avatarColor,
      isKids: isKids,
      maxRating: maxRating,
      pin: pin,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.createProfile(
      name: name,
      avatarColor: avatarColor,
      isKids: isKids,
      maxRating: maxRating,
      pin: pin,
    );
    return FiraUserProfile.fromDto(dto);
  }

  /// Updates an existing family profile's properties or PIN.
  Future<FiraUserProfile> updateProfile({
    required int profileId,
    String? name,
    String? avatarColor,
    bool? isKids,
    String? maxRating,
    bool clearMaxRating = false,
    String? pin,
    bool clearPin = false,
  }) async {
    final hooked = _hooks?.onUpdateProfile(
      profileId: profileId,
      name: name,
      avatarColor: avatarColor,
      isKids: isKids,
      maxRating: maxRating,
      clearMaxRating: clearMaxRating,
      pin: pin,
      clearPin: clearPin,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.updateProfile(
      profileId: profileId,
      name: name,
      avatarColor: avatarColor,
      isKids: isKids,
      maxRating: maxRating,
      clearMaxRating: clearMaxRating,
      pin: pin,
      clearPin: clearPin,
    );
    return FiraUserProfile.fromDto(dto);
  }

  /// Deletes a family profile (default `"owner"` profile cannot be deleted).
  Future<bool> deleteProfile(int profileId) async {
    final hooked = _hooks?.onDeleteProfile(profileId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    return rust_api.deleteProfile(profileId: profileId);
  }

  /// Verifies a profile's PIN (returns `true` if no PIN is configured).
  Future<bool> verifyProfilePin(int profileId, String pin) async {
    final hooked = _hooks?.onVerifyProfilePin(profileId, pin);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    return rust_api.verifyProfilePin(profileId: profileId, pin: pin);
  }

  /// Fetches the set of media source IDs hidden from [profileId].
  Future<Set<int>> getProfileBlockedSources(int profileId) async {
    if (profileId <= 0) return const <int>{};
    try {
      final raw = await getSetting(
        '$kFiraQueryProfileBlockedSourcesPrefix$profileId',
      );
      return parseBlockedSourceIdsJson(raw);
    } catch (_) {
      return const <int>{};
    }
  }

  /// Replaces the set of media source IDs hidden from [profileId].
  Future<void> setProfileBlockedSources({
    required int profileId,
    required Iterable<int> blockedSourceIds,
  }) async {
    if (profileId <= 0) return;
    final payload = encodeProfileBlockedSourcesPayload(
      profileId: profileId,
      blockedSourceIds: blockedSourceIds,
    );
    await setSetting(
      '$kFiraCmdProfileSetBlockedSourcesPrefix$payload',
      payload,
    );
  }

  /// Lists library items scoped to [profileId] with parental/Kids filtering.
  Future<List<FiraMediaItem>> listMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async {
    final hooked = _hooks?.onListMediaForProfile(
      profileId: profileId,
      kind: kind,
      query: query,
      limit: limit,
      offset: offset,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dtos = await rust_api.listMediaForProfile(
      profileId: profileId,
      kind: kind,
      query: query,
      limit: limit,
      offset: offset,
    );
    return dtos.map(FiraMediaItem.fromDto).toList(growable: false);
  }

  /// Lists Continue Watching items scoped to [profileId] with parental/Kids filtering.
  Future<List<FiraMediaItem>> listContinueWatchingForProfile({
    required int profileId,
    int limit = 30,
  }) async {
    final hooked = _hooks?.onListContinueWatchingForProfile(
      profileId: profileId,
      limit: limit,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dtos = await rust_api.listContinueWatchingForProfile(
      profileId: profileId,
      limit: limit,
    );
    return dtos.map(FiraMediaItem.fromDto).toList(growable: false);
  }

  /// Lists isolated watch progress records for [profileId].
  Future<List<FiraProfileWatchProgress>> listProfileProgress({
    required int profileId,
    int limit = 100,
  }) async {
    final hooked = _hooks?.onListProfileProgress(
      profileId: profileId,
      limit: limit,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dtos = await rust_api.listProfileProgress(
      profileId: profileId,
      limit: limit,
    );
    return dtos.map(FiraProfileWatchProgress.fromDto).toList(growable: false);
  }

  /// Saves an isolated watch progress record for [profileId].
  Future<FiraProfileWatchProgress> saveProfileProgress({
    required int profileId,
    required String mediaUid,
    required int positionMs,
    required int durationMs,
    bool? isWatched,
  }) async {
    final hooked = _hooks?.onSaveProfileProgress(
      profileId: profileId,
      mediaUid: mediaUid,
      positionMs: positionMs,
      durationMs: durationMs,
      isWatched: isWatched,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.saveProfileProgress(
      profileId: profileId,
      mediaUid: mediaUid,
      positionMs: BigInt.from(positionMs),
      durationMs: BigInt.from(durationMs),
      isWatched: isWatched,
    );
    return FiraProfileWatchProgress.fromDto(dto);
  }

  /// Applies manual metadata edits and external ID overrides to a library item.
  Future<void> applyManualMetadataOverride(
    int itemId,
    FiraManualMetadataOverride overrideData,
  ) async {
    final hooked = _hooks?.onApplyManualMetadataOverride(itemId, overrideData);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.applyManualMetadataOverride(
      itemId: itemId,
      overrideData: overrideData.toDto(),
    );
  }

  /// Updates the scan mode (`"all"` | `"selected"` | `"on_demand"` | `"direct"`) for a source.
  Future<void> setSourceScanMode(int sourceId, String scanMode) async {
    final hooked = _hooks?.onSetSourceScanMode(sourceId, scanMode);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setSourceScanMode(sourceId: sourceId, scanMode: scanMode);
  }

  /// Reads the scan mode (`"all"` | `"selected"` | `"on_demand"` | `"direct"`) for a source.
  Future<String> getSourceScanMode(int sourceId) async {
    final hooked = _hooks?.onGetSourceScanMode(sourceId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    return rust_api.getSourceScanMode(sourceId: sourceId);
  }

  // ---------------------------------------------------------------------------
  // v0.3.0: Zero-Index Direct Mode (Jellyfin / Emby / Plex)
  // ---------------------------------------------------------------------------

  /// Lists live libraries/sections on a Jellyfin, Emby, or Plex media server.
  Future<List<FiraDirectLibraryView>> directListLibraries(int sourceId) async {
    final hooked = _hooks?.onDirectListLibraries(sourceId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dtos = await rust_api.directListLibraries(sourceId: sourceId);
    return dtos.map(FiraDirectLibraryView.fromDto).toList(growable: false);
  }

  /// Fetches live Continue Watching, Next Up, and Recently Added hubs.
  Future<FiraDirectHomeSections> directGetHomeSections(
    int sourceId, {
    int? limit,
  }) async {
    final hooked = _hooks?.onDirectGetHomeSections(sourceId, limit: limit);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.directGetHomeSections(
      sourceId: sourceId,
      limit: limit,
    );
    return FiraDirectHomeSections.fromDto(dto);
  }

  /// Live paginated browsing and server-side search on a media server source.
  Future<FiraDirectBrowsePage> directBrowseItems(
    int sourceId, {
    String? libraryId,
    String? parentId,
    String? searchTerm,
    String? sortBy,
    String? filter,
    int? limit,
    int? offset,
  }) async {
    final hooked = _hooks?.onDirectBrowseItems(
      sourceId,
      libraryId: libraryId,
      parentId: parentId,
      searchTerm: searchTerm,
      sortBy: sortBy,
      filter: filter,
      limit: limit,
      offset: offset,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.directBrowseItems(
      sourceId: sourceId,
      libraryId: libraryId,
      parentId: parentId,
      searchTerm: searchTerm,
      sortBy: sortBy,
      filter: filter,
      limit: limit,
      offset: offset,
    );
    return FiraDirectBrowsePage.fromDto(dto);
  }

  /// Fetches full live detail (metadata, streams, cast/crew, seasons, chapters, segments).
  Future<FiraDirectItemDetail> directGetItemDetail(
    int sourceId,
    String remoteId,
  ) async {
    final hooked = _hooks?.onDirectGetItemDetail(sourceId, remoteId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.directGetItemDetail(
      sourceId: sourceId,
      remoteId: remoteId,
    );
    return FiraDirectItemDetail.fromDto(dto);
  }

  /// Resolves a zero-index direct playback session via local loopback Range/HLS proxy.
  Future<FiraDirectPlaybackSession> directResolvePlayback(
    int sourceId,
    String remoteId,
  ) async {
    final hooked = _hooks?.onDirectResolvePlayback(sourceId, remoteId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.directResolvePlayback(
      sourceId: sourceId,
      remoteId: remoteId,
    );
    return FiraDirectPlaybackSession.fromDto(dto);
  }

  /// Reports live playback progress (playing/paused/stopped) back to the media server.
  Future<void> directReportProgress(
    int sourceId,
    String remoteId, {
    required int positionMs,
    required int durationMs,
    required bool isPaused,
    required bool isStopped,
  }) async {
    final hooked = _hooks?.onDirectReportProgress(
      sourceId,
      remoteId,
      positionMs: positionMs,
      durationMs: durationMs,
      isPaused: isPaused,
      isStopped: isStopped,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.directReportProgress(
      sourceId: sourceId,
      remoteId: remoteId,
      positionMs: positionMs,
      durationMs: durationMs,
      isPaused: isPaused,
      isStopped: isStopped,
    );
  }

  /// Live-toggles watched/unwatched state on the media server.
  Future<void> directSetWatched(
    int sourceId,
    String remoteId, {
    required bool watched,
  }) async {
    final hooked = _hooks?.onDirectSetWatched(
      sourceId,
      remoteId,
      watched: watched,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.directSetWatched(
      sourceId: sourceId,
      remoteId: remoteId,
      watched: watched,
    );
  }

  /// Live-toggles favorite state on the media server.
  Future<void> directSetFavorite(
    int sourceId,
    String remoteId, {
    required bool favorite,
  }) async {
    final hooked = _hooks?.onDirectSetFavorite(
      sourceId,
      remoteId,
      favorite: favorite,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.directSetFavorite(
      sourceId: sourceId,
      remoteId: remoteId,
      favorite: favorite,
    );
  }

  // ---------------------------------------------------------------------------
  // TMM / fnOS Smart Recognition, Live Candidate Search & NFO Bundle Export
  // ---------------------------------------------------------------------------

  /// Live read-only multi-provider candidate search (never mutates SQLite).
  Future<List<FiraSearchEnrichCandidate>> searchEnrichCandidates(
    String query, {
    int? year,
    String kind = 'movie',
    String? provider,
    int limit = 15,
  }) async {
    final hooked = _hooks?.onSearchEnrichCandidates(
      query,
      year: year,
      kind: kind,
      provider: provider,
      limit: limit,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final list = await rust_api.searchEnrichCandidates(
      query: query,
      year: year,
      kind: kind,
      provider: provider,
      limit: limit,
    );
    return list.map(FiraSearchEnrichCandidate.fromDto).toList(growable: false);
  }

  /// Manually binds a chosen scraped candidate (supports Movie<->Series reclassify & TMM `.nfo`).
  Future<FiraApplyEnrichResult> applyEnrichCandidate(
    int itemId, {
    required String provider,
    required String externalId,
    String? targetKind,
    bool applyToSeries = true,
    bool writeNfo = false,
  }) async {
    final hooked = _hooks?.onApplyEnrichCandidate(
      itemId,
      provider: provider,
      externalId: externalId,
      targetKind: targetKind,
      applyToSeries: applyToSeries,
      writeNfo: writeNfo,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.applyEnrichCandidate(
      itemId: itemId,
      provider: provider,
      externalId: externalId,
      targetKind: targetKind,
      applyToSeries: applyToSeries,
      writeNfo: writeNfo,
    );
    return FiraApplyEnrichResult.fromDto(dto);
  }

  /// Lists unmatched / pending-review / missing-poster items with live `smart_parser` preview.
  Future<List<FiraMatchWorkbenchItem>> listUnmatchedOrLowConfidenceItems({
    int? sourceId,
    String filter = 'all',
    int limit = 100,
    int offset = 0,
  }) async {
    final hooked = _hooks?.onListUnmatchedOrLowConfidenceItems(
      sourceId: sourceId,
      filter: filter,
      limit: limit,
      offset: offset,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final list = await rust_api.listUnmatchedOrLowConfidenceItems(
      sourceId: sourceId,
      filter: filter,
      limit: limit,
      offset: offset,
    );
    return list.map(FiraMatchWorkbenchItem.fromDto).toList(growable: false);
  }

  /// Re-parses unmatched NAS/cloud paths via `smart_parser` and batch auto-scrapes metadata.
  Future<FiraBatchScrapeResult> batchAutoScrapeUnmatched({
    int? sourceId,
    bool writeNfo = false,
    int limit = 200,
  }) async {
    final hooked = _hooks?.onBatchAutoScrapeUnmatched(
      sourceId: sourceId,
      writeNfo: writeNfo,
      limit: limit,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.batchAutoScrapeUnmatched(
      sourceId: sourceId,
      writeNfo: writeNfo,
      limit: limit,
    );
    return FiraBatchScrapeResult.fromDto(dto);
  }

  /// Exports a TMM/Kodi/fnOS `.nfo` bundle (main NFO + optional episode NFOs + sidecar artwork).
  Future<FiraNfoBundleReport> writeNfoBundleForItem(
    int itemId, {
    bool overwrite = true,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) async {
    final hooked = _hooks?.onWriteNfoBundleForItem(
      itemId,
      overwrite: overwrite,
      includeEpisodes: includeEpisodes,
      includeArtwork: includeArtwork,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.writeNfoBundleForItem(
      itemId: itemId,
      overwrite: overwrite,
      includeEpisodes: includeEpisodes,
      includeArtwork: includeArtwork,
    );
    return FiraNfoBundleReport.fromDto(dto);
  }

  /// Batch exports TMM `.nfo` bundles for explicit `itemIds` or all items in `sourceId`.
  Future<FiraBatchNfoExportReport> batchWriteNfo({
    List<int> itemIds = const [],
    int? sourceId,
    bool overwrite = false,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) async {
    final hooked = _hooks?.onBatchWriteNfo(
      itemIds: itemIds,
      sourceId: sourceId,
      overwrite: overwrite,
      includeEpisodes: includeEpisodes,
      includeArtwork: includeArtwork,
    );
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    final dto = await rust_api.batchWriteNfo(
      itemIds: Int64List.fromList(itemIds),
      sourceId: sourceId,
      overwrite: overwrite,
      includeEpisodes: includeEpisodes,
      includeArtwork: includeArtwork,
    );
    return FiraBatchNfoExportReport.fromDto(dto);
  }
}

// -----------------------------------------------------------------------------
// Riverpod Providers for Library / Offline / Plugins
// -----------------------------------------------------------------------------

final libraryGenresProvider = FutureProvider<List<FiraGenreCount>>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).listGenres();
});

final filteredLibraryMediaProvider =
    FutureProvider.family<List<FiraMediaItem>, FiraLibraryFilter>((
      ref,
      filter,
    ) async {
      ref.watch(libraryRefreshTickProvider);
      final core = ref.read(firaCoreProvider);
      final restricted = await resolveRestrictedActiveProfile(ref);
      // Native Rust executes full SQL facets (genre, anime, 8K/1080p/720p,
      // sorting, pagination) with profile_id rating & progress scoping before
      // LIMIT/OFFSET.
      if (core.nativeAvailable && RustLib.instance.initialized) {
        return core.listItemsFiltered(filter, profileId: restricted?.id);
      }
      if (restricted != null) {
        final scoped = await core.listMediaForProfile(
          profileId: restricted.id,
          kind: filter.kind == 'all' ? null : filter.kind,
          limit: filter.limit,
          offset: filter.offset,
        );
        return applyClientLibraryFilter(scoped, filter);
      }
      if (core is FiraLibraryBridgeHooks) {
        final hooked = (core as FiraLibraryBridgeHooks).onListItemsFiltered(
          filter,
        );
        if (hooked != null) return hooked;
      }
      // Graceful fallback for pure-Dart tests overriding `libraryMediaProvider`.
      final raw = await ref.watch(
        libraryMediaProvider(filter.kind == 'all' ? null : filter.kind).future,
      );
      return applyClientLibraryFilter(raw, filter);
    });

final channelPluginsProvider =
    FutureProvider.family<List<FiraPluginInfo>, String>((ref, channel) async {
      ref.watch(libraryRefreshTickProvider);
      return ref.read(firaCoreProvider).listPluginsForChannel(channel);
    });

/// All configured family profiles (default `"owner"` first).
final familyProfilesProvider = FutureProvider<List<FiraUserProfile>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listProfiles();
});

/// Wi-Fi-only offline download preference persisted via SQLite setting table (OFF-01).
final offlineWifiOnlyProvider =
    NotifierProvider<OfflineWifiOnlyNotifier, bool>(
      OfflineWifiOnlyNotifier.new,
    );

class OfflineWifiOnlyNotifier extends Notifier<bool> {
  static const String settingKey = 'offline.wifi_only';
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return true;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      if (saved == 'false' || saved == '0') {
        state = false;
      } else if (saved == 'true' || saved == '1') {
        state = true;
      }
    } catch (_) {}
  }

  Future<void> set(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(settingKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }
}
