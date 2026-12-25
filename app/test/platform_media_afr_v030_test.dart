import 'package:fira_player/src/platform/frame_rate_bridge.dart';
import 'package:fira_player/src/platform/media_session_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pickBestRefreshRate (pure AFR algorithm)', () {
    const tvModes = <double>[23.976, 24.0, 25.0, 29.97, 30.0, 50.0, 59.94, 60.0];
    const phone120Modes = <double>[60.0, 90.0, 120.0];
    const phoneLtpoModes = <double>[24.0, 48.0, 60.0, 90.0, 120.0];
    const monitor144Modes = <double>[60.0, 144.0];
    const panel60Only = <double>[60.0];

    test('matches exact cinema & broadcast rates on full HDMI TV', () {
      expect(pickBestRefreshRate(23.976, tvModes), closeTo(23.976, 0.001));
      expect(pickBestRefreshRate(24.0, tvModes), closeTo(24.0, 0.001));
      expect(pickBestRefreshRate(25.0, tvModes), closeTo(25.0, 0.001));
      expect(pickBestRefreshRate(29.97, tvModes), closeTo(29.97, 0.001));
      expect(pickBestRefreshRate(30.0, tvModes), closeTo(30.0, 0.001));
      expect(pickBestRefreshRate(50.0, tvModes), closeTo(50.0, 0.001));
      expect(pickBestRefreshRate(59.94, tvModes), closeTo(59.94, 0.001));
      expect(pickBestRefreshRate(60.0, tvModes), closeTo(60.0, 0.001));
    });

    test('uses clean integer multiples on 120Hz phone and avoids 60Hz 3:2 judder', () {
      // 5 x 23.976 = 119.88 (~120Hz) -> zero 3:2 pulldown judder!
      expect(pickBestRefreshRate(23.976, phone120Modes), 120.0);
      expect(pickBestRefreshRate(24.0, phone120Modes), 120.0);
      // 25fps has no clean integer multiple among 60 / 90 / 120.
      expect(pickBestRefreshRate(25.0, phone120Modes), isNull);
      // 29.97 / 30 -> 2x = 60Hz (lower clean multiple than 90 / 120).
      expect(pickBestRefreshRate(29.97, phone120Modes), 60.0);
      expect(pickBestRefreshRate(30.0, phone120Modes), 60.0);
      expect(pickBestRefreshRate(59.94, phone120Modes), 60.0);
      expect(pickBestRefreshRate(60.0, phone120Modes), 60.0);
    });

    test('prefers 1x -> 2x -> 3x -> 5x -> 6x integer multiples cleanly', () {
      expect(pickBestRefreshRate(23.976, phoneLtpoModes), 24.0);
      expect(pickBestRefreshRate(24.0, const [48.0, 60.0, 120.0]), 48.0);
      expect(pickBestRefreshRate(24.0, const [60.0, 72.0, 120.0]), 72.0);
      expect(pickBestRefreshRate(24.0, const [60.0, 96.0, 120.0]), 96.0);
      expect(pickBestRefreshRate(24.0, monitor144Modes), 144.0);
      expect(pickBestRefreshRate(25.0, const [50.0, 60.0, 100.0]), 50.0);
      expect(pickBestRefreshRate(25.0, const [60.0, 100.0, 120.0]), 100.0);
    });

    test('distinguishes precise 119.88Hz vs nominal 120Hz for 23.976fps', () {
      expect(
        pickBestRefreshRate(23.976, const [60.0, 119.88, 120.0]),
        closeTo(119.88, 0.001),
      );
      expect(
        pickBestRefreshRate(24.0, const [60.0, 119.88, 120.0]),
        closeTo(120.0, 0.001),
      );
      expect(
        pickBestRefreshRate(23.976, const [23.976, 24.0, 47.952, 119.88]),
        closeTo(23.976, 0.001),
      );
    });

    test('avoids 60Hz 3:2 judder on 60Hz-only display by returning null', () {
      expect(pickBestRefreshRate(23.976, panel60Only), isNull);
      expect(pickBestRefreshRate(24.0, panel60Only), isNull);
      expect(pickBestRefreshRate(25.0, panel60Only), isNull);
      expect(pickBestRefreshRate(50.0, panel60Only), isNull);
      expect(pickBestRefreshRate(29.97, panel60Only), 60.0);
      expect(pickBestRefreshRate(59.94, panel60Only), 60.0);
    });

    test('respects seamlessHz when allowNonSeamless is false', () {
      const allModes = <double>[23.976, 24.0, 48.0, 60.0, 120.0];
      const seamlessOnly = <double>[60.0, 120.0];

      // Seamless-only picks 120Hz (5x) instead of non-seamless 23.976Hz HDMI switch.
      expect(
        pickBestRefreshRate(
          23.976,
          allModes,
          seamlessHz: seamlessOnly,
          allowNonSeamless: false,
        ),
        120.0,
      );
      // Allowing non-seamless unlocks native 23.976Hz.
      expect(
        pickBestRefreshRate(
          23.976,
          allModes,
          seamlessHz: seamlessOnly,
          allowNonSeamless: true,
        ),
        closeTo(23.976, 0.001),
      );
      // If no seamless mode matches (e.g. 25fps with [60, 120] seamless), returns null.
      expect(
        pickBestRefreshRate(
          25.0,
          const [50.0, 60.0, 120.0],
          seamlessHz: seamlessOnly,
          allowNonSeamless: false,
        ),
        isNull,
      );
    });

    test('rejects invalid fps and empty/invalid display rates', () {
      expect(pickBestRefreshRate(0.0, tvModes), isNull);
      expect(pickBestRefreshRate(-24.0, tvModes), isNull);
      expect(pickBestRefreshRate(double.nan, tvModes), isNull);
      expect(pickBestRefreshRate(double.infinity, tvModes), isNull);
      expect(pickBestRefreshRate(5.0, tvModes), isNull);
      expect(pickBestRefreshRate(24.0, const []), isNull);
      expect(pickBestRefreshRate(60.0, const [24.0, 30.0]), isNull);
    });
  });

  group('FiraFrameRateBridge (MethodChannel)', () {
    const channel = MethodChannel('test.fira/frame_rate');
    final recordedCalls = <MethodCall>[];

    setUp(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'matchFrameRate':
            final args = call.arguments as Map<Object?, Object?>;
            final fps = (args['fps'] as num).toDouble();
            final allowNonSeamless = args['allowNonSeamless'] == true;
            return <String, Object>{
              'matched': true,
              'appliedHz': allowNonSeamless ? 23.976 : 120.0,
              'modeId': allowNonSeamless ? 3 : 1,
              'strategy': fps > 0 ? 'display_mode_and_surface' : 'invalid_fps',
            };
          case 'restoreDefaultFrameRate':
            return <String, Object>{
              'restored': true,
              'appliedHz': 120.0,
              'modeId': 1,
            };
          case 'getDisplayRefreshCapabilities':
            return <String, Object?>{
              'supported': true,
              'seamlessSupported': true,
              'currentHz': 120.0,
              'currentModeId': 1,
              'defaultModeId': 1,
              'supportedHz': <double>[23.976, 24.0, 60.0, 120.0],
              'seamlessHz': <double>[60.0, 120.0],
              'physicalWidth': 3840,
              'physicalHeight': 2160,
              'afrActive': true,
              'appliedFps': 23.976,
            };
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('forwards matchFrameRate, restoreDefaultFrameRate, and capabilities', () async {
      final bridge = FiraFrameRateBridge.forTesting(
        channel: channel,
        isAndroidOverride: true,
      );

      final resSeamless = await bridge.matchFrameRate(23.976);
      expect(resSeamless.matched, isTrue);
      expect(resSeamless.appliedHz, 120.0);
      expect(resSeamless.modeId, 1);
      expect(resSeamless.strategy, 'display_mode_and_surface');

      final resFull = await bridge.matchFrameRate(
        23.976,
        allowNonSeamless: true,
      );
      expect(resFull.matched, isTrue);
      expect(resFull.appliedHz, closeTo(23.976, 0.001));
      expect(resFull.modeId, 3);

      final caps = await bridge.getDisplayRefreshCapabilities();
      expect(caps.supported, isTrue);
      expect(caps.seamlessSupported, isTrue);
      expect(caps.currentHz, 120.0);
      expect(caps.supportedHz, const [23.976, 24.0, 60.0, 120.0]);
      expect(caps.seamlessHz, const [60.0, 120.0]);
      expect(caps.physicalWidth, 3840);
      expect(caps.physicalHeight, 2160);
      expect(caps.afrActive, isTrue);
      expect(caps.appliedFps, closeTo(23.976, 0.001));

      final restored = await bridge.restoreDefaultFrameRate();
      expect(restored, isTrue);

      expect(
        recordedCalls.map((c) => c.method).toList(),
        [
          'matchFrameRate',
          'matchFrameRate',
          'getDisplayRefreshCapabilities',
          'restoreDefaultFrameRate',
        ],
      );
    });

    test('gracefully no-ops on non-Android platforms and invalid fps', () async {
      final desktopBridge = FiraFrameRateBridge.forTesting(
        channel: channel,
        isAndroidOverride: false,
      );

      expect(
        await desktopBridge.matchFrameRate(23.976),
        FiraFrameRateMatchResult.unmatched,
      );
      expect(await desktopBridge.restoreDefaultFrameRate(), isFalse);
      expect(
        await desktopBridge.getDisplayRefreshCapabilities(),
        FiraDisplayRefreshCapabilities.unsupported,
      );
      expect(recordedCalls, isEmpty);

      final androidBridge = FiraFrameRateBridge.forTesting(
        channel: channel,
        isAndroidOverride: true,
      );
      final bad = await androidBridge.matchFrameRate(-1.0);
      expect(bad.matched, isFalse);
      expect(bad.strategy, 'invalid_fps');
      expect(recordedCalls, isEmpty);
    });

    test('degrades cleanly on MissingPluginException', () async {
      const unboundChannel = MethodChannel('test.fira/frame_rate_unbound');
      final bridge = FiraFrameRateBridge.forTesting(
        channel: unboundChannel,
        isAndroidOverride: true,
      );

      expect(
        await bridge.matchFrameRate(24.0),
        FiraFrameRateMatchResult.unmatched,
      );
      expect(await bridge.restoreDefaultFrameRate(), isFalse);
      expect(
        await bridge.getDisplayRefreshCapabilities(),
        FiraDisplayRefreshCapabilities.unsupported,
      );
    });
  });

  group('FiraMediaSessionBridge (Android MediaSession & Windows SMTC)', () {
    const channel = MethodChannel('test.fira/media_session');
    final recordedCalls = <MethodCall>[];

    setUp(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('invokes startSession, updatePlaybackState, setBackgroundAudioEnabled, and stopSession', () async {
      final bridge = FiraMediaSessionBridge.forTesting(
        channel: channel,
        isSupportedOverride: true,
      );
      addTearDown(bridge.dispose);

      final started = await bridge.startSession(
        title: 'Dune: Part Two',
        subtitle: '4K Dolby Vision • 23.976fps',
        duration: const Duration(hours: 2, minutes: 46),
        artworkPath: '/cache/posters/dune2.jpg',
        backgroundAudioEnabled: true,
        isPlaying: true,
        position: const Duration(minutes: 12),
        speed: 1.0,
        canSkipNext: true,
        canSkipPrev: false,
      );
      expect(started, isTrue);
      expect(bridge.isSessionActive, isTrue);

      final updated = await bridge.updatePlaybackState(
        isPlaying: false,
        position: const Duration(minutes: 15, seconds: 30),
        speed: 1.25,
        canSkipNext: true,
        canSkipPrev: true,
        duration: const Duration(hours: 2, minutes: 46),
      );
      expect(updated, isTrue);

      final bgToggled = await bridge.setBackgroundAudioEnabled(false);
      expect(bgToggled, isTrue);

      final stopped = await bridge.stopSession();
      expect(stopped, isTrue);
      expect(bridge.isSessionActive, isFalse);

      expect(recordedCalls.length, 4);
      expect(recordedCalls[0].method, 'startSession');
      final startArgs = recordedCalls[0].arguments as Map<Object?, Object?>;
      expect(startArgs['title'], 'Dune: Part Two');
      expect(startArgs['subtitle'], '4K Dolby Vision • 23.976fps');
      expect(startArgs['durationMs'], const Duration(hours: 2, minutes: 46).inMilliseconds);
      expect(startArgs['artworkPath'], '/cache/posters/dune2.jpg');
      expect(startArgs['backgroundAudioEnabled'], isTrue);
      expect(startArgs['canSkipNext'], isTrue);
      expect(startArgs['canSkipPrev'], isFalse);

      expect(recordedCalls[1].method, 'updatePlaybackState');
      final updateArgs = recordedCalls[1].arguments as Map<Object?, Object?>;
      expect(updateArgs['isPlaying'], isFalse);
      expect(
        updateArgs['positionMs'],
        const Duration(minutes: 15, seconds: 30).inMilliseconds,
      );
      expect(updateArgs['speed'], 1.25);
      expect(updateArgs['canSkipPrev'], isTrue);

      expect(recordedCalls[2].method, 'setBackgroundAudioEnabled');
      expect((recordedCalls[2].arguments as Map)['enabled'], isFalse);

      expect(recordedCalls[3].method, 'stopSession');
    });

    test('forwards all native media session callbacks through actions stream', () async {
      final bridge = FiraMediaSessionBridge.forTesting(
        channel: channel,
        isSupportedOverride: true,
      );
      addTearDown(bridge.dispose);

      final received = <FiraMediaSessionAction>[];
      final sub = bridge.actions.listen(received.add);
      addTearDown(sub.cancel);

      final nativePayloads = <Object>[
        {'type': 'play'},
        {'type': 'pause'},
        {'type': 'togglePlayPause'},
        {'type': 'seekTo', 'positionMs': 42000},
        {'type': 'seekRelative', 'offsetMs': -10000},
        {'type': 'seekRelative', 'offsetMs': 10000},
        {'type': 'next'},
        {'type': 'previous'},
        {'type': 'stop'},
        {'type': 'audioBecomingNoisy'},
        {'type': 'duckVolume', 'volumeFactor': 0.25},
        {'type': 'restoreVolume', 'volumeFactor': 1.0},
        // Unknown payloads should be safely ignored.
        {'type': 'unknownFutureAction'},
      ];

      for (final payload in nativePayloads) {
        await bridge.handleMethodCall(
          MethodCall(FiraMediaSessionBridge.onMediaActionMethod, payload),
        );
      }
      await Future<void>.delayed(Duration.zero);

      expect(received, const <FiraMediaSessionAction>[
        FiraMediaSessionAction.play(),
        FiraMediaSessionAction.pause(),
        FiraMediaSessionAction.togglePlayPause(),
        FiraMediaSessionAction.seekTo(Duration(seconds: 42)),
        FiraMediaSessionAction.seekRelative(Duration(seconds: -10)),
        FiraMediaSessionAction.seekRelative(Duration(seconds: 10)),
        FiraMediaSessionAction.next(),
        FiraMediaSessionAction.previous(),
        FiraMediaSessionAction.stop(),
        FiraMediaSessionAction.audioBecomingNoisy(),
        FiraMediaSessionAction.duckVolume(factor: 0.25),
        FiraMediaSessionAction.restoreVolume(),
      ]);
    });

    test('gracefully no-ops on unsupported platforms and MissingPluginException', () async {
      final unsupported = FiraMediaSessionBridge.forTesting(
        channel: channel,
        isSupportedOverride: false,
      );
      addTearDown(unsupported.dispose);

      expect(await unsupported.startSession(title: 'Test'), isFalse);
      expect(
        await unsupported.updatePlaybackState(
          isPlaying: true,
          position: Duration.zero,
        ),
        isFalse,
      );
      expect(await unsupported.setBackgroundAudioEnabled(true), isFalse);
      expect(await unsupported.stopSession(), isFalse);
      expect(recordedCalls, isEmpty);

      const unboundChannel = MethodChannel('test.fira/media_session_unbound');
      final unbound = FiraMediaSessionBridge.forTesting(
        channel: unboundChannel,
        isSupportedOverride: true,
      );
      addTearDown(unbound.dispose);

      expect(await unbound.startSession(title: 'Fallback'), isFalse);
      expect(await unbound.stopSession(), isFalse);
    });
  });
}
