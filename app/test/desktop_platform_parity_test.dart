import 'dart:io';

import 'package:fira_player/src/features/player/desktop_platform_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Desktop AFR refresh-rate matcher', () {
    test('matches 23.976fps to exact fractional or clean integer multiples and rejects 60Hz', () {
      // Prefers exact 23.976Hz (or Win32 truncated 23Hz) over 24/48/120Hz.
      expect(
        pickBestDesktopRefreshRate(23.976, [23, 24, 48, 60, 120], win32Truncated: true),
        23,
      );
      // Falls back cleanly to 24Hz, 48Hz, 72Hz, or 120Hz.
      expect(pickBestDesktopRefreshRate(23.976, [48, 60, 120]), 48);
      expect(pickBestDesktopRefreshRate(23.976, [60, 72, 120]), 72);
      expect(pickBestDesktopRefreshRate(23.976, [60, 120]), 120);
      // Strictly rejects 3:2 pulldown judder when only 60Hz is available.
      expect(pickBestDesktopRefreshRate(23.976, [60]), isNull);
    });

    test('matches 25fps to 50/100Hz and 29.97fps to 59.94/60Hz', () {
      expect(pickBestDesktopRefreshRate(25.0, [50, 60, 100]), 50);
      expect(pickBestDesktopRefreshRate(25.0, [60, 100]), 100);
      expect(
        pickBestDesktopRefreshRate(29.97, [59, 60, 120], win32Truncated: true),
        59,
      );
      expect(pickBestDesktopRefreshRate(29.97, [60, 120]), 60);
    });

    test('rejects invalid or out-of-range fps values', () {
      expect(pickBestDesktopRefreshRate(0, [60]), isNull);
      expect(pickBestDesktopRefreshRate(-24, [24, 60]), isNull);
      expect(pickBestDesktopRefreshRate(double.nan, [60]), isNull);
      expect(pickBestDesktopRefreshRate(500, [60]), isNull);
    });
  });

  group('DesktopPlatformBridge AFR & restore', () {
    const channel = MethodChannel('test.fira/desktop_platform_afr');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'setAutoFrameRate') {
          return <String, Object>{
            'matched': true,
            'appliedHz': 48.0,
            'originalHz': 60.0,
            'strategy': 'win32_cds',
          };
        }
        if (call.method == 'restoreDisplayMode') {
          return true;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('Windows, macOS & Linux apply AFR, deduplicate same fps, and restore on disable', () async {
      for (final platform in [
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      ]) {
        calls.clear();
        final bridge = DesktopPlatformBridge.forTesting(
          channel: channel,
          platformOverride: platform,
        );
        addTearDown(bridge.disposeForTesting);

        expect(bridge.isAfrSupported, isTrue);

        final first = await bridge.maybeApplyAfr(videoFps: 23.976, enabled: true);
        expect(first.active, isTrue);
        expect(first.appliedHz, 48.0);
        expect(first.badgeLabel, 'AFR 48Hz');
        expect(first.hudLabel, '23.976 fps → 48 Hz');
        expect(calls.length, 1);
        expect(calls.first.method, 'setAutoFrameRate');
        expect((calls.first.arguments as Map)['fps'], 23.976);

        // Second call with same fps is deduplicated without losing appliedHz.
        final cached = await bridge.maybeApplyAfr(videoFps: 23.976, enabled: true);
        expect(cached.active, isTrue);
        expect(cached.appliedHz, 48.0);
        expect(calls.length, 1);

        // Disabling AFR immediately restores the original display mode.
        final off = await bridge.maybeApplyAfr(videoFps: 23.976, enabled: false);
        expect(off.active, isFalse);
        expect(calls.last.method, 'restoreDisplayMode');
      }
    });

    test('Android and iOS report AFR unsupported and do not invoke channel', () async {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        final bridge = DesktopPlatformBridge.forTesting(
          channel: channel,
          platformOverride: platform,
        );
        addTearDown(bridge.disposeForTesting);

        expect(bridge.isAfrSupported, isFalse);
        final res = await bridge.setAutoFrameRate(23.976);
        expect(res.matched, isFalse);
        expect(calls, isEmpty);
      }
    });

    test('macOS & Linux setKeepScreenOn deduplicates and releases cleanly', () async {
      final keepChannel = const MethodChannel('test.fira/desktop_platform_wakelock');
      final keepCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(keepChannel, (call) async {
            keepCalls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(keepChannel, null);
      });

      for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
        keepCalls.clear();
        final bridge = DesktopPlatformBridge.forTesting(
          channel: keepChannel,
          platformOverride: platform,
        );
        addTearDown(bridge.disposeForTesting);

        expect(bridge.isKeepScreenOnSupported, isTrue);
        expect(bridge.isKeepScreenOnActive, isFalse);

        expect(await bridge.setKeepScreenOn(true), isTrue);
        expect(bridge.isKeepScreenOnActive, isTrue);
        expect(keepCalls.length, 1);
        expect(keepCalls.last.method, 'setKeepScreenOn');
        expect((keepCalls.last.arguments as Map)['keepOn'], isTrue);

        // Duplicate enable is deduplicated.
        expect(await bridge.setKeepScreenOn(true), isTrue);
        expect(keepCalls.length, 1);

        // Release transitions back to false.
        expect(await bridge.setKeepScreenOn(false), isTrue);
        expect(bridge.isKeepScreenOnActive, isFalse);
        expect(keepCalls.length, 2);
        expect((keepCalls.last.arguments as Map)['keepOn'], isFalse);
      }

      // Windows handles keep-screen-on directly via Win32 SetThreadExecutionState.
      keepCalls.clear();
      final winBridge = DesktopPlatformBridge.forTesting(
        channel: keepChannel,
        platformOverride: TargetPlatform.windows,
      );
      addTearDown(winBridge.disposeForTesting);
      expect(winBridge.isKeepScreenOnSupported, isFalse);
      expect(await winBridge.setKeepScreenOn(true), isFalse);
      expect(keepCalls, isEmpty);
    });
  });

  group('DesktopPlatformBridge macOS Now Playing & Linux MPRIS2 media controls', () {
    const channel = MethodChannel('test.fira/desktop_platform_media');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('macOS & Linux start/update/stop media session and route native actions', () async {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
        calls.clear();
        var now = DateTime(2026, 1, 1, 12, 0, 0);
        final bridge = DesktopPlatformBridge.forTesting(
          channel: channel,
          platformOverride: platform,
          clock: () => now,
        );
        addTearDown(bridge.disposeForTesting);

        expect(bridge.isDesktopMediaSessionSupported, isTrue);

        final started = await bridge.startMediaSession(
          title: 'Dune: Part Two',
          subtitle: '4K HDR',
          duration: const Duration(minutes: 166),
          isPlaying: true,
          position: const Duration(seconds: 30),
          speed: 1.0,
          canSkipNext: true,
          canSkipPrev: false,
        );
        expect(started, isTrue);
        expect(calls.last.method, 'startMediaSession');
        final startArgs = calls.last.arguments as Map;
        expect(startArgs['title'], 'Dune: Part Two');
        expect(startArgs['subtitle'], '4K HDR');
        expect(startArgs['durationMs'], const Duration(minutes: 166).inMilliseconds);
        expect(startArgs['canSkipNext'], isTrue);

        // Throttled update within 1s with no state change is skipped.
        now = now.add(const Duration(seconds: 1));
        final skipped = await bridge.updateMediaSession(
          isPlaying: true,
          position: const Duration(seconds: 31),
          speed: 1.0,
          canSkipNext: true,
          canSkipPrev: false,
        );
        expect(skipped, isFalse);

        // Seek jump immediately pushes update.
        final jumped = await bridge.updateMediaSession(
          isPlaying: true,
          position: const Duration(seconds: 120),
          speed: 1.0,
          canSkipNext: true,
          canSkipPrev: false,
        );
        expect(jumped, isTrue);
        expect(calls.last.method, 'updateMediaSession');
        expect((calls.last.arguments as Map)['positionMs'], 120000);

        // Native -> Dart media actions bind cleanly.
        final log = <String>[];
        final sub = bridge.bindMediaActions(
          onPlay: () => log.add('play'),
          onPause: () => log.add('pause'),
          onTogglePlayPause: () => log.add('toggle'),
          onSeekTo: (d) => log.add('seekTo:${d.inMilliseconds}'),
          onSeekRelative: (d) => log.add('seekRel:${d.inMilliseconds}'),
          onNext: () => log.add('next'),
          onPrevious: () => log.add('prev'),
          onStop: () => log.add('stop'),
        );
        addTearDown(() => sub?.cancel());

        for (final payload in <Object>[
          {'type': 'play'},
          {'type': 'pause'},
          {'type': 'togglePlayPause'},
          {'type': 'next'},
          {'type': 'previous'},
          {'type': 'seekTo', 'positionMs': 45000},
          {'type': 'seekRelative', 'offsetMs': 10000},
          {'type': 'stop'},
        ]) {
          await bridge.handleMethodCall(MethodCall('onMediaAction', payload));
        }
        await Future<void>.delayed(Duration.zero);

        expect(log, [
          'play',
          'pause',
          'toggle',
          'next',
          'prev',
          'seekTo:45000',
          'seekRel:10000',
          'stop',
        ]);

        expect(await bridge.stopMediaSession(), isTrue);
        expect(calls.last.method, 'stopMediaSession');
      }
    });

    test('Windows delegates media session to SMTC rather than desktop_platform', () {
      final winBridge = DesktopPlatformBridge.forTesting(
        channel: channel,
        platformOverride: TargetPlatform.windows,
      );
      addTearDown(winBridge.disposeForTesting);
      expect(winBridge.isDesktopMediaSessionSupported, isFalse);
      expect(winBridge.isAfrSupported, isTrue);
      expect(winBridge.isPipSupported, isTrue);
    });
  });

  group('DesktopPlatformBridge Aspect-Locked PiP & restoreAll', () {
    const channel = MethodChannel('test.fira/desktop_platform_pip');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'setAutoFrameRate') {
          return <String, Object>{
            'matched': true,
            'appliedHz': 24.0,
            'originalHz': 60.0,
            'strategy': 'macos_cgdisplay',
          };
        }
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('enter/exit/toggle PiP clamps aspectRatio and restoreAll cleans up everything', () async {
      final bridge = DesktopPlatformBridge.forTesting(
        channel: channel,
        platformOverride: TargetPlatform.macOS,
      );
      addTearDown(bridge.disposeForTesting);

      expect(bridge.isPipSupported, isTrue);
      expect(bridge.isPipActive, isFalse);

      // Extreme aspect ratios are safely clamped into [0.5, 3.0].
      expect(await bridge.enterDesktopPip(aspectRatio: 10.0), isTrue);
      expect(bridge.isPipActive, isTrue);
      expect((calls.last.arguments as Map)['aspectRatio'], 3.0);

      expect(await bridge.startWindowDrag(), isTrue);
      expect(calls.last.method, 'startWindowDrag');

      await bridge.maybeApplyAfr(videoFps: 24.0, enabled: true);
      await bridge.setKeepScreenOn(true);
      await bridge.startMediaSession(title: 'Test Movie');

      // Handoff preserves active PiP/AFR/wakelock/media across seamless episode switch.
      calls.clear();
      await bridge.restoreAll(handoffToNextPlayer: true);
      expect(calls, isEmpty);
      expect(bridge.isPipActive, isTrue);
      expect(bridge.isKeepScreenOnActive, isTrue);

      // Full dispose ALWAYS exits PiP, restores display mode, releases wakelock, and stops media session.
      await bridge.restoreAll(handoffToNextPlayer: false);
      expect(bridge.isPipActive, isFalse);
      expect(bridge.isKeepScreenOnActive, isFalse);
      expect(
        calls.map((c) => c.method),
        containsAll([
          'exitDesktopPip',
          'restoreDisplayMode',
          'setKeepScreenOn',
          'stopMediaSession',
        ]),
      );
    });

    test('unbound plugin channel degrades gracefully without throwing', () async {
      const unbound = MethodChannel('test.fira/desktop_platform_unbound');
      final bridge = DesktopPlatformBridge.forTesting(
        channel: unbound,
        platformOverride: TargetPlatform.windows,
      );
      addTearDown(bridge.disposeForTesting);

      expect((await bridge.setAutoFrameRate(23.976)).matched, isFalse);
      expect(await bridge.enterDesktopPip(aspectRatio: 16 / 9), isFalse);
      expect(await bridge.restoreDisplayMode(), isFalse);
      await bridge.restoreAll();
    });
  });

  group('DesktopPipOverlay widget & native runner registration guard', () {
    testWidgets('DesktopPipOverlay exposes play/pause and exit PiP controls', (tester) async {
      final playingVN = ValueNotifier<bool>(true);
      addTearDown(playingVN.dispose);
      var playToggles = 0;
      var exits = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 480,
              height: 270,
              child: DesktopPipOverlay(
                playingListenable: playingVN,
                onPlayOrPause: () {
                  playToggles++;
                  playingVN.value = !playingVN.value;
                },
                onExitPip: () => exits++,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('desktop_pip_play_pause_btn')), findsOneWidget);
      expect(find.byKey(const Key('desktop_pip_exit_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('desktop_pip_play_pause_btn')));
      await tester.pump();
      expect(playToggles, 1);
      expect(playingVN.value, isFalse);

      await tester.tap(find.byKey(const Key('desktop_pip_exit_btn')));
      await tester.pump();
      expect(exits, 1);
    });

    test('native build files register all desktop parity sources and cleanup hooks', () {
      final winCmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
      expect(winCmake, contains('desktop_platform_controller.cpp'));

      final linuxCmake = File('linux/runner/CMakeLists.txt').readAsStringSync();
      expect(linuxCmake, contains('desktop_platform_linux.cc'));

      final macWindow = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
      expect(macWindow, contains('dev.fira.player/desktop_platform'));
      expect(macWindow, contains('CGDisplayCopyAllDisplayModes'));
      expect(macWindow, contains('CGDisplaySetDisplayMode'));
      expect(macWindow, contains('MPNowPlayingInfoCenter'));
      expect(macWindow, contains('MPRemoteCommandCenter'));
      expect(macWindow, contains('contentAspectRatio'));
      expect(macWindow, contains('didExitFullScreenNotification'));
      expect(macWindow, contains('subtracting(.fullScreen)'));

      final macDelegate = File('macos/Runner/AppDelegate.swift').readAsStringSync();
      expect(macDelegate, contains('applicationWillTerminate'));
      expect(macDelegate, contains('cleanupDesktopPlatformState'));

      final linuxSource = File('linux/runner/desktop_platform_linux.cc').readAsStringSync();
      expect(linuxSource, contains('org.mpris.MediaPlayer2.FiraPlayer'));
      expect(linuxSource, contains('g_bus_own_name'));
      expect(linuxSource, contains('gtk_window_set_keep_above'));
      expect(linuxSource, contains('GDK_HINT_ASPECT'));
      expect(linuxSource, contains('GDK_WINDOW_STATE_FULLSCREEN'));
      expect(linuxSource, contains('gtk_window_unfullscreen'));
    });
  });
}
