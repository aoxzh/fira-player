// Isolated persistence for SurfSave private bookmarks, history, and preferences.
// Stored strictly inside `<appSupportDir>/fira_nsfw_online/surfsave_state.json`
// with ZERO pre-populated adult sites and automatically wiped on Vault Clear.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'nsfw_online_store.dart';

@immutable
class SurfSaveBookmark {
  const SurfSaveBookmark({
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

  factory SurfSaveBookmark.fromJson(Map<String, dynamic> json) =>
      SurfSaveBookmark(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class SurfSaveHistoryEntry {
  const SurfSaveHistoryEntry({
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

  factory SurfSaveHistoryEntry.fromJson(Map<String, dynamic> json) =>
      SurfSaveHistoryEntry(
        url: json['url']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        visitedAtMs: (json['visitedAtMs'] as num?)?.toInt() ?? 0,
        detectedCount: (json['detectedCount'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class SurfSaveState {
  const SurfSaveState({
    this.bookmarks = const [],
    this.history = const [],
    this.adBlockEnabled = true,
    this.desktopUserAgent = true,
  });

  final List<SurfSaveBookmark> bookmarks;
  final List<SurfSaveHistoryEntry> history;
  final bool adBlockEnabled;
  final bool desktopUserAgent;

  bool isBookmarked(String url) {
    final clean = url.trim().toLowerCase();
    return bookmarks.any((b) => b.url.trim().toLowerCase() == clean);
  }

  SurfSaveState copyWith({
    List<SurfSaveBookmark>? bookmarks,
    List<SurfSaveHistoryEntry>? history,
    bool? adBlockEnabled,
    bool? desktopUserAgent,
  }) => SurfSaveState(
    bookmarks: bookmarks ?? this.bookmarks,
    history: history ?? this.history,
    adBlockEnabled: adBlockEnabled ?? this.adBlockEnabled,
    desktopUserAgent: desktopUserAgent ?? this.desktopUserAgent,
  );
}

class SurfSaveStoreNotifier extends Notifier<SurfSaveState> {
  static const String _fileName = 'surfsave_state.json';
  bool _loaded = false;

  @override
  SurfSaveState build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return const SurfSaveState();
  }

  Future<void> _hydrate() async {
    try {
      final file = await ref.read(nsfwOnlineStoreProvider).stateFile(_fileName);
      if (file == null || !await file.exists()) return;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return;
      final bookmarks = <SurfSaveBookmark>[];
      if (raw['bookmarks'] is List) {
        for (final item in raw['bookmarks'] as List) {
          if (item is Map) {
            final bm = SurfSaveBookmark.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (bm.url.isNotEmpty) bookmarks.add(bm);
          }
        }
      }
      final history = <SurfSaveHistoryEntry>[];
      if (raw['history'] is List) {
        for (final item in raw['history'] as List) {
          if (item is Map) {
            final h = SurfSaveHistoryEntry.fromJson(
              Map<String, dynamic>.from(item),
            );
            if (h.url.isNotEmpty) history.add(h);
          }
        }
      }
      state = SurfSaveState(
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

  Future<void> _persist() async {
    try {
      final file = await ref.read(nsfwOnlineStoreProvider).stateFile(_fileName);
      if (file == null) return;
      await file.parent.create(recursive: true);
      final payload = {
        'bookmarks': [for (final b in state.bookmarks) b.toJson()],
        'history': [for (final h in state.history.take(50)) h.toJson()],
        'adBlockEnabled': state.adBlockEnabled,
        'desktopUserAgent': state.desktopUserAgent,
      };
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> toggleBookmark({required String url, required String title}) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;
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
      final bm = SurfSaveBookmark(
        id: 'bm_$now',
        title: title.trim().isNotEmpty ? title.trim() : cleanUrl,
        url: cleanUrl,
        createdAtMs: now,
      );
      state = state.copyWith(bookmarks: [bm, ...state.bookmarks]);
    }
    await _persist();
  }

  Future<void> removeBookmark(String id) async {
    state = state.copyWith(
      bookmarks: [
        for (final b in state.bookmarks)
          if (b.id != id) b,
      ],
    );
    await _persist();
  }

  Future<void> recordVisit({
    required String url,
    required String title,
    int detectedCount = 0,
  }) async {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;
    final lower = cleanUrl.toLowerCase();
    final entry = SurfSaveHistoryEntry(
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
    await _persist();
  }

  Future<void> clearHistory() async {
    state = state.copyWith(history: const []);
    await _persist();
  }

  Future<void> setAdBlock(bool enabled) async {
    state = state.copyWith(adBlockEnabled: enabled);
    await _persist();
  }

  Future<void> setDesktopUserAgent(bool desktop) async {
    state = state.copyWith(desktopUserAgent: desktop);
    await _persist();
  }
}

final surfSaveStoreProvider =
    NotifierProvider<SurfSaveStoreNotifier, SurfSaveState>(
      SurfSaveStoreNotifier.new,
    );
