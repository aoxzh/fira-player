// Community Source Bridge service: default-OFF, App Store-hidden, Kids Mode-
// blocked persistence, consent gating, and VOD browse/search/detail APIs.
//
// Compliance:
// - ZERO bundled sources, URLs, domains, or default storeHouse lists.
// - Delegates all network I/O through CommunityHardenedHttpClient (SSRF guard,
//   per-hop redirect re-validation, 10s timeout, streaming 4 MiB cap).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../anime/community_sources_consent.dart';
import 'community_source_http.dart';
import 'community_vod_feed_parser.dart';

export 'community_source_http.dart';

/// Persisted consent flag key for the Community Source Bridge disclaimer.
const String kCommunitySourceDisclaimerKey = 'community_source_disclaimer_v1';

/// Persisted master enable flag key (strictly false by default).
const String kCommunitySourceEnabledKey = 'community_source_enabled_v1';

/// Persisted JSON array key for user-imported community sources.
const String kCommunitySourcesStorageKey = 'community_source_entries_v1';

/// Key-value storage abstraction so persistence works with atomic local files
/// in production, in-memory stores in tests, or SharedPreferences adapters.
abstract class CommunitySourceStore {
  Future<bool?> getBool(String key);
  Future<void> setBool(String key, bool value);
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
}

/// In-memory [CommunitySourceStore] for deterministic unit & widget tests.
class MemoryCommunitySourceStore implements CommunitySourceStore {
  final Map<String, Object> _data = <String, Object>{};

  @override
  Future<bool?> getBool(String key) async {
    final v = _data[key];
    return v is bool ? v : null;
  }

  @override
  Future<void> setBool(String key, bool value) async {
    _data[key] = value;
  }

  @override
  Future<String?> getString(String key) async {
    final v = _data[key];
    return v is String ? v : null;
  }

  @override
  Future<void> setString(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    _data.remove(key);
  }
}

/// Atomic JSON-file-backed [CommunitySourceStore] stored under
/// `<appSupportDir>/fira_community_source_bridge.json`.
class FileCommunitySourceStore implements CommunitySourceStore {
  FileCommunitySourceStore({this.overrideDir});

  final Directory? overrideDir;

  Future<File?> _resolveFile() async {
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      if (!root.existsSync()) root.createSync(recursive: true);
      return File(
        '${root.path}${Platform.pathSeparator}fira_community_source_bridge.json',
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _loadMap() async {
    try {
      final file = await _resolveFile();
      if (file == null || !file.existsSync()) return <String, dynamic>{};
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _saveMap(Map<String, dynamic> map) async {
    try {
      final file = await _resolveFile();
      if (file == null) return;
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(map), flush: true);
      tmp.renameSync(file.path);
    } catch (_) {}
  }

  @override
  Future<bool?> getBool(String key) async {
    final map = await _loadMap();
    final v = map[key];
    return v is bool ? v : null;
  }

  @override
  Future<void> setBool(String key, bool value) async {
    final map = await _loadMap();
    map[key] = value;
    await _saveMap(map);
  }

  @override
  Future<String?> getString(String key) async {
    final map = await _loadMap();
    final v = map[key];
    return v is String ? v : null;
  }

  @override
  Future<void> setString(String key, String value) async {
    final map = await _loadMap();
    map[key] = value;
    await _saveMap(map);
  }

  @override
  Future<void> remove(String key) async {
    final map = await _loadMap();
    map.remove(key);
    await _saveMap(map);
  }
}

/// Result returned by [CommunitySourceService.importFromExternalPayload].
class CommunityExternalImportResult {
  const CommunityExternalImportResult({
    required this.importedSources,
    this.manifestName,
  });

  final List<CommunitySourceDefinition> importedSources;
  final String? manifestName;
}

/// Service managing user-imported third-party community VOD sources, consent
/// state, and hardened feed fetching.
class CommunitySourceService {
  CommunitySourceService({
    CommunitySourceStore? store,
    CommunityHardenedHttpClient? httpClient,
    bool? isAppStoreBuildOverride,
  }) : _store = store ?? FileCommunitySourceStore(),
       _httpClient = httpClient ?? CommunityHardenedHttpClient(),
       _isAppStoreBuild = isAppStoreBuildOverride ?? kFiraIsAppStoreBuild;

  final CommunitySourceStore _store;
  final CommunityHardenedHttpClient _httpClient;
  final bool _isAppStoreBuild;

  /// Hardened HTTP client & SSRF guard used by this service (exposed for
  /// guarded community poster rendering and playback URL SSRF validation).
  CommunityHardenedHttpClient get httpClient => _httpClient;

  /// Returns `true` only on non-App-Store builds when Kids Mode is inactive.
  bool isAvailable({required bool isKidsMode}) =>
      !_isAppStoreBuild && !isKidsMode;

  /// Returns whether the user has explicitly accepted the mandatory
  /// informed-consent disclaimer (`community_source_disclaimer_v1`).
  Future<bool> hasAcceptedDisclaimer() async {
    if (_isAppStoreBuild) return false;
    return (await _store.getBool(kCommunitySourceDisclaimerKey)) == true;
  }

  /// Returns whether Community Source Bridge is currently enabled.
  /// Strictly `false` by default and always `false` on App Store builds or
  /// without accepted consent.
  Future<bool> isEnabled({bool isKidsMode = false}) async {
    if (!isAvailable(isKidsMode: isKidsMode)) return false;
    if (!await hasAcceptedDisclaimer()) return false;
    return (await _store.getBool(kCommunitySourceEnabledKey)) == true;
  }

  /// Records explicit informed-consent acceptance and enables the bridge.
  Future<void> acceptDisclaimer({bool isKidsMode = false}) async {
    _requireAvailable(isKidsMode: isKidsMode);
    await _store.setBool(kCommunitySourceDisclaimerKey, true);
    await _store.setBool(kCommunitySourceEnabledKey, true);
  }

  /// Toggles the master enabled state without wiping sources.
  Future<void> setEnabled(bool enabled, {bool isKidsMode = false}) async {
    if (enabled) {
      _requireAvailable(isKidsMode: isKidsMode);
      if (!await hasAcceptedDisclaimer()) {
        throw const CommunitySourceException(
          CommunitySourceErrorCode.disclaimerRequired,
          'Explicit acceptance of the Community Source Bridge disclaimer is required.',
        );
      }
    }
    await _store.setBool(kCommunitySourceEnabledKey, enabled);
  }

  /// Revokes informed consent, disables the bridge, and wipes all imported
  /// community sources.
  Future<void> revokeDisclaimerAndClear() async {
    await _store.setBool(kCommunitySourceDisclaimerKey, false);
    await _store.setBool(kCommunitySourceEnabledKey, false);
    await _store.remove(kCommunitySourcesStorageKey);
  }

  /// Lists all user-imported community sources. Always empty by default
  /// (ZERO bundled sources).
  Future<List<CommunitySourceDefinition>> listSources() async {
    if (_isAppStoreBuild) return const [];
    final raw = await _store.getString(kCommunitySourcesStorageKey);
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map(
            (m) => CommunitySourceDefinition.fromJson(
              m.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .where((s) => CommunityVodFeedParser.isValidHttpUrl(s.apiUrl))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// Imports or updates a single user-supplied community source after checking
  /// availability, disclaimer acceptance, and SSRF safety.
  Future<CommunitySourceDefinition> importSingleSource({
    required String name,
    required String apiUrl,
    CommunitySourceFormat format = CommunitySourceFormat.auto,
    String? description,
    String? author,
    String? id,
    bool enabled = true,
    bool isKidsMode = false,
  }) async {
    await _requireReady(isKidsMode: isKidsMode);
    final validatedUri = await _httpClient.ssrfGuard.validateUrlString(apiUrl);
    final cleanName = name.trim().isNotEmpty ? name.trim() : validatedUri.host;
    final cleanId = (id != null && id.trim().isNotEmpty)
        ? id.trim()
        : CommunityVodFeedParser.deriveSourceId(
            cleanName,
            validatedUri.toString(),
          );

    final entry = CommunitySourceDefinition(
      id: cleanId,
      name: cleanName,
      apiUrl: validatedUri.toString(),
      format: format,
      description: description?.trim().isEmpty == true
          ? null
          : description?.trim(),
      author: author?.trim().isEmpty == true ? null : author?.trim(),
      enabled: enabled,
    );

    final existing = (await listSources()).toList();
    final idx = existing.indexWhere((s) => s.id == entry.id);
    if (idx >= 0) {
      existing[idx] = entry;
    } else {
      existing.add(entry);
    }
    await _persistSources(existing);
    return entry;
  }

  /// Imports sources from a raw subscription manifest JSON payload.
  /// Every source URL is validated against [CommunitySsrfGuard].
  Future<List<CommunitySourceDefinition>> importManifestJson(
    String rawJson, {
    bool isKidsMode = false,
  }) async {
    await _requireReady(isKidsMode: isKidsMode);
    final manifest = _parseManifestOrThrow(rawJson);
    return _importParsedManifest(manifest);
  }

  CommunitySubscriptionManifest _parseManifestOrThrow(String rawJson) {
    try {
      return CommunityVodFeedParser.parseSubscriptionManifest(rawJson);
    } on FormatException catch (e) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        e.message,
      );
    }
  }

  Future<List<CommunitySourceDefinition>> _importParsedManifest(
    CommunitySubscriptionManifest manifest,
  ) async {
    final validIncoming = <CommunitySourceDefinition>[];
    for (final src in manifest.sources) {
      try {
        final validatedUri = await _httpClient.ssrfGuard.validateUrlString(
          src.apiUrl,
        );
        validIncoming.add(src.copyWith(apiUrl: validatedUri.toString()));
      } on CommunitySourceException {
        // Drop any manifest entry pointing at an SSRF-blocked target.
      }
    }

    if (validIncoming.isEmpty) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.ssrfBlocked,
        'No sources in the manifest passed SSRF security validation.',
      );
    }

    final existing = (await listSources()).toList();
    for (final src in validIncoming) {
      final idx = existing.indexWhere((e) => e.id == src.id);
      if (idx >= 0) {
        existing[idx] = src;
      } else if (existing.length < kCommunityMaxManifestSources) {
        existing.add(src);
      }
    }
    await _persistSources(existing);
    return List.unmodifiable(validIncoming);
  }

  /// Downloads a subscription manifest from [manifestUrl] via the hardened HTTP
  /// client and imports its validated sources.
  Future<List<CommunitySourceDefinition>> importManifestUrl(
    String manifestUrl, {
    bool isKidsMode = false,
  }) async {
    await _requireReady(isKidsMode: isKidsMode);
    final body = await _httpClient.getText(manifestUrl);
    return importManifestJson(body, isKidsMode: isKidsMode);
  }

  /// Removes a saved community source by [sourceId].
  Future<void> removeSource(String sourceId) async {
    final existing = (await listSources())
        .where((s) => s.id != sourceId)
        .toList(growable: false);
    await _persistSources(existing);
  }

  /// Enables or disables a single saved community source.
  Future<CommunitySourceDefinition?> toggleSource(
    String sourceId,
    bool enabled,
  ) async {
    final existing = (await listSources()).toList();
    final idx = existing.indexWhere((s) => s.id == sourceId);
    if (idx < 0) return null;
    final updated = existing[idx].copyWith(enabled: enabled);
    existing[idx] = updated;
    await _persistSources(existing);
    return updated;
  }

  /// Browses a community VOD feed, optionally filtered by [categoryId] and
  /// [page].
  Future<CommunityVodPage> browse(
    CommunitySourceDefinition source, {
    String? categoryId,
    int page = 1,
    bool isKidsMode = false,
  }) async {
    await _requireReady(isKidsMode: isKidsMode);
    final url = _buildFeedQueryUrl(
      source.apiUrl,
      params: {
        'ac': 'videolist',
        'pg': '${page < 1 ? 1 : page}',
        if (categoryId != null && categoryId.trim().isNotEmpty)
          't': categoryId.trim(),
      },
    );
    final body = await _httpClient.getText(url);
    try {
      return CommunityVodFeedParser.parseFeed(body, format: source.format);
    } on FormatException catch (e) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        e.message,
      );
    }
  }

  /// Searches a community VOD feed by [keyword].
  Future<CommunityVodPage> search(
    CommunitySourceDefinition source, {
    required String keyword,
    int page = 1,
    bool isKidsMode = false,
  }) async {
    await _requireReady(isKidsMode: isKidsMode);
    final q = keyword.trim();
    if (q.isEmpty) {
      return browse(source, page: page, isKidsMode: isKidsMode);
    }
    final url = _buildFeedQueryUrl(
      source.apiUrl,
      params: {
        'ac': 'videolist',
        'wd': q,
        'pg': '${page < 1 ? 1 : page}',
      },
    );
    final body = await _httpClient.getText(url);
    try {
      return CommunityVodFeedParser.parseFeed(body, format: source.format);
    } on FormatException catch (e) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        e.message,
      );
    }
  }

  /// Fetches full detail (including multi-route episode playlists) for [vodId].
  Future<CommunityVodItem?> fetchDetail(
    CommunitySourceDefinition source, {
    required String vodId,
    bool isKidsMode = false,
  }) async {
    await _requireReady(isKidsMode: isKidsMode);
    final cleanId = vodId.trim();
    if (cleanId.isEmpty) return null;
    final url = _buildFeedQueryUrl(
      source.apiUrl,
      params: {'ac': 'detail', 'ids': cleanId},
    );
    final body = await _httpClient.getText(url);
    final CommunityVodPage page;
    try {
      page = CommunityVodFeedParser.parseFeed(body, format: source.format);
    } on FormatException catch (e) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        e.message,
      );
    }
    for (final item in page.items) {
      if (item.id == cleanId) return item;
    }
    return page.items.isNotEmpty ? page.items.first : null;
  }

  /// Unified external handoff helper for QR Phone Push (`lan_push`) or
  /// `fira://` links carrying a manifest JSON, single source JSON, or URL.
  Future<CommunityExternalImportResult> importFromExternalPayload(
    String rawText, {
    bool isKidsMode = false,
    int depth = 0,
    int maxDepth = 3,
  }) async {
    if (depth > maxDepth) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        'Nested community source link exceeded maximum recursion depth.',
      );
    }
    await _requireReady(isKidsMode: isKidsMode);
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        'Import payload is empty.',
      );
    }

    if (trimmed.toLowerCase().startsWith('fira://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null) {
        throw const CommunitySourceException(
          CommunitySourceErrorCode.invalidUrl,
          'Malformed fira:// community source link.',
        );
      }
      final embeddedJson = uri.queryParameters['json']?.trim();
      if (embeddedJson != null && embeddedJson.isNotEmpty) {
        return importFromExternalPayload(
          embeddedJson,
          isKidsMode: isKidsMode,
          depth: depth + 1,
          maxDepth: maxDepth,
        );
      }
      final manifestUrl = uri.queryParameters['manifest']?.trim();
      if (manifestUrl != null && manifestUrl.isNotEmpty) {
        final imported = await importManifestUrl(
          manifestUrl,
          isKidsMode: isKidsMode,
        );
        return CommunityExternalImportResult(importedSources: imported);
      }
      final singleUrl =
          (uri.queryParameters['url'] ?? uri.queryParameters['feed'])?.trim();
      if (singleUrl != null && singleUrl.isNotEmpty) {
        final source = await importSingleSource(
          name: uri.queryParameters['name']?.trim() ?? '',
          apiUrl: singleUrl,
          format: CommunitySourceFormat.fromString(
            uri.queryParameters['format'],
          ),
          isKidsMode: isKidsMode,
        );
        return CommunityExternalImportResult(importedSources: [source]);
      }
      throw const CommunitySourceException(
        CommunitySourceErrorCode.invalidUrl,
        'fira:// link is missing url, manifest, or json query parameter.',
      );
    }

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final dynamic decoded;
      try {
        decoded = jsonDecode(trimmed);
      } on FormatException catch (e) {
        throw CommunitySourceException(
          CommunitySourceErrorCode.parseError,
          'Invalid JSON payload: ${e.message}',
        );
      }
      if (decoded is List ||
          (decoded is Map<String, dynamic> && decoded['sources'] is List)) {
        final manifest = _parseManifestOrThrow(trimmed);
        final imported = await _importParsedManifest(manifest);
        return CommunityExternalImportResult(
          importedSources: imported,
          manifestName: manifest.name,
        );
      }
      if (decoded is Map<String, dynamic> &&
          (decoded['apiUrl'] != null || decoded['url'] != null)) {
        final parsed = CommunitySourceDefinition.fromJson(decoded);
        final saved = await importSingleSource(
          id: parsed.id,
          name: parsed.name,
          apiUrl: parsed.apiUrl,
          format: parsed.format,
          description: parsed.description,
          author: parsed.author,
          enabled: parsed.enabled,
          isKidsMode: isKidsMode,
        );
        return CommunityExternalImportResult(importedSources: [saved]);
      }
      throw const CommunitySourceException(
        CommunitySourceErrorCode.parseError,
        'JSON payload is neither a subscription manifest nor a source object.',
      );
    }

    final validatedUri = await _httpClient.ssrfGuard.validateUrlString(trimmed);
    final body = await _httpClient.getText(validatedUri.toString());
    final cleanBody = body.trim();
    if (cleanBody.startsWith('{') || cleanBody.startsWith('[')) {
      CommunitySubscriptionManifest? manifest;
      try {
        manifest = CommunityVodFeedParser.parseSubscriptionManifest(cleanBody);
      } on FormatException {
        // Not a manifest — treat as a direct JSON VOD feed source below.
      }
      if (manifest != null) {
        final imported = await _importParsedManifest(manifest);
        return CommunityExternalImportResult(
          importedSources: imported,
          manifestName: manifest.name,
        );
      }
    }

    final saved = await importSingleSource(
      name: validatedUri.host,
      apiUrl: validatedUri.toString(),
      format: cleanBody.startsWith('<')
          ? CommunitySourceFormat.xml
          : CommunitySourceFormat.auto,
      isKidsMode: isKidsMode,
    );
    return CommunityExternalImportResult(importedSources: [saved]);
  }

  void _requireAvailable({required bool isKidsMode}) {
    if (!isAvailable(isKidsMode: isKidsMode)) {
      throw CommunitySourceException(
        CommunitySourceErrorCode.unavailable,
        _isAppStoreBuild
            ? 'Community Source Bridge is unavailable on App Store builds.'
            : 'Community Source Bridge is blocked while Kids Mode is active.',
      );
    }
  }

  Future<void> _requireReady({required bool isKidsMode}) async {
    _requireAvailable(isKidsMode: isKidsMode);
    if (!await hasAcceptedDisclaimer()) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.disclaimerRequired,
        'Explicit acceptance of the Community Source Bridge disclaimer is required.',
      );
    }
    if ((await _store.getBool(kCommunitySourceEnabledKey)) != true) {
      throw const CommunitySourceException(
        CommunitySourceErrorCode.unavailable,
        'Community Source Bridge is currently disabled.',
      );
    }
  }

  Future<void> _persistSources(List<CommunitySourceDefinition> sources) async {
    final encoded = jsonEncode(
      sources.map((s) => s.toJson()).toList(growable: false),
    );
    await _store.setString(kCommunitySourcesStorageKey, encoded);
  }

  static String _buildFeedQueryUrl(
    String baseUrl, {
    required Map<String, String> params,
  }) {
    final baseUri = Uri.parse(baseUrl);
    final merged = Map<String, String>.from(baseUri.queryParameters);
    merged.addAll(params);
    return baseUri.replace(queryParameters: merged).toString();
  }
}

/// Default Riverpod provider for [CommunitySourceService], wired to the
/// active App Store channel policy ([communityAppStoreChannelProvider]).
final communitySourceServiceProvider = Provider<CommunitySourceService>((ref) {
  final isAppStoreChannel = ref.watch(communityAppStoreChannelProvider);
  return CommunitySourceService(
    isAppStoreBuildOverride: kFiraIsAppStoreBuild || isAppStoreChannel,
  );
});
