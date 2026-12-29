import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/cast/cast_device_sheet.dart';
import 'package:fira_player/src/features/player/danmaku_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/player_osd_hover_region.dart';
import 'package:fira_player/src/features/player/syncplay_client.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(
  Widget child, {
  Size size = const Size(1280, 720),
  bool disableAnimations = false,
  Locale locale = const Locale('en'),
}) {
  return MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: MediaQuery(
      data: MediaQueryData(
        size: size,
        disableAnimations: disableAnimations,
      ),
      child: Scaffold(body: child),
    ),
  );
}

class _ControlledSyncPlayTransport implements SyncPlayTransport {
  Completer<Stream<String>>? wsConnectCompleter;
  StreamController<String>? incomingController;
  final List<String> sentPayloads = <String>[];
  int closeCount = 0;

  @override
  Future<String> createRoom({
    required String serverBaseUrl,
    required String mediaId,
    required String title,
  }) async => 'ABCD12';

  @override
  Future<Stream<String>> connectWebSocket({
    required String serverBaseUrl,
    required String roomCode,
  }) async {
    if (wsConnectCompleter != null) {
      return wsConnectCompleter!.future;
    }
    incomingController = StreamController<String>.broadcast();
    return incomingController!.stream;
  }

  @override
  void sendText(String payload) {
    sentPayloads.add(payload);
  }

  @override
  Future<void> close() async {
    closeCount++;
    await incomingController?.close();
    incomingController = null;
  }
}

class _FakePlayerStreams extends Fake implements PlayerStream {
  final trackCtrl = StreamController<Track>.broadcast();
  final tracksCtrl = StreamController<Tracks>.broadcast();

  @override
  Stream<Track> get track => trackCtrl.stream;

  @override
  Stream<Tracks> get tracks => tracksCtrl.stream;

  Future<void> dispose() async {
    await trackCtrl.close();
    await tracksCtrl.close();
  }
}

class _FakeStreamPlayer extends Fake implements Player {
  _FakeStreamPlayer(this._stream);
  final _FakePlayerStreams _stream;

  @override
  PlayerStream get stream => _stream;
}

class _RacingCastCore extends FiraCoreService {
  _RacingCastCore({required this.seekGate})
    : super(
        nativeInitializer: () => Future<int>.error(StateError('test stub')),
      );

  final Completer<void> seekGate;
  bool stopped = false;

  @override
  Future<List<FiraCastDevice>> castDiscover({int timeoutMs = 2500}) async =>
      const [
    FiraCastDevice(
      id: 'dlna:1',
      name: 'Living Room TV',
      kind: 'dlna',
      host: '192.0.2.10',
      port: 8009,
    ),
  ];

  @override
  Future<FiraCastPlaybackState?> castStatus() async => stopped
      ? null
      : const FiraCastPlaybackState(
          deviceId: 'dlna:1',
          deviceName: 'Living Room TV',
          kind: 'dlna',
          isPlaying: true,
          positionMs: 12000,
          durationMs: 60000,
          volume: 0.75,
          itemId: 1,
          itemUid: 'v:1',
          title: 'Test Movie',
          subtitle: '',
        );

  @override
  Future<void> castSeek(int positionMs) => seekGate.future;

  @override
  Future<void> castStop() async {
    stopped = true;
  }
}

void main() {
  group('DanmakuTextPainterCache & 60fps Canvas Danmaku', () {
    test('reuses cached TextPainters across frames and enforces bounded LRU eviction', () {
      final cache = DanmakuTextPainterCache(maxEntries: 3);
      addTearDown(cache.dispose);

      final tp1 = cache.acquire(
        text: 'Hello World',
        color: Colors.white,
        fontSize: 22,
        opacity: 0.85,
      );
      final tp1Again = cache.acquire(
        text: 'Hello World',
        color: Colors.white,
        fontSize: 22,
        opacity: 0.85,
      );
      expect(identical(tp1, tp1Again), isTrue);
      expect(cache.layoutCount, 1);
      expect(cache.length, 1);

      cache.acquire(text: 'B', color: Colors.white, fontSize: 22, opacity: 0.85);
      cache.acquire(text: 'C', color: Colors.white, fontSize: 22, opacity: 0.85);
      // Touch 'Hello World' so 'B' becomes the LRU entry.
      cache.acquire(
        text: 'Hello World',
        color: Colors.white,
        fontSize: 22,
        opacity: 0.85,
      );
      cache.acquire(text: 'D', color: Colors.white, fontSize: 22, opacity: 0.85);

      expect(cache.length, 3);
      expect(cache.layoutCount, 4);

      // 'Hello World' must still be cached (0 new layouts).
      cache.acquire(
        text: 'Hello World',
        color: Colors.white,
        fontSize: 22,
        opacity: 0.85,
      );
      expect(cache.layoutCount, 4);

      cache.clear();
      expect(cache.length, 0);
    });

    testWidgets('DanmakuOverlay paints across 60Hz ticks and disposes cleanly', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(seconds: 2));
      addTearDown(posVN.dispose);
      const items = [
        DanmakuItem(timeSec: 1.0, text: 'First bullet'),
        DanmakuItem(timeSec: 1.5, text: 'Top bullet', mode: DanmakuMode.top),
        DanmakuItem(timeSec: 1.8, text: 'Blocked spam'),
      ];

      await tester.pumpWidget(
        _wrapApp(
          DanmakuOverlay(
            items: items,
            positionListenable: posVN,
            config: const DanmakuConfig(blockedKeywords: ['spam']),
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        posVN.value = Duration(milliseconds: 2000 + i * 16);
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('SyncPlayController lifecycle & timer safety', () {
    test('disposing during in-flight WebSocket connect closes transport without throwing', () async {
      final transport = _ControlledSyncPlayTransport();
      final connectGate = Completer<Stream<String>>();
      transport.wsConnectCompleter = connectGate;
      final controller = SyncPlayController(transport: transport);

      final joinFuture = controller.joinRoom(
        serverBaseUrl: 'http://127.0.0.1:8080',
        roomCode: 'ROOM42',
      );
      await Future<void>.delayed(Duration.zero);

      controller.dispose();

      final lateStream = StreamController<String>.broadcast();
      connectGate.complete(lateStream.stream);
      final joined = await joinFuture;

      expect(joined, isFalse);
      expect(transport.closeCount, greaterThanOrEqualTo(1));
      await lateStream.close();
    });

    test('WebSocket disconnect cancels heartbeat timer cleanly', () async {
      final transport = _ControlledSyncPlayTransport();
      final controller = SyncPlayController(transport: transport);
      addTearDown(controller.dispose);

      final ok = await controller.joinRoom(
        serverBaseUrl: 'http://127.0.0.1:8080',
        roomCode: 'SYNC99',
      );
      expect(ok, isTrue);
      expect(controller.isConnected, isTrue);

      await transport.incomingController!.close();
      await Future<void>.delayed(Duration.zero);

      expect(controller.isConnected, isFalse);
    });
  });

  group('VideoPlayerGestureLayer lock/disable safety', () {
    testWidgets('locking player cancels active long-press speed boost and pending trackpad scrub', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 30));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      final boostEvents = <(bool, double)>[];
      final seekCommits = <Duration>[];
      var locked = false;
      late StateSetter setHostState;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) {
              setHostState = setState;
              return VideoPlayerGestureLayer(
                locked: locked,
                volume: 80,
                brightness: 1.0,
                speed: 1.25,
                positionVN: posVN,
                durationVN: durVN,
                onHover: () {},
                onTapToggleOsd: () {},
                onRevealLockHint: () {},
                onSeekRelative: (_) {},
                onSeekCommit: seekCommits.add,
                onDoubleTapPlayPause: () {},
                onBrightnessChanged: (_) {},
                onVolumeChanged: (_) {},
                onDragStateChanged: (_, _, _) {},
                onSpeedBoostChanged: (active, rate) =>
                    boostEvents.add((active, rate)),
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
      );

      // Start long-press 2x speed boost.
      final gesture = await tester.startGesture(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 600));
      expect(boostEvents, [(true, 2.0)]);

      // Trigger horizontal trackpad scroll right before locking.
      final center = tester.getCenter(find.byType(VideoPlayerGestureLayer));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(40, 0),
        ),
      );
      await tester.pump();

      // Lock screen while boost & trackpad debounce are active.
      setHostState(() => locked = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(boostEvents.last, (false, 1.25));
      expect(seekCommits, isEmpty);

      await gesture.up();
      await tester.pump();
    });

    testWidgets('zoomScaleVN keeps single-finger pan and Ctrl+wheel zoom in sync without parent rebuilds', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 30));
      final zoomVN = ValueNotifier<double>(1.0);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        zoomVN.dispose();
      });

      final panDeltas = <Offset>[];
      final seekCommits = <Duration>[];
      final zoomChanges = <double>[];

      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerGestureLayer(
            volume: 80,
            brightness: 1.0,
            speed: 1.0,
            zoomScale: 1.0,
            zoomScaleVN: zoomVN,
            ctrlWheelZoom: true,
            isControlPressedOverride: () => true,
            positionVN: posVN,
            durationVN: durVN,
            onHover: () {},
            onTapToggleOsd: () {},
            onRevealLockHint: () {},
            onSeekRelative: (_) {},
            onSeekCommit: seekCommits.add,
            onDoubleTapPlayPause: () {},
            onZoomChanged: (z) {
              zoomVN.value = z;
              zoomChanges.add(z);
            },
            onPanDelta: (delta, _) => panDeltas.add(delta),
            onBrightnessChanged: (_) {},
            onVolumeChanged: (_) {},
            onDragStateChanged: (_, _, _) {},
            onSpeedBoostChanged: (_, _) {},
            child: const SizedBox.expand(),
          ),
        ),
      );

      // Simulate Unified Drawer slider updating zoomVN to 1.8 without rebuilding parent widget.
      zoomVN.value = 1.8;

      // Single-finger horizontal drag must pan (not scrub-seek!) because live zoomVN > 1.01.
      final center = tester.getCenter(find.byType(VideoPlayerGestureLayer));
      await tester.dragFrom(center, const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 500));
      expect(panDeltas, isNotEmpty);
      expect(seekCommits, isEmpty);

      // Two consecutive Ctrl+wheel ticks must step from live 1.8 -> 1.9 -> 2.0 (never snapping back to 1.0).
      for (var i = 0; i < 2; i++) {
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
          ),
        );
      }
      await tester.pump();
      expect(zoomChanges.length, 2);
      expect(zoomChanges[0], closeTo(1.9, 0.001));
      expect(zoomChanges[1], closeTo(2.0, 0.001));
    });
  });

  group('SyncPlay play/pause toggle parity during buffering', () {
    test('resolvePlayStateAfterToggle pauses when buffering with desiredPlaying=true', () {
      expect(
        resolvePlayStateAfterToggle(
          isPlaying: false,
          isBuffering: true,
          desiredPlaying: true,
        ),
        isFalse,
      );
      expect(
        resolvePlayStateAfterToggle(
          isPlaying: true,
          isBuffering: false,
          desiredPlaying: true,
        ),
        isFalse,
      );
      expect(
        resolvePlayStateAfterToggle(
          isPlaying: false,
          isBuffering: false,
          desiredPlaying: false,
        ),
        isTrue,
      );
      expect(
        resolvePlayStateAfterToggle(
          isPlaying: false,
          isBuffering: true,
          desiredPlaying: false,
        ),
        isTrue,
      );
    });
  });

  group('OSD Chrome Offstage, Cursor Auto-Hide & Media3 Live Drawer Host', () {
    testWidgets('OsdAnimatedChrome offstages child after fade-out to stop BackdropFilter cost', (
      tester,
    ) async {
      var visible = true;
      late StateSetter setHostState;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) {
              setHostState = setState;
              return OsdAnimatedChrome(
                visible: visible,
                hiddenOffset: const Offset(0, -0.22),
                child: const Text('OSD Payload'),
              );
            },
          ),
        ),
      );
      final offstageFinder = find.descendant(
        of: find.byType(OsdAnimatedChrome),
        matching: find.byType(Offstage),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Offstage>(offstageFinder).offstage, isFalse);

      setHostState(() => visible = false);
      await tester.pump();
      // Still animating out on frame 1 -> not offstaged yet.
      expect(tester.widget<Offstage>(offstageFinder).offstage, isFalse);

      await tester.pumpAndSettle();
      // After fade-out completes -> offstaged!
      expect(tester.widget<Offstage>(offstageFinder).offstage, isTrue);

      // Re-showing immediately un-offstages on frame 1.
      setHostState(() => visible = true);
      await tester.pump();
      expect(tester.widget<Offstage>(offstageFinder).offstage, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('PlayerCursorAutoHideRegion reacts to pointerOverOsdListenable immediately', (
      tester,
    ) async {
      final osdVN = ValueNotifier<bool>(false);
      final playingVN = ValueNotifier<bool>(true);
      final pipVN = ValueNotifier<bool>(false);
      final hoverOsdVN = ValueNotifier<bool>(true);
      addTearDown(() {
        osdVN.dispose();
        playingVN.dispose();
        pipVN.dispose();
        hoverOsdVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          PlayerCursorAutoHideRegion(
            osdVisibleListenable: osdVN,
            playingListenable: playingVN,
            desktopPipActiveListenable: pipVN,
            locked: false,
            discMenuInteractive: false,
            isPointerOverOsd: () => hoverOsdVN.value,
            pointerOverOsdListenable: hoverOsdVN,
            onHover: (_) {},
            onExit: (_) {},
            child: const SizedBox.expand(),
          ),
        ),
      );

      MouseRegion region() => tester.widget<MouseRegion>(
        find.byKey(const Key('player_cursor_auto_hide_region')),
      );
      expect(region().cursor, MouseCursor.defer);

      // Clearing pointerOverOsdVN immediately hides the cursor even while OSD was already hidden.
      hoverOsdVN.value = false;
      await tester.pump();
      expect(region().cursor, SystemMouseCursors.none);
    });

    testWidgets('LivePlayerDrawerStreamHost refreshes when extra Media3 track stream emits', (
      tester,
    ) async {
      final fakeStreams = _FakePlayerStreams();
      final fakePlayer = _FakeStreamPlayer(fakeStreams);
      final extraTracks = StreamController<Tracks>.broadcast();
      final extraActive = StreamController<Track>.broadcast();
      addTearDown(() async {
        await fakeStreams.dispose();
        await extraTracks.close();
        await extraActive.close();
      });

      var buildCount = 0;
      await tester.pumpWidget(
        _wrapApp(
          LivePlayerDrawerStreamHost(
            player: fakePlayer,
            extraTracksStream: extraTracks.stream,
            extraActiveTrackStream: extraActive.stream,
            builder: (_, _) {
              buildCount++;
              return Text('builds:$buildCount');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final baseline = buildCount;

      extraTracks.add(const Tracks());
      await tester.pump();
      await tester.pump();
      expect(buildCount, baseline + 1);

      extraActive.add(const Track());
      await tester.pump();
      await tester.pump();
      expect(buildCount, baseline + 2);
    });
  });

  group('Skip Segment Structural Equality, HUD Ergonomics & Responsive Polish', () {
    test('areSkipSegmentsEqual avoids redundant rebuilds on unchanged duration ticks', () {
      const a = [
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: 'OP',
          start: Duration(seconds: 10),
          end: Duration(seconds: 100),
        ),
      ];
      const b = [
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: 'OP',
          start: Duration(seconds: 10),
          end: Duration(seconds: 100),
        ),
      ];
      const c = [
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: 'OP',
          start: Duration(seconds: 10),
          end: Duration(seconds: 105),
        ),
      ];

      expect(areSkipSegmentsEqual(a, b), isTrue);
      expect(areSkipSegmentsEqual(a, c), isFalse);
    });

    test('buildPlayerCenterFeedbackPill keeps stable key across rapid volume/seek updates', () {
      final pill1 = buildPlayerCenterFeedbackPill(
        dragMode: FiraDragGestureMode.none,
        brightness: 1.0,
        volume: 80,
        seekOrigin: Duration.zero,
        transientFeedback: const FiraTransientFeedback(
          icon: Icons.volume_up_rounded,
          label: '80%',
        ),
      );
      final pill2 = buildPlayerCenterFeedbackPill(
        dragMode: FiraDragGestureMode.none,
        brightness: 1.0,
        volume: 85,
        seekOrigin: Duration.zero,
        transientFeedback: const FiraTransientFeedback(
          icon: Icons.volume_up_rounded,
          label: '85%',
        ),
      );

      expect(pill1?.key, isNotNull);
      expect(pill1?.key, equals(pill2?.key));
    });

    testWidgets('ScreenUnlockPill meets >=48dp accessible touch target and overlays fit narrow 360dp screens', (
      tester,
    ) async {
      final errVN = ValueNotifier<String?>('HTTP 503 stream timeout');
      final endVN = ValueNotifier<bool>(false);
      addTearDown(() {
        errVN.dispose();
        endVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          size: const Size(360, 800),
          Stack(
            children: [
              Center(child: ScreenUnlockPill(onUnlock: () {})),
              PlayerErrorRecoveryOverlay(
                errorListenable: errVN,
                topPad: 24,
                onRetry: () {},
                onSwitchSwDecode: () {},
                onDismiss: () {},
                onExit: () {},
              ),
              PlayerEndOverlay(
                visibleListenable: endVN,
                title: 'A Very Long Movie Title For Narrow Mobile Layout Check',
                onReplay: () {},
                onExit: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final unlockSize = tester.getSize(find.byType(ScreenUnlockPill));
      expect(unlockSize.height, greaterThanOrEqualTo(48.0));
      expect(unlockSize.width, greaterThanOrEqualTo(48.0));
      expect(find.byKey(const Key('player_error_banner')), findsOneWidget);
      expect(tester.takeException(), isNull);

      errVN.value = null;
      endVN.value = true;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player_end_overlay')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('CastDeviceSheet async seek/stop race safety', () {
    testWidgets('stopping cast while seek is in-flight does not throw null-check error', (
      tester,
    ) async {
      final seekGate = Completer<void>();
      final fakeCore = _RacingCastCore(seekGate: seekGate);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
          ],
          child: _wrapApp(
            const CastDeviceSheet(itemId: 1, positionMs: 12000),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cast_active_session_card')), findsOneWidget);

      // Start an in-flight seek via slider drag-end.
      final slider = tester.widget<Slider>(
        find.byKey(const Key('cast_seek_slider')),
      );
      slider.onChangeEnd?.call(30000);
      await tester.pump();

      // Stop casting while castSeek() is still awaiting.
      await tester.tap(find.byIcon(Icons.stop_circle_outlined));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cast_active_session_card')), findsNothing);

      // Now complete the stale castSeek() -> must not crash with null _status!.
      seekGate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
