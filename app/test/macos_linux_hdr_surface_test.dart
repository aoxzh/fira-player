// SPDX-License-Identifier: MPL-2.0
// Unit & contract tests for macOS EDR (`macos_edr_gl`) and Linux Wayland
// (`wayland_cm_egl` / `wp_color_management_v1`) Tier 2 `render_api` native HDR,
// desktop auto/nativeHdr routing, post-open escalation, and PC vs Android
// `MpvEngineConfigurator` HDR property protection.

import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/features/player/pc_native_hdr_surface.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_session_helpers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayer extends Fake implements Player {
  @override
  PlatformPlayer? get platform => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('dev.fira.player/native_hdr_surface_desktop_test');

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('DesktopHdrCapability & WindowsHdrCapability typedef parity', () {
    test('parses macOS EDR and Linux Wayland wp_color_management_v1 maps', () {
      final macCap = DesktopHdrCapability.fromMap({
        'supported': true,
        'active': true,
        'acmActive': false,
        'sdrWhiteNits': 203.0,
        'maxLuminanceNits': 1600.0,
        'backend': 'macos_edr_gl',
        'renderMode': 'render_api',
        'edrPotential': 16.0,
        'edrCurrent': 8.0,
        'edrReference': 10.0,
      });
      expect(macCap.supported, isTrue);
      expect(macCap.active, isTrue);
      expect(macCap.isRenderApi, isTrue);
      expect(macCap.backend, 'macos_edr_gl');
      expect(macCap.edrPotential, 16.0);
      expect(macCap.edrCurrent, 8.0);
      expect(macCap.edrReference, 10.0);
      expect(macCap.maxLuminanceNits, 1600.0);

      // Typedef parity with WindowsHdrCapability
      const WindowsHdrCapability winTypedef = DesktopHdrCapability(
        supported: true,
        active: true,
        backend: 'd3d11',
        renderMode: 'wid',
      );
      expect(winTypedef.isRenderApi, isFalse);

      final waylandCap = DesktopHdrCapability.fromMap({
        'supported': true,
        'active': true,
        'sdrWhiteNits': 203.0,
        'maxLuminanceNits': 1000.0,
        'backend': 'wayland_cm_egl',
        'renderMode': 'render_api',
        'protocol': 'wp_color_management_v1',
      });
      expect(waylandCap.isRenderApi, isTrue);
      expect(waylandCap.protocol, 'wp_color_management_v1');

      final x11Cap = DesktopHdrCapability.fromMap({
        'supported': false,
        'active': false,
        'backend': 'x11',
        'renderMode': 'none',
      });
      expect(x11Cap.supported, isFalse);
      expect(x11Cap.isRenderApi, isFalse);
    });
  });

  group('PcNativeHdrSurfaceController render_api MethodChannel contract', () {
    test('attach passes mpvHandle/libmpvPath, accepts wid==0 only in render_api, and configures/detaches in safe order', () async {
      final calls = <MethodCall>[];
      final propOrder = <String>[];
      final capUpdates = <DesktopHdrCapability>[];

      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'queryHdrCapability':
            return {
              'supported': true,
              'active': true,
              'backend': 'macos_edr_gl',
              'renderMode': 'render_api',
              'maxLuminanceNits': 1600.0,
              'edrPotential': 16.0,
              'edrCurrent': 10.0,
            };
          case 'attach':
            return {
              'supported': true,
              'wid': 0,
              'backend': 'macos_edr_gl',
              'renderMode': 'render_api',
              'bitDepth': 16,
              'hdrDisplayActive': true,
              'hdrSupported': true,
              'maxLuminanceNits': 1600.0,
              'sdrWhiteNits': 203.0,
            };
          case 'configureHdrOutput':
            return true;
          case 'detach':
            propOrder.add('CHANNEL:detach');
            return true;
        }
        return null;
      });

      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: false,
        isDesktopOverride: true,
        onHdrCapabilityChanged: capUpdates.add,
        setPropertyOverride: (k, v) async => propOrder.add('$k=$v'),
      );

      final cap = await ctrl.queryHdrCapability();
      expect(cap.supported, isTrue);
      expect(cap.backend, 'macos_edr_gl');

      final att = await ctrl.attach(
        width: 1920,
        height: 1080,
        hdrEnabled: true,
        mpvHandle: 0x7f123456,
        libmpvPath: '/Applications/Fira.app/Contents/Frameworks/Mpv.framework/Mpv',
      );
      expect(att, isNotNull);
      expect(att!.wid, 0);
      expect(att.isRenderApi, isTrue);
      expect(att.bitDepth, 16);
      expect(att.requiresOpaqueChromeSync, isFalse);

      final attachCall = calls.firstWhere((c) => c.method == 'attach');
      final attachArgs = Map<String, dynamic>.from(attachCall.arguments as Map);
      expect(attachArgs['mpvHandle'], 0x7f123456);
      expect(
        attachArgs['libmpvPath'],
        '/Applications/Fira.app/Contents/Frameworks/Mpv.framework/Mpv',
      );

      // bindToPlayer in render_api mode must NOT write vo=null (would break mpv_render_context)
      final player = _FakePlayer();
      expect(
        await ctrl.bindToPlayer(player, settings: const PlayerEngineSettings()),
        isTrue,
      );
      expect(propOrder, isNot(contains('vo=null')));
      expect(propOrder, contains('vo=libmpv'));
      expect(propOrder, contains('target-prim=bt.2020'));
      expect(propOrder, contains('target-trc=pq'));
      expect(propOrder, contains('target-peak=1600'));
      expect(propOrder, contains('icc-profile-auto=no'));
      expect(propOrder, contains('icc-profile='));
      expect(propOrder, contains('target-contrast=inf'));

      // configureHdrOutput dynamically switches to HLG/SDR and updates verified state
      propOrder.clear();
      expect(
        await ctrl.configureHdrOutput(
          enabled: true,
          primaries: 'bt.2020',
          transfer: 'pq',
          maxLuminanceNits: 1000.0,
          player: player,
        ),
        isTrue,
      );
      expect(ctrl.hdrOutputVerified, isTrue);
      expect(propOrder, contains('target-peak=1000'));

      // Native -> Dart onHdrCapabilityChanged updates attachment & notifies callback
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onHdrCapabilityChanged', {
            'supported': true,
            'active': false,
            'backend': 'macos_edr_gl',
            'renderMode': 'render_api',
            'maxLuminanceNits': 400.0,
          }),
        ),
        (_) {},
      );
      expect(capUpdates, hasLength(1));
      expect(capUpdates.single.active, isFalse);
      expect(ctrl.attachment!.hdrDisplayActive, isFalse);

      // detachFromPlayer in render_api mode invokes native detach BEFORE vo=null
      // and never writes wid=0.
      propOrder.clear();
      await ctrl.detachFromPlayer(player);
      expect(propOrder, ['CHANNEL:detach', 'vo=null']);
    });

    test('rejects wid==0 in wid mode and preserves mpv.conf overrides in render_api', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'attach') {
          return {
            'supported': true,
            'wid': 0,
            'backend': 'd3d11',
            'renderMode': 'wid',
          };
        }
        return null;
      });
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      expect(await ctrl.attach(), isNull);

      const att = PcNativeHdrSurfaceAttachment(
        wid: 0,
        backend: 'wayland_cm_egl',
        renderMode: 'render_api',
        bitDepth: 10,
        protocol: 'wp_color_management_v1',
        hdrDisplayActive: true,
        maxLuminanceNits: 1000.0,
      );
      expect(att.requiresOpaqueChromeSync, isFalse);

      final props = PcNativeHdrSurfaceController.buildRenderApiHdrMpvProperties(
        attachment: att,
        settings: const PlayerEngineSettings(
          customMpvConf: 'wid=999\nvo=gpu-next\ntarget-peak=800\ndeband=no',
        ),
      );
      expect(props.containsKey('wid'), isFalse);
      expect(props['vo'], 'libmpv');
      expect(props['target-peak'], '800');
      expect(props['deband'], 'no');

      final sdrProps = PcNativeHdrSurfaceController.buildRenderApiHdrMpvProperties(
        attachment: att,
        settings: const PlayerEngineSettings(),
        hdrOutputEnabled: false,
      );
      expect(sdrProps['target-prim'], 'auto');
      expect(sdrProps['target-trc'], 'auto');
      expect(sdrProps['target-peak'], 'auto');
    });
  });

  group('macOS & Linux desktop routing and post-open escalation', () {
    const activeEdr = DesktopHdrCapability(
      supported: true,
      active: true,
      backend: 'macos_edr_gl',
      renderMode: 'render_api',
      maxLuminanceNits: 1600.0,
    );
    const sdrScreen = DesktopHdrCapability(
      supported: true,
      active: false,
      backend: 'macos_edr_gl',
      renderMode: 'render_api',
    );
    const x11Unsupported = DesktopHdrCapability(
      supported: false,
      active: false,
      backend: 'x11',
      renderMode: 'none',
    );

    test('auto selects pcNativeHdrMpv ONLY when active EDR/Wayland HDR + HDR/DV signal', () async {
      // SDR monitor -> libmpvTexture even for HDR movie
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Dune.2160p.HDR10.mkv',
          uri: '/Movies/Dune.HDR10.mkv',
          desktopHdrProbe: () async => sdrScreen,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // X11 -> libmpvTexture even in explicit nativeHdr mode
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.nativeHdr,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Dune.2160p.HDR10.mkv',
          uri: '/Movies/Dune.HDR10.mkv',
          desktopHdrProbe: () async => x11Unsupported,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // Active EDR + plain SDR movie -> stays on libmpvTexture
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Comedy.1080p.mkv',
          uri: '/Movies/Comedy.mkv',
          desktopHdrProbe: () async => activeEdr,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // Active EDR + HDR10/DV hint or probed DV profile -> pcNativeHdrMpv
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Dune.2160p.HDR10.mkv',
          uri: '/Movies/Dune.mkv',
          desktopHdrProbe: () async => activeEdr,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Untagged.mkv',
          uri: '/Movies/Untagged.mkv',
          dolbyVisionProfile: 8,
          desktopHdrProbe: () async => activeEdr,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );

      // Explicit nativeHdr with supported capability -> pcNativeHdrMpv
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.nativeHdr,
          isAndroid: false,
          isDesktop: true,
          isWindows: false,
          title: 'Movie.mkv',
          uri: '/Movies/Movie.mkv',
          desktopHdrProbe: () async => sdrScreen,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
    });

    test('shouldAutoEscalateDesktopToNativeHdrAsync escalates untagged HDR/DV on active display', () async {
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020-ncl',
          desktopHdrProbe: () async => activeEdr,
        ),
        isTrue,
      );
      // Plain SDR -> no escalation
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'bt.1886',
          colorMatrix: 'bt.709',
          desktopHdrProbe: () async => activeEdr,
        ),
        isFalse,
      );
      // Windows does not use macOS/Linux render_api auto-escalation
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          desktopHdrProbe: () async => activeEdr,
        ),
        isFalse,
      );
    });
  });

  group('MpvEngineConfigurator PC vs Android HDR property protection', () {
    test('PC protection guards HDR/EDR keys without blocking hwdec or vd-lavc-threads', () async {
      final written = <String, String>{};
      await MpvEngineConfigurator.applySettings(
        _FakePlayer(),
        const PlayerEngineSettings(
          hwdecMode: FiraHwdecMode.auto,
          renderProfile: FiraRenderProfile.cinema,
          hdrToneMapping: FiraHdrToneMapping.bt2446a,
        ),
        preservePcNativeHdrSurfaceProps: true,
        preserveAdrenoHdrComputePeak: true,
        isAndroidOverride: false,
        setPropertyOverride: (k, v) async => written[k] = v,
      );

      // Must NOT clobber native HDR output properties or Adreno hdr-compute-peak
      expect(written.containsKey('target-colorspace-hint'), isFalse);
      expect(written.containsKey('target-peak'), isFalse);
      expect(written.containsKey('target-prim'), isFalse);
      expect(written.containsKey('target-trc'), isFalse);
      expect(written.containsKey('icc-profile-auto'), isFalse);
      expect(written.containsKey('icc-profile'), isFalse);
      expect(written.containsKey('hdr-compute-peak'), isFalse);
      expect(written.containsKey('vo'), isFalse);
      expect(written.containsKey('wid'), isFalse);

      // Must STILL allow PC hwdec and vd-lavc-threads
      expect(written.containsKey('hwdec'), isTrue);
      expect(written.containsKey('vd-lavc-threads'), isTrue);
    });

    test('Android Tier 2 protection ALSO guards hwdec and vd-lavc-threads', () async {
      final written = <String, String>{};
      await MpvEngineConfigurator.applySettings(
        _FakePlayer(),
        const PlayerEngineSettings(hwdecMode: FiraHwdecMode.auto),
        preserveNativeHdrSurfaceProps: true,
        isAndroidOverride: true,
        setPropertyOverride: (k, v) async => written[k] = v,
      );
      expect(written.containsKey('hwdec'), isFalse);
      expect(written.containsKey('vd-lavc-threads'), isFalse);
      expect(written.containsKey('target-colorspace-hint'), isFalse);
    });

    test('macOS & Linux native runners expose render_api HDR contract', () {
      final macCtrl = File(
        'macos/Runner/MacosHdrSurfaceController.swift',
      ).readAsStringSync();
      expect(macCtrl, contains('macos_edr_gl'));
      expect(macCtrl, contains('render_api'));
      expect(macCtrl, contains('wantsExtendedDynamicRangeContent = true'));
      expect(macCtrl, contains('configureHdrOutput'));
      expect(macCtrl, contains('onHdrCapabilityChanged'));

      final linuxCtrl = File(
        'linux/runner/wayland_hdr_surface_controller.cc',
      ).readAsStringSync();
      expect(linuxCtrl, contains('wayland_cm_egl'));
      expect(linuxCtrl, contains('render_api'));
      expect(linuxCtrl, contains('configureHdrOutput'));
      expect(linuxCtrl, contains('onHdrCapabilityChanged'));
    });

    test('PlayerTeardownCoordinator awaits beforeDispose strictly before engine.dispose() with bounded timeout', () async {
      final events = <String>[];
      final detachGate = Completer<void>();
      final coord = PlayerTeardownCoordinator(_RecordingEngineControl(events));

      final done = coord.shutdownAndDispose(
        beforeDispose: () async {
          events.add('beforeDispose:start');
          await detachGate.future;
          events.add('beforeDispose:end');
        },
        safeCleanups: [() => events.add('safeCleanup')],
      );

      // safeCleanups run immediately; engine.dispose() must NOT run while detach is in flight
      await Future<void>.delayed(Duration.zero);
      expect(events, contains('safeCleanup'));
      expect(events, contains('stop'));
      expect(events, contains('beforeDispose:start'));
      expect(events, isNot(contains('dispose')));

      detachGate.complete();
      await done;
      expect(
        events.indexOf('beforeDispose:end'),
        lessThan(events.indexOf('dispose')),
      );

      // Bounded timeout guarantees engine.dispose() still runs if native detach stalls
      final stalledEvents = <String>[];
      final stalledCoord = PlayerTeardownCoordinator(
        _RecordingEngineControl(stalledEvents),
      );
      await stalledCoord.shutdownAndDispose(
        beforeDispose: () => Completer<void>().future,
        beforeDisposeTimeout: const Duration(milliseconds: 30),
      );
      expect(stalledEvents, contains('dispose'));
    });
  });
}

class _RecordingEngineControl implements PlayerEngineControl {
  _RecordingEngineControl(this.events);
  final List<String> events;

  @override
  Future<void> setVolume(double volume) async => events.add('setVolume:$volume');

  @override
  Future<void> pause() async => events.add('pause');

  @override
  Future<void> stop() async => events.add('stop');

  @override
  Future<void> dispose() async => events.add('dispose');
}
