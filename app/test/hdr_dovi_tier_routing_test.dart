// SPDX-License-Identifier: MPL-2.0
// Unit tests for Decision 1/2/3 Dart Player Layer:
// - Manifest v2 JSON & legacy v1 .txt capability parsing & caching
// - Android Tier 2 libmpv HDR10 SurfaceView lifecycle, property order & fallback
// - Windows non-occluding HDR10 child HWND chrome sync (insets, drawer, modals)
// - Pre-open Dolby Vision profile/compatId routing (P5/P7/P8.1/P8.4/SDR/HDR10/Win)
// - DoviP5MpvApplier manifest telemetry & P7/P8 static shader exclusion
// - parseDolbyVisionProfileLabel with dolbyVisionCompatId

import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_mpv_hdr_surface.dart';
import 'package:fira_player/src/features/player/dovi_p5_fallback_shader.dart';
import 'package:fira_player/src/features/player/dovi_p5_mpv_applier.dart';
import 'package:fira_player/src/features/player/mpv_dovi_build_capability.dart';
import 'package:fira_player/src/features/player/pc_native_hdr_surface.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_dv_badges.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/windows_hdr_chrome_sync.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayer extends Fake implements Player {
  @override
  PlatformPlayer? get platform => null;
}

class _FakeEventChannel extends EventChannel {
  _FakeEventChannel(super.name, this.controller);
  final StreamController<dynamic> controller;

  @override
  Stream<dynamic> receiveBroadcastStream([dynamic arguments]) =>
      controller.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    MpvDoviCapabilityProbe.resetCacheForTest();
    FiraPlaybackBackendResolver.resetCachedAndroidCapabilitiesForTest();
    messenger.setMockMethodCallHandler(
      MpvDoviCapabilityProbe.displayCapabilitiesChannel,
      null,
    );
    messenger.setMockMethodCallHandler(
      AndroidMpvHdrSurfaceController.defaultMethodChannel,
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fira.player/native_hdr_surface'),
      null,
    );
  });

  group('MpvDoviBuildCapability & MpvDoviCapabilityProbe', () {
    test('parses Manifest v2 JSON with full libdovi RPU symbols', () {
      const json = '''
      {
        "schema": "fira.dovi-capability.v2",
        "libdovi_version": "3.5.0",
        "libdovi_commit": "c0de503453dc05ad6de34052c227e9dd5d6391a0",
        "libplacebo_dovi_enabled": true,
        "libplacebo_libdovi_enabled": true,
        "libdovi_rpu_symbols": [
          "dovi_parse_unspec62_nalu",
          "dovi_rpu_get_header",
          "dovi_rpu_get_vdr_dm_data",
          "pl_hdr_metadata_from_dovi_rpu"
        ],
        "ffmpeg_config_dovi_rpudec": true,
        "ffmpeg_dovi_rpu_object": true,
        "binary_dovi_rpu_markers": true,
        "binary_libplacebo_reshape_markers": true,
        "rpu_runtime_verified": false,
        "pixel_output_verified": false
      }
      ''';
      final cap = MpvDoviBuildCapability.tryParse(json)!;
      expect(cap.schema, 'fira.dovi-capability.v2');
      expect(cap.manifestPresent, isTrue);
      expect(cap.hasLibplaceboDovi, isTrue);
      expect(cap.hasVerifiedLibdoviRpu, isTrue);
      expect(cap.hasAllRequiredRpuSymbols, isTrue);
      expect(cap.libdoviVersion, '3.5.0');
      expect(cap.rpuRuntimeVerified, isFalse);
      expect(cap.statusSummary, contains('libdovi 3.5.0'));
    });

    test('distinguishes PL_HAVE_DOVI-only build from verified libdovi RPU', () {
      const json = '''
      {
        "schema": "fira.dovi-capability.v2",
        "libplacebo_dovi_enabled": true,
        "libplacebo_libdovi_enabled": false,
        "libdovi_rpu_symbols": {"dovi_parse_unspec62_nalu": false}
      }
      ''';
      final cap = MpvDoviBuildCapability.tryParse(json)!;
      expect(cap.hasLibplaceboDovi, isTrue);
      expect(cap.hasVerifiedLibdoviRpu, isFalse);
      expect(cap.hasAllRequiredRpuSymbols, isFalse);
      expect(cap.statusSummary, contains('absent/unverified'));
    });

    test('parses legacy v1 .txt manifest fallback', () {
      const txt = '''
      # generated manifest
      schema=fira.dovi-capability.v1
      libplacebo_dovi_enabled=true
      libplacebo_libdovi_enabled=true
      libdovi_version=3.4.0
      libdovi_rpu_symbols=dovi_parse_unspec62_nalu:true,dovi_rpu_get_header:true
      ''';
      final cap = MpvDoviBuildCapability.tryParse(txt)!;
      expect(cap.schema, 'fira.dovi-capability.v1');
      expect(cap.hasVerifiedLibdoviRpu, isTrue);
      expect(cap.libdoviVersion, '3.4.0');
      expect(cap.libdoviRpuSymbols['dovi_parse_unspec62_nalu'], isTrue);
      expect(cap.hasAllRequiredRpuSymbols, isFalse);
    });

    test('queries getMpvDoviCapabilityManifest over MethodChannel and caches', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(
        MpvDoviCapabilityProbe.displayCapabilitiesChannel,
        (call) async {
          if (call.method == 'getMpvDoviCapabilityManifest') {
            calls++;
            return '{"schema":"fira.dovi-capability.v2","libplacebo_dovi_enabled":true,"libplacebo_libdovi_enabled":true,"libdovi_version":"3.5.0"}';
          }
          return null;
        },
      );
      final first = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      final second = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      expect(calls, 1);
      expect(first.hasVerifiedLibdoviRpu, isTrue);
      expect(second.libdoviVersion, '3.5.0');

      final overrideCap = await MpvDoviCapabilityProbe.query(
        isAndroidOverride: true,
        manifestOverride: () async =>
            '{"schema":"fira.dovi-capability.v2","libplacebo_dovi_enabled":true,"libplacebo_libdovi_enabled":false}',
      );
      expect(overrideCap.hasVerifiedLibdoviRpu, isFalse);
      expect(calls, 1);

      // Transient MissingPluginException / custom channel must NOT pollute static cache
      MpvDoviCapabilityProbe.resetCacheForTest();
      const customChannel = MethodChannel('dev.fira.player/custom_dovi_test');
      messenger.setMockMethodCallHandler(customChannel, (_) async {
        return '{"schema":"fira.dovi-capability.v2","libplacebo_dovi_enabled":true,"libplacebo_libdovi_enabled":true}';
      });
      final fromCustom = await MpvDoviCapabilityProbe.query(
        channel: customChannel,
        isAndroidOverride: true,
      );
      expect(fromCustom.hasVerifiedLibdoviRpu, isTrue);
      expect(MpvDoviCapabilityProbe.cached, isNull);
      messenger.setMockMethodCallHandler(customChannel, null);

      var attempt = 0;
      messenger.setMockMethodCallHandler(
        MpvDoviCapabilityProbe.displayCapabilitiesChannel,
        (call) async {
          attempt++;
          if (attempt == 1) throw MissingPluginException('transient');
          return '{"schema":"fira.dovi-capability.v2","libplacebo_dovi_enabled":true,"libplacebo_libdovi_enabled":true}';
        },
      );
      final firstErr = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      expect(firstErr.manifestPresent, isFalse);
      expect(MpvDoviCapabilityProbe.cached, isNull);
      final retryOk = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      expect(retryOk.hasVerifiedLibdoviRpu, isTrue);
      expect(MpvDoviCapabilityProbe.cached?.hasVerifiedLibdoviRpu, isTrue);
    });
  });

  group('AndroidMpvHdrSurfaceController', () {
    test('configures exact Android libmpv property order, handles resize/destroy/lifecycle', () async {
      final events = StreamController<dynamic>.broadcast();
      final methodCalls = <String>[];
      final propWrites = <String>[];
      final player = _FakePlayer();

      messenger.setMockMethodCallHandler(
        AndroidMpvHdrSurfaceController.defaultMethodChannel,
        (call) async {
          methodCalls.add(call.method);
          switch (call.method) {
            case 'attach':
              return {
                'attached': true,
                'wid': 0,
                'width': 0,
                'height': 0,
                'hdrColorModeActive': true,
              };
            case 'setHdrColorMode':
              return true;
            case 'getState':
              return {
                'attached': true,
                'wid': 98765,
                'width': 3840,
                'height': 2160,
                'hdrColorModeActive': true,
              };
            case 'detach':
            case 'dispose':
              return true;
          }
          return null;
        },
      );

      final ctrl = AndroidMpvHdrSurfaceController(
        eventChannel: _FakeEventChannel(
          'dev.fira.player/mpv_hdr_surface_events',
          events,
        ),
        isAndroidOverride: true,
        setPropertyOverride: (k, v) async => propWrites.add('$k=$v'),
        getPropertyOverride: (k) async => k == 'current-vo' ? 'gpu-next' : '',
      );

      final attachFuture = ctrl.attachAndConfigureMpv(player);
      await Future<void>.delayed(Duration.zero);
      events.add({
        'type': 'surfaceReady',
        'wid': 98765,
        'width': 1920,
        'height': 1080,
      });
      expect(await attachFuture, isTrue);

      expect(propWrites, [
        'vo=null',
        'android-surface-size=1920x1080',
        'wid=98765',
        'gpu-api=vulkan',
        'hwdec=no',
        'vd-lavc-threads=0',
        'target-colorspace-hint=yes',
        'vid=auto',
        'force-window=yes',
        'vo=gpu-next',
      ]);

      expect(await ctrl.verifyGpuNextActive(player), isTrue);

      // surfaceChanged updates android-surface-size
      propWrites.clear();
      events.add({
        'type': 'surfaceChanged',
        'wid': 98765,
        'width': 3840,
        'height': 2160,
      });
      await Future<void>.delayed(Duration.zero);
      expect(propWrites, ['android-surface-size=3840x2160']);

      // lifecycle pause clears vo=null and wid=0
      propWrites.clear();
      await ctrl.handleAppLifecycleState(AppLifecycleState.paused);
      expect(propWrites, ['vo=null', 'wid=0']);

      // lifecycle resume restores color mode and re-applies exact property order
      propWrites.clear();
      await ctrl.handleAppLifecycleState(AppLifecycleState.resumed);
      expect(methodCalls, contains('setHdrColorMode'));
      expect(propWrites.first, 'vo=null');
      expect(propWrites, contains('wid=98765'));
      expect(propWrites.last, 'vo=gpu-next');

      // surfaceDestroyed immediately sets vo=null & wid=0
      propWrites.clear();
      events.add({'type': 'surfaceDestroyed'});
      await Future<void>.delayed(Duration.zero);
      expect(propWrites, ['vo=null', 'wid=0']);
      expect(ctrl.state.wid, 0);

      await ctrl.dispose();
      await events.close();
      expect(methodCalls, contains('dispose'));
    });

    test('detaches cleanly and invokes fallback callback when vo=gpu-next fails', () async {
      final events = StreamController<dynamic>.broadcast();
      final methodCalls = <String>[];
      final propWrites = <String>[];
      String? fallbackReason;
      final player = _FakePlayer();

      messenger.setMockMethodCallHandler(
        AndroidMpvHdrSurfaceController.defaultMethodChannel,
        (call) async {
          methodCalls.add(call.method);
          if (call.method == 'attach') {
            return {
              'attached': true,
              'wid': 12345,
              'width': 1280,
              'height': 720,
              'hdrColorModeActive': true,
            };
          }
          return true;
        },
      );

      final ctrl = AndroidMpvHdrSurfaceController(
        eventChannel: _FakeEventChannel(
          'dev.fira.player/mpv_hdr_surface_events',
          events,
        ),
        isAndroidOverride: true,
        setPropertyOverride: (k, v) async => propWrites.add('$k=$v'),
        getPropertyOverride: (k) async => 'gpu',
        voVerifyTimeout: const Duration(milliseconds: 80),
        voVerifyPollInterval: const Duration(milliseconds: 20),
        onSurfaceLostFallback: (reason) => fallbackReason = reason,
      );

      expect(await ctrl.attachAndConfigureMpv(player), isTrue);
      propWrites.clear();
      expect(await ctrl.verifyGpuNextActive(player), isFalse);
      expect(fallbackReason, isNotNull);
      expect(ctrl.isAttached, isFalse);
      expect(propWrites, ['vo=null', 'wid=0']);
      expect(methodCalls, contains('detach'));
      await events.close();
    });

    test('serializes and deduplicates overlapping attach + surfaceReady for same wid', () async {
      final events = StreamController<dynamic>.broadcast();
      final propWrites = <String>[];
      final player = _FakePlayer();

      messenger.setMockMethodCallHandler(
        AndroidMpvHdrSurfaceController.defaultMethodChannel,
        (call) async {
          if (call.method == 'attach') {
            return {
              'attached': true,
              'wid': 555,
              'width': 1920,
              'height': 1080,
              'hdrColorModeActive': true,
            };
          }
          return true;
        },
      );

      final ctrl = AndroidMpvHdrSurfaceController(
        eventChannel: _FakeEventChannel(
          'dev.fira.player/mpv_hdr_surface_events',
          events,
        ),
        isAndroidOverride: true,
        setPropertyOverride: (k, v) async {
          propWrites.add('$k=$v');
          await Future<void>.delayed(Duration.zero);
        },
      );

      final attachFuture = ctrl.attachAndConfigureMpv(player);
      await Future<void>.delayed(Duration.zero);
      // Duplicate surfaceReady while attach's sequence is already running
      events.add({
        'type': 'surfaceReady',
        'wid': 555,
        'width': 1920,
        'height': 1080,
      });
      expect(await attachFuture, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(propWrites.where((e) => e == 'vo=gpu-next').length, 1);
      expect(propWrites.where((e) => e == 'wid=555').length, 1);

      // After surfaceDestroyed, same wid re-applies cleanly
      propWrites.clear();
      events.add({'type': 'surfaceDestroyed'});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      events.add({
        'type': 'surfaceReady',
        'wid': 555,
        'width': 1920,
        'height': 1080,
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(propWrites, contains('vo=gpu-next'));
      expect(propWrites.where((e) => e == 'wid=555').length, 1);

      await ctrl.dispose();
      await events.close();
    });

    test('preserves video on inactive/PiP paused, guards resumed against detach, handles early surfaceReady & direct wid swap', () async {
      final events = StreamController<dynamic>.broadcast();
      final propWrites = <String>[];
      final player = _FakePlayer();
      var inPip = true;
      final attachReply = Completer<Map<String, dynamic>>();
      final getStateReply = Completer<Map<String, dynamic>>();

      messenger.setMockMethodCallHandler(
        AndroidMpvHdrSurfaceController.defaultMethodChannel,
        (call) async {
          if (call.method == 'attach') return attachReply.future;
          if (call.method == 'getState') return getStateReply.future;
          return true;
        },
      );

      final ctrl = AndroidMpvHdrSurfaceController(
        eventChannel: _FakeEventChannel(
          'dev.fira.player/mpv_hdr_surface_events',
          events,
        ),
        isAndroidOverride: true,
        isInPipMode: () => inPip,
        setPropertyOverride: (k, v) async => propWrites.add('$k=$v'),
      );

      // surfaceReady arrives BEFORE attach reply resolves with wid=0 -> must NOT clobber
      final attachFuture = ctrl.attachAndConfigureMpv(player);
      await Future<void>.delayed(Duration.zero);
      events.add({'type': 'surfaceReady', 'wid': 777, 'width': 1920, 'height': 1080});
      await Future<void>.delayed(Duration.zero);
      attachReply.complete({
        'attached': true,
        'wid': 0,
        'width': 0,
        'height': 0,
        'hdrColorModeActive': true,
      });
      expect(await attachFuture, isTrue);
      expect(propWrites, contains('wid=777'));
      expect(propWrites.last, 'vo=gpu-next');

      // inactive and paused-in-PiP must NOT clear vo/wid
      propWrites.clear();
      await ctrl.handleAppLifecycleState(AppLifecycleState.inactive);
      await ctrl.handleAppLifecycleState(AppLifecycleState.paused);
      expect(propWrites, isEmpty);

      // Direct wid replacement in surfaceChanged re-applies full property sequence
      events.add({'type': 'surfaceChanged', 'wid': 888, 'width': 1920, 'height': 1080});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(propWrites, contains('wid=888'));
      expect(propWrites.last, 'vo=gpu-next');

      // Non-PiP pause suspends; detach during resumed getState must NOT resurrect wid
      inPip = false;
      propWrites.clear();
      await ctrl.handleAppLifecycleState(AppLifecycleState.paused);
      expect(propWrites, ['vo=null', 'wid=0']);
      propWrites.clear();
      final resumeFuture = ctrl.handleAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await ctrl.detach();
      propWrites.clear();
      getStateReply.complete({
        'attached': true,
        'wid': 888,
        'width': 1920,
        'height': 1080,
        'hdrColorModeActive': true,
      });
      await resumeFuture;
      expect(propWrites, isEmpty);
      expect(ctrl.isAttached, isFalse);

      await ctrl.dispose();
      await events.close();
    });
  });

  group('WindowsHdrChromeSync', () {
    test('applies DPR-scaled OSD insets, drawer right inset, modal hide, clearInsets & show-text', () async {
      final calls = <MethodCall>[];
      final shownTexts = <String>[];
      const channel = MethodChannel('dev.fira.player/native_hdr_surface');
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'attach') {
          return {
            'supported': true,
            'wid': 42,
            'backend': 'd3d11',
            'hdrDisplayActive': true,
            'hdrSupported': true,
          };
        }
        return true;
      });

      final surface = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      await surface.attach();
      calls.clear();

      final player = _FakePlayer();
      final sync = WindowsHdrChromeSync(
        surface: surface,
        playerGetter: () => player,
        isActive: () => true,
        devicePixelRatioGetter: () => 1.5,
        isWindowsOverride: true,
        showTextOverride: (_, text, _) async {
          shownTexts.add(text);
          return true;
        },
      );

      // OSD visible -> top/bottom physical insets applied BEFORE setVisible(true)
      await sync.sync(
        osdVisible: true,
        topBarLogicalPx: 64,
        bottomBarLogicalPx: 100,
      );
      expect(calls.map((c) => c.method).toList(), ['setInsets', 'setVisible']);
      expect(calls.first.arguments, {
        'left': 0,
        'top': 96,
        'right': 0,
        'bottom': 150,
      });

      // Duplicate sync is skipped
      calls.clear();
      await sync.sync(
        osdVisible: true,
        topBarLogicalPx: 64,
        bottomBarLogicalPx: 100,
      );
      expect(calls, isEmpty);

      // Transient pill NOT mirrored while OSD is visible
      expect(await sync.mirrorTransientFeedback('Volume 80%'), isFalse);

      // Cinema Drawer docked on right keeps top/bottom + adds right inset
      await sync.onCinemaDrawerOpened(432);
      expect(calls.single.method, 'setInsets');
      expect(calls.single.arguments, {
        'left': 0,
        'top': 96,
        'right': 648,
        'bottom': 150,
      });

      // Closing drawer + hiding OSD clears insets for full-window HDR10
      calls.clear();
      await sync.onCinemaDrawerClosed();
      await sync.sync(osdVisible: false);
      expect(calls.last.method, 'clearInsets');

      // Full-screen HDR10 mirrors transient seek/volume feedback via show-text
      expect(await sync.mirrorTransientFeedback('+10s'), isTrue);
      expect(shownTexts, ['+10s']);

      // Nested modals hide HWND once and restore only when all close
      calls.clear();
      await sync.onModalOpened();
      await sync.onModalOpened();
      expect(calls.map((c) => c.method).toList(), ['setVisible']);
      expect(calls.single.arguments, {'visible': false});
      expect(await sync.mirrorTransientFeedback('Paused'), isFalse);

      calls.clear();
      await sync.onModalClosed();
      expect(calls, isEmpty);
      await sync.onModalClosed();
      expect(calls.map((c) => c.method).toList(), ['setVisible']);
      expect(calls.single.arguments, {'visible': true});

      // DPI/resize force sync recalculates physical pixels
      await sync.sync(osdVisible: true);
      calls.clear();
      await sync.onMetricsChanged(devicePixelRatio: 2.0);
      expect(calls.map((c) => c.method).toList(), ['setInsets', 'setVisible']);
      expect(calls.first.arguments, {
        'left': 0,
        'top': 128,
        'right': 0,
        'bottom': 200,
      });

      // Re-checking overlay state across async setInsets prevents stale setVisible(true)
      final insetGate = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'setInsets') {
          await insetGate.future;
        }
        return true;
      });
      await sync.onModalOpened();
      calls.clear();
      final closeFuture = sync.onModalClosed();
      await Future<void>.delayed(Duration.zero);
      // Another modal opens while setInsets is in flight!
      final reopenFuture = sync.onModalOpened();
      insetGate.complete();
      await Future.wait([closeFuture, reopenFuture]);
      expect(
        calls.any(
          (c) =>
              c.method == 'setVisible' &&
              (c.arguments as Map)['visible'] == true,
        ),
        isFalse,
      );

      // seedOverlayState preserves already-open sheet on live kernel switch
      final seeded = WindowsHdrChromeSync(
        surface: surface,
        playerGetter: () => player,
        isActive: () => true,
        devicePixelRatioGetter: () => 1.0,
        isWindowsOverride: true,
      )..seedOverlayState(openModalCount: 1);
      expect(seeded.isHiddenByOverlay, isTrue);
      calls.clear();
      await seeded.sync(osdVisible: true, force: true);
      expect(calls.single.method, 'setVisible');
      expect(calls.single.arguments, {'visible': false});
    });
  });

  group('Pre-open DV Profile/Compat Routing (P5/P7/P8.1/P8.4/SDR/HDR10/Win)', () {
    const dvP5HwCaps = FiraAndroidDisplayCapabilities(
      probed: true,
      displaySupportsDolbyVision: true,
      displaySupportsHdr10: true,
      hasDolbyVisionDecoder: true,
      hasHardwareDolbyVisionDecoder: true,
      hardwareDolbyVisionProfiles: {5, 8},
      hasHevc10BitDecoder: true,
    );
    const hdr10NoDvCaps = FiraAndroidDisplayCapabilities(
      probed: true,
      displaySupportsHdr10: true,
      hasHevc10BitDecoder: true,
    );
    const sdrCaps = FiraAndroidDisplayCapabilities.sdrOnly();

    test('Tier 3: Android auto routes DV P5/P8.1/P8.4 to Media3 only when profile verified', () {
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Untagged.Movie.mkv',
          uri: '/movie.mkv',
          dolbyVisionProfile: 5,
          dolbyVisionCompatId: 0,
          androidCapabilities: dvP5HwCaps,
        ),
        FiraActivePlaybackKernel.androidMedia3,
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'P81.mkv',
          uri: '/p81.mkv',
          dolbyVisionProfile: 8,
          dolbyVisionCompatId: 1,
          androidCapabilities: dvP5HwCaps,
        ),
        FiraActivePlaybackKernel.androidMedia3,
      );
      // Profile 7 is NOT in hardwareDolbyVisionProfiles {5, 8} -> Tier 2 HDR10
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Remux.P7.mkv',
          uri: '/p7.mkv',
          dolbyVisionProfile: 7,
          dolbyVisionCompatId: 6,
          androidCapabilities: dvP5HwCaps,
        ),
        FiraActivePlaybackKernel.androidMpvHdr10,
      );
    });

    test('Tier 2: HDR10 display without native DV routes P5 (and optical/ASS) to androidMpvHdr10', () {
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Untagged.P5.mp4',
          uri: '/p5.mp4',
          dolbyVisionProfile: 5,
          dolbyVisionCompatId: 0,
          androidCapabilities: hdr10NoDvCaps,
        ),
        FiraActivePlaybackKernel.androidMpvHdr10,
      );
      // Styled ASS + DV P5 on HDR10 display still gets Tier 2 libmpv HDR10!
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Anime.DV.mkv',
          uri: '/anime.mkv',
          dolbyVisionProfile: 5,
          externalSubtitles: const [
            FiraExternalSubtitle(uri: '/a.ass', title: 'ASS', format: 'ass'),
          ],
          androidCapabilities: dvP5HwCaps,
        ),
        FiraActivePlaybackKernel.androidMpvHdr10,
      );
      // Optical disc + DV P7 on HDR10 display gets Tier 2 libmpv HDR10!
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'BDMV.P7',
          uri: 'bd://menu',
          dolbyVisionProfile: 7,
          androidCapabilities: dvP5HwCaps,
        ),
        FiraActivePlaybackKernel.androidMpvHdr10,
      );
      expect(
        FiraActivePlaybackKernel.androidMpvHdr10.isMpvKernel,
        isTrue,
      );
      expect(
        FiraActivePlaybackKernel.androidMpvHdr10.usesNativeUnderlaySurface,
        isTrue,
      );
    });

    test('Tier 1: SDR display stays on libmpvTexture for P5/P7/P8.1/P8.4', () {
      for (final pair in [(5, 0), (7, 6), (8, 1), (8, 4)]) {
        expect(
          FiraPlaybackBackendResolver.resolveInitialKernel(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isDesktop: false,
            title: 'Movie.mkv',
            uri: '/m.mkv',
            dolbyVisionProfile: pair.$1,
            dolbyVisionCompatId: pair.$2,
            androidCapabilities: sdrCaps,
          ),
          FiraActivePlaybackKernel.libmpvTexture,
        );
      }
    });

    test('Non-DV HDR10/HLG checks supportsNativeHdr10OrHlg (rejects DV-only caps)', () {
      const dvOnlyCaps = FiraAndroidDisplayCapabilities(
        probed: true,
        displaySupportsDolbyVision: true,
        hasDolbyVisionDecoder: true,
        hasHardwareDolbyVisionDecoder: true,
        hardwareDolbyVisionProfiles: {5},
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Movie.HDR10.mkv',
          uri: '/hdr10.mkv',
          androidCapabilities: dvOnlyCaps,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Movie.HDR10.mkv',
          uri: '/hdr10.mkv',
          androidCapabilities: hdr10NoDvCaps,
        ),
        FiraActivePlaybackKernel.androidMedia3,
      );
    });

    test('Windows auto routes DV P5 to pcNativeHdrMpv when HDR display available', () async {
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Show.mkv',
          uri: 'C:/show.mkv',
          dolbyVisionProfile: 5,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Show.mkv',
          uri: 'C:/show.mkv',
          dolbyVisionProfile: 5,
          windowsNativeHdrProbe: () async => true,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Show.mkv',
          uri: 'C:/show.mkv',
          dolbyVisionProfile: 8,
          windowsNativeHdrProbe: () async => true,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // cap.supported=true with cap.active=false must NOT activate pcNativeHdrMpv
      // unless autoWindowsHdr is enabled.
      const hdrChannel = MethodChannel('dev.fira.player/native_hdr_surface');
      messenger.setMockMethodCallHandler(hdrChannel, (call) async {
        if (call.method == 'queryHdrCapability') {
          return {'supported': true, 'active': false};
        }
        return null;
      });
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Show.mkv',
          uri: 'C:/show.mkv',
          dolbyVisionProfile: 5,
          autoWindowsHdr: false,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Show.mkv',
          uri: 'C:/show.mkv',
          dolbyVisionProfile: 5,
          autoWindowsHdr: true,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
    });

    test('shouldAutoEscalateAndroidToMpvHdr10Async probes capabilities when cache is empty', () async {
      FiraPlaybackBackendResolver.resetCachedAndroidCapabilitiesForTest();
      messenger.setMockMethodCallHandler(
        FiraPlaybackBackendResolver.displayCapabilitiesChannel,
        (call) async {
          if (call.method == 'probeCapabilities') {
            return {
              'probed': true,
              'displaySupportsHdr10': true,
              'hasHevc10BitDecoder': true,
            };
          }
          return null;
        },
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMpvHdr10Async(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
        ),
        isTrue,
      );

      // DV + ASS/optical on DV-capable HDR10 device escalates to Tier 2 when Media3 is blocked
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMpvHdr10(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 8,
          media3BlockedByOpticalOrAss: false,
          androidCapabilities: dvP5HwCaps,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMpvHdr10(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 8,
          media3BlockedByOpticalOrAss: true,
          androidCapabilities: dvP5HwCaps,
        ),
        isTrue,
      );
    });
  });

  group('DoviP5MpvApplier & Badges', () {
    test('surfaces verified libdovi capability and excludes P7/P8 from P5 static shader', () async {
      final props = <String, String>{
        'current-vo': 'gpu',
        'hwdec-current': 'no',
        'video-params/colormatrix': 'bt.2020-ncl',
        'video-params/primaries': 'bt.2020',
        'video-params/gamma': 'pq',
        'video-params/pixelformat': 'yuv420p10le',
      };
      final writes = <String>[];
      final player = _FakePlayer();
      const verifiedCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        manifestPresent: true,
        libplaceboDoviEnabled: true,
        libplaceboLibdoviEnabled: true,
        libdoviVersion: '3.5.0',
      );

      // Profile 8 pre-open with null live profile must NOT attach P5 shader
      final p8Outcome = await DoviP5MpvApplier.applyFixDetailed(
        player,
        settings: const PlayerEngineSettings(enableDoviP5ShaderFallback: true),
        isAndroidOverride: false,
        preOpenDolbyVisionProfile: 8,
        buildCapabilityOverride: verifiedCap,
        getPropertyOverride: (k) async => props[k],
        setPropertyOverride: (k, v) async => writes.add('$k=$v'),
      );
      expect(p8Outcome.result, DoviP5FixResult.none);
      expect(p8Outcome.hasVerifiedLibdoviRpu, isTrue);
      expect(writes, isEmpty);

      // Profile 7 pre-open must NOT attach P5 shader
      final p7Outcome = await DoviP5MpvApplier.applyFixDetailed(
        player,
        settings: const PlayerEngineSettings(enableDoviP5ShaderFallback: true),
        isAndroidOverride: false,
        preOpenDolbyVisionProfile: 7,
        buildCapabilityOverride: verifiedCap,
        getPropertyOverride: (k) async => props[k],
        setPropertyOverride: (k, v) async => writes.add('$k=$v'),
      );
      expect(p7Outcome.result, DoviP5FixResult.none);
      expect(writes, isEmpty);
    });

    test('parseDolbyVisionProfileLabel maps (8,1)->P8.1 and (8,4)->P8.4 using compatId', () {
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 8,
          dolbyVisionCompatId: 1,
        ),
        'P8.1',
      );
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 8,
          dolbyVisionCompatId: 4,
        ),
        'P8.4',
      );
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 8,
          dolbyVisionCompatId: 4,
          videoGamma: 'pq',
        ),
        'P8.4',
      );
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 5,
          dolbyVisionCompatId: 0,
        ),
        'P5',
      );
      // Authoritative profile beats misleading "DV.10-bit" title tokens
      expect(
        parseDolbyVisionProfileLabel(
          mediaTitle: 'Movie.2160p.DV.10-bit.HDR.mkv',
        ),
        isNull,
      );
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 8,
          dolbyVisionCompatId: 1,
          mediaTitle: 'Movie.2160p.DV.10-bit.HDR.mkv',
        ),
        'P8.1',
      );
      // FourCC LL=04 is Level 4 (1080p30), NOT P8.4!
      expect(
        parseDolbyVisionProfileLabel(
          videoCodec: 'dvhe.08.04',
          dolbyVisionCompatId: 1,
        ),
        'P8.1',
      );
      expect(
        parseDolbyVisionProfileLabel(videoCodec: 'dvhe.08.04'),
        'P8.1',
      );
      expect(
        parseDolbyVisionProfileLabel(
          videoCodec: 'dvhe.08.04',
          videoGamma: 'hlg',
        ),
        'P8.4',
      );
    });
  });
}
