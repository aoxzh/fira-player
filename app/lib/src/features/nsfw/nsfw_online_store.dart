// Isolated Atomic Storage & Riverpod Providers for Peach-Mitao NSFW Online Hub.
//
// Persists atomically (`.tmp` + rename) strictly under `<appSupportDir>/fira_nsfw_online/`:
// - `sources.json`             : Non-secret source configs (never contains tokens/cookies)
// - `source_secrets.json`      : Per-source local secrets (strictly redacted on export)
// - `library_state.json`       : Favorites, Wanted list (including manual codes), & History
// - `nsfw_search_history.json` : Isolated recent NSFW search keywords
//
// Strictly decoupled from Kazumi anime rules (`fira_kazumi/`) and standard media library.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'nsfw_download_manager.dart';
import 'nsfw_http_client.dart';
import 'nsfw_online_models.dart';
import 'nsfw_source_adapters.dart';
import 'nsfw_surfsave_session.dart' show SurfSaveOriginCookieJar;
import 'nsfw_surfsave_store.dart';
import 'nsfw_vault_sources_store.dart';

export 'nsfw_download_manager.dart';
export 'nsfw_http_client.dart';
export 'nsfw_online_models.dart';
export 'nsfw_source_adapters.dart';

/// Atomic local JSON persistence under `<appSupportDir>/fira_nsfw_online/`.
class NsfwOnlineLocalStore {
  const NsfwOnlineLocalStore({this.overrideDir, this.memoryOnly = false});

  final Directory? overrideDir;
  final bool memoryOnly;

  Future<File?> _file(String name) async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory(
        '${root.path}${Platform.pathSeparator}fira_nsfw_online',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$name');
    } catch (_) {
      return null;
    }
  }

  /// Exposes a state file path under `<appSupportDir>/fira_nsfw_online/`.
  Future<File?> stateFile(String name) => _file(name);

  /// Isolated offline downloads directory strictly under
  /// `<appSupportDir>/fira_nsfw_online/downloads/`.
  Future<Directory?> downloadsDirectory() async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory(
        '${root.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}downloads',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeAtomic(String filename, String content) async {
    try {
      final f = await _file(filename);
      if (f == null) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(content, flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  Future<List<NsfwSourceConfig>> loadSources() async {
    try {
      final f = await _file('sources.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => NsfwSourceConfig.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveSources(List<NsfwSourceConfig> sources) => _writeAtomic(
    'sources.json',
    const JsonEncoder.withIndent('  ').convert(
      sources.map((s) => s.toJson()).toList(growable: false),
    ),
  );

  Future<Map<String, NsfwSourceSecret>> loadSecrets() async {
    try {
      final f = await _file('source_secrets.json');
      if (f == null || !f.existsSync()) return const {};
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map) return const {};
      final out = <String, NsfwSourceSecret>{};
      for (final e in decoded.entries) {
        if (e.value is! Map) continue;
        final secret = NsfwSourceSecret.fromJson(
          Map<String, dynamic>.from(e.value as Map),
        );
        if (secret.sourceId.isNotEmpty && !secret.isEmpty) {
          out[secret.sourceId] = secret;
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveSecrets(Map<String, NsfwSourceSecret> secrets) async {
    try {
      final f = await _file('source_secrets.json');
      if (f == null) return;
      if (secrets.isEmpty) {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      final payload = <String, dynamic>{
        for (final e in secrets.entries)
          if (!e.value.isEmpty) e.key: e.value.toJson(),
      };
      await _writeAtomic(
        'source_secrets.json',
        const JsonEncoder.withIndent('  ').convert(payload),
      );
    } catch (_) {}
  }

  Future<List<NsfwWatchEntry>> loadLibraryState() async {
    try {
      final f = await _file('library_state.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => NsfwWatchEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveLibraryState(List<NsfwWatchEntry> entries) => _writeAtomic(
    'library_state.json',
    jsonEncode(entries.map((e) => e.toJson()).toList(growable: false)),
  );

  Future<List<String>> loadSearchHistory() async {
    try {
      final f = await _file('nsfw_search_history.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveSearchHistory(List<String> keywords) async {
    try {
      final f = await _file('nsfw_search_history.json');
      if (f == null) return;
      if (keywords.isEmpty) {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      await _writeAtomic('nsfw_search_history.json', jsonEncode(keywords));
    } catch (_) {}
  }

  Future<void> clearSearchHistory() async {
    try {
      final f = await _file('nsfw_search_history.json');
      if (f != null && f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {}
  }
}

/// Isolated local store provider for Peach-Mitao Online NSFW Hub.
final nsfwOnlineStoreProvider = Provider<NsfwOnlineLocalStore>(
  (_) => const NsfwOnlineLocalStore(),
);

/// Origin-scoped in-memory session cookie jar shared across NSFW Online Hub,
/// Cloudflare interactive browser verification, and SurfSave.
final nsfwOriginCookieJarProvider = Provider<SurfSaveOriginCookieJar>(
  (_) => SurfSaveOriginCookieJar(),
);

/// Shared bounded SSRF-guarded HTTP client provider (overrideable in tests).
final nsfwHttpClientProvider = Provider<NsfwHttpClient>(
  (ref) => NsfwHttpClient(cookieJar: ref.watch(nsfwOriginCookieJarProvider)),
);

/// Peach-Mitao multi-adapter source engine provider.
final nsfwSourceEngineProvider = Provider<NsfwSourceEngine>(
  (ref) => NsfwSourceEngine(ref.watch(nsfwHttpClientProvider)),
);

/// Manages isolated per-source credentials persisted ONLY in `source_secrets.json`.
class NsfwOnlineSecretsNotifier extends Notifier<Map<String, NsfwSourceSecret>> {
  Future<void>? _hydrateFuture;

  @override
  Map<String, NsfwSourceSecret> build() {
    _hydrateFuture = _hydrate();
    return const {};
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(nsfwOnlineStoreProvider).loadSecrets();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<void> saveSecret(NsfwSourceSecret secret) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final next = Map<String, NsfwSourceSecret>.from(state);
    if (secret.isEmpty) {
      next.remove(secret.sourceId);
    } else {
      next[secret.sourceId] = secret;
    }
    state = Map.unmodifiable(next);
    await ref.read(nsfwOnlineStoreProvider).saveSecrets(state);
  }

  Future<void> removeSecret(String sourceId) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    if (!state.containsKey(sourceId)) return;
    final next = Map<String, NsfwSourceSecret>.from(state)..remove(sourceId);
    state = Map.unmodifiable(next);
    await ref.read(nsfwOnlineStoreProvider).saveSecrets(state);
  }
}

final nsfwOnlineSecretsProvider =
    NotifierProvider<NsfwOnlineSecretsNotifier, Map<String, NsfwSourceSecret>>(
      NsfwOnlineSecretsNotifier.new,
    );

/// Manages user-configured Peach-Mitao NSFW sources (isolated from Kazumi anime).
class NsfwOnlineSourcesNotifier extends Notifier<List<NsfwSourceConfig>> {
  Future<void>? _hydrateFuture;

  @override
  List<NsfwSourceConfig> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(nsfwOnlineStoreProvider).loadSources();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<void> upsertSource(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    NsfwSsrfGuard.parseAndValidate(config.baseUrl, allowLan: config.allowLan);
    final idx = state.indexWhere((s) => s.id == config.id);
    if (idx >= 0) {
      final copy = List<NsfwSourceConfig>.from(state);
      copy[idx] = config;
      state = List.unmodifiable(copy);
    } else {
      state = List.unmodifiable([...state, config]);
    }
    await ref.read(nsfwOnlineStoreProvider).saveSources(state);
    if (secret != null) {
      await ref.read(nsfwOnlineSecretsProvider.notifier).saveSecret(secret);
    }
  }

  Future<int> importFromJsonString(String rawJson) async {
    final incoming = parseNsfwSourcesJson(rawJson);
    await _ensureHydrated();
    if (!ref.mounted) return 0;
    final byId = <String, NsfwSourceConfig>{for (final s in state) s.id: s};
    for (final s in incoming) {
      byId[s.id] = s;
    }
    state = List.unmodifiable(byId.values);
    await ref.read(nsfwOnlineStoreProvider).saveSources(state);
    return incoming.length;
  }

  Future<void> toggleEnabled(String sourceId, bool enabled) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = [
      for (final s in state)
        s.id == sourceId ? s.copyWith(enabled: enabled) : s,
    ];
    await ref.read(nsfwOnlineStoreProvider).saveSources(state);
  }

  Future<void> recordHealth(
    String sourceId, {
    required bool ok,
    String? errorMessage,
  }) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    state = [
      for (final s in state)
        s.id == sourceId
            ? s.copyWith(
                lastStatus: ok ? 'ok' : 'error',
                lastError: ok ? null : errorMessage,
                clearLastError: ok,
                lastCheckedAtMs: now,
              )
            : s,
    ];
    await ref.read(nsfwOnlineStoreProvider).saveSources(state);
  }

  Future<void> deleteSource(String sourceId) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = state.where((s) => s.id != sourceId).toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveSources(state);
    await ref.read(nsfwOnlineSecretsProvider.notifier).removeSecret(sourceId);
  }

  /// Exports a single source strictly redacted (zero tokens/cookies/API keys).
  String exportSingleRedactedJson(NsfwSourceConfig source) =>
      const JsonEncoder.withIndent('  ').convert(
        source.toJson(redactedForExport: true),
      );

  /// Exports all sources strictly redacted (zero tokens/cookies/API keys).
  String exportAllRedactedJson() => const JsonEncoder.withIndent('  ').convert(
    state.map((s) => s.toJson(redactedForExport: true)).toList(growable: false),
  );
}

final nsfwOnlineSourcesProvider =
    NotifierProvider<NsfwOnlineSourcesNotifier, List<NsfwSourceConfig>>(
      NsfwOnlineSourcesNotifier.new,
    );

/// Manages isolated Online NSFW Favorites, Wanted list, and Watch History.
class NsfwOnlineLibraryNotifier extends Notifier<List<NsfwWatchEntry>> {
  Future<void>? _hydrateFuture;

  @override
  List<NsfwWatchEntry> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(nsfwOnlineStoreProvider).loadLibraryState();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<void> upsertWatchProgress({
    required NsfwVideoSummary summary,
    required String streamLabel,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = state.where((e) => e.key == summary.key).firstOrNull;
    final resolvedDurationMs = durationMs > 0
        ? durationMs
        : (summary.durationSec != null && summary.durationSec! > 0
              ? summary.durationSec! * 1000
              : (existing?.durationMs ?? 0));
    final updated = NsfwWatchEntry(
      sourceId: summary.sourceId,
      itemId: summary.itemId,
      title: summary.title,
      code: summary.code ?? existing?.code,
      coverUrl: summary.bestArtworkUrl ?? existing?.coverUrl,
      detailUrl: summary.detailUrl ?? existing?.detailUrl,
      actors: summary.actors.isNotEmpty
          ? summary.actors
          : (existing?.actors ?? const []),
      tags: summary.tags.isNotEmpty
          ? summary.tags
          : (existing?.tags ?? const []),
      isFavorite: existing?.isFavorite ?? false,
      isWanted: existing?.isWanted ?? false,
      lastStreamLabel: streamLabel,
      lastPositionMs: positionMs,
      durationMs: resolvedDurationMs,
      updatedAtMs: now,
    );
    state = [updated, ...state.where((e) => e.key != summary.key)]
        .take(200)
        .toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveLibraryState(state);
  }

  Future<void> toggleFavorite(NsfwVideoSummary summary) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = state.where((e) => e.key == summary.key).firstOrNull;
    final updated = existing != null
        ? existing.copyWith(isFavorite: !existing.isFavorite, updatedAtMs: now)
        : NsfwWatchEntry(
            sourceId: summary.sourceId,
            itemId: summary.itemId,
            title: summary.title,
            code: summary.code,
            coverUrl: summary.bestArtworkUrl,
            detailUrl: summary.detailUrl,
            actors: summary.actors,
            tags: summary.tags,
            isFavorite: true,
            durationMs: (summary.durationSec ?? 0) * 1000,
            updatedAtMs: now,
          );
    _commitEntry(updated);
    await ref.read(nsfwOnlineStoreProvider).saveLibraryState(state);
  }

  Future<void> toggleWanted(NsfwVideoSummary summary) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = state.where((e) => e.key == summary.key).firstOrNull;
    final updated = existing != null
        ? existing.copyWith(isWanted: !existing.isWanted, updatedAtMs: now)
        : NsfwWatchEntry(
            sourceId: summary.sourceId,
            itemId: summary.itemId,
            title: summary.title,
            code: summary.code,
            coverUrl: summary.bestArtworkUrl,
            detailUrl: summary.detailUrl,
            actors: summary.actors,
            tags: summary.tags,
            isWanted: true,
            durationMs: (summary.durationSec ?? 0) * 1000,
            updatedAtMs: now,
          );
    _commitEntry(updated);
    await ref.read(nsfwOnlineStoreProvider).saveLibraryState(state);
  }

  /// Adds a manual release-code or title entry to the Wanted list.
  Future<void> addWantedCode(String rawInput) async {
    final cleaned = rawInput.trim();
    if (cleaned.isEmpty) return;
    await _ensureHydrated();
    if (!ref.mounted) return;
    final detected = NsfwReleaseCodeDetector.detect(cleaned);
    final normalizedCode = detected ?? cleaned.toUpperCase();
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = NsfwWatchEntry(
      sourceId: 'wanted_manual',
      itemId: normalizedCode.toLowerCase(),
      title: cleaned,
      code: detected ?? cleaned,
      isWanted: true,
      updatedAtMs: now,
    );
    state = [entry, ...state.where((e) => e.key != entry.key)]
        .take(200)
        .toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveLibraryState(state);
  }

  Future<void> removeEntry(String key) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = state.where((e) => e.key != key).toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveLibraryState(state);
  }

  /// Clears watch history entries while keeping Favorites & Wanted intact
  /// unless [includeFavorites] is true (which also wipes isolated downloads,
  /// SurfSave bookmarks/history, and NSFW search history).
  Future<void> clearHistory({bool includeFavorites = false}) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    if (includeFavorites) {
      state = const [];
      ref.read(nsfwOriginCookieJarProvider).clear();
      await ref.read(nsfwDownloadManagerProvider.notifier).clearAllDownloads();
      await ref.read(surfSaveStoreProvider.notifier).clearAll();
      await ref.read(nsfwOnlineSearchHistoryProvider.notifier).clearAll();
      await ref.read(nsfwVaultBoundFoldersProvider.notifier).clearAll();
    } else {
      state = state
          .where((e) => e.isFavorite || e.isWanted)
          .map(
            (e) => e.copyWith(
              clearLastStreamLabel: true,
              lastPositionMs: 0,
            ),
          )
          .toList(growable: false);
      await ref.read(surfSaveStoreProvider.notifier).clearHistory();
    }
    await ref.read(nsfwOnlineStoreProvider).saveLibraryState(state);
  }

  void _commitEntry(NsfwWatchEntry entry) {
    final keep = entry.isFavorite || entry.isWanted || entry.hasWatchHistory;
    if (!keep) {
      state = state.where((e) => e.key != entry.key).toList(growable: false);
    } else {
      state = [entry, ...state.where((e) => e.key != entry.key)]
          .take(200)
          .toList(growable: false);
    }
  }
}

final nsfwOnlineLibraryProvider =
    NotifierProvider<NsfwOnlineLibraryNotifier, List<NsfwWatchEntry>>(
      NsfwOnlineLibraryNotifier.new,
    );

/// Compatibility alias used by `OfficialPluginsHubCard` to clear isolated history.
final nsfwOnlineHistoryProvider = nsfwOnlineLibraryProvider;

/// Manages isolated recent NSFW online search keywords persisted strictly under
/// `<appSupportDir>/fira_nsfw_online/nsfw_search_history.json`.
class NsfwOnlineSearchHistoryNotifier extends Notifier<List<String>> {
  static const int maxKeywords = 12;
  Future<void>? _hydrateFuture;

  @override
  List<String> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(nsfwOnlineStoreProvider).loadSearchHistory();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<void> recordQuery(String rawQuery) async {
    final q = rawQuery.trim();
    if (q.isEmpty) return;
    await _ensureHydrated();
    if (!ref.mounted) return;
    final lower = q.toLowerCase();
    state = [
      q,
      ...state.where((e) => e.toLowerCase() != lower),
    ].take(maxKeywords).toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveSearchHistory(state);
  }

  Future<void> removeQuery(String query) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final lower = query.trim().toLowerCase();
    state = state
        .where((e) => e.toLowerCase() != lower)
        .toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveSearchHistory(state);
  }

  Future<void> clearAll() async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = const [];
    await ref.read(nsfwOnlineStoreProvider).clearSearchHistory();
  }
}

final nsfwOnlineSearchHistoryProvider =
    NotifierProvider<NsfwOnlineSearchHistoryNotifier, List<String>>(
      NsfwOnlineSearchHistoryNotifier.new,
    );
