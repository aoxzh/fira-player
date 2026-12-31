// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:fira_player/src/features/downloads/web_sniffer_linux_webview_bridge.dart';
import 'package:fira_player/src/features/downloads/web_sniffer_store.dart';
import 'package:fira_player/src/features/downloads/web_sniffer_webview_bridge.dart';
import 'package:fira_player/src/features/player/desktop_platform_bridge.dart';
import 'package:fira_player/src/platform/desktop_global_hotkeys.dart';
import 'package:fira_player/src/platform/desktop_mini_mode_controller.dart';
import 'package:fira_player/src/platform/lan_discovery_lock.dart';
import 'package:fira_player/src/platform/linux_window_chrome.dart';
import 'package:fira_player/src/platform/media_session_bridge.dart';
import 'package:fira_player/src/platform/window_caption.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart' show ResizeEdge;

class _FakeLinuxChromeGateway implements LinuxWindowChromeGateway {
  _FakeLinuxChromeGateway();

  bool focused = true;
  bool maximized = false;
  bool fullScreen = false;
  int dragCount = 0;
  int toggleMaximizeCount = 0;
  int minimizeCount = 0;
  int maximizeCount = 0;
  int unmaximizeCount = 0;
  int closeCount = 0;
  Offset? systemMenuAt;
  final List<ResizeEdge> resizedEdges = [];
  VoidCallback? _listener;

  @override
  bool get isAttached => true;
  @override
  bool get isFocused => focused;
  @override
  bool get isMaximized => maximized;
  @override
  bool get isFullScreen => fullScreen;

  @override
  bool attach() => true;

  @override
  VoidCallback? listen(VoidCallback onChanged) {
    _listener = onChanged;
    return () => _listener = null;
  }

  void notifyChanged() => _listener?.call();

  @override
  void startDragging() => dragCount += 1;

  @override
  void startResizing(ResizeEdge edge) => resizedEdges.add(edge);

  @override
  void toggleMaximize() => toggleMaximizeCount += 1;

  @override
  void showSystemMenu(Offset globalPosition) => systemMenuAt = globalPosition;

  @override
  void minimize() => minimizeCount += 1;

  @override
  void maximize() {
    maximizeCount += 1;
    maximized = true;
    notifyChanged();
  }

  @override
  void unmaximize() {
    unmaximizeCount += 1;
    maximized = false;
    notifyChanged();
  }

  @override
  void close() => closeCount += 1;
}

class _FakeMiniWindowGateway implements MiniWindowGateway {
  _FakeMiniWindowGateway({this.storedPosition});

  final bool available = true;
  final FullWindowSnapshot initialSnapshot = const FullWindowSnapshot(
    bounds: Rect.fromLTWH(100, 80, 1280, 720),
    maximized: false,
    alwaysOnTop: false,
    resizable: true,
    maximizable: true,
    titleBarHidden: false,
    minimumSize: Size(960, 620),
  );
  final List<Rect> displays = const [Rect.fromLTWH(0, 0, 1920, 1040)];
  String? storedPosition;
  bool failApply = false;
  Completer<void>? captureGate;
  Completer<void>? applyGate;

  Rect? appliedBounds;
  Rect? activeBounds;
  FullWindowSnapshot? restoredSnapshot;
  int dragCount = 0;
  int setSettingCount = 0;
  int listenMovesCount = 0;
  void Function(Rect)? _moveListener;

  @override
  bool get isAvailable => available;

  @override
  Future<FullWindowSnapshot> capture() async {
    if (captureGate != null) await captureGate!.future;
    return initialSnapshot;
  }

  @override
  List<Rect> workAreas() => displays;

  @override
  Future<void> applyMini(Rect bounds) async {
    if (applyGate != null) await applyGate!.future;
    if (failApply) throw StateError('native apply failed');
    appliedBounds = bounds;
    activeBounds = bounds;
  }

  @override
  Future<void> restore(FullWindowSnapshot snapshot) async {
    restoredSnapshot = snapshot;
    activeBounds = snapshot.bounds;
  }

  @override
  Rect? currentBounds() => activeBounds;

  @override
  void startDragging() => dragCount += 1;

  @override
  VoidCallback listenMoves(void Function(Rect bounds) onMoved) {
    listenMovesCount += 1;
    _moveListener = onMoved;
    return () => _moveListener = null;
  }

  void simulateMove(Rect next) {
    activeBounds = next;
    _moveListener?.call(next);
  }

  @override
  Future<String?> getSetting(String key) async =>
      key == MiniModeSettingKeys.position ? storedPosition : null;

  @override
  Future<void> setSetting(String key, String value) async {
    if (key == MiniModeSettingKeys.position) {
      storedPosition = value;
      setSettingCount += 1;
    }
  }
}

class _FakeLinuxWebviewHandle implements LinuxWebviewWindowHandle {
  final Completer<void> closeCompleter = Completer<void>();
  final ValueNotifier<WebviewNavigationState> navState =
      ValueNotifier<WebviewNavigationState>(const WebviewNavigationState());
  final Map<String, JavaScriptMessageListener> jsHandlers = {};
  final List<String> scripts = [];
  final List<String> launchedUrls = [];
  OnUrlRequestCallback? urlRequestCallback;
  String? uaSuffix;
  int backCount = 0;
  int reloadCount = 0;
  int closeCount = 0;
  List<WebviewCookie> cookies = const [];
  Future<void> Function()? onAddScript;

  @override
  Future<void> get onClose => closeCompleter.future;

  @override
  ValueListenable<WebviewNavigationState> get navigationState => navState;

  @override
  void addJavaScriptMessageHandler(
    String name,
    JavaScriptMessageListener handler,
  ) {
    jsHandlers[name] = handler;
  }

  @override
  Future<void> addScriptToExecuteOnDocumentCreated(String javaScript) async {
    if (onAddScript != null) await onAddScript!();
    scripts.add(javaScript);
  }

  @override
  Future<void> setApplicationNameForUserAgent(String applicationName) async {
    uaSuffix = applicationName;
  }

  @override
  Future<void> setOnUrlRequestCallback(OnUrlRequestCallback? callback) async {
    urlRequestCallback = callback;
  }

  @override
  Future<void> launch(String url, {bool triggerOnUrlRequestEvent = true}) async {
    launchedUrls.add(url);
  }

  @override
  Future<void> back() async => backCount += 1;

  @override
  Future<void> reload() async => reloadCount += 1;

  @override
  Future<void> close() async {
    closeCount += 1;
    if (!closeCompleter.isCompleted) closeCompleter.complete();
  }

  @override
  Future<List<WebviewCookie>> getAllCookies() async => cookies;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Linux CSD Window Chrome', () {
    test('tiling WM detection & env opt-outs mirror native rules', () {
      expect(
        shouldUseLinuxIntegratedChrome(
          platform: TargetPlatform.windows,
          environment: const {},
        ),
        isFalse,
      );
      expect(
        shouldUseLinuxIntegratedChrome(
          platform: TargetPlatform.linux,
          environment: const {'XDG_CURRENT_DESKTOP': 'GNOME'},
        ),
        isTrue,
      );
      expect(
        shouldUseLinuxIntegratedChrome(
          platform: TargetPlatform.linux,
          environment: const {'FIRA_NATIVE_TITLEBAR': '1'},
        ),
        isFalse,
      );
      expect(
        shouldUseLinuxIntegratedChrome(
          platform: TargetPlatform.linux,
          environment: const {'FIRA_LINUX_CSD': '0'},
        ),
        isFalse,
      );
      expect(
        shouldUseLinuxIntegratedChrome(
          platform: TargetPlatform.linux,
          environment: const {
            'SWAYSOCK': '/run/user/1000/sway-ipc.sock',
            'FIRA_LINUX_CSD': 'true',
          },
        ),
        isTrue,
      );
      expect(
        shouldUseLinuxIntegratedChrome(
          platform: TargetPlatform.linux,
          environment: const {
            'SWAYSOCK': '/run/user/1000/sway-ipc.sock',
            'FIRA_NATIVE_TITLEBAR': 'yes',
            'FIRA_LINUX_CSD': '1',
          },
        ),
        isFalse,
      );
      for (final envKey in const [
        'SWAYSOCK',
        'HYPRLAND_INSTANCE_SIGNATURE',
        'I3SOCK',
      ]) {
        expect(
          shouldUseLinuxIntegratedChrome(
            platform: TargetPlatform.linux,
            environment: {envKey: '/tmp/wm.sock'},
          ),
          isFalse,
          reason: '$envKey should disable CSD',
        );
      }
      for (final wm in const [
        'sway',
        'hyprland',
        'i3',
        'bspwm',
        'awesome',
        'dwm',
        'qtile',
        'xmonad',
        'niri',
        'river',
      ]) {
        expect(
          shouldUseLinuxIntegratedChrome(
            platform: TargetPlatform.linux,
            environment: {'XDG_CURRENT_DESKTOP': 'custom:$wm'},
          ),
          isFalse,
          reason: '$wm token should disable CSD',
        );
      }
    });

    testWidgets('LinuxWindowChrome renders caption buttons, tooltips, frame & fullscreen transitions without Overlay', (tester) async {
      final gw = _FakeLinuxChromeGateway();
      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          builder: (_, child) => LinuxWindowChrome(
            enabledOverride: true,
            gateway: gw,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const SizedBox.expand(),
        ),
      );

      expect(find.byKey(LinuxWindowChrome.titleBarKey), findsOneWidget);
      expect(find.byKey(LinuxWindowChrome.frameBorderKey), findsOneWidget);
      expect(
        find.byKey(LinuxWindowChrome.resizeEdgeKey(ResizeEdge.bottomRight)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(LinuxWindowChrome.minimizeKey));
      await tester.tap(find.byKey(LinuxWindowChrome.maximizeKey));
      await tester.pump();
      expect(gw.minimizeCount, 1);
      expect(gw.maximizeCount, 1);
      expect(find.byKey(LinuxWindowChrome.frameBorderKey), findsNothing);

      await tester.tap(find.byKey(LinuxWindowChrome.maximizeKey));
      await tester.pump();
      expect(gw.unmaximizeCount, 1);
      expect(find.byKey(LinuxWindowChrome.frameBorderKey), findsOneWidget);

      await tester.tap(find.byKey(LinuxWindowChrome.closeKey));
      expect(gw.closeCount, 1);

      // Hover close button > 500ms -> custom tooltip renders cleanly without Overlay.
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(
        location: tester.getCenter(find.byKey(LinuxWindowChrome.closeKey)),
      );
      await tester.pump(const Duration(milliseconds: 550));
      expect(find.byKey(LinuxWindowChrome.hoverTooltipKey), findsOneWidget);
      expect(tester.takeException(), isNull);
      await gesture.removePointer();

      // Fullscreen hides titlebar & tooltip cleanly.
      gw.fullScreen = true;
      gw.notifyChanged();
      await tester.pump();
      expect(find.byKey(LinuxWindowChrome.titleBarKey), findsNothing);
      expect(find.byKey(LinuxWindowChrome.hoverTooltipKey), findsNothing);
    });

    test('my_application.cc keeps Fira Player title and HDR-safe CSD CSS', () {
      final src = File('linux/runner/my_application.cc').readAsStringSync();
      expect(src, contains('gtk_window_set_title(window, "Fira Player");'));
      expect(src, contains('window:not(.fira-hdr-transparent)'));
      expect(src, contains('FIRA_NATIVE_TITLEBAR'));
      expect(src, contains('FIRA_LINUX_CSD'));
      expect(src, contains('dev.fira.player/window'));
      expect(src, contains('WaylandHdrSurfaceController'));
      expect(src, contains('DesktopPlatformLinux'));
      expect(src, contains('dev.fira.player/file_drop'));
      expect(src, contains('dev.fira.player/deep_link'));
    });

    test('close button hover foreground satisfies WCAG AA >= 4.5:1 across themes', () {
      final darkFg = linuxChromeReadableOnColor(FiraPalette.darkDanger);
      expect(
        linuxChromeContrastRatio(darkFg, FiraPalette.darkDanger),
        greaterThanOrEqualTo(4.5),
      );
      final lightFg = linuxChromeReadableOnColor(FiraPalette.lightDanger);
      expect(
        linuxChromeContrastRatio(lightFg, FiraPalette.lightDanger),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('WindowCaption, ITaskbarList3 & Media Action Dispatch', () {
    test('buildWindowsTaskbarLabels covers all 4 locales', () {
      expect(buildWindowsTaskbarLabels(const Locale('en'))['play'], 'Play');
      expect(buildWindowsTaskbarLabels(const Locale('zh'))['pause'], '暂停');
      expect(
        buildWindowsTaskbarLabels(
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        )['pause'],
        '暫停',
      );
      expect(buildWindowsTaskbarLabels(const Locale('ja'))['next'], '次へ');
    });

    testWidgets('WindowCaptionSync & WindowsTaskbarSync sync theme/state and dispatch taskbarAction', (tester) async {
      const channel = MethodChannel('dev.fira.player/window_test_caption');
      const mediaChannel = MethodChannel('dev.fira.player/media_test_caption');
      final calls = <(String, Object?)>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add((call.method, call.arguments));
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaChannel, (_) async => true);

      final bridge = FiraMediaSessionBridge.forTesting(channel: mediaChannel);
      final received = <FiraMediaSessionAction>[];
      final sub = bridge.actions.listen(received.add);
      addTearDown(() async {
        await sub.cancel();
        bridge.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mediaChannel, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: WindowCaptionSync(
            channelOverride: channel,
            platformOverride: TargetPlatform.windows,
            isWebOverride: false,
            child: WindowsTaskbarSync(
              channelOverride: channel,
              platformOverride: TargetPlatform.windows,
              isWebOverride: false,
              mediaBridgeOverride: bridge,
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );

      expect(calls.any((c) => c.$1 == 'setWindowTitle'), isTrue);
      expect(calls.any((c) => c.$1 == 'setDarkCaption' && c.$2 == true), isTrue);
      expect(calls.any((c) => c.$1 == 'setTaskbarLabels'), isTrue);
      expect(
        calls.any((c) => c.$1 == 'updateTaskbarTransport' && c.$2 == false),
        isTrue,
      );

      // Playing state update mirrors to updateTaskbarTransport(true).
      await bridge.startSession(title: 'Test Movie', isPlaying: true);
      await tester.pump();
      expect(
        calls.any((c) => c.$1 == 'updateTaskbarTransport' && c.$2 == true),
        isTrue,
      );

      // Native taskbarAction -> FiraMediaSessionBridge.dispatchLocalAction -> actions stream.
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('taskbarAction', 'play_pause'),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('taskbarAction', 'next'),
        ),
        (_) {},
      );
      await tester.pump();
      expect(
        received.map((a) => a.type).toList(),
        [
          FiraMediaSessionActionType.togglePlayPause,
          FiraMediaSessionActionType.next,
        ],
      );
    });

    test('FiraMediaSessionBridge & DesktopPlatformBridge dispatch local actions and track isPlayingVN', () async {
      const mCh = MethodChannel('dev.fira.player/media_dispatch_test');
      const dCh = MethodChannel('dev.fira.player/desktop_dispatch_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mCh, (_) async => true);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dCh, (_) async => true);

      final media = FiraMediaSessionBridge.forTesting(channel: mCh);
      final desktop = DesktopPlatformBridge.forTesting(
        channel: dCh,
        platformOverride: TargetPlatform.linux,
      );
      final mActions = <FiraMediaSessionAction>[];
      final dActions = <FiraMediaSessionAction>[];
      final mSub = media.actions.listen(mActions.add);
      final dSub = desktop.mediaActions.listen(dActions.add);
      addTearDown(() async {
        await mSub.cancel();
        await dSub.cancel();
        media.dispose();
        desktop.disposeForTesting();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mCh, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(dCh, null);
      });

      expect(media.dispatchLocalAction('play_pause'), isTrue);
      expect(media.dispatchLocalAction('seek_forward'), isTrue);
      expect(media.dispatchLocalAction('seek_backward'), isTrue);
      expect(media.dispatchLocalAction('next_episode'), isTrue);
      expect(media.dispatchLocalAction('toggle_mute'), isTrue);
      expect(media.dispatchLocalAction('toggle_mute'), isTrue);
      expect(media.dispatchLocalAction('unknown_action'), isFalse);

      await desktop.startMediaSession(title: 'Linux Movie', isPlaying: true);
      expect(desktop.isPlayingVN.value, isTrue);
      expect(desktop.dispatchMediaAction('play_pause'), isTrue);
      await desktop.stopMediaSession();
      expect(desktop.isPlayingVN.value, isFalse);

      await Future<void>.delayed(Duration.zero);
      expect(mActions.map((a) => a.type).toList(), [
        FiraMediaSessionActionType.togglePlayPause,
        FiraMediaSessionActionType.seekRelative,
        FiraMediaSessionActionType.seekRelative,
        FiraMediaSessionActionType.next,
        FiraMediaSessionActionType.duckVolume,
        FiraMediaSessionActionType.restoreVolume,
      ]);
      expect(mActions[1].offset, const Duration(seconds: 10));
      expect(mActions[2].offset, const Duration(seconds: -10));
      expect(mActions[4].volumeFactor, 0.0);
      expect(dActions.map((a) => a.type).toList(), [
        FiraMediaSessionActionType.togglePlayPause,
      ]);
    });

    test('Windows runner links ole32.lib/propsys.lib and preserves existing hooks', () {
      final cmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
      final win = File('windows/runner/flutter_window.cpp').readAsStringSync();
      final win32h = File('windows/runner/win32_window.h').readAsStringSync();
      expect(cmake, contains('"ole32.lib"'));
      expect(cmake, contains('"propsys.lib"'));
      expect(win, contains('TaskbarButtonCreated'));
      expect(win, contains('taskbar_buttons_added_ = false;'));
      expect(win, contains('kEmptyMask'));
      expect(win, isNot(contains('InstallJumpList')));
      expect(win32h, contains('bool IsCompact() const'));
      expect(
        win.indexOf('message == WM_GETMINMAXINFO && IsCompact()'),
        lessThan(win.indexOf('HandleTopLevelWindowProc')),
      );
      expect(win, contains('THBN_CLICKED'));
      expect(win, contains('DWMWA_USE_IMMERSIVE_DARK_MODE'));
      expect(win, contains('ReleaseTaskbarResources();'));
      expect(win, contains('kWmAppSmtcEvent'));
      expect(win, contains('WM_ENDSESSION'));
      expect(win, contains('WM_DPICHANGED'));
      expect(win, contains('WM_SIZING'));
    });
  });

  group('Android LAN MulticastLock', () {
    test('reference-counts overlapping acquires and always releases in finally', () async {
      const channel = MethodChannel('dev.fira.player/lan_lock_test');
      final log = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            log.add(call.method);
            return true;
          });
      addTearDown(() {
        configureLanDiscoveryLockForTesting();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      // Non-Android is a pure no-op.
      configureLanDiscoveryLockForTesting(channel: channel, isAndroid: false);
      expect(await withLanMulticastLock(() async => 42), 42);
      expect(log, isEmpty);

      // Concurrent Android calls acquire once and release once.
      configureLanDiscoveryLockForTesting(channel: channel, isAndroid: true);
      final gate1 = Completer<void>();
      final gate2 = Completer<void>();
      final f1 = withLanMulticastLock(() => gate1.future);
      final f2 = withLanMulticastLock(() => gate2.future);
      await Future<void>.delayed(Duration.zero);
      expect(log, ['acquire']);
      expect(lanMulticastLockRefCountForTesting, 2);

      gate1.complete();
      await f1;
      expect(log, ['acquire']);
      expect(lanMulticastLockRefCountForTesting, 1);

      gate2.complete();
      await f2;
      expect(log, ['acquire', 'release']);
      expect(lanMulticastLockRefCountForTesting, 0);

      // Exception inside action still releases cleanly.
      log.clear();
      await expectLater(
        withLanMulticastLock<void>(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(log, ['acquire', 'release']);
      expect(lanMulticastLockRefCountForTesting, 0);
    });

    test('Kotlin plugin and MainActivity wire MulticastLock safely', () {
      final plugin = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/FiraLanDiscoveryLockPlugin.kt',
      ).readAsStringSync();
      final mainActivity = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/MainActivity.kt',
      ).readAsStringSync();
      expect(plugin, contains('dev.fira.player/lan_discovery'));
      expect(plugin, contains('FiraLanDiscovery'));
      expect(plugin, contains('setReferenceCounted(false)'));
      expect(plugin, contains('fun detach()'));
      expect(mainActivity, contains('FiraLanDiscoveryLockPlugin'));
      expect(mainActivity, contains('lanDiscoveryLockPlugin?.detach()'));
    });
  });

  group('DesktopMiniModeController', () {
    test('parse/encode and placeMiniWindow clamp accurately', () {
      expect(parseMiniPosition('120, 240'), const Offset(120, 240));
      expect(parseMiniPosition('bad'), isNull);
      expect(parseMiniPosition('NaN,10'), isNull);
      expect(encodeMiniPosition(const Offset(120.4, 239.6)), '120,240');

      const areas = [Rect.fromLTWH(0, 0, 1920, 1040)];
      // Valid saved position slightly overhanging bottom edge is clamped inside.
      final clamped = placeMiniWindow(
        saved: const Offset(1500, 940),
        fullBounds: const Rect.fromLTWH(100, 100, 1280, 720),
        workAreas: areas,
      );
      expect(clamped.left, 1500);
      expect(clamped.bottom, 1040);

      // Unplugged monitor position falls back to bottom-right of primary monitor.
      final fallback = placeMiniWindow(
        saved: const Offset(3200, 500),
        fullBounds: const Rect.fromLTWH(100, 100, 1280, 720),
        workAreas: areas,
      );
      expect(fallback.right, 1920 - 24);
      expect(fallback.bottom, 1040 - 24);
    });

    test('enter, move persistence, exit restore, and apply error rollback', () async {
      final gw = _FakeMiniWindowGateway(storedPosition: '300,200');
      final container = ProviderContainer(
        overrides: [miniWindowGatewayProvider.overrideWithValue(gw)],
      );
      addTearDown(container.dispose);

      expect(container.read(desktopMiniModeProvider), isFalse);
      await container.read(desktopMiniModeProvider.notifier).enter();
      expect(container.read(desktopMiniModeProvider), isTrue);
      expect(gw.appliedBounds, const Rect.fromLTWH(300, 200, 396, 122));

      gw.simulateMove(const Rect.fromLTWH(420, 310, 396, 122));
      await container.read(desktopMiniModeProvider.notifier).exit();
      expect(container.read(desktopMiniModeProvider), isFalse);
      expect(gw.storedPosition, '420,310');
      expect(gw.restoredSnapshot?.bounds, gw.initialSnapshot.bounds);

      // Error during applyMini rolls back state cleanly.
      gw.failApply = true;
      await container.read(desktopMiniModeProvider.notifier).enter();
      expect(container.read(desktopMiniModeProvider), isFalse);
    });
  });

  group('DesktopGlobalHotkeys', () {
    test('parses bindings, deduplicates batch toggles, and guards overlapping polls', () async {
      expect(isGlobalHotkeysSupportedPlatform(TargetPlatform.windows), isTrue);
      expect(isGlobalHotkeysSupportedPlatform(TargetPlatform.macOS), isTrue);
      expect(isGlobalHotkeysSupportedPlatform(TargetPlatform.linux), isTrue);
      expect(isGlobalHotkeysSupportedPlatform(TargetPlatform.android), isFalse);

      final bindings = parseHotkeyBindings(
        jsonEncode([
          {'action': 'play_pause', 'spec': 'Ctrl+Alt+P'},
          {'action': 'bad_entry'},
        ]),
      );
      expect(bindings, [
        const HotkeyBinding(action: 'play_pause', spec: 'Ctrl+Alt+P'),
      ]);

      expect(
        parsePolledHotkeyActions(
          jsonEncode([
            'play_pause',
            'play_pause',
            'seek_forward',
            'seek_forward',
            'toggle_window',
            'toggle_window',
          ]),
        ),
        ['play_pause', 'seek_forward', 'seek_forward', 'toggle_window'],
      );

      final calls = <String>[];
      final writes = <(String, String)>[];
      final gate = Completer<String?>();
      final dispatched = <String>[];
      final ctrl = DesktopGlobalHotkeysController(
        getSetting: (key) {
          calls.add(key);
          if (key == kHotkeysPollQuery && calls.length == 1) return gate.future;
          return Future.value(jsonEncode(['play_pause', 'seek_backward']));
        },
        setSetting: (k, v) async => writes.add((k, v)),
        onDispatch: dispatched.add,
      );
      addTearDown(ctrl.dispose);

      // Overlap guard: second poll skips while first is still in flight.
      final p1 = ctrl.pollOnce();
      final p2 = ctrl.pollOnce();
      expect(await p2, isEmpty);
      gate.complete(jsonEncode(['play_pause', 'play_pause', 'next_episode']));
      expect(await p1, ['play_pause', 'next_episode']);
      expect(dispatched, ['play_pause', 'next_episode']);

      expect(await ctrl.setBindings(bindings), isTrue);
      expect(await ctrl.resetBindings(), isTrue);
      expect(writes.first.$1, kHotkeysSetCmd);
      expect(writes.last.$1, kHotkeysResetCmd);

      // Start & dispose cancels timer cleanly.
      ctrl.start();
      expect(ctrl.isRunning, isTrue);
      ctrl.dispose();
      expect(ctrl.isRunning, isFalse);
    });

    test('dispatchGlobalHotkeyAction routes Windows/Linux media and window toggles', () async {
      const mCh = MethodChannel('dev.fira.player/hk_media_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mCh, (_) async => true);
      final media = FiraMediaSessionBridge.forTesting(channel: mCh);
      final actions = <FiraMediaSessionAction>[];
      final sub = media.actions.listen(actions.add);
      addTearDown(() async {
        await sub.cancel();
        media.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(mCh, null);
      });

      var windowToggled = 0;
      var miniToggled = 0;
      expect(
        dispatchGlobalHotkeyAction(
          'play_pause',
          mediaBridge: media,
          platformOverride: TargetPlatform.windows,
        ),
        isTrue,
      );
      expect(
        dispatchGlobalHotkeyAction(
          'toggle_window',
          onToggleWindow: () => windowToggled += 1,
        ),
        isTrue,
      );
      expect(
        dispatchGlobalHotkeyAction(
          'toggle_mini_mode',
          onToggleMiniMode: () => miniToggled += 1,
        ),
        isTrue,
      );
      await Future<void>.delayed(Duration.zero);
      expect(actions.single.type, FiraMediaSessionActionType.togglePlayPause);
      expect(windowToggled, 1);
      expect(miniToggled, 1);
    });
  });

  group('Linux WebView Sniffer Bridge', () {
    test('validates URLs against scheme, SSRF, and ad-block rules', () {
      expect(validateLinuxWebviewRequestUrl('https://example.com/watch'), isTrue);
      expect(validateLinuxWebviewRequestUrl('http://127.0.0.1/secret'), isFalse);
      expect(validateLinuxWebviewRequestUrl('javascript:alert(1)'), isFalse);
      expect(
        validateLinuxWebviewRequestUrl(
          'https://doubleclick.net/preroll.mp4',
          adBlockEnabled: true,
        ),
        isFalse,
      );
      expect(
        validateLinuxWebviewRequestUrl(
          'https://doubleclick.net/preroll.mp4',
          adBlockEnabled: false,
        ),
        isTrue,
      );
    });

    test('opens child window, routes nav/JS media callbacks, merges cookies, and falls back when unavailable', () async {
      final navUrls = <String>[];
      final titles = <String>[];
      final messages = <WebSnifferMessageEvent>[];
      final streams = <String>[];
      final fake = _FakeLinuxWebviewHandle();

      final bridge = WebSnifferLinuxWebViewBridge(
        onPageNavigation: navUrls.add,
        onTitleChanged: titles.add,
        onWebMessage: messages.add,
        onStreamDetected: streams.add,
        isAdBlockEnabled: () => true,
        isSupportedOverride: true,
        isAvailableOverride: () async => true,
        createWindowOverride: (_) async => fake,
      );

      final opened = await bridge.openAndLoad(
        'https://example.com/watch/1',
        prefs: const WebSnifferState(),
      );
      expect(opened, isTrue);
      expect(bridge.isOpen, isTrue);
      expect(fake.launchedUrls, ['https://example.com/watch/1']);
      expect(fake.scripts.single, contains('FiraSurfSaveBridge'));

      // Navigation callback + title update.
      fake.navState.value = const WebviewNavigationState(
        url: 'https://example.com/watch/2',
        title: 'Episode 2',
      );
      expect(navUrls, ['https://example.com/watch/2']);
      expect(titles, ['Episode 2']);

      // URL request callback blocks SSRF and allows media stream detection.
      expect(fake.urlRequestCallback!('http://127.0.0.1/x.m3u8'), isFalse);
      expect(
        fake.urlRequestCallback!('https://cdn.example.com/video.m3u8'),
        isTrue,
      );
      expect(streams, ['https://cdn.example.com/video.m3u8']);

      // JS message handler accepts public stream and rejects loopback SSRF.
      final js = fake.jsHandlers[WebSnifferLinuxWebViewBridge.jsMessageName]!;
      js(
        JavaScriptMessage(
          data: jsonEncode({
            'type': 'surfsave_media',
            'url': 'https://cdn.example.com/master.m3u8',
            'title': 'Master',
          }),
          origin: 'https://example.com',
        ),
      );
      js(
        JavaScriptMessage(
          data: jsonEncode({
            'type': 'surfsave_media',
            'url': 'http://127.0.0.1/internal.m3u8',
          }),
          origin: 'https://example.com',
        ),
      );
      expect(messages.map((m) => m.url).toList(), [
        'https://cdn.example.com/master.m3u8',
      ]);

      // Cookie extraction scopes strictly to matching domain/subdomains.
      fake.cookies = [
        WebviewCookie(
          name: 'sid',
          value: 'abc',
          domain: '.example.com',
          path: '/',
          secure: true,
          httpOnly: true,
          sessionOnly: true,
          expires: null,
        ),
        WebviewCookie(
          name: 'other',
          value: 'zzz',
          domain: 'unrelated.org',
          path: '/',
          secure: true,
          httpOnly: true,
          sessionOnly: true,
          expires: null,
        ),
      ];
      expect(
        await bridge.cookiesForUrl('https://cdn.example.com/master.m3u8'),
        'sid=abc',
      );

      await bridge.close();
      expect(fake.closeCount, 1);
      expect(bridge.isOpen, isFalse);

      // Unavailable WebKitGTK falls back cleanly returning false.
      final fallbackBridge = WebSnifferLinuxWebViewBridge(
        onPageNavigation: (_) {},
        onTitleChanged: (_) {},
        onWebMessage: (_) {},
        onStreamDetected: (_) {},
        isAdBlockEnabled: () => true,
        isSupportedOverride: true,
        isAvailableOverride: () async => false,
      );
      expect(
        await fallbackBridge.openAndLoad(
          'https://example.com/watch/3',
          prefs: const WebSnifferState(),
        ),
        isFalse,
      );
      expect(fallbackBridge.isUnavailable, isTrue);
    });

    test('disposing mid-init does not brick bridge, stale urlRequestCallback is ignored, and onWindowClosed fires on native close', () async {
      final fake = _FakeLinuxWebviewHandle();
      final scriptGate = Completer<void>();
      var adBlockCalls = 0;
      var closedCallbacks = 0;
      fake.onAddScript = () async {
        await scriptGate.future;
        throw StateError('aborted by close');
      };

      final bridge = WebSnifferLinuxWebViewBridge(
        onPageNavigation: (_) {},
        onTitleChanged: (_) {},
        onWebMessage: (_) {},
        onStreamDetected: (_) {},
        isAdBlockEnabled: () {
          adBlockCalls += 1;
          return true;
        },
        onWindowClosed: () => closedCallbacks += 1,
        isSupportedOverride: true,
        isAvailableOverride: () async => true,
        createWindowOverride: (_) async => fake,
      );

      final opening = bridge.openAndLoad(
        'https://example.com/watch/10',
        prefs: const WebSnifferState(),
      );
      await Future<void>.delayed(Duration.zero);
      bridge.dispose();
      scriptGate.complete();
      expect(await opening, isFalse);
      expect(bridge.isUnavailable, isFalse);
      // Stale callback fired after dispose returns false without reading ref.
      expect(
        fake.urlRequestCallback!('https://example.com/watch/11'),
        isFalse,
      );
      expect(adBlockCalls, 0);
      expect(closedCallbacks, 0);

      // Re-opening after aborted close works and native onClose notifies caller.
      final fake2 = _FakeLinuxWebviewHandle();
      final bridge2 = WebSnifferLinuxWebViewBridge(
        onPageNavigation: (_) {},
        onTitleChanged: (_) {},
        onWebMessage: (_) {},
        onStreamDetected: (_) {},
        isAdBlockEnabled: () => true,
        onWindowClosed: () => closedCallbacks += 1,
        isSupportedOverride: true,
        isAvailableOverride: () async => true,
        createWindowOverride: (_) async => fake2,
      );
      expect(
        await bridge2.openAndLoad(
          'https://example.com/watch/12',
          prefs: const WebSnifferState(),
        ),
        isTrue,
      );
      fake2.closeCompleter.complete();
      await Future<void>.delayed(Duration.zero);
      expect(closedCallbacks, 1);
      expect(bridge2.isOpen, isFalse);
    });
  });

  group('DesktopMiniModeController Dispose Safety', () {
    test('disposing ProviderContainer mid-capture and mid-apply throws zero StateError', () async {
      final gw1 = _FakeMiniWindowGateway()..captureGate = Completer<void>();
      final c1 = ProviderContainer(
        overrides: [miniWindowGatewayProvider.overrideWithValue(gw1)],
      );
      final enter1 = c1.read(desktopMiniModeProvider.notifier).enter();
      c1.dispose();
      gw1.captureGate!.complete();
      await enter1;
      expect(gw1.appliedBounds, isNull);
      expect(gw1.listenMovesCount, 0);

      final gw2 = _FakeMiniWindowGateway()..applyGate = Completer<void>();
      final c2 = ProviderContainer(
        overrides: [miniWindowGatewayProvider.overrideWithValue(gw2)],
      );
      final enter2 = c2.read(desktopMiniModeProvider.notifier).enter();
      await Future<void>.delayed(Duration.zero);
      c2.dispose();
      gw2.applyGate!.complete();
      await enter2;
      expect(gw2.restoredSnapshot?.bounds, gw2.initialSnapshot.bounds);
      expect(gw2.listenMovesCount, 0);
    });
  });
}
