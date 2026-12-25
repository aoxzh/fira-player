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

/// Minimum cooldown between consecutive automatic sync attempts.
final autoSyncCooldownProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// Clock provider for deterministic cooldown testing.
final autoSyncClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

@immutable
class AutoSyncState {
  const AutoSyncState({
    this.autoSyncEnabled = true,
    this.syncing = false,
    this.lastAutoSyncAt,
    this.lastReport,
    this.lastTrigger,
    this.lastError,
  });

  final bool autoSyncEnabled;
  final bool syncing;
  final DateTime? lastAutoSyncAt;
  final FiraSyncReport? lastReport;
  final String? lastTrigger;
  final String? lastError;

  AutoSyncState copyWith({
    bool? autoSyncEnabled,
    bool? syncing,
    DateTime? lastAutoSyncAt,
    FiraSyncReport? lastReport,
    String? lastTrigger,
    String? lastError,
    bool clearError = false,
  }) => AutoSyncState(
    autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
    syncing: syncing ?? this.syncing,
    lastAutoSyncAt: lastAutoSyncAt ?? this.lastAutoSyncAt,
    lastReport: lastReport ?? this.lastReport,
    lastTrigger: lastTrigger ?? this.lastTrigger,
    lastError: clearError ? null : (lastError ?? this.lastError),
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

  @override
  AutoSyncState build() {
    _hydrated = false;
    _hydrateFuture = null;
    _startupTriggered = false;
    _running = false;
    _lastAttemptAt = null;
    _hydrateFuture = _hydrate();
    return const AutoSyncState();
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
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

  /// Triggers a silent background sync if enabled, configured, idle, and past
  /// cooldown. Never throws; returns `true` only when `syncNow()` succeeded.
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
    if (!state.autoSyncEnabled) return false;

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
      final cfg = await core.getSyncConfig();
      if (!_isSyncConfigured(cfg)) {
        return false;
      }

      state = state.copyWith(syncing: true, clearError: true);
      _lastAttemptAt = clock();
      final report = await core.syncNow();
      final finishedAt = clock();
      _lastAttemptAt = finishedAt;
      state = state.copyWith(
        syncing: false,
        lastAutoSyncAt: finishedAt,
        lastReport: report,
        lastTrigger: reason,
        clearError: true,
      );
      if (report.applied > 0 || report.pulled > 0) {
        try {
          ref.read(libraryRefreshTickProvider.notifier).bump();
        } catch (_) {}
      }
      return true;
    } catch (e) {
      _lastAttemptAt = clock();
      state = state.copyWith(
        syncing: false,
        lastTrigger: reason,
        lastError: _cleanError(e),
      );
      return false;
    } finally {
      _running = false;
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
