// Library / Downloads / Sources / Settings / Plugins Rust FRB bridge extension.
//
// Wraps already-generated `rust_api` functions as clean methods on
// `FiraCoreService` without modifying `fira_core_service.dart`, plus Riverpod
// providers and pure-Dart test hooks (`FiraLibraryBridgeHooks`).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart' as rust_api;
import '../rust/frb_generated.dart';
import 'fira_core_service.dart';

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

  /// `"all"` | `"unwatched"` | `"in_progress"` | `"watched"`.
  final String watchedState;
  final bool favoritesOnly;

  /// `"added_desc"` | `"title_asc"` | `"title_desc"` | `"year_desc"` | `"year_asc"` | `"rating_desc"`.
  final String sortBy;
  final int limit;
  final int offset;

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
  Future<void>? onApplyManualMetadataOverride(
    int itemId,
    FiraManualMetadataOverride overrideData,
  ) => null;
  Future<void>? onSetSourceScanMode(int sourceId, String scanMode) => null;
  Future<String>? onGetSourceScanMode(int sourceId) => null;
}

String? _normalizeOptionalSecret(String? raw) {
  final trimmed = raw?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Applies [FiraLibraryFilter] client-side when running in fallback/stub mode.
List<FiraMediaItem> applyClientLibraryFilter(
  List<FiraMediaItem> source,
  FiraLibraryFilter filter,
) {
  final filtered = source.where((item) {
    if (filter.kind != 'all') {
      if (filter.kind == 'anime') {
        if (item.kind != 'anime') return false;
      } else if (item.kind != filter.kind) {
        return false;
      }
    }
    if (filter.minResolutionHeight != null &&
        filter.minResolutionHeight! >= 2160 &&
        item.resolutionBadge != '4K') {
      return false;
    }
    if (filter.hdrOnly &&
        (item.hdrBadge == null || item.hdrBadge!.trim().isEmpty)) {
      return false;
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
      filtered.sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
    case 'year_desc':
      filtered.sort((a, b) => (b.year ?? 0).compareTo(a.year ?? 0));
    case 'year_asc':
      filtered.sort((a, b) => (a.year ?? 0).compareTo(b.year ?? 0));
    case 'title_asc':
      filtered.sort((a, b) => a.title.compareTo(b.title));
    case 'title_desc':
      filtered.sort((a, b) => b.title.compareTo(a.title));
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
    FiraLibraryFilter filter,
  ) async {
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

  /// Updates the scan mode (`"all"` | `"selected"` | `"on_demand"`) for a source.
  Future<void> setSourceScanMode(int sourceId, String scanMode) async {
    final hooked = _hooks?.onSetSourceScanMode(sourceId, scanMode);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    await rust_api.setSourceScanMode(sourceId: sourceId, scanMode: scanMode);
  }

  /// Reads the scan mode (`"all"` | `"selected"` | `"on_demand"`) for a source.
  Future<String> getSourceScanMode(int sourceId) async {
    final hooked = _hooks?.onGetSourceScanMode(sourceId);
    if (hooked != null) return hooked;
    await _ensureRustBridge();
    return rust_api.getSourceScanMode(sourceId: sourceId);
  }
}

// -----------------------------------------------------------------------------
// Riverpod Providers for Library / Offline / Plugins
// -----------------------------------------------------------------------------

final libraryGenresProvider = FutureProvider<List<FiraGenreCount>>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listGenres();
});

final filteredLibraryMediaProvider =
    FutureProvider.family<List<FiraMediaItem>, FiraLibraryFilter>((
      ref,
      filter,
    ) async {
      ref.watch(libraryRefreshTickProvider);
      final core = ref.read(firaCoreProvider);
      if (core is FiraLibraryBridgeHooks) {
        final hooked = (core as FiraLibraryBridgeHooks).onListItemsFiltered(
          filter,
        );
        if (hooked != null) return hooked;
      }
      if (core.nativeAvailable && RustLib.instance.initialized) {
        return core.listItemsFiltered(filter);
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
