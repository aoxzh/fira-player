// Live platform network connectivity monitor for Fira Player.
//
// Probing order (zero extra pub dependencies):
// 1. Optional test override ([probeOverride])
// 2. Native platform channel (`dev.fira.player/platform`):
//    - `getNetworkEnvironment` -> `{connectionType, metered, away, lowBattery, currentSsid}`
//    - fallback `isActiveNetworkMetered` -> `bool`
// 3. Pure-Dart `NetworkInterface.list()` classification fallback (Android/iOS/Desktop)
//
// Forwards initial state and live network transitions to
// `FiraCoreService.networkSetEnvironment(...)` so Rust can enforce Wi-Fi-only
// offline downloads (pausing active transfers on cellular/metered and resuming on Wi-Fi)
// and Home/Away failover routing.

import 'dart:async';
import 'dart:io' show NetworkInterface, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show EventChannel, MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/fira_core_service.dart';

/// Underlying platform network transport classification.
enum FiraNetworkConnectionType {
  unknown,
  wifi,
  ethernet,
  cellular,
  offline;

  String get wireName => switch (this) {
    FiraNetworkConnectionType.unknown => 'unknown',
    FiraNetworkConnectionType.wifi => 'wifi',
    FiraNetworkConnectionType.ethernet => 'ethernet',
    FiraNetworkConnectionType.cellular => 'cellular',
    FiraNetworkConnectionType.offline => 'offline',
  };

  bool get isCellular => this == FiraNetworkConnectionType.cellular;

  static FiraNetworkConnectionType parse(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'wifi':
      case 'wi-fi':
      case 'wlan':
        return FiraNetworkConnectionType.wifi;
      case 'ethernet':
      case 'lan':
      case 'wired':
        return FiraNetworkConnectionType.ethernet;
      case 'cellular':
      case 'mobile':
      case 'wwan':
      case '4g':
      case '5g':
        return FiraNetworkConnectionType.cellular;
      case 'offline':
      case 'none':
        return FiraNetworkConnectionType.offline;
      default:
        return FiraNetworkConnectionType.unknown;
    }
  }
}

/// Snapshot of the device's current network connectivity & metered state.
@immutable
class FiraNetworkSnapshot {
  const FiraNetworkSnapshot({
    required this.connectionType,
    required this.metered,
    required this.away,
    this.lowBattery = false,
    this.currentSsid,
  });

  const FiraNetworkSnapshot.unknown()
    : connectionType = FiraNetworkConnectionType.unknown,
      metered = false,
      away = false,
      lowBattery = false,
      currentSsid = null;

  final FiraNetworkConnectionType connectionType;
  final bool metered;
  final bool away;
  final bool lowBattery;
  final String? currentSsid;

  bool get isCellularOrMetered => metered || connectionType.isCellular;

  factory FiraNetworkSnapshot.fromPlatformMap(Map<Object?, Object?> raw) {
    final connType = FiraNetworkConnectionType.parse(
      raw['connectionType']?.toString(),
    );
    final metered = raw['metered'] == true || connType.isCellular;
    final away = raw['away'] == true || connType.isCellular;
    final lowBattery = raw['lowBattery'] == true;
    final ssidRaw = raw['currentSsid']?.toString().trim();
    final ssid = (ssidRaw == null || ssidRaw.isEmpty) ? null : ssidRaw;
    return FiraNetworkSnapshot(
      connectionType: connType,
      metered: metered,
      away: away,
      lowBattery: lowBattery,
      currentSsid: ssid,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraNetworkSnapshot &&
          connectionType == other.connectionType &&
          metered == other.metered &&
          away == other.away &&
          lowBattery == other.lowBattery &&
          currentSsid == other.currentSsid;

  @override
  int get hashCode =>
      Object.hash(connectionType, metered, away, lowBattery, currentSsid);
}

/// Classifies active non-loopback interface names into a [FiraNetworkSnapshot].
///
/// Priority:
/// 1. Wi-Fi (`wlan*`, `wifi*`, `swlan*`, `en0`) -> unmetered Wi-Fi.
/// 2. Ethernet (`eth*`, `en1`, `enp*`, `eno*`, `lan*`) -> unmetered Ethernet.
/// 3. Cellular (`rmnet*`, `v4-rmnet*`, `ccmni*`, `pdp_ip*`, `pdp*`, `wwan*`,
///    `seth_lte*`, `clat*`, `mobile*`) -> metered cellular (`away: true`).
FiraNetworkSnapshot classifyNetworkInterfaces(Iterable<String> interfaceNames) {
  var hasWifi = false;
  var hasEthernet = false;
  var hasCellular = false;

  for (final raw in interfaceNames) {
    final name = raw.trim().toLowerCase();
    if (name.isEmpty || name == 'lo' || name.startsWith('lo')) continue;
    if (name.startsWith('wlan') ||
        name.startsWith('wifi') ||
        name.startsWith('swlan') ||
        name == 'en0') {
      hasWifi = true;
      break;
    }
    if (name.startsWith('eth') ||
        name == 'en1' ||
        name.startsWith('enp') ||
        name.startsWith('eno')) {
      hasEthernet = true;
    } else if (name.startsWith('rmnet') ||
        name.startsWith('v4-rmnet') ||
        name.startsWith('ccmni') ||
        name.startsWith('pdp_ip') ||
        name.startsWith('pdp') ||
        name.startsWith('wwan') ||
        name.startsWith('seth_lte') ||
        name.startsWith('clat') ||
        name.startsWith('mobile')) {
      hasCellular = true;
    }
  }

  if (hasWifi) {
    return const FiraNetworkSnapshot(
      connectionType: FiraNetworkConnectionType.wifi,
      metered: false,
      away: false,
    );
  }
  if (hasEthernet) {
    return const FiraNetworkSnapshot(
      connectionType: FiraNetworkConnectionType.ethernet,
      metered: false,
      away: false,
    );
  }
  if (hasCellular) {
    return const FiraNetworkSnapshot(
      connectionType: FiraNetworkConnectionType.cellular,
      metered: true,
      away: true,
    );
  }
  return const FiraNetworkSnapshot.unknown();
}

/// Shared monitor that observes live platform connectivity and pushes updates to
/// `FiraCoreService.networkSetEnvironment(...)`.
class FiraNetworkEnvironmentMonitor {
  FiraNetworkEnvironmentMonitor({
    this.probeOverride,
    this.connectivityChanges,
    this.interfaceNamesLoaderOverride,
    MethodChannel? platformChannel,
    EventChannel? networkEventChannel,
    this.pollInterval = const Duration(seconds: 15),
    this.enableNativeEventStream = true,
  }) : _platformChannel =
           platformChannel ?? const MethodChannel('dev.fira.player/platform'),
       _eventChannel =
           networkEventChannel ?? const EventChannel('dev.fira.player/network'),
       _hasCustomEventChannel = networkEventChannel != null;

  final Future<FiraNetworkSnapshot> Function()? probeOverride;
  final Stream<FiraNetworkSnapshot>? connectivityChanges;
  final Future<List<String>> Function()? interfaceNamesLoaderOverride;
  final MethodChannel _platformChannel;
  final EventChannel _eventChannel;
  final bool _hasCustomEventChannel;
  final Duration pollInterval;
  final bool enableNativeEventStream;

  FiraCoreService? _core;
  FiraNetworkSnapshot? _lastReported;
  StreamSubscription<FiraNetworkSnapshot>? _injectedSub;
  StreamSubscription<dynamic>? _nativeEventSub;
  Timer? _pollTimer;
  bool _started = false;
  bool _disposed = false;

  FiraNetworkSnapshot? get lastReported => _lastReported;

  /// Probes the current device network environment.
  Future<FiraNetworkSnapshot> probe() async {
    if (probeOverride != null) {
      return probeOverride!();
    }

    if (!kIsWeb && interfaceNamesLoaderOverride == null) {
      try {
        final rawMap = await _platformChannel.invokeMapMethod<Object?, Object?>(
          'getNetworkEnvironment',
        );
        if (rawMap != null && rawMap.isNotEmpty) {
          return FiraNetworkSnapshot.fromPlatformMap(rawMap);
        }
      } catch (_) {}

      try {
        final metered = await _platformChannel.invokeMethod<bool>(
          'isActiveNetworkMetered',
        );
        if (metered != null) {
          return FiraNetworkSnapshot(
            connectionType: metered
                ? FiraNetworkConnectionType.cellular
                : FiraNetworkConnectionType.wifi,
            metered: metered,
            away: metered,
          );
        }
      } catch (_) {}
    }

    if (kIsWeb) return const FiraNetworkSnapshot.unknown();

    try {
      final List<String> names;
      if (interfaceNamesLoaderOverride != null) {
        names = await interfaceNamesLoaderOverride!();
      } else {
        final interfaces = await NetworkInterface.list(
          includeLoopback: false,
          includeLinkLocal: false,
        );
        names = [
          for (final nic in interfaces)
            if (nic.addresses.isNotEmpty) nic.name,
        ];
      }
      return classifyNetworkInterfaces(names);
    } catch (_) {
      return const FiraNetworkSnapshot.unknown();
    }
  }

  /// Starts monitoring connectivity and immediately pushes initial state to [core].
  Future<void> start(FiraCoreService core) async {
    if (_disposed) return;
    _core = core;
    if (!_started) {
      _started = true;
      if (connectivityChanges != null) {
        _injectedSub = connectivityChanges!.listen((snapshot) {
          unawaited(syncToCore(core, snapshot: snapshot));
        });
      }
      if (enableNativeEventStream &&
          !kIsWeb &&
          connectivityChanges == null &&
          (_hasCustomEventChannel || Platform.isAndroid)) {
        try {
          _nativeEventSub = _eventChannel.receiveBroadcastStream().listen(
            (event) {
              if (event is Map) {
                final snapshot = FiraNetworkSnapshot.fromPlatformMap(event);
                unawaited(syncToCore(core, snapshot: snapshot));
              }
            },
            onError: (_) {
              // Platform host does not expose the native network EventChannel;
              // periodic polling + lifecycle sync remain active.
            },
          );
        } catch (_) {}
      }
      _startPollTimer();
    }
    await syncToCore(core, force: true);
  }

  /// Re-checks network connectivity and pushes to [core] if changed (or [force] is true).
  Future<FiraNetworkSnapshot> syncToCore(
    FiraCoreService core, {
    bool force = false,
    FiraNetworkSnapshot? snapshot,
  }) async {
    final snap = snapshot ?? await probe();
    if (_disposed) return snap;
    if (!force && _lastReported == snap) {
      return snap;
    }
    _lastReported = snap;
    try {
      await core.networkSetEnvironment(
        away: snap.away,
        metered: snap.metered,
        lowBattery: snap.lowBattery,
        currentSsid: snap.currentSsid,
        connectionType: snap.connectionType.wireName,
      );
    } catch (_) {}
    return snap;
  }

  /// Called when the app returns to foreground; refreshes connectivity immediately.
  Future<void> onAppResumed(FiraCoreService core) async {
    if (_disposed) return;
    _core = core;
    _startPollTimer();
    await syncToCore(core, force: true);
  }

  /// Called when the app enters background; pauses periodic polling.
  void onAppPaused() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _startPollTimer() {
    if (_disposed || pollInterval <= Duration.zero) return;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) {
      final core = _core;
      if (core != null && !_disposed) {
        unawaited(syncToCore(core));
      }
    });
  }

  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    unawaited(_injectedSub?.cancel());
    _injectedSub = null;
    unawaited(_nativeEventSub?.cancel());
    _nativeEventSub = null;
  }
}

/// App-wide Riverpod provider for [FiraNetworkEnvironmentMonitor].
final networkEnvironmentMonitorProvider =
    Provider<FiraNetworkEnvironmentMonitor>((ref) {
      final monitor = FiraNetworkEnvironmentMonitor();
      ref.onDispose(monitor.dispose);
      return monitor;
    });
