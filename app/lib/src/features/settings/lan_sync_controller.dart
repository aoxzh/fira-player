// Zero-Config P2P LAN Watch-Progress Sync Riverpod controller (`v0.4.4`).
//
// Communicates exclusively with `fira-core`'s zero-FRB JSON RPC channels:
// - Query:  `__fira_query__:lan_sync:status`
// - Config: `__fira_cmd__:lan_sync:configure` -> `{"enabled": bool}`
// - Sync:   `__fira_cmd__:lan_sync:sync_now` -> `__fira_cmd_result__:lan_sync:sync_now`

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../platform/lan_discovery_lock.dart';

/// Zero-FRB query key for live LAN sync status.
const String kLanSyncStatusQuery = '__fira_query__:lan_sync:status';

/// Zero-FRB command key to enable/disable LAN sync.
const String kLanSyncConfigureCmd = '__fira_cmd__:lan_sync:configure';

/// Zero-FRB command key to trigger an immediate LAN sync round.
const String kLanSyncSyncNowCmd = '__fira_cmd__:lan_sync:sync_now';

/// Zero-FRB result key populated after [kLanSyncSyncNowCmd] completes.
const String kLanSyncSyncNowResultKey = '__fira_cmd_result__:lan_sync:sync_now';

/// Polling cadence while LAN sync UI is mounted and observing peers.
final lanSyncPollIntervalProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 5),
);

/// Debounce window for automatic LAN sync triggered when playback exits.
final lanSyncPlaybackDebounceProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// Discovered LAN peer summary.
@immutable
class LanSyncPeer {
  const LanSyncPeer({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.host,
    required this.lastSeenMs,
    this.lastSyncMs,
  });

  final String deviceId;
  final String name;
  final String platform;
  final String host;
  final int lastSeenMs;
  final int? lastSyncMs;

  factory LanSyncPeer.fromJson(Map<String, dynamic> json) => LanSyncPeer(
    deviceId: (json['device_id'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    platform: (json['platform'] ?? 'unknown').toString(),
    host: (json['host'] ?? '').toString(),
    lastSeenMs: _asInt(json['last_seen_ms']) ?? 0,
    lastSyncMs: _asInt(json['last_sync_ms']),
  );
}

/// Live status snapshot returned by [kLanSyncStatusQuery].
@immutable
class LanSyncStatus {
  const LanSyncStatus({
    this.enabled = false,
    this.running = false,
    this.peerCount = 0,
    this.peers = const [],
    this.lastSyncMs,
    this.lastMerged = 0,
    this.warning,
  });

  final bool enabled;
  final bool running;
  final int peerCount;
  final List<LanSyncPeer> peers;
  final int? lastSyncMs;
  final int lastMerged;
  final String? warning;

  factory LanSyncStatus.fromJson(Map<String, dynamic> json) {
    final rawPeers = json['peers'];
    final peers = <LanSyncPeer>[];
    if (rawPeers is List) {
      for (final entry in rawPeers) {
        if (entry is Map) {
          peers.add(
            LanSyncPeer.fromJson(Map<String, dynamic>.from(entry)),
          );
        }
      }
    }
    final rawWarning = json['warning']?.toString().trim();
    return LanSyncStatus(
      enabled: json['enabled'] == true,
      running: json['running'] == true,
      peerCount: _asInt(json['peer_count']) ?? peers.length,
      peers: List.unmodifiable(peers),
      lastSyncMs: _asInt(json['last_sync_ms']),
      lastMerged: _asInt(json['last_merged']) ?? 0,
      warning: (rawWarning == null || rawWarning.isEmpty) ? null : rawWarning,
    );
  }
}

/// Summary of a manual or playback-exit LAN sync round.
@immutable
class LanSyncSyncReport {
  const LanSyncSyncReport({
    this.merged = 0,
    this.peersContacted = 0,
  });

  final int merged;
  final int peersContacted;

  factory LanSyncSyncReport.fromJson(Map<String, dynamic> json) =>
      LanSyncSyncReport(
        merged: _asInt(json['merged']) ?? 0,
        peersContacted: _asInt(json['peers_contacted']) ?? 0,
      );
}

/// Riverpod state for [LanSyncController].
@immutable
class LanSyncState {
  const LanSyncState({
    this.status = const LanSyncStatus(),
    this.initialized = false,
    this.toggling = false,
    this.syncing = false,
    this.lastReport,
    this.lastError,
  });

  final LanSyncStatus status;
  final bool initialized;
  final bool toggling;
  final bool syncing;
  final LanSyncSyncReport? lastReport;
  final String? lastError;

  LanSyncState copyWith({
    LanSyncStatus? status,
    bool? initialized,
    bool? toggling,
    bool? syncing,
    LanSyncSyncReport? lastReport,
    String? lastError,
    bool clearError = false,
  }) => LanSyncState(
    status: status ?? this.status,
    initialized: initialized ?? this.initialized,
    toggling: toggling ?? this.toggling,
    syncing: syncing ?? this.syncing,
    lastReport: lastReport ?? this.lastReport,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

int? _asInt(Object? raw) {
  if (raw == null) return null;
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString());
}

String _cleanError(Object err) {
  final raw = err.toString();
  return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
}

final lanSyncControllerProvider =
    NotifierProvider<LanSyncController, LanSyncState>(LanSyncController.new);

/// Controls zero-config P2P LAN watch-progress sync status polling,
/// enable/disable toggling, manual sync, and debounced playback-exit sync.
class LanSyncController extends Notifier<LanSyncState> {
  Timer? _pollTimer;
  Timer? _playbackDebounceTimer;
  bool _refreshInFlight = false;

  @override
  LanSyncState build() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _playbackDebounceTimer?.cancel();
    _playbackDebounceTimer = null;
    _refreshInFlight = false;

    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
      _playbackDebounceTimer?.cancel();
      _playbackDebounceTimer = null;
    });

    Future.microtask(refreshStatus);
    return const LanSyncState();
  }

  /// Starts periodic status polling (safe to call repeatedly).
  void startPolling() {
    if (_pollTimer != null) return;
    final interval = ref.read(lanSyncPollIntervalProvider);
    _pollTimer = Timer.periodic(interval, (_) {
      unawaited(refreshStatus());
    });
  }

  /// Stops periodic status polling.
  void stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// Fetches live LAN sync status from `fira-core`.
  Future<LanSyncStatus> refreshStatus() async {
    if (_refreshInFlight) return state.status;
    _refreshInFlight = true;
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(kLanSyncStatusQuery);
      if (!ref.mounted) return state.status;
      if (raw == null || raw.trim().isEmpty) {
        state = state.copyWith(initialized: true);
        return state.status;
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final parsed = LanSyncStatus.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        state = state.copyWith(
          status: parsed,
          initialized: true,
          clearError: true,
        );
        return parsed;
      }
      state = state.copyWith(initialized: true);
      return state.status;
    } catch (err) {
      if (ref.mounted) {
        state = state.copyWith(
          initialized: true,
          lastError: _cleanError(err),
        );
      }
      return state.status;
    } finally {
      _refreshInFlight = false;
    }
  }

  /// Persists enable/disable toggle and starts or gracefully stops sockets.
  Future<bool> setEnabled(bool enabled) async {
    if (state.toggling) return false;
    state = state.copyWith(toggling: true, clearError: true);
    try {
      Future<void> configure() => ref
          .read(firaCoreProvider)
          .setSetting(kLanSyncConfigureCmd, jsonEncode({'enabled': enabled}));
      if (enabled) {
        await withLanMulticastLock(configure);
      } else {
        await configure();
      }
      if (!ref.mounted) return false;
      final updated = await refreshStatus();
      if (!ref.mounted) return false;
      state = state.copyWith(status: updated, toggling: false);
      return true;
    } catch (err) {
      if (ref.mounted) {
        state = state.copyWith(toggling: false, lastError: _cleanError(err));
      }
      return false;
    }
  }

  /// Triggers an immediate incremental LAN watch-progress sync round.
  Future<LanSyncSyncReport?> syncNow() async {
    if (state.syncing || state.toggling) return null;
    if (!state.status.enabled) return null;
    state = state.copyWith(syncing: true, clearError: true);
    try {
      final core = ref.read(firaCoreProvider);
      await withLanMulticastLock(() => core.setSetting(kLanSyncSyncNowCmd, '{}'));
      final rawResult = await core.getSetting(kLanSyncSyncNowResultKey);
      if (!ref.mounted) return null;

      LanSyncSyncReport report = const LanSyncSyncReport();
      if (rawResult != null && rawResult.trim().isNotEmpty) {
        final decoded = jsonDecode(rawResult);
        if (decoded is Map) {
          report = LanSyncSyncReport.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }

      final updated = await refreshStatus();
      if (!ref.mounted) return report;
      state = state.copyWith(
        status: updated,
        syncing: false,
        lastReport: report,
        clearError: true,
      );
      if (report.merged > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      return report;
    } catch (err) {
      if (ref.mounted) {
        state = state.copyWith(syncing: false, lastError: _cleanError(err));
      }
      return null;
    }
  }

  /// Debounced helper intended for playback exit hooks (e.g. `VideoPlayerPage`
  /// teardown) so rapid episode switching collapses into a single LAN sync.
  void scheduleSyncOnPlaybackExit() {
    _playbackDebounceTimer?.cancel();
    final delay = ref.read(lanSyncPlaybackDebounceProvider);
    _playbackDebounceTimer = Timer(delay, () {
      _playbackDebounceTimer = null;
      unawaited(_runPlaybackExitSync());
    });
  }

  Future<void> _runPlaybackExitSync() async {
    if (!ref.mounted) return;
    if (!state.initialized) {
      await refreshStatus();
      if (!ref.mounted) return;
    }
    if (!state.status.enabled || state.syncing) return;
    await syncNow();
  }
}
