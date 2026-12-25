// Isolated Kazumi-compatible online NSFW rule store, watchlist, and playback
// history under `<appSupportDir>/fira_nsfw_online/`.
//
// Compliance & Privacy:
// - ZERO adult websites, third-party URLs, or NSFW rules are bundled.
// - Stored in a dedicated directory and dedicated Riverpod providers so online
//   NSFW rules, favorites, and watch history NEVER leak into the Anime tab
//   (`fira_kazumi/`) or standard media library.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../anime/kazumi_rule_service.dart';

export '../anime/kazumi_models.dart';
export '../anime/kazumi_rule_service.dart'
    show
        KazumiHttpFetcher,
        KazumiRuleEngine,
        KazumiSyncProgressCallback,
        classifyKazumiFailure,
        encodeKazumiRuleBase64,
        formatKazumiFailureLabel,
        parseKazumiRulesJson;

/// Local JSON persistence helper strictly isolated under `<appSupportDir>/fira_nsfw_online/`.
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

  Future<List<KazumiRuleModel>> loadRules() async {
    try {
      final f = await _file('nsfw_rules.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(KazumiRuleModel.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveRules(List<KazumiRuleModel> rules) async {
    try {
      final f = await _file('nsfw_rules.json');
      if (f == null) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          rules.map((r) => r.toJson()).toList(growable: false),
        ),
        flush: true,
      );
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  Future<List<KazumiWatchRecord>> loadHistory() async {
    try {
      final f = await _file('nsfw_history.json');
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(KazumiWatchRecord.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveHistory(List<KazumiWatchRecord> items) async {
    try {
      final f = await _file('nsfw_history.json');
      if (f == null) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(
        jsonEncode(items.map((r) => r.toJson()).toList(growable: false)),
        flush: true,
      );
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  /// Loads isolated NSFW online search history strictly from `<appSupportDir>/fira_nsfw_online/`.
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

  /// Atomically persists isolated NSFW online search history under `fira_nsfw_online/`.
  Future<void> saveSearchHistory(List<String> keywords) async {
    try {
      final f = await _file('nsfw_search_history.json');
      if (f == null) return;
      if (keywords.isEmpty) {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(keywords), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  /// Removes isolated NSFW search history file (called on vault reset / clear).
  Future<void> clearSearchHistory() async {
    try {
      final f = await _file('nsfw_search_history.json');
      if (f != null && f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {}
  }
}

/// Isolated local store provider for Online NSFW rules & history.
final nsfwOnlineStoreProvider = Provider<NsfwOnlineLocalStore>(
  (_) => const NsfwOnlineLocalStore(),
);

/// Isolated Kazumi rule engine instance for Online NSFW playback & search.
final nsfwOnlineEngineProvider = Provider<KazumiRuleEngine>(
  (_) => const KazumiRuleEngine(),
);

/// Manages user-supplied Kazumi-compatible NSFW rules (isolated from Anime rules).
class NsfwOnlineRulesNotifier extends Notifier<List<KazumiRuleModel>> {
  Future<void>? _hydrateFuture;

  @override
  List<KazumiRuleModel> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(nsfwOnlineStoreProvider).loadRules();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  /// Imports one or more Kazumi-compatible rules from raw JSON or Base64 share string.
  Future<int> importFromJsonString(String rawJson) =>
      _mergeRules(parseKazumiRulesJson(rawJson));

  /// Imports a single rule JSON or `index.json` subscription URL.
  Future<int> importFromUrl(
    String url, {
    KazumiSyncProgressCallback? onProgress,
  }) async => _mergeRules(
    await ref
        .read(nsfwOnlineEngineProvider)
        .fetchRulesFromUrl(url, onProgress: onProgress),
  );

  Future<int> _mergeRules(List<KazumiRuleModel> incoming) async {
    await _ensureHydrated();
    if (!ref.mounted) return 0;
    final byName = <String, KazumiRuleModel>{for (final r in state) r.name: r};
    for (final r in incoming) {
      byName[r.name] = r;
    }
    state = byName.values.toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveRules(state);
    return incoming.length;
  }

  Future<void> toggleEnabled(String name, bool enabled) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = [
      for (final r in state) r.name == name ? r.copyWith(enabled: enabled) : r,
    ];
    await ref.read(nsfwOnlineStoreProvider).saveRules(state);
  }

  Future<void> deleteRule(String name) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = state.where((r) => r.name != name).toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveRules(state);
  }

  String exportRuleJson(KazumiRuleModel rule) =>
      const JsonEncoder.withIndent('  ').convert(
        rule.toJson(includeLocalEnabled: false),
      );

  String exportRuleBase64(KazumiRuleModel rule) => encodeKazumiRuleBase64(rule);
}

final nsfwOnlineRulesProvider =
    NotifierProvider<NsfwOnlineRulesNotifier, List<KazumiRuleModel>>(
      NsfwOnlineRulesNotifier.new,
    );

/// Manages isolated online NSFW favorites & playback resume history.
class NsfwOnlineHistoryNotifier extends Notifier<List<KazumiWatchRecord>> {
  Future<void>? _hydrateFuture;

  @override
  List<KazumiWatchRecord> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await ref.read(nsfwOnlineStoreProvider).loadHistory();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) state = loaded;
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<void> upsertWatchProgress({
    required String ruleName,
    required String title,
    required String detailUrl,
    String? coverUrl,
    required int roadIndex,
    required int episodeIndex,
    required String episodeName,
    int positionMs = 0,
  }) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '$ruleName::$detailUrl';
    final existing = state.where((e) => e.key == key).firstOrNull;
    final updated = KazumiWatchRecord(
      ruleName: ruleName,
      title: title,
      detailUrl: detailUrl,
      coverUrl: coverUrl ?? existing?.coverUrl,
      isFavorite: existing?.isFavorite ?? false,
      watchStatus: existing?.watchStatus ?? KazumiWatchStatus.watching,
      lastRoadIndex: roadIndex,
      lastEpisodeIndex: episodeIndex,
      lastEpisodeName: episodeName,
      lastPositionMs: positionMs,
      updatedAtMs: now,
    );
    state = [updated, ...state.where((e) => e.key != key)]
        .take(100)
        .toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveHistory(state);
  }

  Future<void> toggleFavorite({
    required String ruleName,
    required String title,
    required String detailUrl,
    String? coverUrl,
  }) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '$ruleName::$detailUrl';
    final existing = state.where((e) => e.key == key).firstOrNull;
    final updated = existing != null
        ? existing.copyWith(isFavorite: !existing.isFavorite, updatedAtMs: now)
        : KazumiWatchRecord(
            ruleName: ruleName,
            title: title,
            detailUrl: detailUrl,
            coverUrl: coverUrl,
            isFavorite: true,
            updatedAtMs: now,
          );
    state = [updated, ...state.where((e) => e.key != key)]
        .take(100)
        .toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveHistory(state);
  }

  Future<void> setWatchStatus({
    required String ruleName,
    required String title,
    required String detailUrl,
    required KazumiWatchStatus status,
    String? coverUrl,
  }) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '$ruleName::$detailUrl';
    final existing = state.where((e) => e.key == key).firstOrNull;
    final updated = existing != null
        ? existing.copyWith(
            isFavorite: true,
            watchStatus: status,
            updatedAtMs: now,
          )
        : KazumiWatchRecord(
            ruleName: ruleName,
            title: title,
            detailUrl: detailUrl,
            coverUrl: coverUrl,
            isFavorite: true,
            watchStatus: status,
            updatedAtMs: now,
          );
    state = [updated, ...state.where((e) => e.key != key)]
        .take(100)
        .toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveHistory(state);
  }

  Future<void> removeRecord(String key) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = state.where((e) => e.key != key).toList(growable: false);
    await ref.read(nsfwOnlineStoreProvider).saveHistory(state);
  }

  /// Clears watch history entries while keeping favorites intact unless [includeFavorites] is true.
  Future<void> clearHistory({bool includeFavorites = false}) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    if (includeFavorites) {
      state = const [];
    } else {
      state = state
          .where((e) => e.isFavorite)
          .map(
            (e) => e.copyWith(
              lastRoadIndex: 0,
              lastEpisodeIndex: 0,
              lastEpisodeName: '',
              lastPositionMs: 0,
            ),
          )
          .toList(growable: false);
    }
    await ref.read(nsfwOnlineStoreProvider).saveHistory(state);
  }
}

final nsfwOnlineHistoryProvider =
    NotifierProvider<NsfwOnlineHistoryNotifier, List<KazumiWatchRecord>>(
      NsfwOnlineHistoryNotifier.new,
    );

/// Manages isolated recent NSFW online search keywords persisted strictly under
/// `<appSupportDir>/fira_nsfw_online/nsfw_search_history.json` (never shared
/// with standard SearchPage or Anime history).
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
