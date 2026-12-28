// Automatic cross-device HLC sync controller (`v0.2.6`).
//
// Silently runs `FiraCoreService.syncNow()` when cross-device sync is enabled
// and configured, triggered on:
// - App startup (once after core initialization succeeds)
// - App resume (`AppLifecycleState.resumed`)
// - Playback stop / progress save (`VideoPlayerPage` teardown)
//
// Guarded by a non-overlapping mutex, configurable cooldown (default 30s),
// and persisted `sync.auto_sync` toggle (default ON when sync is enabled).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import 'scrobbler_settings_card.dart';

/// Minimum cooldown between consecutive automatic sync attempts.
final autoSyncCooldownProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// Clock provider for deterministic cooldown testing.
final autoSyncClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Periodic background sync interval (used by `FiraAppShell` when active).
final autoSyncPeriodicIntervalProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 15),
);

@immutable
class AutoSyncState {
  const AutoSyncState({
    this.autoSyncEnabled = true,
    this.syncing = false,
    this.syncingTraktPlayback = false,
    this.lastAutoSyncAt,
    this.lastReport,
    this.lastTrigger,
    this.lastError,
    this.lastTraktSyncAt,
    this.lastTraktPlaybackReport,
    this.lastTraktError,
  });

  final bool autoSyncEnabled;
  final bool syncing;
  final bool syncingTraktPlayback;
  final DateTime? lastAutoSyncAt;
  final FiraSyncReport? lastReport;
  final String? lastTrigger;
  final String? lastError;
  final DateTime? lastTraktSyncAt;
  final FiraTraktPlaybackSyncReport? lastTraktPlaybackReport;
  final String? lastTraktError;

  AutoSyncState copyWith({
    bool? autoSyncEnabled,
    bool? syncing,
    bool? syncingTraktPlayback,
    DateTime? lastAutoSyncAt,
    FiraSyncReport? lastReport,
    String? lastTrigger,
    String? lastError,
    bool clearError = false,
    DateTime? lastTraktSyncAt,
    FiraTraktPlaybackSyncReport? lastTraktPlaybackReport,
    String? lastTraktError,
    bool clearTraktError = false,
  }) => AutoSyncState(
    autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
    syncing: syncing ?? this.syncing,
    syncingTraktPlayback: syncingTraktPlayback ?? this.syncingTraktPlayback,
    lastAutoSyncAt: lastAutoSyncAt ?? this.lastAutoSyncAt,
    lastReport: lastReport ?? this.lastReport,
    lastTrigger: lastTrigger ?? this.lastTrigger,
    lastError: clearError ? null : (lastError ?? this.lastError),
    lastTraktSyncAt: lastTraktSyncAt ?? this.lastTraktSyncAt,
    lastTraktPlaybackReport:
        lastTraktPlaybackReport ?? this.lastTraktPlaybackReport,
    lastTraktError: clearTraktError
        ? null
        : (lastTraktError ?? this.lastTraktError),
  );
}

final autoSyncControllerProvider =
    NotifierProvider<AutoSyncController, AutoSyncState>(
      AutoSyncController.new,
    );

class AutoSyncController extends Notifier<AutoSyncState> {
  static const String settingKey = 'sync.auto_sync';

  bool _hydrated = false;
  Future<void>? _hydrateFuture;
  bool _startupTriggered = false;
  bool _running = false;
  DateTime? _lastAttemptAt;
  Timer? _periodicTimer;

  @override
  AutoSyncState build() {
    _hydrated = false;
    _hydrateFuture = null;
    _startupTriggered = false;
    _running = false;
    _lastAttemptAt = null;
    _periodicTimer?.cancel();
    _periodicTimer = null;
    ref.onDispose(() {
      _periodicTimer?.cancel();
      _periodicTimer = null;
    });
    _hydrateFuture = _hydrate();
    return const AutoSyncState();
  }

  /// Starts periodic background sync (HLC + Trakt `/sync/playback`) at
  /// [autoSyncPeriodicIntervalProvider] cadence. Safe to call repeatedly.
  void startPeriodicSync() {
    if (_periodicTimer != null) return;
    final interval = ref.read(autoSyncPeriodicIntervalProvider);
    _periodicTimer = Timer.periodic(interval, (_) {
      unawaited(triggerAutoSync(reason: 'periodic'));
    });
  }

  /// Stops any active periodic background sync timer.
  void stopPeriodicSync() {
    _periodicTimer?.cancel();
    _periodicTimer = null;
  }

  Future<bool> _isTraktConnected() async {
    try {
      await ref.read(scrobblerSettingsProvider.notifier).ensureHydrated();
      if (!ref.mounted) return false;
      return ref.read(scrobblerSettingsProvider).hasTraktAccessToken;
    } catch (_) {
      return false;
    }
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      if (!ref.mounted) return;
      if (saved == 'false' || saved == '0') {
        state = state.copyWith(autoSyncEnabled: false);
      } else if (saved == 'true' || saved == '1') {
        state = state.copyWith(autoSyncEnabled: true);
      }
    } catch (_) {
      // Swallow errors in fallback/stub mode.
    } finally {
      _hydrated = true;
    }
  }

  Future<void> setAutoSyncEnabled(bool enabled) async {
    _hydrated = true;
    if (!ref.mounted) return;
    state = state.copyWith(autoSyncEnabled: enabled);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(settingKey, enabled ? 'true' : 'false');
    } catch (_) {}
  }

  static bool _isSyncConfigured(FiraSyncConfig cfg) {
    if (!cfg.enabled) return false;
    if (cfg.channel == 'http') {
      return cfg.httpUrl.trim().isNotEmpty;
    }
    return cfg.sourceId != null;
  }

  static String _cleanError(Object e) {
    final raw = e.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  /// Triggers a silent background sync if enabled, configured (HLC sync and/or
  /// Trakt OAuth connected), idle, and past cooldown. Never throws; returns
  /// `true` when at least one configured sync target succeeded.
  Future<bool> triggerAutoSync({
    required String reason,
    bool bypassCooldown = false,
  }) async {
    if (_running) return false;
    if (!_hydrated && _hydrateFuture != null) {
      try {
        await _hydrateFuture;
      } catch (_) {}
    }
    if (!ref.mounted || !state.autoSyncEnabled) return false;

    final clock = ref.read(autoSyncClockProvider);
    final cooldown = ref.read(autoSyncCooldownProvider);
    final now = clock();
    if (!bypassCooldown &&
        _lastAttemptAt != null &&
        now.difference(_lastAttemptAt!) < cooldown) {
      return false;
    }

    _running = true;
    try {
      final core = ref.read(firaCoreProvider);
      FiraSyncConfig? cfg;
      try {
        cfg = await core.getSyncConfig();
      } catch (_) {
        cfg = null;
      }
      if (!ref.mounted) return false;
      final hlcConfigured = cfg != null && _isSyncConfigured(cfg);
      final traktConnected = await _isTraktConnected();
      if (!ref.mounted) return false;
      if (!hlcConfigured && !traktConnected) {
        return false;
      }

      state = state.copyWith(
        syncing: true,
        syncingTraktPlayback: traktConnected,
        clearError: hlcConfigured,
        clearTraktError: traktConnected,
      );
      _lastAttemptAt = clock();

      var anySucceeded = false;
      var shouldRefreshLibrary = false;

      if (hlcConfigured) {
        try {
          final report = await core.syncNow();
          if (!ref.mounted) return false;
          final finishedAt = clock();
          _lastAttemptAt = finishedAt;
          state = state.copyWith(
            lastAutoSyncAt: finishedAt,
            lastReport: report,
            lastTrigger: reason,
            clearError: true,
          );
          if (report.applied > 0 || report.pulled > 0) {
            shouldRefreshLibrary = true;
          }
          anySucceeded = true;
        } catch (e) {
          if (!ref.mounted) return false;
          _lastAttemptAt = clock();
          state = state.copyWith(
            lastTrigger: reason,
            lastError: _cleanError(e),
          );
        }
      }

      if (traktConnected) {
        try {
          final traktReport = await core.traktSyncPlaybackProgress();
          if (!ref.mounted) return false;
          final finishedAt = clock();
          _lastAttemptAt = finishedAt;
          state = state.copyWith(
            lastTraktSyncAt: finishedAt,
            lastTraktPlaybackReport: traktReport,
            lastTrigger: reason,
            clearTraktError: true,
          );
          if (traktReport.updated > 0) {
            shouldRefreshLibrary = true;
          }
          anySucceeded = true;
        } catch (e) {
          if (!ref.mounted) return false;
          _lastAttemptAt = clock();
          state = state.copyWith(
            lastTrigger: reason,
            lastTraktError: _cleanError(e),
          );
        }
      }

      if (ref.mounted) {
        state = state.copyWith(syncing: false, syncingTraktPlayback: false);
      }
      if (shouldRefreshLibrary && ref.mounted) {
        try {
          ref.read(libraryRefreshTickProvider.notifier).bump();
          ref.invalidate(continueWatchingProvider);
        } catch (_) {}
      }
      return anySucceeded;
    } finally {
      if (ref.mounted) {
        state = state.copyWith(syncing: false, syncingTraktPlayback: false);
      }
      _running = false;
    }
  }

  /// Manually syncs Trakt `/sync/playback` resume progress right now (bypasses
  /// auto-sync cooldown) and updates [AutoSyncState] with the result or error.
  Future<FiraTraktPlaybackSyncReport> syncTraktPlaybackNow({int? limit}) async {
    if (state.syncingTraktPlayback) {
      return state.lastTraktPlaybackReport ??
          const FiraTraktPlaybackSyncReport(
            pulled: 0,
            matched: 0,
            updated: 0,
            skipped: 0,
          );
    }
    final clock = ref.read(autoSyncClockProvider);
    state = state.copyWith(
      syncingTraktPlayback: true,
      clearTraktError: true,
    );
    try {
      final report = await ref
          .read(firaCoreProvider)
          .traktSyncPlaybackProgress(limit: limit);
      if (ref.mounted) {
        state = state.copyWith(
          syncingTraktPlayback: false,
          lastTraktSyncAt: clock(),
          lastTraktPlaybackReport: report,
          clearTraktError: true,
        );
        if (report.updated > 0) {
          try {
            ref.read(libraryRefreshTickProvider.notifier).bump();
            ref.invalidate(continueWatchingProvider);
          } catch (_) {}
        }
      }
      return report;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(
          syncingTraktPlayback: false,
          lastTraktError: _cleanError(e),
        );
      }
      rethrow;
    }
  }

  /// Runs startup auto-sync at most once per app lifecycle.
  Future<bool> onCoreReady() async {
    if (_startupTriggered) return false;
    _startupTriggered = true;
    return triggerAutoSync(reason: 'startup');
  }

  /// Runs auto-sync when app returns to foreground.
  void onAppResumed() {
    unawaited(triggerAutoSync(reason: 'resume'));
  }

  /// Runs auto-sync after video playback stops and saves progress.
  void onPlaybackStopped() {
    unawaited(triggerAutoSync(reason: 'playback_stop'));
  }
}
