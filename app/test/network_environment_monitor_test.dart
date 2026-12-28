import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/platform/network_environment_monitor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingNetworkCall {
  const _RecordingNetworkCall({
    required this.away,
    required this.metered,
    required this.lowBattery,
    this.currentSsid,
    this.connectionType,
  });

  final bool away;
  final bool metered;
  final bool lowBattery;
  final String? currentSsid;
  final String? connectionType;
}

class _FakeNetworkCore extends FiraCoreService {
  final List<_RecordingNetworkCall> calls = [];

  @override
  Future<FiraNetworkStatus> networkSetEnvironment({
    required bool away,
    bool metered = false,
    bool lowBattery = false,
    String? currentSsid,
    String? connectionType,
  }) async {
    calls.add(
      _RecordingNetworkCall(
        away: away,
        metered: metered,
        lowBattery: lowBattery,
        currentSsid: currentSsid,
        connectionType: connectionType,
      ),
    );
    return FiraNetworkStatus(
      isAway: away,
      manualAway: false,
      currentSsid: currentSsid,
      homeSsids: '',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('classifyNetworkInterfaces', () {
    test('distinguishes wifi, ethernet, cellular, and prioritizes wifi over cellular', () {
      final wifi = classifyNetworkInterfaces(['lo', 'wlan0', 'rmnet_data0']);
      expect(wifi.connectionType, FiraNetworkConnectionType.wifi);
      expect(wifi.metered, isFalse);
      expect(wifi.away, isFalse);

      final eth = classifyNetworkInterfaces(['eth0']);
      expect(eth.connectionType, FiraNetworkConnectionType.ethernet);
      expect(eth.metered, isFalse);
      expect(eth.away, isFalse);

      final cellular = classifyNetworkInterfaces(['lo', 'rmnet_data1']);
      expect(cellular.connectionType, FiraNetworkConnectionType.cellular);
      expect(cellular.metered, isTrue);
      expect(cellular.away, isTrue);

      final iosCellular = classifyNetworkInterfaces(['pdp_ip0']);
      expect(iosCellular.connectionType, FiraNetworkConnectionType.cellular);
      expect(iosCellular.metered, isTrue);
      expect(iosCellular.away, isTrue);
    });
  });

  group('FiraNetworkEnvironmentMonitor', () {
    test('forwards startup state, live connectivity changes, and resume refresh to networkSetEnvironment', () async {
      final core = _FakeNetworkCore();
      final changes = StreamController<FiraNetworkSnapshot>.broadcast();
      var currentProbe = const FiraNetworkSnapshot(
        connectionType: FiraNetworkConnectionType.wifi,
        metered: false,
        away: false,
        currentSsid: 'Home5G',
      );

      final monitor = FiraNetworkEnvironmentMonitor(
        probeOverride: () async => currentProbe,
        connectivityChanges: changes.stream,
        pollInterval: Duration.zero,
        enableNativeEventStream: false,
      );

      await monitor.start(core);
      expect(core.calls, hasLength(1));
      expect(core.calls.last.connectionType, 'wifi');
      expect(core.calls.last.metered, isFalse);
      expect(core.calls.last.away, isFalse);
      expect(core.calls.last.currentSsid, 'Home5G');

      // Duplicate snapshot is deduplicated
      changes.add(currentProbe);
      await Future<void>.delayed(Duration.zero);
      expect(core.calls, hasLength(1));

      // Transition to cellular forwards metered=true, away=true, connectionType='cellular'
      const cellularSnap = FiraNetworkSnapshot(
        connectionType: FiraNetworkConnectionType.cellular,
        metered: true,
        away: true,
      );
      changes.add(cellularSnap);
      await Future<void>.delayed(Duration.zero);
      expect(core.calls, hasLength(2));
      expect(core.calls.last.connectionType, 'cellular');
      expect(core.calls.last.metered, isTrue);
      expect(core.calls.last.away, isTrue);

      // Transition to metered Wi-Fi hotspot distinguishes wifi + metered=true
      const meteredHotspot = FiraNetworkSnapshot(
        connectionType: FiraNetworkConnectionType.wifi,
        metered: true,
        away: false,
        currentSsid: 'MyPhoneHotspot',
      );
      changes.add(meteredHotspot);
      await Future<void>.delayed(Duration.zero);
      expect(core.calls, hasLength(3));
      expect(core.calls.last.connectionType, 'wifi');
      expect(core.calls.last.metered, isTrue);
      expect(core.calls.last.away, isFalse);

      // Transition back to unmetered Wi-Fi + onAppResumed forces refresh
      currentProbe = const FiraNetworkSnapshot(
        connectionType: FiraNetworkConnectionType.wifi,
        metered: false,
        away: false,
        currentSsid: 'Home5G',
      );
      await monitor.onAppResumed(core);
      expect(core.calls, hasLength(4));
      expect(core.calls.last.connectionType, 'wifi');
      expect(core.calls.last.metered, isFalse);
      expect(core.calls.last.away, isFalse);

      monitor.dispose();
      await changes.close();
    });

    test('reads getNetworkEnvironment from native platform channel and forwards to core', () async {
      const channel = MethodChannel('dev.fira.player/platform_net_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getNetworkEnvironment') {
              return <String, Object?>{
                'connectionType': 'cellular',
                'metered': true,
                'away': true,
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final core = _FakeNetworkCore();
      final monitor = FiraNetworkEnvironmentMonitor(
        platformChannel: channel,
        pollInterval: Duration.zero,
        enableNativeEventStream: false,
      );

      await monitor.start(core);
      expect(core.calls, hasLength(1));
      expect(core.calls.single.connectionType, 'cellular');
      expect(core.calls.single.metered, isTrue);
      expect(core.calls.single.away, isTrue);

      monitor.dispose();
    });

    test('does not attach Android-only native EventChannel on desktop hosts', () async {
      var networkEventSubscribed = false;
      const eventMethodChannel = MethodChannel('dev.fira.player/network');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(eventMethodChannel, (call) async {
            networkEventSubscribed = true;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(eventMethodChannel, null);
      });

      final core = _FakeNetworkCore();
      final monitor = FiraNetworkEnvironmentMonitor(
        probeOverride: () async => const FiraNetworkSnapshot(
          connectionType: FiraNetworkConnectionType.ethernet,
          metered: false,
          away: false,
        ),
        pollInterval: Duration.zero,
      );

      await monitor.start(core);
      expect(networkEventSubscribed, isFalse);
      expect(core.calls, hasLength(1));
      expect(core.calls.single.connectionType, 'ethernet');

      monitor.dispose();
    });
  });
}
