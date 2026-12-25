// Official NSFW Metadata Plugin (Default-OFF, Peach-Mitao + MHTI) FRB bridge extension.
//
// Dedicated file keeping NSFW Dart DTO wrappers, `FiraNsfwBridgeHooks` for pure-Dart
// widget tests, and `FiraNsfwBridgeExt` methods on `FiraCoreService` completely separate
// from `fira_library_bridge_ext.dart`.

import 'package:flutter/foundation.dart';

import '../rust/api.dart' as rust_api;
import '../rust/frb_generated.dart';
import 'fira_core_service.dart';

/// Official NSFW metadata plugin reverse-domain ID.
const String kOfficialNsfwPluginId = 'dev.fira.plugin.official-nsfw-metadata';

/// Official NSFW plugin configuration snapshot (strictly default-OFF).
@immutable
class FiraNsfwPluginConfig {
  const FiraNsfwPluginConfig({
    this.pluginId = kOfficialNsfwPluginId,
    this.enabled = false,
    this.disclaimerAcceptedVersion,
    this.disclaimerAcceptedAt,
    this.tmdbR18Enabled = false,
    this.customEndpointUrl,
    this.hasCustomEndpointToken = false,
    this.autoCropPoster = true,
    this.blurThumbnails = true,
    this.hasVaultPin = false,
  });

  final String pluginId;
  final bool enabled;
  final String? disclaimerAcceptedVersion;
  final int? disclaimerAcceptedAt;
  final bool tmdbR18Enabled;
  final String? customEndpointUrl;
  final bool hasCustomEndpointToken;
  final bool autoCropPoster;
  final bool blurThumbnails;
  final bool hasVaultPin;

  FiraNsfwPluginConfig copyWith({
    String? pluginId,
    bool? enabled,
    String? disclaimerAcceptedVersion,
    bool clearDisclaimerAcceptedVersion = false,
    int? disclaimerAcceptedAt,
    bool clearDisclaimerAcceptedAt = false,
    bool? tmdbR18Enabled,
    String? customEndpointUrl,
    bool clearCustomEndpointUrl = false,
    bool? hasCustomEndpointToken,
    bool? autoCropPoster,
    bool? blurThumbnails,
    bool? hasVaultPin,
  }) => FiraNsfwPluginConfig(
    pluginId: pluginId ?? this.pluginId,
    enabled: enabled ?? this.enabled,
    disclaimerAcceptedVersion: clearDisclaimerAcceptedVersion
        ? null
        : (disclaimerAcceptedVersion ?? this.disclaimerAcceptedVersion),
    disclaimerAcceptedAt: clearDisclaimerAcceptedAt
        ? null
        : (disclaimerAcceptedAt ?? this.disclaimerAcceptedAt),
    tmdbR18Enabled: tmdbR18Enabled ?? this.tmdbR18Enabled,
    customEndpointUrl: clearCustomEndpointUrl
        ? null
        : (customEndpointUrl ?? this.customEndpointUrl),
    hasCustomEndpointToken:
        hasCustomEndpointToken ?? this.hasCustomEndpointToken,
    autoCropPoster: autoCropPoster ?? this.autoCropPoster,
    blurThumbnails: blurThumbnails ?? this.blurThumbnails,
    hasVaultPin: hasVaultPin ?? this.hasVaultPin,
  );

  factory FiraNsfwPluginConfig.fromDto(rust_api.NsfwPluginConfigDto dto) =>
      FiraNsfwPluginConfig(
        pluginId: dto.pluginId,
        enabled: dto.enabled,
        disclaimerAcceptedVersion: dto.disclaimerAcceptedVersion,
        disclaimerAcceptedAt: dto.disclaimerAcceptedAt,
        tmdbR18Enabled: dto.tmdbR18Enabled,
        customEndpointUrl: dto.customEndpointUrl,
        hasCustomEndpointToken: dto.hasCustomEndpointToken,
        autoCropPoster: dto.autoCropPoster,
        blurThumbnails: dto.blurThumbnails,
        hasVaultPin: dto.hasVaultPin,
      );
}

/// Filter query for the isolated private NSFW vault library.
@immutable
class FiraNsfwLibraryFilter {
  const FiraNsfwLibraryFilter({
    this.query,
    this.actor,
    this.studio,
    this.series,
    this.subtitledOnly = false,
    this.uncensoredOnly = false,
    this.kind,
    this.sortBy = 'added_desc',
    this.limit = 120,
    this.offset = 0,
  });

  final String? query;
  final String? actor;
  final String? studio;
  final String? series;
  final bool subtitledOnly;
  final bool uncensoredOnly;

  /// `null` / `"all"` | `"jav"` | `"ova"` | `"vr"` | `"movie"` | `"series"` | `"other"`.
  final String? kind;

  /// `"added_desc"` | `"title_asc"` | `"title_desc"` | `"year_desc"` | `"year_asc"` | `"rating_desc"` | `"release_code_asc"`.
  final String sortBy;
  final int limit;
  final int offset;

  FiraNsfwLibraryFilter copyWith({
    String? query,
    bool clearQuery = false,
    String? actor,
    bool clearActor = false,
    String? studio,
    bool clearStudio = false,
    String? series,
    bool clearSeries = false,
    bool? subtitledOnly,
    bool? uncensoredOnly,
    String? kind,
    bool clearKind = false,
    String? sortBy,
    int? limit,
    int? offset,
  }) => FiraNsfwLibraryFilter(
    query: clearQuery ? null : (query ?? this.query),
    actor: clearActor ? null : (actor ?? this.actor),
    studio: clearStudio ? null : (studio ?? this.studio),
    series: clearSeries ? null : (series ?? this.series),
    subtitledOnly: subtitledOnly ?? this.subtitledOnly,
    uncensoredOnly: uncensoredOnly ?? this.uncensoredOnly,
    kind: clearKind ? null : (kind ?? this.kind),
    sortBy: sortBy ?? this.sortBy,
    limit: limit ?? this.limit,
    offset: offset ?? this.offset,
  );

  rust_api.NsfwLibraryFilterDto toDto() => rust_api.NsfwLibraryFilterDto(
    query: query,
    actor: actor,
    studio: studio,
    series: series,
    subtitledOnly: subtitledOnly,
    uncensoredOnly: uncensoredOnly,
    kind: kind,
    sortBy: sortBy,
    limit: limit,
    offset: offset,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraNsfwLibraryFilter &&
          query == other.query &&
          actor == other.actor &&
          studio == other.studio &&
          series == other.series &&
          subtitledOnly == other.subtitledOnly &&
          uncensoredOnly == other.uncensoredOnly &&
          kind == other.kind &&
          sortBy == other.sortBy &&
          limit == other.limit &&
          offset == other.offset;

  @override
  int get hashCode => Object.hash(
    query,
    actor,
    studio,
    series,
    subtitledOnly,
    uncensoredOnly,
    kind,
    sortBy,
    limit,
    offset,
  );
}

/// Facet count entry (actor / studio / series) inside the private NSFW vault.
@immutable
class FiraNsfwFacetCount {
  const FiraNsfwFacetCount({required this.name, required this.count});

  final String name;
  final int count;

  factory FiraNsfwFacetCount.fromDto(rust_api.NsfwFacetCountDto dto) =>
      FiraNsfwFacetCount(name: dto.name, count: dto.count.toInt());
}

/// Aggregated private NSFW vault facets and counts.
@immutable
class FiraNsfwFacets {
  const FiraNsfwFacets({
    this.totalItems = 0,
    this.actors = const [],
    this.studios = const [],
    this.series = const [],
    this.subtitledCount = 0,
    this.uncensoredCount = 0,
    this.ovaCount = 0,
  });

  final int totalItems;
  final List<FiraNsfwFacetCount> actors;
  final List<FiraNsfwFacetCount> studios;
  final List<FiraNsfwFacetCount> series;
  final int subtitledCount;
  final int uncensoredCount;
  final int ovaCount;

  factory FiraNsfwFacets.fromDto(rust_api.NsfwFacetsDto dto) => FiraNsfwFacets(
    totalItems: dto.totalItems.toInt(),
    actors: dto.actors.map(FiraNsfwFacetCount.fromDto).toList(growable: false),
    studios: dto.studios
        .map(FiraNsfwFacetCount.fromDto)
        .toList(growable: false),
    series: dto.series.map(FiraNsfwFacetCount.fromDto).toList(growable: false),
    subtitledCount: dto.subtitledCount.toInt(),
    uncensoredCount: dto.uncensoredCount.toInt(),
    ovaCount: dto.ovaCount.toInt(),
  );
}

/// Per-item NSFW metadata for detail headers and badges.
@immutable
class FiraNsfwItemMetadata {
  const FiraNsfwItemMetadata({
    required this.itemId,
    required this.isNsfw,
    this.releaseCode,
    this.studioName,
    this.seriesName,
    this.subkind = 'other',
    this.subtitledC = false,
    this.uncensoredU = false,
    this.vr = false,
    this.fourK = false,
    this.leak = false,
    this.partIndex,
    this.maker,
    this.label,
    this.extraTags = const [],
    this.actors = const [],
  });

  final int itemId;
  final bool isNsfw;
  final String? releaseCode;
  final String? studioName;
  final String? seriesName;
  final String subkind;
  final bool subtitledC;
  final bool uncensoredU;
  final bool vr;
  final bool fourK;
  final bool leak;
  final int? partIndex;
  final String? maker;
  final String? label;
  final List<String> extraTags;
  final List<String> actors;

  factory FiraNsfwItemMetadata.fromDto(rust_api.NsfwItemMetadataDto dto) =>
      FiraNsfwItemMetadata(
        itemId: dto.itemId,
        isNsfw: dto.isNsfw,
        releaseCode: dto.releaseCode,
        studioName: dto.studioName,
        seriesName: dto.seriesName,
        subkind: dto.subkind,
        subtitledC: dto.subtitledC,
        uncensoredU: dto.uncensoredU,
        vr: dto.vr,
        fourK: dto.fourK,
        leak: dto.leak,
        partIndex: dto.partIndex,
        maker: dto.maker,
        label: dto.label,
        extraTags: List<String>.unmodifiable(dto.extraTags),
        actors: List<String>.unmodifiable(dto.actors),
      );
}

/// Vault item combining standard [FiraMediaItem] with Peach/MHTI metadata tags.
@immutable
class FiraNsfwMediaItem {
  const FiraNsfwMediaItem({
    required this.item,
    this.releaseCode,
    this.studioName,
    this.seriesName,
    this.subkind = 'other',
    this.subtitledC = false,
    this.uncensoredU = false,
    this.vr = false,
    this.fourK = false,
    this.leak = false,
    this.partIndex,
    this.maker,
    this.label,
    this.extraTags = const [],
    this.actors = const [],
  });

  final FiraMediaItem item;
  final String? releaseCode;
  final String? studioName;
  final String? seriesName;
  final String subkind;
  final bool subtitledC;
  final bool uncensoredU;
  final bool vr;
  final bool fourK;
  final bool leak;
  final int? partIndex;
  final String? maker;
  final String? label;
  final List<String> extraTags;
  final List<String> actors;

  factory FiraNsfwMediaItem.fromDto(rust_api.NsfwMediaItemDto dto) =>
      FiraNsfwMediaItem(
        item: FiraMediaItem.fromDto(dto.item),
        releaseCode: dto.releaseCode,
        studioName: dto.studioName,
        seriesName: dto.seriesName,
        subkind: dto.subkind,
        subtitledC: dto.subtitledC,
        uncensoredU: dto.uncensoredU,
        vr: dto.vr,
        fourK: dto.fourK,
        leak: dto.leak,
        partIndex: dto.partIndex,
        maker: dto.maker,
        label: dto.label,
        extraTags: List<String>.unmodifiable(dto.extraTags),
        actors: List<String>.unmodifiable(dto.actors),
      );
}

/// Single metadata match returned by a user-configured MetaTube/MHTI backend.
@immutable
class FiraCustomNsfwMetadataMatch {
  const FiraCustomNsfwMetadataMatch({
    required this.provider,
    required this.number,
    required this.title,
    this.originalTitle,
    this.summary,
    this.releaseDate,
    this.year,
    this.rating,
    this.studio,
    this.maker,
    this.label,
    this.series,
    this.actors = const [],
    this.genres = const [],
    this.thumbUrl,
    this.coverUrl,
  });

  final String provider;
  final String number;
  final String title;
  final String? originalTitle;
  final String? summary;
  final String? releaseDate;
  final int? year;
  final double? rating;
  final String? studio;
  final String? maker;
  final String? label;
  final String? series;
  final List<String> actors;
  final List<String> genres;
  final String? thumbUrl;
  final String? coverUrl;

  factory FiraCustomNsfwMetadataMatch.fromDto(
    rust_api.CustomNsfwMetadataMatchDto dto,
  ) => FiraCustomNsfwMetadataMatch(
    provider: dto.provider,
    number: dto.number,
    title: dto.title,
    originalTitle: dto.originalTitle,
    summary: dto.summary,
    releaseDate: dto.releaseDate,
    year: dto.year,
    rating: dto.rating,
    studio: dto.studio,
    maker: dto.maker,
    label: dto.label,
    series: dto.series,
    actors: List<String>.unmodifiable(dto.actors),
    genres: List<String>.unmodifiable(dto.genres),
    thumbUrl: dto.thumbUrl,
    coverUrl: dto.coverUrl,
  );
}

/// Diagnostic probe result for TMDB R18 (`include_adult=true`) token visibility.
@immutable
class FiraTmdbR18ProbeResult {
  const FiraTmdbR18ProbeResult({
    required this.ok,
    required this.adultResultsVisible,
    required this.resultCount,
    required this.message,
  });

  final bool ok;
  final bool adultResultsVisible;
  final int resultCount;
  final String message;

  factory FiraTmdbR18ProbeResult.fromDto(rust_api.TmdbR18ProbeDto dto) =>
      FiraTmdbR18ProbeResult(
        ok: dto.ok,
        adultResultsVisible: dto.adultResultsVisible,
        resultCount: dto.resultCount,
        message: dto.message,
      );
}

/// Pure-Dart test hooks for stubbing official NSFW plugin & vault bridge methods
/// without loading the native Rust library.
mixin FiraNsfwBridgeHooks {
  Future<FiraNsfwPluginConfig>? onGetNsfwPluginConfig() => null;

  Future<FiraNsfwPluginConfig>? onSetNsfwPluginEnabled(
    bool enabled, {
    String? disclaimerAcceptedVersion,
  }) => null;

  Future<FiraNsfwPluginConfig>? onUpdateNsfwPluginConfig({
    required bool tmdbR18,
    String? customEndpointUrl,
    required bool autoCropPoster,
    required bool blurThumbnails,
  }) => null;

  Future<void>? onSetNsfwCustomEndpointToken(String? token) => null;

  Future<bool>? onSetNsfwVaultPin(String? pin) => null;

  Future<bool>? onVerifyNsfwVaultPin(String pin) => null;

  Future<List<FiraNsfwMediaItem>>? onListNsfwMedia(
    FiraNsfwLibraryFilter filter,
  ) => null;

  Future<FiraNsfwFacets>? onListNsfwFacets() => null;

  Future<FiraNsfwItemMetadata?>? onGetNsfwItemMetadata(int itemId) => null;

  Future<void>? onSetItemNsfw(int itemId, bool isNsfw) => null;

  Future<int>? onSetSourceNsfw(int sourceId, bool isNsfw) => null;

  Future<bool>? onGetSourceNsfw(int sourceId) => null;

  Future<String>? onCropNsfwPosterFromFanart(
    int itemId, {
    double? widthRatio,
  }) => null;

  Future<FiraTmdbR18ProbeResult>? onTestTmdbR18Visibility() => null;

  Future<List<FiraCustomNsfwMetadataMatch>>? onFetchCustomNsfwMetadata(
    String code,
  ) => null;

  Future<List<FiraPluginInfo>>? onListPluginsForChannelWithOfficial(
    String channel,
  ) => null;
}

/// Extension exposing Official NSFW Metadata Plugin & Vault APIs on [FiraCoreService].
extension FiraNsfwBridgeExt on FiraCoreService {
  bool get _nsfwRustReady => nativeAvailable && RustLib.instance.initialized;

  FiraNsfwBridgeHooks? get _nsfwHooks =>
      this is FiraNsfwBridgeHooks ? this as FiraNsfwBridgeHooks : null;

  Future<void> _ensureNsfwRustBridge() async {
    await ensureInitialized();
    if (!_nsfwRustReady) {
      throw FiraCoreUnavailableException(
        initError ?? 'native bridge not loaded',
      );
    }
  }

  /// Reads the official NSFW plugin configuration snapshot (default OFF).
  Future<FiraNsfwPluginConfig> getNsfwPluginConfig() async {
    final hooked = _nsfwHooks?.onGetNsfwPluginConfig();
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_nsfwRustReady) return const FiraNsfwPluginConfig();
    final dto = await rust_api.getNsfwPluginConfig();
    return FiraNsfwPluginConfig.fromDto(dto);
  }

  /// Enables or disables the official NSFW plugin. Enabling strictly requires a
  /// non-empty [disclaimerAcceptedVersion].
  Future<FiraNsfwPluginConfig> setNsfwPluginEnabled(
    bool enabled, {
    String? disclaimerAcceptedVersion,
  }) async {
    final hooked = _nsfwHooks?.onSetNsfwPluginEnabled(
      enabled,
      disclaimerAcceptedVersion: disclaimerAcceptedVersion,
    );
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final dto = await rust_api.setNsfwPluginEnabled(
      enabled: enabled,
      disclaimerAcceptedVersion: disclaimerAcceptedVersion,
    );
    return FiraNsfwPluginConfig.fromDto(dto);
  }

  /// Updates official NSFW plugin sub-settings (TMDB R18, custom endpoint, auto-crop, blur).
  Future<FiraNsfwPluginConfig> updateNsfwPluginConfig({
    required bool tmdbR18,
    String? customEndpointUrl,
    required bool autoCropPoster,
    required bool blurThumbnails,
  }) async {
    final hooked = _nsfwHooks?.onUpdateNsfwPluginConfig(
      tmdbR18: tmdbR18,
      customEndpointUrl: customEndpointUrl,
      autoCropPoster: autoCropPoster,
      blurThumbnails: blurThumbnails,
    );
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final dto = await rust_api.updateNsfwPluginConfig(
      tmdbR18: tmdbR18,
      customEndpointUrl: customEndpointUrl,
      autoCropPoster: autoCropPoster,
      blurThumbnails: blurThumbnails,
    );
    return FiraNsfwPluginConfig.fromDto(dto);
  }

  /// Stores or clears the optional custom NSFW backend Bearer token in Keychain.
  Future<void> setNsfwCustomEndpointToken(String? token) async {
    final hooked = _nsfwHooks?.onSetNsfwCustomEndpointToken(token);
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final cleaned = token?.trim();
    await rust_api.setNsfwCustomEndpointToken(
      token: (cleaned == null || cleaned.isEmpty) ? null : cleaned,
    );
  }

  /// Sets or clears the optional salted SHA-256 vault PIN. Returns whether a PIN is active.
  Future<bool> setNsfwVaultPin(String? pin) async {
    final hooked = _nsfwHooks?.onSetNsfwVaultPin(pin);
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final cleaned = pin?.trim();
    return rust_api.setNsfwVaultPin(
      pin: (cleaned == null || cleaned.isEmpty) ? null : cleaned,
    );
  }

  /// Verifies the vault PIN against the stored salted SHA-256 hash.
  Future<bool> verifyNsfwVaultPin(String pin) async {
    final hooked = _nsfwHooks?.onVerifyNsfwVaultPin(pin);
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    return rust_api.verifyNsfwVaultPin(pin: pin);
  }

  /// Lists isolated NSFW vault items (returns empty when official NSFW plugin is OFF).
  Future<List<FiraNsfwMediaItem>> listNsfwMedia([
    FiraNsfwLibraryFilter filter = const FiraNsfwLibraryFilter(),
  ]) async {
    final hooked = _nsfwHooks?.onListNsfwMedia(filter);
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_nsfwRustReady) return const [];
    final dtos = await rust_api.listNsfwMedia(filter: filter.toDto());
    return dtos.map(FiraNsfwMediaItem.fromDto).toList(growable: false);
  }

  /// Lists actor/studio/series facets and tag counts inside the private NSFW vault.
  Future<FiraNsfwFacets> listNsfwFacets() async {
    final hooked = _nsfwHooks?.onListNsfwFacets();
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_nsfwRustReady) return const FiraNsfwFacets();
    final dto = await rust_api.listNsfwFacets();
    return FiraNsfwFacets.fromDto(dto);
  }

  /// Reads per-item NSFW metadata for badges/detail sections (returns null when OFF).
  Future<FiraNsfwItemMetadata?> getNsfwItemMetadata(int itemId) async {
    final hooked = _nsfwHooks?.onGetNsfwItemMetadata(itemId);
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_nsfwRustReady) return null;
    final dto = await rust_api.getNsfwItemMetadata(itemId: itemId);
    return dto == null ? null : FiraNsfwItemMetadata.fromDto(dto);
  }

  /// Marks or unmarks an individual media item as private NSFW.
  Future<void> setItemNsfw(int itemId, bool isNsfw) async {
    final hooked = _nsfwHooks?.onSetItemNsfw(itemId, isNsfw);
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    await rust_api.setItemNsfw(itemId: itemId, isNsfw: isNsfw);
  }

  /// Marks or unmarks an entire media source (and its ingested items) as private NSFW.
  Future<int> setSourceNsfw(int sourceId, bool isNsfw) async {
    final hooked = _nsfwHooks?.onSetSourceNsfw(sourceId, isNsfw);
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final affected = await rust_api.setSourceNsfw(
      sourceId: sourceId,
      isNsfw: isNsfw,
    );
    return affected.toInt();
  }

  /// Reads whether a media source is marked as a private NSFW source.
  Future<bool> getSourceNsfw(int sourceId) async {
    final hooked = _nsfwHooks?.onGetSourceNsfw(sourceId);
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_nsfwRustReady) return false;
    return rust_api.getSourceNsfw(sourceId: sourceId);
  }

  /// Crops a 2:3 portrait poster from the right 47.2% of an item's local fanart/backdrop.
  Future<String> cropNsfwPosterFromFanart(
    int itemId, {
    double? widthRatio,
  }) async {
    final hooked = _nsfwHooks?.onCropNsfwPosterFromFanart(
      itemId,
      widthRatio: widthRatio,
    );
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    return rust_api.cropNsfwPosterFromFanart(
      itemId: itemId,
      widthRatio: widthRatio,
    );
  }

  /// Probes TMDB R18 (`include_adult=true`) visibility (requires NSFW plugin + TMDB R18 ON).
  Future<FiraTmdbR18ProbeResult> testTmdbR18Visibility() async {
    final hooked = _nsfwHooks?.onTestTmdbR18Visibility();
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final dto = await rust_api.testTmdbR18Visibility();
    return FiraTmdbR18ProbeResult.fromDto(dto);
  }

  /// Queries a user-configured MetaTube/MHTI-compatible HTTP metadata backend.
  Future<List<FiraCustomNsfwMetadataMatch>> fetchCustomNsfwMetadata(
    String code,
  ) async {
    final hooked = _nsfwHooks?.onFetchCustomNsfwMetadata(code);
    if (hooked != null) return hooked;
    await _ensureNsfwRustBridge();
    final dtos = await rust_api.fetchCustomNsfwMetadata(code: code);
    return dtos
        .map(FiraCustomNsfwMetadataMatch.fromDto)
        .toList(growable: false);
  }

  /// Lists visible plugins for [channel] (`"open_source"` | `"app_store"`), including
  /// the default-OFF official NSFW plugin in `"open_source"` and strictly hiding it in `"app_store"`.
  Future<List<FiraPluginInfo>> listPluginsForChannelWithOfficial(
    String channel,
  ) async {
    final hooked = _nsfwHooks?.onListPluginsForChannelWithOfficial(channel);
    if (hooked != null) return hooked;
    await ensureInitialized();
    if (!_nsfwRustReady) return const [];
    final dtos = await rust_api.listPluginsForChannelWithOfficial(
      channel: channel,
    );
    return dtos.map(FiraPluginInfo.fromDto).toList(growable: false);
  }
}
