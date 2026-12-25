import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/cast/connect_device_badge.dart';
import 'package:fira_player/src/features/cast/connect_pairing_host.dart';
import 'package:fira_player/src/features/cast/connect_remote_pad_widgets.dart';
import 'package:fira_player/src/features/cast/connect_remote_page.dart';
import 'package:fira_player/src/features/cast/connect_settings_card.dart';
import 'package:fira_player/src/features/player/player_session_helpers.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _RemoteControlCall {
  const _RemoteControlCall({
    required this.deviceId,
    required this.kind,
    this.positionMs,
    this.volume,
  });

  final String deviceId;
  final String kind;
  final int? positionMs;
  final double? volume;
}

class _FakeConnectRemoteCore extends FiraCoreService {
  _FakeConnectRemoteCore({
    this.devices = const [],
    this.failPing = false,
  });

  final List<FiraConnectDevice> devices;
  final bool failPing;
  final List<_RemoteControlCall> controls = [];
  final List<String> pingedDevices = [];
  List<FiraLocalCommand> pendingCommands = const [];

  double currentVolume = 0.6;
  bool playing = true;

  @override
  Future<int> connectStart() async => 47655;

  @override
  Future<FiraConnectSettings> connectSettings() async =>
      const FiraConnectSettings(
        deviceId: 'phone-self',
        deviceName: 'My Phone',
        allowControl: true,
        port: 47655,
        started: true,
      );

  @override
  Future<List<FiraConnectDevice>> connectDevices() async => devices;

  @override
  Future<List<FiraConnectEvent>> connectPollEvents() async => const [];

  @override
  Future<List<FiraLocalCommand>> connectPollCommands() async {
    final out = pendingCommands;
    pendingCommands = const [];
    return out;
  }

  @override
  Future<FiraRemoteState> connectRemoteState(String deviceId) async {
    pingedDevices.add(deviceId);
    if (failPing) {
      throw Exception('Device unreachable on LAN');
    }
    return FiraRemoteState(
      state: playing ? 'playing' : 'paused',
      media: FiraRemoteMediaInfo(
        uid: 'tmdb:movie:335984',
        title: deviceId == 'tablet-1' ? 'Dune: Part Two' : 'Blade Runner 2049',
        subtitle: 'S01E02 · 4K HDR',
        container: 'mkv',
        durationMs: 7200000,
      ),
      positionMs: 180000,
      durationMs: 7200000,
      volume: currentVolume,
      queueIndex: 1,
      queueLen: 10,
    );
  }

  @override
  Future<void> connectControl({
    required String deviceId,
    required String kind,
    int? positionMs,
    double? volume,
  }) async {
    controls.add(
      _RemoteControlCall(
        deviceId: deviceId,
        kind: kind,
        positionMs: positionMs,
        volume: volume,
      ),
    );
    if (kind == 'toggle') playing = !playing;
    if (kind == 'volume' && volume != null) currentVolume = volume;
  }
}

class _StubPlayer extends Fake implements Player {
  @override
  final PlayerState state = PlayerState(position: const Duration(seconds: 120));

  final List<String> calls = [];

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> playOrPause() async => calls.add('toggle');

  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek:${position.inMilliseconds}');

  @override
  Future<void> setRate(double rate) async => calls.add('rate:$rate');
}

Widget _wrap(_FakeConnectRemoteCore core, Widget child) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: child,
    ),
  );
}

void main() {
  const pcDevice = FiraConnectDevice(
    deviceId: 'pc-1',
    name: 'Studio Windows PC',
    platform: 'windows',
    host: '192.168.1.10',
    port: 47655,
    paired: true,
    connected: true,
  );

  const tabletDevice = FiraConnectDevice(
    deviceId: 'tablet-1',
    name: 'Bedroom iPad Pro',
    platform: 'ios',
    host: '192.168.1.18',
    port: 47655,
    paired: true,
    connected: true,
  );

  group('Device role inference, speed cycle, and jump parser', () {
    test('infers Desktop, Tablet, TV, and Mobile roles accurately', () {
      expect(inferConnectDeviceRole(pcDevice), ConnectDeviceRole.desktop);
      expect(inferConnectDeviceRole(tabletDevice), ConnectDeviceRole.tablet);
      expect(
        inferConnectDeviceRole(
          const FiraConnectDevice(
            deviceId: 'tv-1',
            name: 'Living Room TV',
            platform: 'android',
            host: '192.168.1.25',
            port: 47655,
            paired: true,
            connected: false,
          ),
        ),
        ConnectDeviceRole.tv,
      );
      expect(
        inferConnectDeviceRole(
          const FiraConnectDevice(
            deviceId: 'phone-1',
            name: 'Pixel 9',
            platform: 'android',
            host: '192.168.1.30',
            port: 47655,
            paired: false,
            connected: false,
          ),
        ),
        ConnectDeviceRole.mobile,
      );
    });

    test('cycles cinema playback speeds and formats labels', () {
      var s = 1.0;
      final seen = <String>[];
      for (var i = 0; i < 5; i++) {
        s = nextRemotePlaybackSpeed(s);
        seen.add(formatRemoteSpeed(s));
      }
      expect(seen, ['1.25x', '1.5x', '2.0x', '0.75x', '1.0x']);
    });

    test('parses MM:SS, HH:MM:SS, and unit jump timestamps', () {
      expect(
        parseRemoteJumpTimestamp('12:30'),
        const Duration(minutes: 12, seconds: 30),
      );
      expect(
        parseRemoteJumpTimestamp('1:05:10'),
        const Duration(hours: 1, minutes: 5, seconds: 10),
      );
      expect(parseRemoteJumpTimestamp('90s'), const Duration(seconds: 90));
      expect(parseRemoteJumpTimestamp('5m'), const Duration(minutes: 5));
      expect(parseRemoteJumpTimestamp('Interstellar'), isNull);
    });
  });

  group('Fira Connect Hub entry & full-screen Phone Remote Pad', () {
    testWidgets(
      'ConnectSettingsCard renders embedded remote panel & launches full-screen ConnectRemotePage',
      (tester) async {
        final core = _FakeConnectRemoteCore(devices: const [pcDevice]);
        await tester.pumpWidget(
          _wrap(
            core,
            const Scaffold(
              body: SingleChildScrollView(child: ConnectSettingsCard()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('connect_embedded_remote_panel')),
          findsOneWidget,
        );
        expect(find.text('Desktop'), findsWidgets);
        expect(find.text('Phone Remote'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('connect_embedded_fullscreen_btn')),
        );
        await tester.tap(find.byKey(const Key('connect_embedded_fullscreen_btn')));
        await tester.pumpAndSettle();
        expect(
          core.controls.any((c) => c.kind == 'toggle_fullscreen'),
          isTrue,
        );

        await tester.ensureVisible(
          find.byKey(const Key('connect_hub_open_remote_pad_btn')),
        );
        await tester.tap(find.byKey(const Key('connect_hub_open_remote_pad_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('connect_remote_page')), findsOneWidget);
        expect(find.text('Blade Runner 2049'), findsOneWidget);
      },
    );

    testWidgets(
      'ConnectRemotePage touchpad gestures, D-Pad mode, transport, volume, quick actions, and device switcher',
      (tester) async {
        tester.view.physicalSize = const Size(430, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final core = _FakeConnectRemoteCore(
          devices: const [pcDevice, tabletDevice],
        );
        await tester.pumpWidget(
          _wrap(core, const ConnectRemotePage(device: pcDevice)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Studio Windows PC'), findsOneWidget);
        expect(find.text('Desktop'), findsOneWidget);
        expect(find.text('Blade Runner 2049'), findsOneWidget);
        expect(find.byKey(const Key('remote_touchpad_surface')), findsOneWidget);

        // Touchpad: single tap -> toggle play/pause
        await tester.tap(find.byKey(const Key('remote_touchpad_surface')));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'toggle');

        // Touchpad: swipe right -> seek_forward (+10s)
        await tester.drag(
          find.byKey(const Key('remote_touchpad_surface')),
          const Offset(120, 0),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(core.controls.last.kind, 'seek_forward');
        expect(core.controls.last.positionMs, 10000);
        await tester.pump(const Duration(milliseconds: 800));

        // Touchpad: swipe left -> seek_backward (-10s)
        await tester.drag(
          find.byKey(const Key('remote_touchpad_surface')),
          const Offset(-120, 0),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(core.controls.last.kind, 'seek_backward');
        expect(core.controls.last.positionMs, 10000);
        await tester.pump(const Duration(milliseconds: 800));

        // Touchpad: swipe up -> volume up
        await tester.drag(
          find.byKey(const Key('remote_touchpad_surface')),
          const Offset(0, -100),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(core.controls.last.kind, 'volume');
        expect(core.controls.last.volume, closeTo(0.7, 0.01));
        await tester.pump(const Duration(milliseconds: 800));

        // Switch to D-Pad mode
        await tester.tap(find.text('D-Pad'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('remote_dpad_surface')), findsOneWidget);

        for (final entry in <String, String>{
          'remote_dpad_up': 'dpad_up',
          'remote_dpad_down': 'dpad_down',
          'remote_dpad_left': 'dpad_left',
          'remote_dpad_right': 'dpad_right',
          'remote_dpad_select': 'dpad_select',
          'remote_dpad_back': 'back',
          'remote_dpad_menu': 'menu',
        }.entries) {
          await tester.tap(find.byKey(Key(entry.key)));
          await tester.pumpAndSettle();
          expect(core.controls.last.kind, entry.value);
        }

        // Transport & Volume buttons
        await tester.tap(find.byKey(const Key('remote_btn_seek_back')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'seek_backward');
        expect(core.controls.last.positionMs, 10000);

        await tester.tap(find.byKey(const Key('remote_btn_seek_forward')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'seek_forward');
        expect(core.controls.last.positionMs, 30000);

        await tester.tap(find.byKey(const Key('remote_btn_previous')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'previous');

        await tester.tap(find.byKey(const Key('remote_btn_next')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'next');

        await tester.tap(find.byKey(const Key('remote_btn_mute')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'toggle_mute');

        // Quick Cinema Actions: Speed, Audio, Subtitle, Fullscreen, Keyboard
        await tester.ensureVisible(find.byKey(const Key('remote_action_speed')));
        await tester.tap(find.byKey(const Key('remote_action_speed')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'set_speed');
        expect(core.controls.last.volume, closeTo(1.25, 0.01));

        await tester.tap(find.byKey(const Key('remote_action_audio')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'cycle_audio');

        await tester.tap(find.byKey(const Key('remote_action_subtitle')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'cycle_subtitle');

        await tester.tap(find.byKey(const Key('remote_action_fullscreen')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'toggle_fullscreen');

        await tester.tap(find.byKey(const Key('remote_action_keyboard')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('remote_keyboard_input_field')),
          '12:30',
        );
        await tester.tap(find.byKey(const Key('remote_keyboard_send_btn')));
        await tester.pumpAndSettle();
        expect(core.controls.last.kind, 'text:12:30');

        // Switch peer from Desktop PC to Tablet
        await tester.tap(find.byKey(const Key('remote_device_switcher_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bedroom iPad Pro'));
        await tester.pumpAndSettle();
        expect(core.pingedDevices, contains('tablet-1'));
        expect(find.text('Dune: Part Two'), findsOneWidget);
        expect(find.text('Tablet'), findsOneWidget);
      },
    );

    testWidgets(
      'ConnectRemotePage displays error banner and Retry when peer is unreachable',
      (tester) async {
        final core = _FakeConnectRemoteCore(
          devices: const [pcDevice],
          failPing: true,
        );
        await tester.pumpWidget(
          _wrap(core, const ConnectRemotePage(device: pcDevice)),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('connect_remote_page_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('connect_remote_page_retry_btn')),
          findsOneWidget,
        );
      },
    );
  });

  group('Receiver-side command execution (Player & Global UI)', () {
    test('applyPlayerConnectCommand dispatches all extended remote commands', () async {
      final player = _StubPlayer();
      final log = <String>[];

      final commands = <FiraLocalCommand>[
        const FiraLocalCommand(kind: 'next'),
        const FiraLocalCommand(kind: 'previous'),
        const FiraLocalCommand(kind: 'seek_relative', volume: -10.0),
        const FiraLocalCommand(kind: 'seek_forward', positionMs: 30000),
        const FiraLocalCommand(kind: 'seek_backward', positionMs: 10000),
        const FiraLocalCommand(kind: 'toggle_mute'),
        const FiraLocalCommand(kind: 'toggle_fullscreen'),
        const FiraLocalCommand(kind: 'set_speed', volume: 1.5),
        const FiraLocalCommand(kind: 'cycle_audio'),
        const FiraLocalCommand(kind: 'cycle_subtitle'),
        const FiraLocalCommand(kind: 'dpad_up'),
        const FiraLocalCommand(kind: 'dpad_select'),
        const FiraLocalCommand(kind: 'back'),
        const FiraLocalCommand(kind: 'menu'),
        const FiraLocalCommand(kind: 'text:05:30'),
      ];

      for (final cmd in commands) {
        await applyPlayerConnectCommand(
          cmd: cmd,
          player: player,
          onStop: () => log.add('stop'),
          onSetVolume: (v) => log.add('vol:$v'),
          onOpenQueueTarget: (t, a) async {},
          onNext: () => log.add('next'),
          onPrevious: () => log.add('previous'),
          onSeekRelative: (d) => log.add('seekRel:${d.inMilliseconds}'),
          onToggleMute: () => log.add('mute'),
          onToggleFullscreen: () => log.add('fullscreen'),
          onSetSpeed: (s) => log.add('speed:$s'),
          onCycleAudio: () => log.add('audio'),
          onCycleSubtitle: () => log.add('subtitle'),
          onDpad: (k) => log.add('dpad:$k'),
          onSendText: (t) => log.add('text:$t'),
        );
      }

      expect(log, [
        'next',
        'previous',
        'seekRel:-10000',
        'seekRel:30000',
        'seekRel:-10000',
        'mute',
        'fullscreen',
        'speed:1.5',
        'audio',
        'subtitle',
        'dpad:dpad_up',
        'dpad:dpad_select',
        'dpad:back',
        'dpad:menu',
        'text:05:30',
      ]);
    });

    testWidgets(
      'ConnectPairingHost handles non-player remote text input gracefully',
      (tester) async {
        final core = _FakeConnectRemoteCore()
          ..pendingCommands = const [
            FiraLocalCommand(kind: 'text:Hello Desktop'),
          ];
        await tester.pumpWidget(
          _wrap(
            core,
            const Scaffold(
              body: ConnectPairingHost(child: Text('Home Screen')),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pumpAndSettle();

        expect(find.text('Remote input: Hello Desktop'), findsOneWidget);
      },
    );
  });
}
