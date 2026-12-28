import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/cast/cast_delivery_controls.dart';
import 'package:fira_player/src/features/cast/cast_device_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StateWithDeliveryMode {
  const _StateWithDeliveryMode({required this.itemUid, this.deliveryMode});
  final String itemUid;
  final String? deliveryMode;
}

class _CastSheetFakeCore extends FiraCoreService {
  _CastSheetFakeCore({this.devices = const [], this.status});

  List<FiraCastDevice> devices;
  FiraCastPlaybackState? status;
  String? lastProbedTarget;

  @override
  Future<List<FiraCastDevice>> castDiscover({int timeoutMs = 2500}) async =>
      devices;

  @override
  Future<FiraCastPlaybackState?> castStatus() async => status;

  @override
  Future<List<FiraConnectDevice>> connectDevices() async => const [];

  @override
  Future<String?> getSetting(String key) async {
    if (key.startsWith('__fira_query__:cast:probe_dlna:')) {
      final raw = key.substring('__fira_query__:cast:probe_dlna:'.length);
      final map = jsonDecode(raw) as Map<String, dynamic>;
      lastProbedTarget = map['target'] as String?;
      return jsonEncode({
        'id': 'dlna:probed',
        'name': 'Bedroom TV',
        'kind': 'dlna',
        'host': lastProbedTarget ?? '192.168.1.99',
        'port': 8200,
      });
    }
    return null;
  }
}

Widget _wrap(Widget child) => MaterialApp(
  theme: firaDarkTheme(),
  home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
);

Widget _wrapSheet(_CastSheetFakeCore core, Widget child) => ProviderScope(
  overrides: [firaCoreProvider.overrideWithValue(core)],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  ),
);

void main() {
  test('CastDeliveryMode classifies explicit delivery_mode and itemUid fallback', () {
    expect(CastDeliveryMode.fromJsonValue('direct'), CastDeliveryMode.direct);
    expect(CastDeliveryMode.fromJsonValue('lan_relay'), CastDeliveryMode.lanRelay);
    expect(CastDeliveryMode.fromJsonValue(null), CastDeliveryMode.unknown);

    expect(
      CastDeliveryMode.classify(deliveryMode: 'direct', itemUid: 'direct-file:1'),
      CastDeliveryMode.direct,
    );
    expect(
      CastDeliveryMode.deliveryModeForUid('direct-url:abcd'),
      CastDeliveryMode.direct,
    );
    expect(
      CastDeliveryMode.classify(itemUid: 'direct-url:abcd'),
      CastDeliveryMode.direct,
    );
    expect(
      CastDeliveryMode.classify(itemUid: 'direct-proxy:abcd'),
      CastDeliveryMode.lanRelay,
    );
    expect(
      CastDeliveryMode.classify(itemUid: 'direct-file:abcd'),
      CastDeliveryMode.lanRelay,
    );
    expect(
      CastDeliveryMode.classify(itemUid: 'direct-loopback:abcd'),
      CastDeliveryMode.lanRelay,
    );
    expect(CastDeliveryMode.classify(), CastDeliveryMode.unknown);

    // Explicit delivery_mode on state/JSON overrides UID fallback (e.g. library HTTP direct cast).
    expect(
      CastDeliveryMode.fromStateJson({
        'delivery_mode': 'direct',
        'item_uid': 'library:item-42',
      }),
      CastDeliveryMode.direct,
    );
    expect(
      CastDeliveryMode.fromPlaybackState(
        const _StateWithDeliveryMode(
          itemUid: 'library:item-42',
          deliveryMode: 'direct',
        ),
      ),
      CastDeliveryMode.direct,
    );
    expect(
      CastDeliveryMode.fromPlaybackState(
        const _StateWithDeliveryMode(itemUid: 'library:item-42'),
      ),
      CastDeliveryMode.lanRelay,
    );
  });

  testWidgets('CastDeliveryModeBadge shows distinct direct and relay banners', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(const CastDeliveryModeBadge(mode: CastDeliveryMode.direct)),
    );
    expect(find.byKey(const Key('cast_mode_badge_direct')), findsOneWidget);
    expect(find.textContaining('Direct playback'), findsOneWidget);

    await tester.pumpWidget(
      _wrap(const CastDeliveryModeBadge(mode: CastDeliveryMode.lanRelay)),
    );
    expect(find.byKey(const Key('cast_mode_badge_relay')), findsOneWidget);
    expect(find.textContaining('LAN relay active'), findsOneWidget);
  });

  testWidgets('CastManualProbeRow submits trimmed target, clears on clearCounter, and shows error text', (
    tester,
  ) async {
    String? probed;
    await tester.pumpWidget(
      _wrap(
        CastManualProbeRow(
          onProbe: (v) => probed = v,
          errorText: 'No DLNA renderer found',
          clearCounter: 0,
        ),
      ),
    );

    expect(find.byKey(const Key('cast_manual_probe_error')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('cast_manual_ip_field')),
      '  192.168.1.88  ',
    );
    await tester.tap(find.byKey(const Key('cast_manual_connect_btn')));
    await tester.pump();
    expect(probed, '192.168.1.88');

    // Incrementing clearCounter clears the input field.
    await tester.pumpWidget(
      _wrap(
        CastManualProbeRow(
          onProbe: (v) => probed = v,
          clearCounter: 1,
        ),
      ),
    );
    await tester.pump();
    final tf = tester.widget<TextField>(
      find.byKey(const Key('cast_manual_ip_field')),
    );
    expect(tf.controller?.text, isEmpty);
  });

  testWidgets('CastResumeLocallyButton formats position and returns positionMs', (
    tester,
  ) async {
    int? resumedAt;
    await tester.pumpWidget(
      _wrap(
        CastResumeLocallyButton(
          positionMs: 125000,
          onResumeLocally: (ms) => resumedAt = ms,
        ),
      ),
    );

    expect(find.textContaining('02:05'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cast_resume_locally_btn')));
    await tester.pump();
    expect(resumedAt, 125000);
  });

  testWidgets('CastDeviceSheet embeds badge & resume in active card, disables seek when duration<=0, and collapses manual probe below devices', (
    tester,
  ) async {
    final core = _CastSheetFakeCore(
      devices: const [
        FiraCastDevice(
          id: 'dlna-1',
          name: 'Living Room TV',
          kind: 'dlna',
          host: '192.168.1.20',
          port: 8200,
        ),
      ],
      status: const FiraCastPlaybackState(
        deviceId: 'dlna-1',
        deviceName: 'Living Room TV',
        kind: 'dlna',
        isPlaying: true,
        positionMs: 45000,
        durationMs: 0,
        volume: 0.7,
        itemUid: 'direct-url:live',
        title: 'Live Stream',
        subtitle: '',
      ),
    );

    await tester.pumpWidget(
      _wrapSheet(
        core,
        CastDeviceSheet(itemId: 1, onResumeLocally: (_) {}),
      ),
    );
    await tester.pumpAndSettle();

    // Badge and Resume Locally live INSIDE the active session card.
    final activeCard = find.byKey(const Key('cast_active_session_card'));
    expect(activeCard, findsOneWidget);
    expect(
      find.descendant(
        of: activeCard,
        matching: find.byKey(const Key('cast_mode_badge_direct')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: activeCard,
        matching: find.byKey(const Key('cast_resume_locally_btn')),
      ),
      findsOneWidget,
    );

    // Seek slider is disabled when durationMs <= 0.
    final seekSlider = tester.widget<Slider>(
      find.byKey(const Key('cast_seek_slider')),
    );
    expect(seekSlider.onChanged, isNull);

    // Manual probe footer sits BELOW discovered devices and starts collapsed.
    final deviceTop = tester.getTopLeft(find.text('Living Room TV')).dy;
    final footerTop = tester
        .getTopLeft(find.byKey(const Key('cast_manual_probe_footer')))
        .dy;
    expect(footerTop, greaterThan(deviceTop));
    expect(find.byKey(const Key('cast_manual_ip_field')), findsNothing);

    // Expanding manual probe, submitting IP -> clears input & shows confirmation SnackBar.
    await tester.tap(find.byKey(const Key('cast_manual_probe_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('cast_manual_ip_field')),
      '192.168.1.99',
    );
    await tester.tap(find.byKey(const Key('cast_manual_connect_btn')));
    await tester.pumpAndSettle();

    expect(core.lastProbedTarget, '192.168.1.99');
    expect(find.text('Bedroom TV'), findsOneWidget);
    expect(find.textContaining('Bedroom TV'), findsWidgets);
    final clearedTf = tester.widget<TextField>(
      find.byKey(const Key('cast_manual_ip_field')),
    );
    expect(clearedTf.controller?.text, isEmpty);
  });

  testWidgets('CastDeviceSheet auto-expands manual probe footer when no devices found', (
    tester,
  ) async {
    final core = _CastSheetFakeCore(devices: const []);
    await tester.pumpWidget(_wrapSheet(core, const CastDeviceSheet(itemId: 1)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cast_manual_ip_field')), findsOneWidget);
  });
}
