import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_session_helpers.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _SpyEngineControl implements PlayerEngineControl {
  final List<String> events = <String>[];
  bool failVolume = false;
  bool failPause = false;
  bool failStop = false;

  @override
  Future<void> setVolume(double volume) async {
    events.add('setVolume:${volume.round()}');
    if (failVolume) throw StateError('volume error');
  }

  @override
  Future<void> pause() async {
    events.add('pause');
    if (failPause) throw StateError('pause error');
  }

  @override
  Future<void> stop() async {
    events.add('stop');
    if (failStop) throw StateError('stop error');
  }

  @override
  Future<void> dispose() async {
    events.add('dispose');
  }
}

class _FakePlayer extends Fake implements Player {
  final List<String> events = <String>[];
  Completer<void>? openGate;

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    events.add('open(play:$play)');
    if (openGate != null) await openGate!.future;
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    events.add('setSubtitleTrack');
  }

  @override
  Future<void> setVolume(double volume) async {
    events.add('setVolume:${volume.round()}');
  }

  @override
  Future<void> pause() async => events.add('pause');

  @override
  Future<void> stop() async => events.add('stop');

  @override
  Future<void> dispose() async => events.add('dispose');
}

void main() {
  group('PlayerTeardownCoordinator (P0 Background Audio Leak Prevention)', () {
    test('stopImmediately mutes, pauses, and stops cleanly even if one step throws', () async {
      final spy = _SpyEngineControl()..failVolume = true;
      final coord = PlayerTeardownCoordinator(spy);

      expect(coord.isDisposed, isFalse);
      await coord.stopImmediately();

      expect(coord.isDisposed, isTrue);
      expect(spy.events, ['setVolume:0', 'pause', 'stop']);
    });

    test('shutdownAndDispose guarantees stop + dispose even when external cleanups throw', () async {
      final spy = _SpyEngineControl();
      final coord = PlayerTeardownCoordinator(spy);

      await coord.shutdownAndDispose(
        safeCleanups: [
          () => throw StateError('wakelock failure'),
          () => throw StateError('window_manager failure'),
          () => throw StateError('ref.read after dispose'),
        ],
      );

      expect(coord.isDisposed, isTrue);
      expect(coord.isDisposeScheduled, isTrue);
      expect(spy.events, ['setVolume:0', 'pause', 'stop', 'dispose']);

      // Calling shutdownAndDispose a second time is idempotent and never double-disposes
      await coord.shutdownAndDispose();
      expect(spy.events.where((e) => e == 'dispose').length, 1);
    });

    test('openPlayerMediaTarget aborts before open if already disposed', () async {
      final player = _FakePlayer();
      final spy = _SpyEngineControl();
      final coord = PlayerTeardownCoordinator(spy);
      await coord.stopImmediately();

      await openPlayerMediaTarget(
        player: player,
        target: FiraPlaybackTarget.directFile('/opt/video.mkv'),
        engineSettings: const PlayerEngineSettings(),
        autoPlay: true,
        isMounted: () => true,
        isDisposed: () => coord.isDisposed,
        teardown: coord,
      );

      expect(player.events, isEmpty);
    });

    test('openPlayerMediaTarget silences and stops immediately if disposed mid-open', () async {
      final gate = Completer<void>();
      final player = _FakePlayer()..openGate = gate;
      final spy = _SpyEngineControl();
      final coord = PlayerTeardownCoordinator(spy);

      final openFuture = openPlayerMediaTarget(
        player: player,
        target: const FiraPlaybackTarget(
          itemId: 1,
          itemUid: 'ep:1',
          title: 'Episode 1',
          uri: '/opt/ep1.mkv',
          viaProxy: false,
          container: 'mkv',
          sizeBytes: 1024,
          resumePositionMs: 0,
          durationMs: 60000,
          externalSubtitles: [
            FiraExternalSubtitle(
              uri: '/opt/ep1.zh.srt',
              title: 'ZH',
              language: 'zh',
              format: 'srt',
            ),
          ],
        ),
        engineSettings: const PlayerEngineSettings(),
        autoPlay: true,
        isMounted: () => true,
        isDisposed: () => coord.isDisposed,
        teardown: coord,
      );

      // Simulate user pressing Back while player.open() is still in flight
      await Future<void>.delayed(Duration.zero);
      expect(player.events, ['open(play:true)']);
      await coord.stopImmediately();
      spy.events.clear();

      // Now open() completes after exit -> must abort, re-stop, and NEVER attach subtitles
      gate.complete();
      await openFuture;

      expect(player.events, isNot(contains('setSubtitleTrack')));
      expect(spy.events, ['setVolume:0', 'pause', 'stop']);
    });

    testWidgets('PopScope route exit stops immediately and dispose guarantees teardown even if cleanups throw', (
      tester,
    ) async {
      final spy = _SpyEngineControl();
      final coord = PlayerTeardownCoordinator(spy);

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _PlayerRouteHarness(coord: coord),
                      ),
                    );
                  },
                  child: const Text('Open Player'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Player'));
      await tester.pumpAndSettle();
      expect(find.byType(_PlayerRouteHarness), findsOneWidget);
      expect(coord.isDisposed, isFalse);

      // Popping triggers PopScope stopImmediately + dispose shutdownAndDispose
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await tester.pumpAndSettle();

      expect(find.byType(_PlayerRouteHarness), findsNothing);
      expect(coord.isDisposed, isTrue);
      expect(coord.isDisposeScheduled, isTrue);
      expect(spy.events, containsAllInOrder(['setVolume:0', 'pause', 'stop', 'dispose']));
    });

    test('VideoPlayerPage dispose() has zero ref.read() calls and uses PopScope + shutdownAndDispose', () {
      final src = File('lib/src/features/player/video_player_page.dart').readAsStringSync();
      expect(src, contains('PopScope('));
      expect(src, contains('_teardown.shutdownAndDispose('));
      expect(src, contains('_stopAndSilenceSync()'));

      final disposeIdx = src.indexOf('void dispose()');
      expect(disposeIdx, greaterThan(0));
      final buildIdx = src.indexOf('Widget build(BuildContext context)', disposeIdx);
      expect(buildIdx, greaterThan(disposeIdx));
      final disposeBody = src.substring(disposeIdx, buildIdx);
      expect(
        disposeBody,
        isNot(contains('ref.read(')),
        reason: 'Calling ref.read() inside ConsumerState.dispose() throws in Riverpod and aborts player.dispose()',
      );
    });
  });
}

class _PlayerRouteHarness extends StatefulWidget {
  const _PlayerRouteHarness({required this.coord});
  final PlayerTeardownCoordinator coord;

  @override
  State<_PlayerRouteHarness> createState() => _PlayerRouteHarnessState();
}

class _PlayerRouteHarnessState extends State<_PlayerRouteHarness> {
  @override
  void dispose() {
    unawaited(widget.coord.shutdownAndDispose(
      safeCleanups: [() => throw StateError('simulated wakelock/window error')],
    ));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(widget.coord.stopImmediately());
      },
      child: const Scaffold(body: Center(child: Text('Playing'))),
    );
  }
}
