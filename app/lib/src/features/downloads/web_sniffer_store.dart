// Reusable persistence base for Web Sniffer bookmarks, recent pages, and prefs,
// plus the general Offline Web Downloads storage namespace (`fira_offline_web/`).
//
// Privacy isolation:
// - General Offline Downloads persists under `<appSupportDir>/fira_offline_web/`
//   (`sniffer_state.json`, `web_downloads_state.json`, `downloads/`).
// - NSFW SurfSave subclasses [WebSnifferStoreNotifierBase] pointing strictly at
//   `<appSupportDir>/fira_nsfw_online/surfsave_state.json`, keeping general and
//   private sessions/bookmarks/cookies/files 100% separated.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'web_video_sniffer_session.dart';

/// Directory name under `<appSupportDir>` for general Offline Web Downloads & Sniffer.
const String kOfflineWebDataDirName = 'fira_offline_web';

@immutable
class WebSnifferBookmark {
  const WebSnifferBookmark({
    required this.id,
    required this.title,
    required this.url,
    required this.createdAtMs,
  });

  final String id;
  final String title;
  final String url;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'createdAtMs': createdAtMs,
  };

  factory WebSnifferBookmark.fromJson(Map<String, dynamic> json) =>
      WebSnifferBookmark(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class WebSnifferHistoryEntry {
  const WebSnifferHistoryEntry({
    required this.url,
    required this.title,
    required this.visitedAtMs,
    this.detectedCount = 0,
  });

  final String url;
  final String title;
  final int visitedAtMs;
  final int detectedCount;

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': title,
    'visitedAtMs': visitedAtMs,
    'detectedCount': detectedCount,
  };

  factory WebSnifferHistoryEntry.fromJson(Map<String, dynamic> json) =>
      WebSnifferHistoryEntry(
        url: json['url']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        visitedAtMs: (json['visitedAtMs'] as num?)?.toInt() ?? 0,
        detectedCount: (json['detectedCount'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class WebSnifferState {
  const WebSnifferState({
    this.bookmarks = const [],
    this.history = const [],
    this.adBlockEnabled = true,
    this.desktopUserAgent = true,
  });

  final List<WebSnifferBookmark> bookmarks;
  final List<WebSnifferHistoryEntry> history;
  final bool adBlockEnabled;
  final bool desktopUserAgent;

  bool isBookmarked(String url) {
    final clean = url.trim().toLowerCase();
    return bookmarks.any((b) => b.url.trim().toLowerCase() == clean);
  }

  WebSnifferState copyWith({
    List<WebSnifferBookmark>? bookmarks,
    List<WebSnifferHistoryEntry>? history,
    bool? adBlockEnabled,
    bool? desktopUserAgent,
  }) => WebSnifferState(
    bookmarks: bookmarks ?? this.bookmarks,
    history: history ?? this.history,
    adBlockEnabled: adBlockEnabled ?? this.adBlockEnabled,
    desktopUserAgent: desktopUserAgent ?? this.desktopUserAgent,
  );
}

/// Atomic local storage under `<appSupportDir>/fira_offline_web/` for general
/// Offline Downloads Web Sniffer bookmarks, history, and downloaded web videos.
class OfflineWebLocalStore {
  const OfflineWebLocalStore({this.overrideDir, this.memoryOnly = false});

  final Directory? overrideDir;
  final bool memoryOnly;

  Future<File?> stateFile(String name) async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory(
        '${root.path}${Platform.pathSeparator}$kOfflineWebDataDirName',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$name');
    } catch (_) {
      return null;
    }
  }

  Future<Directory?> downloadsDirectory() async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory(
        '${root.path}${Platform.pathSeparator}$kOfflineWebDataDirName${Platform.pathSeparator}downloads',
      );
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }
}

/// Shared Riverpod Notifier base managing Web Sniffer bookmarks, history,
/// AdBlock & Desktop UA preferences with race-safe generation persistence.
abstract class WebSnifferStoreNotifierBase extends Notifier<WebSnifferState> {
  int _mutationGeneration = 0;

  /// Storage filename (e.g. `sniffer_state.json` or `surfsave_state.json`).
  String get stateFileName;

  /// Resolves the backing JSON state file for this namespace.
  Future<File?> resolveStateFile(String fileName);

  @override
  WebSnifferState build() {
    final gen = ++_mutationGeneration;
    unawaited(_hydrate(gen));
    return const WebSnifferState();
  }

  Future<void> _hydrate(int expectedGeneration) async {
    try {
      final file = await resolveStateFile(stateFileName);
      if (!ref.mounted || _mutationGeneration != expectedGeneration) return;
      if (file == null || !file.existsSync()) return;
      final rawText = file.readAsStringSync();
      if (!ref.mounted || _mutationGeneration != expectedGeneration) return;
      final raw = jsonDecode(rawText);
      if (raw is! Map) return;
      final bookmarks = <WebSnifferBookmark>[];
      if (raw['bookmarks'] is List) {
        for (final item in raw['bookmarks'] as List) {
          if (item is Map) {
            final bm = WebSnifferBookmark.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (bm.url.isNotEmpty) bookmarks.add(bm);
          }
        }
      }
      final history = <WebSnifferHistoryEntry>[];
      if (raw['history'] is List) {
        for (final item in raw['history'] as List) {
          if (item is Map) {
            final h = WebSnifferHistoryEntry.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (h.url.isNotEmpty) history.add(h);
          }
        }
      }
      if (!ref.mounted || _mutationGeneration != expectedGeneration) return;
      state = WebSnifferState(
        bookmarks: bookmarks,
        history: history,
        adBlockEnabled: raw['adBlockEnabled'] is bool
            ? raw['adBlockEnabled'] as bool
            : true,
        desktopUserAgent: raw['desktopUserAgent'] is bool
            ? raw['desktopUserAgent'] as bool
            : true,
      );
    } catch (_) {}
  }

  Future<void> _persist(int expectedGeneration) async {
    final snapshot = state;
    try {
      final file = await resolveStateFile(stateFileName);
      if (file == null ||
          !ref.mounted ||
          _mutationGeneration != expectedGeneration) {
        return;
      }
      if (!file.parent.existsSync()) {
        file.parent.createSync(recursive: true);
      }
      final payload = {
        'bookmarks': [for (final b in snapshot.bookmarks) b.toJson()],
        'history': [for (final h in snapshot.history.take(50)) h.toJson()],
        'adBlockEnabled': snapshot.adBlockEnabled,
        'desktopUserAgent': snapshot.desktopUserAgent,
      };
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(payload), flush: true);
      tmp.renameSync(file.path);
    } catch (_) {}
  }

  Future<void> toggleBookmark({
    required String url,
    required String title,
  }) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;
    final gen = ++_mutationGeneration;
    final lower = cleanUrl.toLowerCase();
    final exists = state.bookmarks.any((b) => b.url.toLowerCase() == lower);
    if (exists) {
      state = state.copyWith(
        bookmarks: [
          for (final b in state.bookmarks)
            if (b.url.toLowerCase() != lower) b,
        ],
      );
    } else {
      final now = DateTime.now().millisecondsSinceEpoch;
      final bm = WebSnifferBookmark(
        id: 'bm_$now',
        title: title.trim().isNotEmpty ? title.trim() : cleanUrl,
        url: cleanUrl,
        createdAtMs: now,
      );
      state = state.copyWith(bookmarks: [bm, ...state.bookmarks]);
    }
    await _persist(gen);
  }

  Future<void> removeBookmark(String id) async {
    final gen = ++_mutationGeneration;
    state = state.copyWith(
      bookmarks: [
        for (final b in state.bookmarks)
          if (b.id != id) b,
      ],
    );
    await _persist(gen);
  }

  Future<void> recordVisit({
    required String url,
    required String title,
    int detectedCount = 0,
  }) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;
    final gen = ++_mutationGeneration;
    final lower = cleanUrl.toLowerCase();
    final entry = WebSnifferHistoryEntry(
      url: cleanUrl,
      title: title.trim().isNotEmpty ? title.trim() : cleanUrl,
      visitedAtMs: DateTime.now().millisecondsSinceEpoch,
      detectedCount: detectedCount,
    );
    final next = [
      entry,
      for (final h in state.history)
        if (h.url.toLowerCase() != lower) h,
    ].take(50).toList(growable: false);
    state = state.copyWith(history: next);
    await _persist(gen);
  }

  Future<void> clearHistory() async {
    final gen = ++_mutationGeneration;
    state = state.copyWith(history: const []);
    await _persist(gen);
  }

  Future<void> clearAll() async {
    ++_mutationGeneration;
    state = const WebSnifferState();
    try {
      final file = await resolveStateFile(stateFileName);
      if (file != null && file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  Future<void> setAdBlock(bool enabled) async {
    final gen = ++_mutationGeneration;
    state = state.copyWith(adBlockEnabled: enabled);
    await _persist(gen);
  }

  Future<void> setDesktopUserAgent(bool desktop) async {
    final gen = ++_mutationGeneration;
    state = state.copyWith(desktopUserAgent: desktop);
    await _persist(gen);
  }
}

/// General Offline Web local store provider (`<appSupportDir>/fira_offline_web/`).
final offlineWebStoreProvider = Provider<OfflineWebLocalStore>(
  (_) => const OfflineWebLocalStore(),
);

/// General in-memory origin-scoped cookie jar for Offline Downloads Web Sniffer
/// (strictly separated from `nsfwOriginCookieJarProvider`).
final offlineWebOriginCookieJarProvider = Provider<WebOriginCookieJar>(
  (_) => WebOriginCookieJar(),
);

class OfflineWebSnifferStoreNotifier extends WebSnifferStoreNotifierBase {
  @override
  String get stateFileName => 'sniffer_state.json';

  @override
  Future<File?> resolveStateFile(String fileName) =>
      ref.read(offlineWebStoreProvider).stateFile(fileName);
}

final offlineWebSnifferStoreProvider =
    NotifierProvider<OfflineWebSnifferStoreNotifier, WebSnifferState>(
      OfflineWebSnifferStoreNotifier.new,
    );
