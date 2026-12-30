import 'package:fira_player/src/features/player/pc_native_hdr_surface.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayer extends Fake implements Player {
  @override
  PlatformPlayer? get platform => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WindowsHdrCapability & WindowsHdrToggleResult parsing', () {
    test('parses valid capability map including ACM and SDR white level', () {
      final cap = WindowsHdrCapability.fromMap({
        'supported': true,
        'active': false,
        'acmActive': true,
        'sdrWhiteNits': 240.0,
        'maxLuminanceNits': 1000,
      });

      expect(cap.supported, isTrue);
      expect(cap.active, isFalse);
      expect(cap.acmActive, isTrue);
      expect(cap.sdrWhiteNits, 240.0);
      expect(cap.maxLuminanceNits, 1000.0);
    });

    test('sanitizes missing, negative, and non-finite numeric fields', () {
      final cap = WindowsHdrCapability.fromMap({
        'supported': 1,
        'active': null,
        'sdrWhiteNits': double.nan,
        'maxLuminanceNits': -50.0,
      });

      expect(cap.supported, isFalse);
      expect(cap.active, isFalse);
      expect(cap.acmActive, isFalse);
      expect(cap.sdrWhiteNits, 0.0);
      expect(cap.maxLuminanceNits, 0.0);

      final toggle = WindowsHdrToggleResult.fromMap({
        'ok': true,
        'active': true,
        'changed': true,
        'strategy': 'set_hdr_state_v2',
        'sdrWhiteNits': double.infinity,
      });
      expect(toggle.ok, isTrue);
      expect(toggle.active, isTrue);
      expect(toggle.changed, isTrue);
      expect(toggle.strategy, 'set_hdr_state_v2');
      expect(toggle.sdrWhiteNits, 0.0);
    });

    test('computes HDR subtitle luminance relative to BT.2408 (203 nits)', () {
      expect(
        PcNativeHdrSurfaceController.computeSubtitleLuminanceForSdrWhite(
          baseLuminance: 1.0,
          sdrWhiteNits: 0.0,
        ),
        1.0,
      );
      expect(
        PcNativeHdrSurfaceController.computeSubtitleLuminanceForSdrWhite(
          baseLuminance: 0.9,
          sdrWhiteNits: 203.0,
        ),
        0.9,
      );
      expect(
        PcNativeHdrSurfaceController.computeSubtitleLuminanceForSdrWhite(
          baseLuminance: 1.0,
          sdrWhiteNits: 280.0,
        ),
        closeTo(203.0 / 280.0, 0.0001),
      );
      expect(
        PcNativeHdrSurfaceController.computeSubtitleLuminanceForSdrWhite(
          baseLuminance: 1.0,
          sdrWhiteNits: 480.0,
        ),
        0.5,
      );
    });
  });

  group('PcNativeHdrSurfaceController Windows Auto-HDR MethodChannel', () {
    const channel = MethodChannel('dev.fira.player/native_hdr_surface_test');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('queries capability and updates lastSdrWhiteNits', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'queryHdrCapability') {
              return <String, dynamic>{
                'supported': true,
                'active': false,
                'acmActive': true,
                'sdrWhiteNits': 200.0,
                'maxLuminanceNits': 600.0,
              };
            }
            return null;
          });

      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      final cap = await ctrl.queryHdrCapability();

      expect(cap.supported, isTrue);
      expect(cap.active, isFalse);
      expect(cap.acmActive, isTrue);
      expect(cap.sdrWhiteNits, 200.0);
      expect(ctrl.lastSdrWhiteNits, 200.0);
      expect(calls.single.method, 'queryHdrCapability');
    });

    test('restores HDR on detach only when this controller enabled it', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'setWindowsHdr':
                final args = Map<String, dynamic>.from(call.arguments as Map);
                if (args['enable'] == true) {
                  return <String, dynamic>{
                    'ok': true,
                    'active': true,
                    'changed': true,
                    'strategy': 'set_hdr_state_v2',
                    'sdrWhiteNits': 240.0,
                  };
                }
                return <String, dynamic>{
                  'ok': true,
                  'active': false,
                  'changed': true,
                  'strategy': 'restored',
                  'sdrWhiteNits': 80.0,
                };
              case 'restoreWindowsHdr':
                return true;
              default:
                return null;
            }
          });

      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      final result = await ctrl.setWindowsHdr(true);
      expect(result.ok, isTrue);
      expect(result.changed, isTrue);
      expect(result.strategy, 'set_hdr_state_v2');
      expect(ctrl.enabledWindowsHdr, isTrue);
      expect(ctrl.lastSdrWhiteNits, 240.0);

      await ctrl.detachFromPlayer(null);
      expect(ctrl.enabledWindowsHdr, isFalse);
      expect(
        calls.map((c) => c.method).toList(),
        equals(['setWindowsHdr', 'restoreWindowsHdr']),
      );
    });

    test('does not claim ownership or restore when HDR was already active', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'setWindowsHdr') {
              return <String, dynamic>{
                'ok': true,
                'active': true,
                'changed': false,
                'strategy': 'already_active',
                'sdrWhiteNits': 200.0,
              };
            }
            return true;
          });

      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      final result = await ctrl.setWindowsHdr(true);
      expect(result.ok, isTrue);
      expect(result.changed, isFalse);
      expect(result.strategy, 'already_active');
      expect(ctrl.enabledWindowsHdr, isFalse);

      final restored = await ctrl.restoreWindowsHdr();
      expect(restored, isFalse);
      await ctrl.detachFromPlayer(null);
      expect(calls.map((c) => c.method).toList(), equals(['setWindowsHdr']));
    });

    test('handles MissingPluginException and non-Windows safely', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw MissingPluginException('missing');
          });

      final winCtrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      expect(await winCtrl.queryHdrCapability(), const WindowsHdrCapability());
      final toggle = await winCtrl.setWindowsHdr(true);
      expect(toggle.ok, isFalse);
      expect(toggle.strategy, 'missing_plugin');
      expect(await winCtrl.restoreWindowsHdr(), isFalse);

      final macCtrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: false,
      );
      final macToggle = await macCtrl.setWindowsHdr(true);
      expect(macToggle.ok, isFalse);
      expect(macToggle.strategy, 'unsupported_platform');
    });

    test('attach parses extended Windows HDR metadata fields', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'attach') {
              return <String, dynamic>{
                'supported': true,
                'wid': 123456,
                'backend': 'd3d11',
                'hdrDisplayActive': true,
                'hdrSupported': true,
                'acmActive': false,
                'sdrWhiteNits': 220.0,
                'maxLuminanceNits': 1000.0,
                'isQualcommAdreno': false,
              };
            }
            return true;
          });

      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      final att = await ctrl.attach(width: 1920, height: 1080);
      expect(att, isNotNull);
      expect(att!.hdrDisplayActive, isTrue);
      expect(att.hdrSupported, isTrue);
      expect(att.acmActive, isFalse);
      expect(att.sdrWhiteNits, 220.0);
      expect(ctrl.lastSdrWhiteNits, 220.0);
    });

    test('detachFromPlayer restores Windows Auto-HDR even when attach failed', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'setWindowsHdr':
                return <String, dynamic>{
                  'ok': true,
                  'active': true,
                  'changed': true,
                  'strategy': 'set_hdr_state_v2',
                  'sdrWhiteNits': 240.0,
                };
              case 'attach':
                return <String, dynamic>{'supported': false};
              case 'restoreWindowsHdr':
                return true;
              default:
                return null;
            }
          });

      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
      );
      final toggle = await ctrl.setWindowsHdr(true);
      expect(toggle.changed, isTrue);
      expect(ctrl.enabledWindowsHdr, isTrue);
      expect(await ctrl.attach(), isNull);
      expect(ctrl.isAttached, isFalse);

      await ctrl.detachFromPlayer(null);
      expect(ctrl.enabledWindowsHdr, isFalse);
      expect(
        calls.map((c) => c.method).toList(),
        equals(['setWindowsHdr', 'attach', 'restoreWindowsHdr']),
      );
    });
  });

  group('PlayerEngineSettings.autoWindowsHdr persistence', () {
    test('defaults to false and round-trips through JSON and copyWith', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.autoWindowsHdr, isFalse);

      final enabled = defaults.copyWith(autoWindowsHdr: true);
      expect(enabled.autoWindowsHdr, isTrue);
      expect(enabled == defaults, isFalse);
      expect(enabled.hashCode, isNot(defaults.hashCode));

      final json = enabled.toJson();
      expect(json['autoWindowsHdr'], isTrue);

      final decoded = PlayerEngineSettings.fromJson(json);
      expect(decoded.autoWindowsHdr, isTrue);
      expect(decoded, equals(enabled));

      final missingKey = PlayerEngineSettings.fromJson(const {});
      expect(missingKey.autoWindowsHdr, isFalse);
    });
  });

  group('buildNativeHdrMpvProperties target-colorspace-hint', () {
    const settings = PlayerEngineSettings();

    test('sets target-colorspace-hint=no on d3d11 when OS HDR is inactive', () {
      const sdrAttachment = PcNativeHdrSurfaceAttachment(
        wid: 42,
        backend: 'd3d11',
        hdrDisplayActive: false,
      );
      final props = PcNativeHdrSurfaceController.buildNativeHdrMpvProperties(
        attachment: sdrAttachment,
        settings: settings,
      );
      expect(props['target-colorspace-hint'], 'no');
      expect(props['gpu-api'], 'd3d11');
      expect(props['vo'], 'gpu-next');
    });

    test('sets target-colorspace-hint=yes on d3d11 when OS HDR is active', () {
      const hdrAttachment = PcNativeHdrSurfaceAttachment(
        wid: 42,
        backend: 'd3d11',
        hdrDisplayActive: true,
      );
      final props = PcNativeHdrSurfaceController.buildNativeHdrMpvProperties(
        attachment: hdrAttachment,
        settings: settings,
      );
      expect(props['target-colorspace-hint'], 'yes');
    });

    test('keeps target-colorspace-hint=yes on non-d3d11 backends', () {
      const metalAttachment = PcNativeHdrSurfaceAttachment(
        wid: 99,
        backend: 'metal',
        hdrDisplayActive: false,
      );
      final props = PcNativeHdrSurfaceController.buildNativeHdrMpvProperties(
        attachment: metalAttachment,
        settings: settings,
      );
      expect(props['target-colorspace-hint'], 'yes');
    });
  });

  group('Gap 1/2/3: Post-open HDR sync, SDR restore & same-session switching', () {
    const channel = MethodChannel('dev.fira.player/native_hdr_surface_gap_test');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('Gap 2: post-open ensureEnabledForHdrPlayback updates _attachment, hdrOutputVerified, and D3D11 swapchain props', () async {
      var osHdrActive = false;
      final mpvWrites = <String>[];
      final whiteUpdates = <double>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'attach':
                return <String, dynamic>{
                  'supported': true,
                  'wid': 7777,
                  'backend': 'd3d11',
                  'renderMode': 'wid',
                  'hdrDisplayActive': osHdrActive,
                  'hdrSupported': true,
                  'acmActive': true,
                  'sdrWhiteNits': 0.0,
                  'maxLuminanceNits': 1000.0,
                };
              case 'queryHdrCapability':
                return <String, dynamic>{
                  'supported': true,
                  'active': osHdrActive,
                  'acmActive': !osHdrActive,
                  'sdrWhiteNits': osHdrActive ? 240.0 : 0.0,
                  'maxLuminanceNits': 1000.0,
                  'backend': 'd3d11',
                  'renderMode': 'wid',
                };
              case 'setWindowsHdr':
                final args = Map<String, dynamic>.from(call.arguments as Map);
                if (args['enable'] == true && !osHdrActive) {
                  osHdrActive = true;
                  return <String, dynamic>{
                    'ok': true,
                    'active': true,
                    'changed': true,
                    'strategy': 'set_hdr_state_v2',
                    'sdrWhiteNits': 0.0, // force refresh queryHdrCapability
                  };
                }
                return <String, dynamic>{
                  'ok': true,
                  'active': osHdrActive,
                  'changed': false,
                  'strategy': 'already_active',
                  'sdrWhiteNits': osHdrActive ? 240.0 : 0.0,
                };
              case 'restoreWindowsHdr':
                osHdrActive = false;
                return true;
              case 'detach':
                return true;
              default:
                return null;
            }
          });

      final player = _FakePlayer();
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
        setPropertyOverride: (k, v) async => mpvWrites.add('$k=$v'),
      );

      // 1. Attach while Windows HDR is still OFF (e.g. untagged file in nativeHdr mode)
      final att = await ctrl.attach(width: 1920, height: 1080, hdrEnabled: true);
      expect(att, isNotNull);
      expect(att!.hdrDisplayActive, isFalse);
      expect(att.acmActive, isTrue);
      expect(ctrl.hdrOutputVerified, isFalse);

      await ctrl.bindToPlayer(player, settings: const PlayerEngineSettings());
      expect(mpvWrites, contains('target-colorspace-hint=no'));
      mpvWrites.clear();

      // 2. Post-open HDR metadata triggers ensureEnabledForHdrPlayback (OFF -> ON)
      final res = await ctrl.ensureEnabledForHdrPlayback(
        trigger: 'probed',
        isActive: () => true,
        player: player,
        updateColorspaceHint: true,
        onSdrWhiteNits: whiteUpdates.add,
      );
      expect(res.active, isTrue);
      expect(res.changed, isTrue);
      expect(res.sdrWhiteNits, 240.0);
      expect(whiteUpdates, [240.0]);
      expect(ctrl.enabledWindowsHdr, isTrue);

      // _attachment & hdrOutputVerified MUST be updated in sync
      expect(ctrl.attachment, isNotNull);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.attachment!.hdrSupported, isTrue);
      expect(ctrl.attachment!.acmActive, isFalse);
      expect(ctrl.attachment!.sdrWhiteNits, 240.0);
      expect(ctrl.hdrOutputVerified, isTrue);

      // Swapchain properties synced in safe order on live player
      expect(
        mpvWrites,
        equals(['d3d11-output-csp=auto', 'target-colorspace-hint=yes']),
      );

      await ctrl.detachFromPlayer(player);
    });

    test('Gap 2: ensureEnabledForHdrPlayback syncs stale attachment when OS HDR was already ON', () async {
      final mpvWrites = <String>[];
      var osHdrActive = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'attach':
                return <String, dynamic>{
                  'supported': true,
                  'wid': 8888,
                  'backend': 'd3d11',
                  'renderMode': 'wid',
                  'hdrDisplayActive': false,
                  'hdrSupported': true,
                };
              case 'queryHdrCapability':
                return <String, dynamic>{
                  'supported': true,
                  'active': osHdrActive,
                  'sdrWhiteNits': osHdrActive ? 220.0 : 0.0,
                  'maxLuminanceNits': 800.0,
                };
              case 'detach':
                return true;
              default:
                return null;
            }
          });

      final player = _FakePlayer();
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
        setPropertyOverride: (k, v) async => mpvWrites.add('$k=$v'),
      );

      await ctrl.attach();
      expect(ctrl.attachment!.hdrDisplayActive, isFalse);
      expect(ctrl.hdrOutputVerified, isFalse);

      // User manually turns Windows HDR ON externally
      osHdrActive = true;
      final res = await ctrl.ensureEnabledForHdrPlayback(
        trigger: 'switch',
        isActive: () => true,
        player: player,
        updateColorspaceHint: true,
      );
      expect(res.active, isTrue);
      expect(res.changed, isFalse);
      expect(ctrl.enabledWindowsHdr, isFalse);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.attachment!.sdrWhiteNits, 220.0);
      expect(ctrl.hdrOutputVerified, isTrue);
      expect(
        mpvWrites,
        equals(['d3d11-output-csp=auto', 'target-colorspace-hint=yes']),
      );

      await ctrl.detachFromPlayer(player);
    });

    test('Gap 3: restoreForSdrPlayback restores OS HDR ONLY when controller owns it and syncs state + subtitle luminance', () async {
      var osHdrActive = false;
      final mpvWrites = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'attach':
                return <String, dynamic>{
                  'supported': true,
                  'wid': 9999,
                  'backend': 'd3d11',
                  'renderMode': 'wid',
                  'hdrDisplayActive': osHdrActive,
                  'hdrSupported': true,
                  'sdrWhiteNits': osHdrActive ? 280.0 : 0.0,
                };
              case 'setWindowsHdr':
                osHdrActive = true;
                return <String, dynamic>{
                  'ok': true,
                  'active': true,
                  'changed': true,
                  'strategy': 'set_hdr_state_v2',
                  'sdrWhiteNits': 280.0,
                };
              case 'restoreWindowsHdr':
                osHdrActive = false;
                return true;
              case 'detach':
                return true;
              default:
                return null;
            }
          });

      final player = _FakePlayer();
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
        setPropertyOverride: (k, v) async => mpvWrites.add('$k=$v'),
      );

      // Turn Windows HDR ON and attach
      await ctrl.setWindowsHdr(true);
      await ctrl.attach();
      expect(ctrl.enabledWindowsHdr, isTrue);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.hdrOutputVerified, isTrue);

      calls.clear();
      mpvWrites.clear();

      // Restore for SDR playback
      final restored = await ctrl.restoreForSdrPlayback(
        player: player,
        baseSubtitleLuminance: 0.9,
        formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
        trigger: 'episode_switch',
      );
      expect(restored, isTrue);
      expect(osHdrActive, isFalse);
      expect(ctrl.enabledWindowsHdr, isFalse);
      expect(ctrl.lastSdrWhiteNits, 0.0);
      expect(ctrl.attachment!.hdrDisplayActive, isFalse);
      expect(ctrl.attachment!.sdrWhiteNits, 0.0);
      expect(ctrl.hdrOutputVerified, isFalse);
      expect(calls.map((c) => c.method).toList(), equals(['restoreWindowsHdr']));
      expect(
        mpvWrites,
        equals(['target-colorspace-hint=no', 'sub-color=lum:0.90']),
      );

      // Calling restoreForSdrPlayback again when controller does NOT own HDR is a strict no-op
      calls.clear();
      mpvWrites.clear();
      expect(
        await ctrl.restoreForSdrPlayback(
          player: player,
          baseSubtitleLuminance: 0.9,
          formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
        ),
        isFalse,
      );
      expect(calls, isEmpty);
      expect(mpvWrites, isEmpty);

      await ctrl.detachFromPlayer(player);
    });

    test('Gap 3: restoreForSdrPlayback never touches user-enabled Windows HDR', () async {
      final mpvWrites = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'attach') {
              return <String, dynamic>{
                'supported': true,
                'wid': 5432,
                'backend': 'd3d11',
                'renderMode': 'wid',
                'hdrDisplayActive': true,
                'hdrSupported': true,
                'sdrWhiteNits': 240.0,
              };
            }
            if (call.method == 'setWindowsHdr') {
              return <String, dynamic>{
                'ok': true,
                'active': true,
                'changed': false,
                'strategy': 'already_active',
                'sdrWhiteNits': 240.0,
              };
            }
            return true;
          });

      final player = _FakePlayer();
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
        setPropertyOverride: (k, v) async => mpvWrites.add('$k=$v'),
      );
      await ctrl.setWindowsHdr(true);
      await ctrl.attach();
      expect(ctrl.enabledWindowsHdr, isFalse);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);

      calls.clear();
      final restored = await ctrl.restoreForSdrPlayback(
        player: player,
        baseSubtitleLuminance: 1.0,
        formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
      );
      expect(restored, isFalse);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.hdrOutputVerified, isTrue);
      expect(calls, isEmpty);
      expect(mpvWrites, isEmpty);

      await ctrl.detachFromPlayer(player);
    });

    test('Gap 3: same-session HDR -> SDR -> HDR probe round-trip restores and re-enables cleanly', () async {
      var osHdrActive = false;
      var currentGamma = 'pq';
      var currentMatrix = 'bt.2020-ncl';
      final mpvWrites = <String>[];
      var changedCount = 0;
      var restoredCount = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'attach':
                return <String, dynamic>{
                  'supported': true,
                  'wid': 1111,
                  'backend': 'd3d11',
                  'renderMode': 'wid',
                  'hdrDisplayActive': osHdrActive,
                  'hdrSupported': true,
                  'sdrWhiteNits': osHdrActive ? 280.0 : 0.0,
                };
              case 'queryHdrCapability':
                return <String, dynamic>{
                  'supported': true,
                  'active': osHdrActive,
                  'sdrWhiteNits': osHdrActive ? 280.0 : 0.0,
                  'maxLuminanceNits': 1000.0,
                };
              case 'setWindowsHdr':
                final args = Map<String, dynamic>.from(call.arguments as Map);
                if (args['enable'] == true && !osHdrActive) {
                  osHdrActive = true;
                  return <String, dynamic>{
                    'ok': true,
                    'active': true,
                    'changed': true,
                    'strategy': 'set_hdr_state_v2',
                    'sdrWhiteNits': 280.0,
                  };
                }
                return <String, dynamic>{
                  'ok': true,
                  'active': osHdrActive,
                  'changed': false,
                  'strategy': 'already_active',
                  'sdrWhiteNits': osHdrActive ? 280.0 : 0.0,
                };
              case 'restoreWindowsHdr':
                osHdrActive = false;
                return true;
              case 'detach':
                return true;
              default:
                return null;
            }
          });

      final player = _FakePlayer();
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
        setPropertyOverride: (k, v) async => mpvWrites.add('$k=$v'),
      );

      // Attach while SDR, then open HDR episode -> turns Windows HDR ON
      await ctrl.attach();
      expect(ctrl.hdrOutputVerified, isFalse);

      final hdr1 = await ctrl.runWindowsAutoHdr(
        trigger: 'hint',
        autoWindowsHdr: true,
        isActive: () => true,
        player: player,
        updateColorspaceHint: () => true,
        baseSubtitleLuminance: () => 1.0,
        formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
        onLog: (_, _) {},
        onChanged: () => changedCount++,
        onRestoredToSdr: () => restoredCount++,
      );
      expect(hdr1, isTrue);
      expect(osHdrActive, isTrue);
      expect(changedCount, 1);
      expect(restoredCount, 0);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.hdrOutputVerified, isTrue);
      expect(mpvWrites, contains('d3d11-output-csp=auto'));
      expect(mpvWrites, contains('target-colorspace-hint=yes'));

      // Same-session switch to SDR stream -> probed SDR restores Windows HDR OFF
      mpvWrites.clear();
      currentGamma = 'bt.1886';
      currentMatrix = 'bt.709';
      final sdrProbe = await ctrl.probeAndEnableForHdrPlayback(
        player: player,
        isActive: () => true,
        gammaHint: () => currentGamma,
        colorMatrixHint: () => currentMatrix,
        updateColorspaceHint: () => true,
        baseSubtitleLuminance: () => 1.0,
        formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
        delays: const [Duration.zero],
      );
      expect(sdrProbe.active, isFalse);
      expect(sdrProbe.changed, isTrue);
      expect(osHdrActive, isFalse);
      expect(ctrl.enabledWindowsHdr, isFalse);
      expect(ctrl.attachment!.hdrDisplayActive, isFalse);
      expect(ctrl.hdrOutputVerified, isFalse);
      expect(
        mpvWrites,
        equals(['target-colorspace-hint=no', 'sub-color=lum:1.00']),
      );

      // Same-session switch back to HDR stream (HLG) -> probed HDR re-enables Windows HDR ON
      mpvWrites.clear();
      currentGamma = 'hlg';
      currentMatrix = 'bt.2020-ncl';
      final hdr2Probe = await ctrl.probeAndEnableForHdrPlayback(
        player: player,
        isActive: () => true,
        gammaHint: () => currentGamma,
        colorMatrixHint: () => currentMatrix,
        updateColorspaceHint: () => true,
        baseSubtitleLuminance: () => 1.0,
        formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
        delays: const [Duration.zero],
      );
      expect(hdr2Probe.active, isTrue);
      expect(hdr2Probe.changed, isTrue);
      expect(osHdrActive, isTrue);
      expect(ctrl.enabledWindowsHdr, isTrue);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.attachment!.sdrWhiteNits, 280.0);
      expect(ctrl.hdrOutputVerified, isTrue);
      expect(
        mpvWrites,
        equals(['d3d11-output-csp=auto', 'target-colorspace-hint=yes']),
      );

      await ctrl.detachFromPlayer(player);
    });

    test('Gap 2/3 hardening: Reinhard hdrEnabled=false blocks swapchain HDR hint and probe SDR restore honors updateColorspaceHint=false', () async {
      var osHdrActive = false;
      final mpvWrites = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'attach':
                return <String, dynamic>{
                  'supported': true,
                  'wid': 3333,
                  'backend': 'd3d11',
                  'renderMode': 'wid',
                  'hdrDisplayActive': osHdrActive,
                  'hdrSupported': true,
                };
              case 'queryHdrCapability':
                return <String, dynamic>{
                  'supported': true,
                  'active': osHdrActive,
                  'sdrWhiteNits': osHdrActive ? 240.0 : 0.0,
                };
              case 'setWindowsHdr':
                osHdrActive = true;
                return <String, dynamic>{
                  'ok': true,
                  'active': true,
                  'changed': true,
                  'strategy': 'set_hdr_state_v2',
                  'sdrWhiteNits': 240.0,
                };
              case 'restoreWindowsHdr':
                osHdrActive = false;
                return true;
              case 'detach':
                return true;
              default:
                return null;
            }
          });

      final player = _FakePlayer();
      final ctrl = PcNativeHdrSurfaceController(
        channel: channel,
        isWindowsOverride: true,
        setPropertyOverride: (k, v) async => mpvWrites.add('$k=$v'),
      );

      // Attach with hdrEnabled: false (Reinhard tone-mapping)
      await ctrl.attach(hdrEnabled: false);
      expect(ctrl.hdrOutputVerified, isFalse);

      // Even with updateColorspaceHint: true, Reinhard attach must NOT force target-colorspace-hint=yes
      final res = await ctrl.ensureEnabledForHdrPlayback(
        trigger: 'probed',
        isActive: () => true,
        player: player,
        updateColorspaceHint: true,
      );
      expect(res.active, isTrue);
      expect(ctrl.attachment!.hdrDisplayActive, isTrue);
      expect(ctrl.hdrOutputVerified, isFalse);
      expect(mpvWrites, isEmpty);

      // Probed SDR restore honors updateColorspaceHint: () => false (restores OS HDR + sub-color without redundant colorspace write)
      final sdrRes = await ctrl.probeAndEnableForHdrPlayback(
        player: player,
        isActive: () => true,
        gammaHint: () => 'bt.1886',
        colorMatrixHint: () => 'bt.709',
        updateColorspaceHint: () => false,
        baseSubtitleLuminance: () => 0.85,
        formatMpvSubColor: (lum) => 'lum:${lum.toStringAsFixed(2)}',
        delays: const [Duration.zero],
      );
      expect(sdrRes.active, isFalse);
      expect(sdrRes.changed, isTrue);
      expect(osHdrActive, isFalse);
      expect(ctrl.attachment!.hdrDisplayActive, isFalse);
      expect(mpvWrites, equals(['sub-color=lum:0.85']));

      await ctrl.detachFromPlayer(player);
    });

    test('Gap 1: Windows auto routes HDR10/HLG/DV via desktopHdrChannel and keeps SDR on libmpvTexture', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'queryHdrCapability') {
              return <String, dynamic>{
                'supported': true,
                'active': false,
                'backend': 'd3d11',
                'renderMode': 'wid',
              };
            }
            return null;
          });

      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Blade.Runner.2160p.HDR10.mkv',
          uri: 'C:/movies/br2049.mkv',
          autoWindowsHdr: true,
          desktopHdrChannel: channel,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Sitcom.1080p.mkv',
          uri: 'C:/movies/sitcom.mkv',
          autoWindowsHdr: true,
          desktopHdrChannel: channel,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: true,
          desktopHdrChannel: channel,
        ),
        isTrue,
      );
    });
  });
}
