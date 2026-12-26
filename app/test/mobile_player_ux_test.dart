import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_player_device_bridge.dart';
import 'package:fira_player/src/features/player/desktop_platform_bridge.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/android_pip.dart';
import 'package:fira_player/src/platform/media_session_bridge.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  TargetPlatform platform = TargetPlatform.android,
  Locale locale = const Locale('en'),
}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme().copyWith(platform: platform),
    home: Scaffold(backgroundColor: Colors.black, body: child),
  );
}

const _sampleTarget = FiraPlaybackTarget(
  itemId: 77,
  itemUid: 'movie:dune-part-two',
  title: 'Dune: Part Two',
  subtitle: '4K HDR10 · Atmos',
  uri: 'http://127.0.0.1:8080/dune2.mkv',
  viaProxy: false,
  container: 'mkv',
  sizeBytes: 54_000_000_000,
  resumePositionMs: 0,
  durationMs: 7_200_000,
);

const _sampleChapters = [
  FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
  FiraPlayerChapter(
    index: 1,
    title: 'Arrakis Desert',
    start: Duration(seconds: 25),
  ),
  FiraPlayerChapter(
    index: 2,
    title: 'Sandworm Ride',
    start: Duration(minutes: 45),
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. Frozen Android Device Controls Bridge & Hybrid Volume Mapping', () {
    test('AndroidPlayerDeviceBridge invokes frozen channel contract & handles fallbacks', () async {
      AndroidPlayerDeviceBridge.resetNotificationPermissionGuardForTesting();
      const channel = MethodChannel('fira.player/android_device_controls_test');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'getMediaVolume':
                return 0.65;
              case 'setMediaVolume':
                return true;
              case 'getBatteryStatus':
                return {'level': 82, 'charging': true};
              case 'requestNotificationPermission':
                return true;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = AndroidPlayerDeviceBridge(
        channel: channel,
        isAndroidOverride: true,
      );
      expect(AndroidPlayerDeviceBridge.channelName, 'fira.player/android_device_controls');
      expect(await bridge.getMediaVolume(), closeTo(0.65, 0.001));
      expect(await bridge.setMediaVolume(1.5), isTrue);
      expect(calls.last.arguments, {'volume': 1.0});

      final battery = await bridge.getBatteryStatus();
      expect(battery, isNotNull);
      expect(battery!.level, 82);
      expect(battery.charging, isTrue);

      // Notification permission is requested at most once unless force=true.
      expect(await bridge.requestNotificationPermission(), isTrue);
      expect(await bridge.requestNotificationPermission(), isTrue);
      expect(
        calls.where((c) => c.method == 'requestNotificationPermission').length,
        1,
      );

      // Safe no-op fallbacks on non-Android platforms.
      final desktopBridge = AndroidPlayerDeviceBridge(
        channel: channel,
        isAndroidOverride: false,
      );
      expect(await desktopBridge.getMediaVolume(), isNull);
      expect(await desktopBridge.setMediaVolume(0.5), isFalse);
      expect(await desktopBridge.getBatteryStatus(), isNull);
      expect(await desktopBridge.requestNotificationPermission(), isTrue);
    });

    test('splitAndroidVolumeLevel maps 0..100% to hardware stream and 100..200% to software boost', () {
      expect(splitAndroidVolumeLevel(0.0), (hardwareVolume: 0.0, softwareVolume: 100.0));
      expect(splitAndroidVolumeLevel(50.0), (hardwareVolume: 0.5, softwareVolume: 100.0));
      expect(splitAndroidVolumeLevel(100.0), (hardwareVolume: 1.0, softwareVolume: 100.0));
      expect(splitAndroidVolumeLevel(150.0), (hardwareVolume: 1.0, softwareVolume: 150.0));
      expect(splitAndroidVolumeLevel(200.0), (hardwareVolume: 1.0, softwareVolume: 200.0));
      expect(splitAndroidVolumeLevel(250.0), (hardwareVolume: 1.0, softwareVolume: 200.0));
      expect(splitAndroidVolumeLevel(-10.0), (hardwareVolume: 0.0, softwareVolume: 100.0));

      // Hardware key sync: below 100% reflects real hardware fraction; at 100% preserves boost.
      expect(
        combineAndroidVolumeLevel(hardwareVolume: 0.4, currentSoftwareVolume: 140.0),
        closeTo(40.0, 0.01),
      );
      expect(
        combineAndroidVolumeLevel(hardwareVolume: 1.0, currentSoftwareVolume: 145.0),
        closeTo(145.0, 0.01),
      );
      expect(
        combineAndroidVolumeLevel(hardwareVolume: 1.0, currentSoftwareVolume: 100.0),
        closeTo(100.0, 0.01),
      );
    });
  });

  group('2. Cumulative Double-Tap Seek, Haptics & macOS Trackpad Scrub', () {
    test('CumulativeSeekAccumulator accumulates +10 -> +20 -> +30 and resets on side switch', () async {
      var expired = 0;
      final acc = CumulativeSeekAccumulator(
        windowDuration: const Duration(milliseconds: 60),
        onExpired: () => expired++,
      );
      addTearDown(acc.dispose);

      expect(acc.registerTap(dir: 1, stepSeconds: 10), 10);
      expect(acc.registerTap(dir: 1, stepSeconds: 10), 20);
      expect(acc.registerTap(dir: 1, stepSeconds: 10), 30);
      expect(acc.tapCount, 3);
      expect(acc.canAccumulateSingleTap(1), isTrue);
      expect(acc.canAccumulateSingleTap(-1), isFalse);

      // Opposite side starts fresh.
      expect(acc.registerTap(dir: -1, stepSeconds: 10), -10);
      expect(acc.tapCount, 1);

      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(acc.isActive, isFalse);
      expect(expired, 1);
    });

    testWidgets('VideoPlayerGestureLayer accumulates multi-tap ±10s seek with side pill & haptics', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final haptics = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments?.toString() ?? 'default');
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final posVN = ValueNotifier(const Duration(minutes: 10));
      final durVN = ValueNotifier(const Duration(minutes: 60));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      final seeks = <Duration>[];
      var osdToggles = 0;
      final boostEvents = <(bool, double)>[];

      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerGestureLayer(
            volume: 80,
            brightness: 0.8,
            speed: 1.0,
            doubleTapSeekSec: 10,
            holdBoostSpeed: 2.0,
            positionVN: posVN,
            durationVN: durVN,
            onHover: () {},
            onTapToggleOsd: () => osdToggles++,
            onRevealLockHint: () {},
            onSeekRelative: seeks.add,
            onSeekCommit: (_) {},
            onDoubleTapPlayPause: () {},
            onBrightnessChanged: (_) {},
            onVolumeChanged: (_) {},
            onDragStateChanged: (_, _, _) {},
            onSpeedBoostChanged: (active, rate) => boostEvents.add((active, rate)),
            child: const SizedBox.expand(),
          ),
        ),
      );

      const rightPoint = Offset(800, 250);
      // 1) Initial double-tap on right third -> +10s
      await tester.tapAt(rightPoint, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(rightPoint, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 40));

      expect(seeks, [const Duration(seconds: 10)]);
      expect(find.byKey(const Key('gesture_cumulative_seek_right')), findsOneWidget);
      expect(find.text('+10s'), findsOneWidget);
      expect(osdToggles, 0);

      // 2) Rapid follow-up single tap on right third within 700ms -> +20s without toggling OSD
      await tester.tapAt(rightPoint, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 350));
      expect(seeks.length, 2);
      expect(find.text('+20s'), findsOneWidget);
      expect(osdToggles, 0);

      // 3) Third tap within window -> +30s
      await tester.tapAt(rightPoint, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 350));
      expect(seeks.length, 3);
      expect(find.text('+30s'), findsOneWidget);
      expect(haptics.where((h) => h.contains('selectionClick')).length, greaterThanOrEqualTo(3));

      // Window expiry clears the side indicator pill
      await tester.pump(const Duration(milliseconds: 750));
      expect(find.byKey(const Key('gesture_cumulative_seek_right')), findsNothing);

      // 4) Long-press 2× boost triggers mediumImpact on start & release
      final lp = await tester.startGesture(const Offset(450, 250));
      await tester.pump(const Duration(milliseconds: 600));
      expect(boostEvents, [(true, 2.0)]);
      await lp.up();
      await tester.pump();
      expect(boostEvents.last, (false, 1.0));
      expect(haptics.where((h) => h.contains('mediumImpact')).length, greaterThanOrEqualTo(2));
    });

    testWidgets('VideoPlayerGestureLayer supports macOS 2-finger horizontal trackpad scrub', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final posVN = ValueNotifier(const Duration(minutes: 5));
      final durVN = ValueNotifier(const Duration(minutes: 60));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      final committed = <Duration>[];
      Duration? lastPreview;

      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerGestureLayer(
            volume: 80,
            brightness: 1.0,
            speed: 1.0,
            positionVN: posVN,
            durationVN: durVN,
            onHover: () {},
            onTapToggleOsd: () {},
            onRevealLockHint: () {},
            onSeekRelative: (_) {},
            onSeekCommit: committed.add,
            onDoubleTapPlayPause: () {},
            onBrightnessChanged: (_) {},
            onVolumeChanged: (_) {},
            onDragStateChanged: (_, _, preview) => lastPreview = preview,
            onSpeedBoostChanged: (_, _) {},
            child: const SizedBox.expand(),
          ),
          platform: TargetPlatform.macOS,
        ),
      );

      // 1) PointerScrollEvent with horizontal scrollDelta.dx
      tester.binding.handlePointerEvent(
        const PointerScrollEvent(
          position: Offset(500, 300),
          scrollDelta: Offset(200, 0),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(lastPreview, const Duration(minutes: 5, seconds: 9));

      // Wait for debounce commit (220ms)
      await tester.pump(const Duration(milliseconds: 250));
      expect(committed, [const Duration(minutes: 5, seconds: 9)]);

      // 2) PointerPanZoomUpdateEvent horizontal trackpad pan
      posVN.value = const Duration(minutes: 10);
      tester.binding.handlePointerEvent(
        const PointerPanZoomStartEvent(
          pointer: 10,
          position: Offset(500, 300),
        ),
      );
      tester.binding.handlePointerEvent(
        const PointerPanZoomUpdateEvent(
          pointer: 10,
          position: Offset(500, 300),
          pan: Offset(-100, 0),
          panDelta: Offset(-100, 0),
          scale: 1.0,
        ),
      );
      tester.binding.handlePointerEvent(
        const PointerPanZoomEndEvent(
          pointer: 10,
          position: Offset(500, 300),
        ),
      );
      await tester.pump();
      expect(committed.last, const Duration(minutes: 9, seconds: 55, milliseconds: 500));
    });
  });

  group('3. PopScope Screen-Lock Guard & TV/Mobile OSD Dismiss', () {
    test('resolvePlayerBackAction blocks Screen Lock and dismisses OSD before popping', () {
      // Screen lock ALWAYS blocks regardless of platform or OSD state.
      expect(
        resolvePlayerBackAction(
          locked: true,
          osdVisible: true,
          isTv: false,
          isMobile: true,
        ),
        PlayerBackAction.blockLocked,
      );
      expect(
        resolvePlayerBackAction(
          locked: true,
          osdVisible: false,
          isTv: true,
          isMobile: false,
          isPlaybackEndedOrError: true,
        ),
        PlayerBackAction.blockLocked,
      );

      // Unlocked mobile/TV with OSD open -> dismiss OSD first.
      expect(
        resolvePlayerBackAction(
          locked: false,
          osdVisible: true,
          isTv: false,
          isMobile: true,
        ),
        PlayerBackAction.dismissOsd,
      );
      expect(
        resolvePlayerBackAction(
          locked: false,
          osdVisible: true,
          isTv: true,
          isMobile: false,
        ),
        PlayerBackAction.dismissOsd,
      );

      // Unlocked mobile with OSD hidden -> exit cleanly.
      expect(
        resolvePlayerBackAction(
          locked: false,
          osdVisible: false,
          isTv: false,
          isMobile: true,
        ),
        PlayerBackAction.exitPlayer,
      );

      // Unlocked TV with OSD hidden -> TV double-back guard.
      expect(
        resolvePlayerBackAction(
          locked: false,
          osdVisible: false,
          isTv: true,
          isMobile: false,
        ),
        PlayerBackAction.tvDoubleBackGuard,
      );
    });

    testWidgets('PopScope refuses back while locked, dismisses OSD first, then exits', (
      tester,
    ) async {
      var locked = true;
      var osdVisible = true;
      var lockReminderCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (rootCtx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(rootCtx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => StatefulBuilder(
                        builder: (ctx, setInner) => PopScope(
                          canPop: false,
                          onPopInvokedWithResult: (didPop, _) {
                            if (didPop) return;
                            final action = resolvePlayerBackAction(
                              locked: locked,
                              osdVisible: osdVisible,
                              isTv: false,
                              isMobile: true,
                            );
                            switch (action) {
                              case PlayerBackAction.blockLocked:
                                lockReminderCount++;
                              case PlayerBackAction.dismissOsd:
                                setInner(() => osdVisible = false);
                              case PlayerBackAction.exitPlayer:
                                Navigator.of(ctx).pop();
                              case PlayerBackAction.exitDesktopPip:
                              case PlayerBackAction.tvDoubleBackGuard:
                                break;
                            }
                          },
                          child: const Scaffold(body: Text('Player Route')),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Player Route'), findsOneWidget);

      // 1) Locked: Back MUST NOT pop!
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Player Route'), findsOneWidget);
      expect(lockReminderCount, 1);

      // 2) Unlocked with OSD open: Back dismisses OSD first, stays in player!
      locked = false;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Player Route'), findsOneWidget);
      expect(osdVisible, isFalse);

      // 3) Second Back with OSD hidden: exits player cleanly!
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Player Route'), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    });
  });

  group('4. AndroidPipController sourceRectHint & Media3 Sync', () {
    test('enterPip, setAutoPipEnabled & updatePlaybackState serialize sourceRectHint', () async {
      const channel = MethodChannel('dev.fira.player/platform_pip_rect_test');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final pip = AndroidPipController(
        channel: channel,
        isAndroidOverride: true,
      );
      addTearDown(() => pip.dispose(disableAutoPip: false));

      const rect = Rect.fromLTRB(12.4, 24.6, 1092.2, 624.8);
      await pip.enterPip(
        aspectWidth: 1920,
        aspectHeight: 1080,
        playing: true,
        sourceRectHint: rect,
      );
      expect(calls.last.method, 'enterPip');
      expect(calls.last.arguments, {
        'aspectWidth': 1920,
        'aspectHeight': 1080,
        'playing': true,
        'sourceRectLeft': 12,
        'sourceRectTop': 25,
        'sourceRectRight': 1092,
        'sourceRectBottom': 625,
      });

      await pip.setAutoPipEnabled(
        enabled: true,
        aspectWidth: 1920,
        aspectHeight: 1080,
        playing: true,
        sourceRectHint: rect,
      );
      expect(calls.last.method, 'setAutoPipEnabled');
      expect((calls.last.arguments as Map)['sourceRectRight'], 1092);

      // Empty rect is safely omitted.
      await pip.updatePlaybackState(
        playing: false,
        sourceRectHint: Rect.zero,
      );
      expect(calls.last.method, 'updatePipPlaybackState');
      expect((calls.last.arguments as Map).containsKey('sourceRectLeft'), isFalse);

      // Updating with a new valid rect triggers native update.
      const rect2 = Rect.fromLTRB(0, 100, 1080, 708);
      await pip.updatePlaybackState(
        playing: false,
        sourceRectHint: rect2,
      );
      expect((calls.last.arguments as Map)['sourceRectTop'], 100);
      expect((calls.last.arguments as Map)['sourceRectBottom'], 708);
    });

    test('Media3 playingStream updates AndroidPipController with sourceRectHint', () {
      final src = File(
        'lib/src/features/player/video_player_page_native_backend.dart',
      ).readAsStringSync();
      expect(src, contains('m3.playingStream.listen'));
      expect(src, contains('_androidPip.updatePlaybackState('));
      expect(src, contains('sourceRectHint: _computeVideoSourceRectPhysicalPx()'));
    });
  });

  group('5. Orientation Toggle, Clock + Battery HUD & 48dp Hit Targets', () {
    test('PlayerOrientationLock cycles auto -> landscape -> portrait -> auto', () {
      expect(PlayerOrientationLock.auto.next(), PlayerOrientationLock.landscape);
      expect(PlayerOrientationLock.landscape.next(), PlayerOrientationLock.portrait);
      expect(PlayerOrientationLock.portrait.next(), PlayerOrientationLock.auto);
      expect(PlayerOrientationLock.auto.preferredOrientations, isEmpty);
      expect(PlayerOrientationLock.landscape.preferredOrientations, [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      expect(PlayerOrientationLock.portrait.preferredOrientations, [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    });

    testWidgets('VideoPlayerTopBar shows live clock, battery %, charging icon & orientation button with >= 48dp targets', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var lockMode = PlayerOrientationLock.auto;
      final batteryVN = ValueNotifier<AndroidBatteryStatus?>(
        const AndroidBatteryStatus(level: 84, charging: true),
      );
      addTearDown(batteryVN.dispose);

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (ctx, setInner) => Align(
              alignment: Alignment.topCenter,
              child: VideoPlayerTopBar(
                target: _sampleTarget,
                hasChapters: true,
                showStatsHud: false,
                showMobileSystemStatus: true,
                orientationLock: lockMode,
                onToggleOrientationLock: () =>
                    setInner(() => lockMode = lockMode.next()),
                batteryStatusListenable: batteryVN,
                clock: () => DateTime(2026, 12, 26, 21, 45),
                onBack: () {},
                onOpenChapters: () {},
                onOpenDanmaku: () {},
                onCaptureScreenshot: () {},
                onOpenEngineSettings: () {},
                onOpenCast: () {},
                onToggleStatsHud: () {},
                onToggleLock: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('osd_mobile_status_pill')), findsOneWidget);
      expect(find.text('21:45'), findsOneWidget);
      expect(find.text('84%'), findsOneWidget);
      expect(find.byIcon(Icons.battery_charging_full_rounded), findsOneWidget);

      // Strictly preserves <= 4 IconButtons inside osd_top_right_pill!
      final rightPill = find.byKey(const Key('osd_top_right_pill'));
      expect(
        find.descendant(of: rightPill, matching: find.byType(IconButton)).evaluate().length,
        4,
      );

      // Orientation button & lock button satisfy >= 48dp hit targets.
      final orientBtn = find.byKey(const Key('osd_orientation_lock_btn'));
      expect(tester.getSize(orientBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(orientBtn).height, greaterThanOrEqualTo(48));

      final lockBtn = find.byKey(const Key('osd_top_lock_btn'));
      expect(tester.getSize(lockBtn).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(lockBtn).height, greaterThanOrEqualTo(48));

      // Tapping cycles auto -> landscape -> portrait -> auto.
      await tester.tap(orientBtn);
      await tester.pumpAndSettle();
      expect(lockMode, PlayerOrientationLock.landscape);
      expect(find.byIcon(Icons.screen_lock_landscape_rounded), findsOneWidget);

      await tester.tap(orientBtn);
      await tester.pumpAndSettle();
      expect(lockMode, PlayerOrientationLock.portrait);
      expect(find.byIcon(Icons.screen_lock_portrait_rounded), findsOneWidget);

      // Reactive battery update.
      batteryVN.value = const AndroidBatteryStatus(level: 12, charging: false);
      await tester.pump();
      expect(find.text('12%'), findsOneWidget);
      expect(find.byIcon(Icons.battery_alert_rounded), findsOneWidget);
    });
  });

  group('6. TV D-Pad Accelerated Seekbar Scrubbing & >= 48dp Track Target', () {
    test('computeTvDpadSeekStepMs accelerates cleanly on hold repeats', () {
      expect(computeTvDpadSeekStepMs(0), 10000);
      expect(computeTvDpadSeekStepMs(3), 10000);
      expect(computeTvDpadSeekStepMs(4), 20000);
      expect(computeTvDpadSeekStepMs(9), 30000);
      expect(computeTvDpadSeekStepMs(15), 60000);
    });

    testWidgets('ChapterSeekbarTrack shows TV focus ring, accelerates D-Pad seek & avoids Up/Down focus trap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final seekbarFocus = FocusNode();
      final upperBtnFocus = FocusNode();
      addTearDown(() {
        seekbarFocus.dispose();
        upperBtnFocus.dispose();
      });

      var valueMs = 10_000.0; // 10s in a 2-hour video
      final changedEvents = <double>[];
      final committedEvents = <double>[];

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (ctx, setInner) => Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Focus(
                  focusNode: upperBtnFocus,
                  child: const SizedBox(width: 120, height: 48, child: Text('Top Button')),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: ChapterSeekbarTrack(
                    focusNode: seekbarFocus,
                    valueMs: valueMs,
                    bufferMs: 600_000,
                    maxMs: 7_200_000, // 2 hours
                    chapters: _sampleChapters,
                    activeColor: FiraPalette.darkAccent,
                    onChangeStart: () {},
                    onChanged: (v) {
                      changedEvents.add(v);
                      setInner(() => valueMs = v);
                    },
                    onChangeEnd: committedEvents.add,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      // >= 48dp vertical touch target & overlayRadius >= 20
      final trackSize = tester.getSize(find.byType(ChapterSeekbarTrack));
      expect(trackSize.height, greaterThanOrEqualTo(48));
      final sliderTheme = tester.widget<SliderTheme>(find.byType(SliderTheme));
      final overlayShape = sliderTheme.data.overlayShape as RoundSliderOverlayShape;
      expect(overlayShape.overlayRadius, greaterThanOrEqualTo(20));

      // Focus seekbar -> visible TV focus ring appears
      seekbarFocus.requestFocus();
      await tester.pump();
      expect(find.byKey(const Key('seekbar_tv_focus_ring')), findsOneWidget);

      // Right arrow steps +10s immediately on a 2-hour timeline (not stuck on tiny Slider delta)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(changedEvents.last, 20_000.0);

      // Repeated hold accelerates cleanly
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      // 10k + 10k (down) + 10k*3 (repeats 1..3) + 20k (repeat 4) = 70k
      expect(changedEvents.last, 70_000.0);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(committedEvents.last, 70_000.0);

      // Up arrow escapes focus cleanly to upper button (no Slider focus trap!)
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(upperBtnFocus.hasFocus, isTrue);
      expect(seekbarFocus.hasFocus, isFalse);
    });
  });

  group('7. MediaSession Poster artworkUrl Forwarding', () {
    test('PlayerPlatformSessionController & DesktopPlatformBridge pass artworkUrl on start and update', () async {
      const mobileCh = MethodChannel('dev.fira.player/media_session_art_test');
      const desktopCh = MethodChannel('dev.fira.player/desktop_platform_art_test');
      final mobileCalls = <MethodCall>[];
      final desktopCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mobileCh, (call) async {
            mobileCalls.add(call);
            return true;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(desktopCh, (call) async {
            desktopCalls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mobileCh, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(desktopCh, null);
      });

      final msBridge = FiraMediaSessionBridge.forTesting(channel: mobileCh);
      final session = PlayerPlatformSessionController(mediaSessionBridge: msBridge);
      addTearDown(() async {
        await session.dispose();
        msBridge.dispose();
      });

      await session.startMediaSession(
        target: _sampleTarget,
        backgroundAudioEnabled: true,
        isPlaying: true,
        position: Duration.zero,
        duration: const Duration(hours: 2),
        speed: 1.0,
        canSkipNext: false,
        canSkipPrev: false,
        artworkUrl: 'https://image.tmdb.org/t/p/w500/dune2.jpg',
        onPlay: () {},
        onPause: () {},
        onTogglePlayPause: () {},
        onSeekTo: (_) {},
        onSeekRelative: (_) {},
        onNext: () {},
        onPrevious: () {},
        onStop: () {},
        getCurrentVolume: () => 100.0,
        onSetVolume: (_) {},
      );
      expect(
        (mobileCalls.last.arguments as Map)['artworkPath'],
        'https://image.tmdb.org/t/p/w500/dune2.jpg',
      );

      await session.syncPlaybackState(
        isPlaying: true,
        position: const Duration(seconds: 30),
        speed: 1.0,
        canSkipNext: false,
        canSkipPrev: false,
        artworkUrl: '/cache/posters/dune2.jpg',
        force: true,
      );
      expect(
        (mobileCalls.last.arguments as Map)['artworkPath'],
        '/cache/posters/dune2.jpg',
      );

      final desktop = DesktopPlatformBridge.forTesting(
        channel: desktopCh,
        platformOverride: TargetPlatform.macOS,
      );
      addTearDown(desktop.disposeForTesting);

      await desktop.startMediaSession(
        title: 'Dune: Part Two',
        artworkUrl: 'https://image.tmdb.org/t/p/w500/dune2.jpg',
      );
      expect(
        (desktopCalls.last.arguments as Map)['artworkUrl'],
        'https://image.tmdb.org/t/p/w500/dune2.jpg',
      );

      await desktop.updateMediaSession(
        isPlaying: true,
        position: const Duration(seconds: 40),
        artworkUrl: '/tmp/poster.jpg',
        force: true,
      );
      expect((desktopCalls.last.arguments as Map)['artworkUrl'], '/tmp/poster.jpg');
    });
  });
}
