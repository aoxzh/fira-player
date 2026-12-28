import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/sources/lan_push_qr_dialog.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeLanPushCore extends FiraCoreService {
  final List<(String, String)> setCalls = <(String, String)>[];
  final List<Map<String, dynamic>> queue = <Map<String, dynamic>>[];
  bool failStart = false;
  int pollCount = 0;

  @override
  Future<void> setSetting(String key, String value) async {
    setCalls.add((key, value));
    if (key == kFiraCmdLanPushStart && failStart) {
      throw StateError('no private LAN IPv4 address available');
    }
  }

  @override
  Future<String?> getSetting(String key) async {
    if (key == kFiraCmdResultLanPushStart) {
      return jsonEncode({
        'url': 'http://192.168.1.25:55123/?token=AbCdEfGhIjKlMnOpQrStUvWxYz012345',
        'expires_at_ms': 9999999999999,
        'port': 55123,
        'mode': 'push',
        'allow_iptv': false,
      });
    }
    if (key == kFiraQueryLanPushPoll) {
      pollCount++;
      if (queue.isEmpty) return '[]';
      final out = jsonEncode(queue);
      queue.clear();
      return out;
    }
    return null;
  }
}

Widget _wrap(Widget child) {
  return ProviderScope(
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
}

void main() {
  testWidgets(
    'starts lan_push with allow_iptv flag, polls payloads, and stops on close',
    (tester) async {
      final core = _FakeLanPushCore();
      final received = <LanPushPayload>[];

      await tester.pumpWidget(
        _wrap(
          LanPushQrDialog(
            core: core,
            allowIptv: false,
            pollInterval: const Duration(milliseconds: 50),
            onPayloadReceived: received.add,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('lan_push_qr_dialog')), findsOneWidget);
      expect(find.byKey(const Key('lan_push_qr_code')), findsOneWidget);
      final startCall = core.setCalls.firstWhere(
        (c) => c.$1 == kFiraCmdLanPushStart,
      );
      final startJson = jsonDecode(startCall.$2) as Map<String, dynamic>;
      expect(startJson['mode'], 'push');
      expect(startJson['allow_iptv'], isFalse);

      // Enqueue a simulated phone push and wait for poll tick.
      core.queue.add({
        'id': 7,
        'kind': 'stream_url',
        'value': 'https://example.com/movie.mp4',
      });
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(received, hasLength(1));
      expect(received.first.kind, 'stream_url');
      expect(received.first.value, 'https://example.com/movie.mp4');
      expect(find.text('Stream URL'), findsOneWidget);

      // Disposing widget MUST emit lan_push:stop.
      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pump();
      expect(
        core.setCalls.any((c) => c.$1 == kFiraCmdLanPushStop),
        isTrue,
      );
    },
  );

  testWidgets('displays error state and retry action when start fails', (
    tester,
  ) async {
    final core = _FakeLanPushCore()..failStart = true;

    await tester.pumpWidget(
      _wrap(
        LanPushQrDialog(
          core: core,
          pollInterval: const Duration(seconds: 5),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('lan_push_error_box')), findsOneWidget);
    expect(find.textContaining('no private LAN IPv4'), findsOneWidget);

    core.failStart = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lan_push_qr_code')), findsOneWidget);
  });
}
