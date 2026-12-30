import 'package:fira_player/src/features/player/pc_native_hdr_surface.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
