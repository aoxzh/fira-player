import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/settings/lan_sync_card.dart';
import 'package:fira_player/src/features/settings/lan_sync_controller.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeLanSyncCore extends FiraCoreService {
  _FakeLanSyncCore({
    this.enabled = false,
    this.peers = const [],
    this.nextMerged = 2,
  });

  bool enabled;
  List<Map<String, Object?>> peers;
  int nextMerged;
  int? lastSyncMs;
  int lastMerged = 0;

  int configureCalls = 0;
  bool? lastConfiguredEnabled;
  int syncNowCalls = 0;
  String? _lastSyncResultJson;

  @override
  Future<String?> getSetting(String key) async {
    if (key == kLanSyncStatusQuery) {
      return jsonEncode({
        'enabled': enabled,
        'running': enabled,
        'peer_count': enabled ? peers.length : 0,
        'peers': enabled ? peers : <Object>[],
        'last_sync_ms': lastSyncMs,
        'last_merged': lastMerged,
      });
    }
    if (key == kLanSyncSyncNowResultKey) {
      return _lastSyncResultJson;
    }
    return null;
  }

  @override
  Future<void> setSetting(String key, String value) async {
    if (key == kLanSyncConfigureCmd) {
      configureCalls += 1;
      final parsed = jsonDecode(value) as Map<String, dynamic>;
      enabled = parsed['enabled'] == true;
      lastConfiguredEnabled = enabled;
      return;
    }
    if (key == kLanSyncSyncNowCmd) {
      syncNowCalls += 1;
      lastSyncMs = DateTime(2026, 12, 28, 16, 30).millisecondsSinceEpoch;
      lastMerged = nextMerged;
      _lastSyncResultJson = jsonEncode({
        'merged': nextMerged,
        'peers_contacted': peers.length,
      });
    }
  }
}

Widget _harness(_FakeLanSyncCore fakeCore, {bool light = false}) {
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(fakeCore),
      lanSyncPollIntervalProvider.overrideWithValue(const Duration(hours: 1)),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: light ? firaLightTheme() : firaDarkTheme(),
      home: const Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: LanSyncCard(),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('renders disabled default state with privacy pill and disabled Sync Now', (
    tester,
  ) async {
    final fakeCore = _FakeLanSyncCore(enabled: false);
    await tester.pumpWidget(_harness(fakeCore));
    await tester.pumpAndSettle();

    expect(find.text('LAN Watch-Progress Sync'), findsOneWidget);
    expect(find.byKey(const Key('lan_sync_privacy_pill')), findsOneWidget);
    expect(find.text('Progress Only · Zero Credentials'), findsOneWidget);
    expect(find.textContaining('Never synced'), findsOneWidget);

    final syncBtn = tester.widget<OutlinedButton>(
      find.byKey(const Key('lan_sync_sync_now_btn')),
    );
    expect(syncBtn.onPressed, isNull);
  });

  testWidgets('toggling enable displays discovered peer badges and triggers Sync Now', (
    tester,
  ) async {
    final fakeCore = _FakeLanSyncCore(
      enabled: false,
      peers: [
        {
          'device_id': 'tv-01',
          'name': 'Living Room TV',
          'platform': 'android_tv',
          'host': '192.168.1.42',
          'last_seen_ms': 1735370000000,
        },
        {
          'device_id': 'phone-02',
          'name': 'Pixel 9',
          'platform': 'android',
          'host': '192.168.1.88',
          'last_seen_ms': 1735370001000,
        },
      ],
      nextMerged: 3,
    );

    await tester.pumpWidget(_harness(fakeCore));
    await tester.pumpAndSettle();

    // Toggle ON.
    await tester.tap(find.byKey(const Key('lan_sync_toggle')));
    await tester.pumpAndSettle();

    expect(fakeCore.configureCalls, 1);
    expect(fakeCore.lastConfiguredEnabled, isTrue);
    expect(find.text('2 devices online'), findsOneWidget);
    expect(find.byKey(const Key('lan_sync_peer_badge_tv-01')), findsOneWidget);
    expect(find.text('Living Room TV'), findsOneWidget);
    expect(find.text('192.168.1.42'), findsOneWidget);
    expect(
      find.byKey(const Key('lan_sync_peer_badge_phone-02')),
      findsOneWidget,
    );
    expect(find.text('Pixel 9'), findsOneWidget);

    // Sync Now is now enabled and triggers RPC + toast + updated timestamp.
    final syncBtn = tester.widget<OutlinedButton>(
      find.byKey(const Key('lan_sync_sync_now_btn')),
    );
    expect(syncBtn.onPressed, isNotNull);

    await tester.tap(find.byKey(const Key('lan_sync_sync_now_btn')));
    await tester.pumpAndSettle();

    expect(fakeCore.syncNowCalls, 1);
    expect(
      find.text('LAN sync complete · merged 3 updates from 2 devices'),
      findsOneWidget,
    );
    expect(find.textContaining('2026-12-28 16:30'), findsOneWidget);

    // Toggle OFF disables Sync Now again.
    await tester.tap(find.byKey(const Key('lan_sync_toggle')));
    await tester.pumpAndSettle();

    expect(fakeCore.configureCalls, 2);
    expect(fakeCore.lastConfiguredEnabled, isFalse);
    final disabledBtn = tester.widget<OutlinedButton>(
      find.byKey(const Key('lan_sync_sync_now_btn')),
    );
    expect(disabledBtn.onPressed, isNull);
  });

  testWidgets('shows listening empty state when enabled with zero peers in light theme', (
    tester,
  ) async {
    final fakeCore = _FakeLanSyncCore(enabled: true, peers: const []);
    await tester.pumpWidget(_harness(fakeCore, light: true));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('lan_sync_no_peers')), findsOneWidget);
    expect(find.textContaining('Listening on local Wi-Fi'), findsOneWidget);
  });

  testWidgets('renders long peer hostname and IPv6 cleanly at 360dp width without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fakeCore = _FakeLanSyncCore(
      enabled: true,
      peers: [
        {
          'device_id': 'tv-ipv6',
          'name': 'Living Room Cinema Ultra Wide OLED Television Box',
          'platform': 'android_tv',
          'host': 'fe80::1ff:fe23:4567:890a:bcde',
          'last_seen_ms': 1735370000000,
        },
      ],
    );
    await tester.pumpWidget(_harness(fakeCore));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('lan_sync_peer_badge_tv-ipv6')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('scheduleSyncOnPlaybackExit debounces rapid playback exits into one sync', () async {
    final fakeCore = _FakeLanSyncCore(
      enabled: true,
      peers: [
        {
          'device_id': 'tv-01',
          'name': 'Living Room TV',
          'platform': 'android_tv',
          'host': '192.168.1.42',
          'last_seen_ms': 1735370000000,
        },
      ],
      nextMerged: 1,
    );

    final container = ProviderContainer(
      overrides: [
        firaCoreProvider.overrideWithValue(fakeCore),
        lanSyncPlaybackDebounceProvider.overrideWithValue(
          const Duration(milliseconds: 40),
        ),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(lanSyncControllerProvider.notifier);
    await controller.refreshStatus();

    // Rapid consecutive playback exits should coalesce into 1 sync_now call.
    controller.scheduleSyncOnPlaybackExit();
    controller.scheduleSyncOnPlaybackExit();
    controller.scheduleSyncOnPlaybackExit();

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(fakeCore.syncNowCalls, 1);

    // Disabled LAN sync should never trigger sync_now on playback exit.
    await controller.setEnabled(false);
    controller.scheduleSyncOnPlaybackExit();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(fakeCore.syncNowCalls, 1);
  });
}
