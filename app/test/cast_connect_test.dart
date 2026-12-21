import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/cast/cast_device_sheet.dart';
import 'package:fira_player/src/features/cast/connect_pairing_host.dart';
import 'package:fira_player/src/features/cast/connect_settings_card.dart';
import 'package:fira_player/src/features/cast/dlna_receiver_card.dart';
import 'package:fira_player/src/features/sources/network_failover_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeCore extends FiraCoreService {
  _FakeCore({this.devices = const [], this.castDevices = const []});

  final List<FiraConnectDevice> devices;
  final List<FiraCastDevice> castDevices;
  final List<String> calls = [];
  List<FiraConnectEvent> pendingEvents = const [];
  FiraCastPlaybackState? _castStatus;
  FiraDlnaReceiverStatus _dlnaStatus = const FiraDlnaReceiverStatus(
    running: false,
    friendlyName: 'Fira Box',
    port: 0,
    udn: 'uuid:fira-dmr-self',
  );
  FiraNetworkStatus _netStatus = const FiraNetworkStatus(
    isAway: false,
    manualAway: false,
    homeSsids: '',
  );

  @override
  Future<int> connectStart() async => 47655;

  @override
  Future<FiraConnectSettings> connectSettings() async =>
      const FiraConnectSettings(
        deviceId: 'self-device',
        deviceName: 'Fire Box',
        allowControl: true,
        port: 47655,
        started: true,
      );

  @override
  Future<FiraConnectSettings> connectSetSettings({
    required String deviceName,
    required bool allowControl,
  }) async {
    calls.add('settings:$deviceName:$allowControl');
    return FiraConnectSettings(
      deviceId: 'self-device',
      deviceName: deviceName,
      allowControl: allowControl,
      port: 47655,
      started: true,
    );
  }

  @override
  Future<List<FiraConnectDevice>> connectDevices() async => devices;

  @override
  Future<List<FiraConnectEvent>> connectPollEvents() async {
    final out = pendingEvents;
    pendingEvents = const [];
    return out;
  }

  @override
  Future<bool> connectPair(String deviceId) async {
    calls.add('pair:$deviceId');
    return true;
  }

  @override
  Future<void> connectPairConfirm(String deviceId, String code) async {
    calls.add('confirm:$deviceId:$code');
  }

  @override
  Future<void> connectPairCancel(String deviceId) async {
    calls.add('cancel:$deviceId');
  }

  @override
  Future<FiraQueueReport> connectPlayOn({
    required String deviceId,
    required List<int> itemIds,
    int start = 0,
    int positionMs = 0,
    bool play = true,
  }) async {
    calls.add('playOn:$deviceId:${itemIds.join(",")}:$positionMs');
    return const FiraQueueReport(
      total: 1,
      library: 1,
      sameSource: 0,
      stream: 0,
      skipped: 0,
    );
  }

  @override
  Future<FiraDlnaReceiverStatus> dlnaReceiverStatus() async => _dlnaStatus;

  @override
  Future<FiraDlnaReceiverStatus> dlnaReceiverStart({
    required String friendlyName,
  }) async {
    calls.add('dlnaStart:$friendlyName');
    _dlnaStatus = FiraDlnaReceiverStatus(
      running: true,
      friendlyName: friendlyName,
      port: 49152,
      locationUrl: 'http://192.168.1.2:49152/device.xml',
      udn: 'uuid:fira-dmr-self',
    );
    return _dlnaStatus;
  }

  @override
  Future<void> dlnaReceiverStop() async {
    calls.add('dlnaStop');
    _dlnaStatus = const FiraDlnaReceiverStatus(
      running: false,
      friendlyName: 'Fira Box',
      port: 0,
      udn: 'uuid:fira-dmr-self',
    );
  }

  @override
  Future<FiraNetworkStatus> networkStatus() async => _netStatus;

  @override
  Future<FiraNetworkStatus> networkSetPreferences({
    required String homeSsids,
    required bool manualAway,
  }) async {
    calls.add('netPref:$homeSsids:$manualAway');
    _netStatus = FiraNetworkStatus(
      isAway: manualAway,
      manualAway: manualAway,
      homeSsids: homeSsids,
    );
    return _netStatus;
  }

  @override
  Future<void> connectControl({
    required String deviceId,
    required String kind,
    int? positionMs,
    double? volume,
  }) async {
    calls.add('control:$deviceId:$kind');
  }

  @override
  Future<FiraRemoteState> connectRemoteState(String deviceId) async {
    calls.add('remoteState:$deviceId');
    return const FiraRemoteState(
      state: 'playing',
      media: FiraRemoteMediaInfo(
        uid: 'tmdb:movie:1',
        title: 'Interstellar',
        subtitle: '2014',
        container: 'mkv',
        durationMs: 600000,
      ),
      positionMs: 30000,
      durationMs: 600000,
      volume: 0.5,
      queueIndex: 0,
      queueLen: 1,
    );
  }

  @override
  Future<List<FiraCastDevice>> castDiscover({int timeoutMs = 3000}) async {
    calls.add('castDiscover');
    return castDevices;
  }

  @override
  Future<FiraCastPlaybackState?> castStatus() async => _castStatus;

  @override
  Future<FiraCastPlaybackState> castPlay({
    required FiraCastDevice device,
    required int itemId,
    int positionMs = 0,
  }) async {
    calls.add('castPlay:${device.id}:$itemId');
    _castStatus = FiraCastPlaybackState(
      deviceId: device.id,
      deviceName: device.name,
      kind: device.kind,
      isPlaying: true,
      positionMs: positionMs,
      durationMs: 155000,
      volume: 1.0,
      itemId: itemId,
      itemUid: 'tmdb:movie:7',
      title: 'Dune',
      subtitle: '2021',
    );
    return _castStatus!;
  }

  @override
  Future<void> castPause() async {
    calls.add('castPause');
    final s = _castStatus;
    if (s != null) {
      _castStatus = FiraCastPlaybackState(
        deviceId: s.deviceId,
        deviceName: s.deviceName,
        kind: s.kind,
        isPlaying: false,
        positionMs: s.positionMs,
        durationMs: s.durationMs,
        volume: s.volume,
        itemId: s.itemId,
        itemUid: s.itemUid,
        title: s.title,
        subtitle: s.subtitle,
      );
    }
  }

  @override
  Future<void> castStop() async {
    calls.add('castStop');
    _castStatus = null;
  }
}

Widget _harness(_FakeCore fake, Widget home) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(fake)],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: home,
        ),
      ),
    ),
  );
}

void main() {
  const peer = FiraConnectDevice(
    deviceId: 'peer-device',
    name: 'Living Room TV',
    platform: 'windows',
    host: '192.168.1.50',
    port: 47655,
    paired: false,
    connected: false,
  );

  testWidgets('connect card lists devices and completes pairing with a code', (
    tester,
  ) async {
    final fake = _FakeCore(devices: const [peer]);
    await tester.pumpWidget(_harness(fake, const ConnectSettingsCard()));
    await tester.pumpAndSettle();

    expect(find.text('LAN Remote & Multi-device'), findsOneWidget);
    expect(find.text('Living Room TV'), findsOneWidget);
    expect(find.textContaining('LAN service port: 47655'), findsOneWidget);
    expect(find.text('Pair'), findsOneWidget);

    await tester.tap(find.text('Pair'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Enter pairing code'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.tap(find.widgetWithText(FilledButton, 'Pair'));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('pair:peer-device'));
    expect(fake.calls, contains('confirm:peer-device:123456'));
    expect(find.text('Paired: Living Room TV'), findsOneWidget);
  });

  testWidgets('cast sheet discovers devices and controls casting', (
    tester,
  ) async {
    final fake = _FakeCore(
      castDevices: const [
        FiraCastDevice(
          id: 'tv-1',
          name: 'TV Box',
          model: 'Chromecast',
          kind: 'chromecast',
          host: '192.168.1.60',
          port: 8009,
        ),
      ],
    );
    await tester.pumpWidget(
      _harness(fake, const CastDeviceSheet(itemId: 7, positionMs: 5000)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cast to device'), findsOneWidget);
    expect(find.text('TV Box'), findsOneWidget);
    expect(find.textContaining('Chromecast'), findsOneWidget);

    await tester.tap(find.text('TV Box'));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('castPlay:tv-1:7'));
    expect(find.text('Casting on TV Box'), findsWidgets);
    expect(find.text('Dune · 2021'), findsOneWidget);

    await tester.tap(find.text('Stop casting'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('castStop'));
    expect(find.text('Casting on TV Box'), findsNothing);
  });

  testWidgets('connected device opens remote panel and sends controls', (
    tester,
  ) async {
    final fake = _FakeCore(
      devices: const [
        FiraConnectDevice(
          deviceId: 'peer-device',
          name: 'Living Room TV',
          platform: 'windows',
          host: '192.168.1.50',
          port: 47655,
          paired: true,
          connected: true,
        ),
      ],
    );
    await tester.pumpWidget(_harness(fake, const ConnectSettingsCard()));
    await tester.pumpAndSettle();

    expect(find.text('Remote'), findsOneWidget);
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('remoteState:peer-device'));
    expect(find.text('Remote control'), findsOneWidget);
    expect(find.text('Interstellar'), findsOneWidget);
    expect(find.textContaining('Playing'), findsOneWidget);

    await tester.tap(find.byTooltip('Pause'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('control:peer-device:toggle'));
  });

  testWidgets('incoming pairing event shows the 6-digit code dialog', (
    tester,
  ) async {
    final fake = _FakeCore()
      ..pendingEvents = const [
        FiraConnectEvent(
          kind: 'pairing_code',
          peerId: 'peer-1',
          peerName: 'Phone',
          code: '654321',
        ),
      ];
    await tester.pumpWidget(
      _harness(fake, const ConnectPairingHost(child: SizedBox.shrink())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pumpAndSettle();

    expect(find.text('Pairing request'), findsOneWidget);
    expect(find.text('654321'), findsOneWidget);
    expect(find.text('Phone'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Pairing request'), findsNothing);
  });

  testWidgets('cast sheet sends media to a paired Fira Connect device', (
    tester,
  ) async {
    final fake = _FakeCore(
      devices: const [
        FiraConnectDevice(
          deviceId: 'fira-tv',
          name: 'Bedroom Fira',
          platform: 'android',
          host: '192.168.1.77',
          port: 47655,
          paired: true,
          connected: true,
        ),
      ],
    );
    await tester.pumpWidget(
      _harness(fake, const CastDeviceSheet(itemId: 42, positionMs: 12000)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Fira devices (Play on another screen)'), findsOneWidget);
    expect(find.text('Bedroom Fira'), findsOneWidget);

    await tester.tap(find.text('Bedroom Fira'));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('playOn:fira-tv:42:12000'));
    expect(find.text('Sent to Bedroom Fira'), findsOneWidget);
  });

  testWidgets('network failover card saves home SSIDs and toggles away mode', (
    tester,
  ) async {
    final fake = _FakeCore();
    await tester.pumpWidget(_harness(fake, const NetworkFailoverCard()));
    await tester.pumpAndSettle();

    expect(find.text('Home / Away Failover'), findsOneWidget);
    expect(find.text('Home mode (LAN address first)'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Home5G, Home2.4G');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('netPref:Home5G, Home2.4G:false'));

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('netPref:Home5G, Home2.4G:true'));
    expect(find.text('Away mode (Remote / Tailscale first)'), findsOneWidget);
  });

  testWidgets('DLNA receiver card starts and stops local renderer', (
    tester,
  ) async {
    final fake = _FakeCore();
    await tester.pumpWidget(_harness(fake, const DlnaReceiverCard()));
    await tester.pumpAndSettle();

    expect(find.text('Local DLNA Receiver'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(fake.calls, contains('dlnaStart:Fira Box'));
    expect(find.text('Listening on port: 49152'), findsOneWidget);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('dlnaStop'));
    expect(find.text('Stopped'), findsOneWidget);
  });
}
