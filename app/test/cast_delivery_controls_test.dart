import 'package:fira_player/src/features/cast/cast_delivery_controls.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: firaDarkTheme(),
  home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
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

  testWidgets('CastManualProbeRow submits trimmed target and shows error text', (
    tester,
  ) async {
    String? probed;
    await tester.pumpWidget(
      _wrap(
        CastManualProbeRow(
          onProbe: (v) => probed = v,
          errorText: 'No DLNA renderer found',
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
}
