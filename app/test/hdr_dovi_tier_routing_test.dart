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
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/windows_hdr_chrome_sync.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
    const buildTimeOnlyJson = '''
      {
        "schema": "fira.dovi-capability.v2",
        "verification_scope": "build_time_only",
        "libdovi_version": "3.5.0",
        "libdovi_commit": "c0de503453dc05ad6de34052c227e9dd5d6391a0",
        "build_supports_dovi": true,
        "build_has_libdovi_symbols": true,
        "rpu_parser_available": true,
        "rpu_runtime_parsed": false,
        "rpu_applied": false,
        "reshaping_verified": false,
        "pixel_output_verified": false,
        "hdr_output_verified": false,
        "libplacebo_dovi_enabled": true,
        "libplacebo_libdovi_enabled": true,
        "libdovi_archive_symbols": [
          "dovi_parse_rpu",
          "dovi_parse_unspec62_nalu"
        ],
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
        "rpu_runtime_verified": false
      }
      ''';

    test('parses granular Manifest v2 JSON and separates build-time vs runtime/pixel verification', () {
      final cap = MpvDoviBuildCapability.tryParse(buildTimeOnlyJson)!;
      expect(cap.schema, 'fira.dovi-capability.v2');
      expect(cap.verificationScope, 'build_time_only');
      expect(cap.manifestPresent, isTrue);
      expect(cap.buildSupportsDovi, isTrue);
      expect(cap.buildHasLibdoviSymbols, isTrue);
      expect(cap.rpuParserAvailable, isTrue);
      expect(cap.hasLibplaceboDovi, isTrue);
      expect(cap.hasAllRequiredRpuSymbols, isTrue);
      expect(cap.hasAllRequiredArchiveSymbols, isTrue);
      expect(cap.hasBuildTimeLibdoviPath, isTrue);

      // Runtime/pixel/HDR flags are all false at build time -> NEVER claim verified!
      expect(cap.rpuRuntimeParsed, isFalse);
      expect(cap.rpuApplied, isFalse);
      expect(cap.reshapingVerified, isFalse);
      expect(cap.pixelOutputVerified, isFalse);
      expect(cap.hdrOutputVerified, isFalse);
      expect(cap.rpuRuntimeVerified, isFalse);
      expect(cap.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(cap.hasVerifiedDoviP5Output, isFalse);
      expect(cap.hasVerifiedLibdoviRpu, isFalse);
      expect(cap.verificationLevel, MpvDoviVerificationLevel.buildTimeLibdoviAvailable);
      expect(cap.libdoviVersion, '3.5.0');
      expect(cap.statusSummary, contains('libdovi 3.5.0'));
      expect(cap.statusSummary, contains('unverified'));

      // Partial runtime verification (only parsed, not applied/reshaped) stays unverified
      final partialRuntime = cap.copyWith(rpuRuntimeParsed: true);
      expect(partialRuntime.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(partialRuntime.hasVerifiedDoviP5Output, isFalse);
      expect(
        partialRuntime.verificationLevel,
        MpvDoviVerificationLevel.buildTimeLibdoviAvailable,
      );

      // Full runtime RPU verification without pixel/HDR verification
      final runtimeVerified = cap.copyWith(
        rpuRuntimeParsed: true,
        rpuApplied: true,
        reshapingVerified: true,
      );
      expect(runtimeVerified.hasRuntimeVerifiedDoviRpu, isTrue);
      expect(runtimeVerified.hasVerifiedLibdoviRpu, isTrue);
      expect(runtimeVerified.hasVerifiedDoviP5Output, isFalse);
      expect(
        runtimeVerified.verificationLevel,
        MpvDoviVerificationLevel.runtimeRpuVerified,
      );
      expect(runtimeVerified.statusSummary, contains('HDR pixel output unverified'));

      // Pixel verified without HDR output verified still does NOT claim verified P5 HDR output
      final pixelOnly = runtimeVerified.copyWith(pixelOutputVerified: true);
      expect(pixelOnly.hasVerifiedDoviP5Output, isFalse);

      // End-to-end verified ONLY when runtime + pixel + HDR are ALL true
      final fullVerified = pixelOnly.copyWith(hdrOutputVerified: true);
      expect(fullVerified.hasVerifiedDoviP5Output, isTrue);
      expect(
        fullVerified.verificationLevel,
        MpvDoviVerificationLevel.verifiedDoviP5Output,
      );
      expect(fullVerified.statusSummary, contains('verified DoVi P5 HDR output'));

      // toJson -> fromJson round-trip preserves every granular tier flag
      final roundTrip = MpvDoviBuildCapability.fromJson(fullVerified.toJson());
      expect(roundTrip.hasBuildTimeLibdoviPath, isTrue);
      expect(roundTrip.hasRuntimeVerifiedDoviRpu, isTrue);
      expect(roundTrip.hasVerifiedDoviP5Output, isTrue);
    });

    test('parses legacy v2 JSON cleanly without new granular keys and enforces symbol checks', () {
      const legacyJson = '''
      {
        "schema": "fira.dovi-capability.v2",
        "libdovi_version": "3.5.0",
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
      final cap = MpvDoviBuildCapability.tryParse(legacyJson)!;
      expect(cap.buildSupportsDovi, isTrue);
      expect(cap.buildHasLibdoviSymbols, isTrue);
      expect(cap.rpuParserAvailable, isTrue);
      expect(cap.hasBuildTimeLibdoviPath, isTrue);
      expect(cap.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(cap.hasVerifiedDoviP5Output, isFalse);
      expect(cap.hasVerifiedLibdoviRpu, isFalse);

      // Missing required symbol table fails buildHasLibdoviSymbols even when legacy flag is true
      const missingSymsJson = '''
      {
        "schema": "fira.dovi-capability.v2",
        "libplacebo_dovi_enabled": true,
        "libplacebo_libdovi_enabled": true
      }
      ''';
      final missingSyms = MpvDoviBuildCapability.tryParse(missingSymsJson)!;
      expect(missingSyms.buildSupportsDovi, isTrue);
      expect(missingSyms.buildHasLibdoviSymbols, isFalse);
      expect(missingSyms.hasBuildTimeLibdoviPath, isFalse);

      // Contradictory build_has_libdovi_symbols=true with incomplete symbol list still fails
      const contradictoryJson = '''
      {
        "schema": "fira.dovi-capability.v2",
        "build_supports_dovi": true,
        "build_has_libdovi_symbols": true,
        "rpu_parser_available": true,
        "libdovi_rpu_symbols": ["dovi_parse_unspec62_nalu"]
      }
      ''';
      final contradictory = MpvDoviBuildCapability.tryParse(contradictoryJson)!;
      expect(contradictory.buildHasLibdoviSymbols, isFalse);
      expect(contradictory.hasBuildTimeLibdoviPath, isFalse);
    });

    test('distinguishes PL_HAVE_DOVI-only build from build-time libdovi and verified RPU', () {
      const json = '''
      {
        "schema": "fira.dovi-capability.v2",
        "build_supports_dovi": true,
        "build_has_libdovi_symbols": false,
        "rpu_parser_available": false,
        "libplacebo_dovi_enabled": true,
        "libplacebo_libdovi_enabled": false,
        "libdovi_rpu_symbols": {"dovi_parse_unspec62_nalu": false}
      }
      ''';
      final cap = MpvDoviBuildCapability.tryParse(json)!;
      expect(cap.hasLibplaceboDovi, isTrue);
      expect(cap.buildSupportsDovi, isTrue);
      expect(cap.buildHasLibdoviSymbols, isFalse);
      expect(cap.rpuParserAvailable, isFalse);
      expect(cap.hasBuildTimeLibdoviPath, isFalse);
      expect(cap.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(cap.hasVerifiedDoviP5Output, isFalse);
      expect(cap.hasVerifiedLibdoviRpu, isFalse);
      expect(cap.hasAllRequiredRpuSymbols, isFalse);
      expect(cap.verificationLevel, MpvDoviVerificationLevel.doviBuildOnly);
      expect(cap.statusSummary, contains('absent/unverified'));
    });

    test('parses legacy v1 .txt manifest fallback (with and without granular keys)', () {
      const txtWithGranular = '''
      # generated manifest
      schema=fira.dovi-capability.v1
      verification_scope=build_time_only
      build_supports_dovi=true
      build_has_libdovi_symbols=true
      rpu_parser_available=true
      rpu_runtime_parsed=false
      rpu_applied=false
      reshaping_verified=false
      pixel_output_verified=false
      hdr_output_verified=false
      libplacebo_dovi_enabled=true
      libplacebo_libdovi_enabled=true
      libdovi_version=3.5.0
      ''';
      final capGranular = MpvDoviBuildCapability.tryParse(txtWithGranular)!;
      expect(capGranular.schema, 'fira.dovi-capability.v1');
      expect(capGranular.hasBuildTimeLibdoviPath, isTrue);
      expect(capGranular.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(capGranular.hasVerifiedDoviP5Output, isFalse);
      expect(capGranular.libdoviVersion, '3.5.0');

      const txtPartial = '''
      schema=fira.dovi-capability.v1
      libplacebo_dovi_enabled=true
      libplacebo_libdovi_enabled=true
      libdovi_version=3.4.0
      libdovi_rpu_symbols=dovi_parse_unspec62_nalu:true,dovi_rpu_get_header:true
      ''';
      final capPartial = MpvDoviBuildCapability.tryParse(txtPartial)!;
      expect(capPartial.hasLibplaceboDovi, isTrue);
      expect(capPartial.libdoviRpuSymbols['dovi_parse_unspec62_nalu'], isTrue);
      expect(capPartial.hasAllRequiredRpuSymbols, isFalse);
      expect(capPartial.hasBuildTimeLibdoviPath, isFalse);
      expect(capPartial.hasVerifiedLibdoviRpu, isFalse);
    });

    test('queries getMpvDoviCapabilityManifest over MethodChannel and caches', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(
        MpvDoviCapabilityProbe.displayCapabilitiesChannel,
        (call) async {
          if (call.method == 'getMpvDoviCapabilityManifest') {
            calls++;
            return buildTimeOnlyJson;
          }
          return null;
        },
      );
      final first = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      final second = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      expect(calls, 1);
      expect(first.hasBuildTimeLibdoviPath, isTrue);
      expect(first.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(first.hasVerifiedDoviP5Output, isFalse);
      expect(second.libdoviVersion, '3.5.0');

      final overrideCap = await MpvDoviCapabilityProbe.query(
        isAndroidOverride: true,
        manifestOverride: () async =>
            '{"schema":"fira.dovi-capability.v2","build_supports_dovi":true,"build_has_libdovi_symbols":false,"rpu_parser_available":false}',
      );
      expect(overrideCap.hasBuildTimeLibdoviPath, isFalse);
      expect(calls, 1);

      // Transient MissingPluginException / custom channel must NOT pollute static cache
      MpvDoviCapabilityProbe.resetCacheForTest();
      const customChannel = MethodChannel('dev.fira.player/custom_dovi_test');
      messenger.setMockMethodCallHandler(customChannel, (_) async {
        return buildTimeOnlyJson;
      });
      final fromCustom = await MpvDoviCapabilityProbe.query(
        channel: customChannel,
        isAndroidOverride: true,
      );
      expect(fromCustom.hasBuildTimeLibdoviPath, isTrue);
      expect(MpvDoviCapabilityProbe.cached, isNull);
      messenger.setMockMethodCallHandler(customChannel, null);

      var attempt = 0;
      messenger.setMockMethodCallHandler(
        MpvDoviCapabilityProbe.displayCapabilitiesChannel,
        (call) async {
          attempt++;
          if (attempt == 1) throw MissingPluginException('transient');
          return buildTimeOnlyJson;
        },
      );
      final firstErr = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      expect(firstErr.manifestPresent, isFalse);
      expect(MpvDoviCapabilityProbe.cached, isNull);
      final retryOk = await MpvDoviCapabilityProbe.query(isAndroidOverride: true);
      expect(retryOk.hasBuildTimeLibdoviPath, isTrue);
      expect(MpvDoviCapabilityProbe.cached?.hasBuildTimeLibdoviPath, isTrue);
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
    const buildTimeLibdoviCap = MpvDoviBuildCapability(
      schema: 'fira.dovi-capability.v2',
      verificationScope: 'build_time_only',
      manifestPresent: true,
      libplaceboDoviEnabled: true,
      libplaceboLibdoviEnabled: true,
      libdoviVersion: '3.5.0',
      buildSupportsDovi: true,
      buildHasLibdoviSymbols: true,
      rpuParserAvailable: true,
    );
    const doviOnlyCap = MpvDoviBuildCapability(
      schema: 'fira.dovi-capability.v2',
      manifestPresent: true,
      libplaceboDoviEnabled: true,
      libplaceboLibdoviEnabled: false,
      buildSupportsDovi: true,
      buildHasLibdoviSymbols: false,
      rpuParserAvailable: false,
    );
    const fullVerifiedCap = MpvDoviBuildCapability(
      schema: 'fira.dovi-capability.v2',
      manifestPresent: true,
      libplaceboDoviEnabled: true,
      libplaceboLibdoviEnabled: true,
      libdoviVersion: '3.5.0',
      buildSupportsDovi: true,
      buildHasLibdoviSymbols: true,
      rpuParserAvailable: true,
      rpuRuntimeParsed: true,
      rpuApplied: true,
      reshapingVerified: true,
      rpuRuntimeVerified: true,
      pixelOutputVerified: true,
      hdrOutputVerified: true,
    );

    test('Tier 3: Android auto routes DV P5/P8.1/P8.4 to Media3 only when profile verified', () {
      final p5Decision = FiraPlaybackBackendResolver.resolveInitialKernelDecision(
        mode: FiraPlaybackBackendMode.auto,
        isAndroid: true,
        isDesktop: false,
        title: 'Untagged.Movie.mkv',
        uri: '/movie.mkv',
        dolbyVisionProfile: 5,
        dolbyVisionCompatId: 0,
        androidCapabilities: dvP5HwCaps,
      );
      expect(p5Decision.kernel, FiraActivePlaybackKernel.androidMedia3);
      expect(p5Decision.doviP5Confidence, DoviP5OutputConfidence.platformNativeDovi);
      expect(p5Decision.mitigationTier, DoviP5MitigationTier.platformNativeDovi);
      expect(p5Decision.isExperimentalCompatibilityAttempt, isFalse);
      expect(p5Decision.isVerifiedDoviP5Output, isTrue);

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
      // Profile 7 is NOT in hardwareDolbyVisionProfiles {5, 8} -> Tier 2 HDR10 (base layer)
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

    test('Tier 2 gate: Android DoVi P5 -> androidMpvHdr10 requires build-time libdovi capability', () {
      // 1. Without capability manifest -> blocked from androidMpvHdr10, marked experimental
      final missingCapDecision =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isDesktop: false,
            title: 'Untagged.P5.mp4',
            uri: '/p5.mp4',
            dolbyVisionProfile: 5,
            dolbyVisionCompatId: 0,
            androidCapabilities: hdr10NoDvCaps,
          );
      expect(missingCapDecision.kernel, FiraActivePlaybackKernel.libmpvTexture);
      expect(missingCapDecision.isExperimentalCompatibilityAttempt, isTrue);
      expect(missingCapDecision.blockedByMissingLibdoviCapability, isTrue);
      expect(
        missingCapDecision.doviP5Confidence,
        DoviP5OutputConfidence.experimentalCompatibilityAttempt,
      );
      expect(
        missingCapDecision.mitigationTier,
        DoviP5MitigationTier.unmitigatedFallback,
      );
      expect(missingCapDecision.isVerifiedDoviP5Output, isFalse);
      expect(missingCapDecision.reason, contains('experimental compatibility'));

      // 2. PL_HAVE_DOVI-only manifest (missing libdovi symbols/parser) -> blocked
      final doviOnlyDecision =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isDesktop: false,
            title: 'Untagged.P5.mp4',
            uri: '/p5.mp4',
            dolbyVisionProfile: 5,
            dolbyVisionCompatId: 0,
            androidCapabilities: hdr10NoDvCaps,
            doviBuildCapability: doviOnlyCap,
          );
      expect(doviOnlyDecision.kernel, FiraActivePlaybackKernel.libmpvTexture);
      expect(doviOnlyDecision.isExperimentalCompatibilityAttempt, isTrue);
      expect(doviOnlyDecision.blockedByMissingLibdoviCapability, isTrue);

      // 3. Build with libdovi symbols but missing RPU parser -> blocked
      const noParserCap = MpvDoviBuildCapability(
        manifestPresent: true,
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: false,
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Untagged.P5.mp4',
          uri: '/p5.mp4',
          dolbyVisionProfile: 5,
          androidCapabilities: hdr10NoDvCaps,
          doviBuildCapability: noParserCap,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // 4. Valid build-time libdovi manifest -> routes to androidMpvHdr10, honestly marked unverified output
      final buildLibdoviDecision =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isDesktop: false,
            title: 'Untagged.P5.mp4',
            uri: '/p5.mp4',
            dolbyVisionProfile: 5,
            dolbyVisionCompatId: 0,
            androidCapabilities: hdr10NoDvCaps,
            doviBuildCapability: buildTimeLibdoviCap,
          );
      expect(buildLibdoviDecision.kernel, FiraActivePlaybackKernel.androidMpvHdr10);
      expect(buildLibdoviDecision.isExperimentalCompatibilityAttempt, isFalse);
      expect(buildLibdoviDecision.blockedByMissingLibdoviCapability, isFalse);
      expect(
        buildLibdoviDecision.doviP5Confidence,
        DoviP5OutputConfidence.buildTimeLibdoviUnverified,
      );
      expect(
        buildLibdoviDecision.mitigationTier,
        DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );
      expect(buildLibdoviDecision.isVerifiedDoviP5Output, isFalse);

      // 5. Fully verified runtime + pixel + HDR manifest -> verifiedHdrOutput
      final verifiedDecision =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isDesktop: false,
            title: 'Untagged.P5.mp4',
            uri: '/p5.mp4',
            dolbyVisionProfile: 5,
            androidCapabilities: hdr10NoDvCaps,
            doviBuildCapability: fullVerifiedCap,
          );
      expect(verifiedDecision.kernel, FiraActivePlaybackKernel.androidMpvHdr10);
      expect(
        verifiedDecision.doviP5Confidence,
        DoviP5OutputConfidence.verifiedHdrOutput,
      );
      expect(verifiedDecision.isVerifiedDoviP5Output, isTrue);

      // 6. Styled ASS + DV P5 on HDR10 display gets Tier 2 ONLY when build-time libdovi present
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
          doviBuildCapability: buildTimeLibdoviCap,
        ),
        FiraActivePlaybackKernel.androidMpvHdr10,
      );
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
          doviBuildCapability: doviOnlyCap,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // 7. Optical disc + DV P7 (base-layer HDR10) on HDR10 display gets Tier 2 libmpv HDR10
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

    test('Windows auto routes DV P5 to pcNativeHdrMpv when HDR display available and marks unverified desktop P5 honestly', () async {
      // Windows libmpvTexture without build manifest must report experimentalCompatibilityAttempt (never buildTimeLibdoviUnverified)
      final winTextureNoManifest =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: false,
            isDesktop: true,
            isWindows: true,
            title: 'Show.mkv',
            uri: 'C:/show.mkv',
            dolbyVisionProfile: 5,
          );
      expect(winTextureNoManifest.kernel, FiraActivePlaybackKernel.libmpvTexture);
      expect(
        winTextureNoManifest.doviP5Confidence,
        DoviP5OutputConfidence.experimentalCompatibilityAttempt,
      );
      expect(winTextureNoManifest.isExperimentalCompatibilityAttempt, isTrue);
      expect(
        winTextureNoManifest.mitigationTier,
        DoviP5MitigationTier.unmitigatedFallback,
      );

      // Windows pcNativeHdrMpv without manifest is still experimentalCompatibilityAttempt;
      // with buildTimeLibdoviCap it reports buildTimeLibdoviUnverified.
      final winHdrNoManifest =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: false,
            isDesktop: true,
            isWindows: true,
            title: 'Show.mkv',
            uri: 'C:/show.mkv',
            dolbyVisionProfile: 5,
            windowsNativeHdrAvailable: true,
          );
      expect(winHdrNoManifest.kernel, FiraActivePlaybackKernel.pcNativeHdrMpv);
      expect(
        winHdrNoManifest.doviP5Confidence,
        DoviP5OutputConfidence.experimentalCompatibilityAttempt,
      );
      expect(winHdrNoManifest.isExperimentalCompatibilityAttempt, isTrue);

      final winHdrWithBuildCap =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: false,
            isDesktop: true,
            isWindows: true,
            title: 'Show.mkv',
            uri: 'C:/show.mkv',
            dolbyVisionProfile: 5,
            windowsNativeHdrAvailable: true,
            doviBuildCapability: buildTimeLibdoviCap,
          );
      expect(winHdrWithBuildCap.kernel, FiraActivePlaybackKernel.pcNativeHdrMpv);
      expect(
        winHdrWithBuildCap.doviP5Confidence,
        DoviP5OutputConfidence.buildTimeLibdoviUnverified,
      );
      expect(winHdrWithBuildCap.isExperimentalCompatibilityAttempt, isFalse);
      expect(
        winHdrWithBuildCap.mitigationTier,
        DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );

      // macOS / Linux desktop branches follow the same honesty contract
      final macTextureNoManifest =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: false,
            isDesktop: true,
            isWindows: false,
            title: 'Show.mkv',
            uri: '/show.mkv',
            dolbyVisionProfile: 5,
            desktopCapabilities: const DesktopHdrCapability(
              supported: false,
              active: false,
            ),
          );
      expect(macTextureNoManifest.kernel, FiraActivePlaybackKernel.libmpvTexture);
      expect(
        macTextureNoManifest.doviP5Confidence,
        DoviP5OutputConfidence.experimentalCompatibilityAttempt,
      );
      expect(macTextureNoManifest.isExperimentalCompatibilityAttempt, isTrue);

      final macHdrNoManifest =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: false,
            isDesktop: true,
            isWindows: false,
            title: 'Show.mkv',
            uri: '/show.mkv',
            dolbyVisionProfile: 5,
            desktopCapabilities: const DesktopHdrCapability(
              supported: true,
              active: true,
            ),
          );
      expect(macHdrNoManifest.kernel, FiraActivePlaybackKernel.pcNativeHdrMpv);
      expect(
        macHdrNoManifest.doviP5Confidence,
        DoviP5OutputConfidence.experimentalCompatibilityAttempt,
      );
      expect(macHdrNoManifest.isExperimentalCompatibilityAttempt, isTrue);

      final macHdrWithBuildCap =
          FiraPlaybackBackendResolver.resolveInitialKernelDecision(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: false,
            isDesktop: true,
            isWindows: false,
            title: 'Show.mkv',
            uri: '/show.mkv',
            dolbyVisionProfile: 5,
            desktopCapabilities: const DesktopHdrCapability(
              supported: true,
              active: true,
            ),
            doviBuildCapability: buildTimeLibdoviCap,
          );
      expect(macHdrWithBuildCap.kernel, FiraActivePlaybackKernel.pcNativeHdrMpv);
      expect(
        macHdrWithBuildCap.doviP5Confidence,
        DoviP5OutputConfidence.buildTimeLibdoviUnverified,
      );
      expect(macHdrWithBuildCap.isExperimentalCompatibilityAttempt, isFalse);
      expect(
        macHdrWithBuildCap.mitigationTier,
        DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );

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
      // Windows auto routes DV P8 (and all DV profiles) to pcNativeHdrMpv when HDR available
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
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      // Windows auto routes HDR10 / HLG / DV hints to pcNativeHdrMpv when HDR available,
      // while keeping plain SDR content on libmpvTexture.
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Dune.2160p.HDR10.mkv',
          uri: 'C:/dune.mkv',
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
          title: 'Planet.Earth.HLG.mkv',
          uri: 'C:/planet.mkv',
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
          title: 'Comedy.1080p.mkv',
          uri: 'C:/comedy.mkv',
          windowsNativeHdrProbe: () async => true,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // cap.supported=true with cap.active=false must NOT activate pcNativeHdrMpv
      // unless autoWindowsHdr is enabled (for DV P5, DV P8, HDR10, and HLG).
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
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Dune.2160p.HDR10.mkv',
          uri: 'C:/dune.mkv',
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
          title: 'Dune.2160p.HDR10.mkv',
          uri: 'C:/dune.mkv',
          autoWindowsHdr: true,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      expect(
        await FiraPlaybackBackendResolver.resolveInitialKernelAsync(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Comedy.1080p.mkv',
          uri: 'C:/comedy.mkv',
          autoWindowsHdr: true,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );

      // Sync resolveInitialKernelDecision honors desktopCapabilities + autoWindowsHdr on Windows
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Nature.4K.HLG.mkv',
          uri: 'C:/nature.mkv',
          desktopCapabilities: const DesktopHdrCapability(
            supported: true,
            active: false,
            backend: 'd3d11',
            renderMode: 'wid',
          ),
          autoWindowsHdr: true,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: false,
          isDesktop: true,
          isWindows: true,
          title: 'Nature.4K.HLG.mkv',
          uri: 'C:/nature.mkv',
          desktopCapabilities: const DesktopHdrCapability(
            supported: true,
            active: true,
            backend: 'd3d11',
            renderMode: 'wid',
          ),
          autoWindowsHdr: false,
        ),
        FiraActivePlaybackKernel.pcNativeHdrMpv,
      );
    });

    test('Windows post-open desktop auto-escalation supports HDR10/HLG/all DV profiles and rejects SDR/inactive-without-auto', () async {
      const winActiveCap = DesktopHdrCapability(
        supported: true,
        active: true,
        backend: 'd3d11',
        renderMode: 'wid',
      );
      const winSupportedOffCap = DesktopHdrCapability(
        supported: true,
        active: false,
        backend: 'd3d11',
        renderMode: 'wid',
      );
      const winUnsupportedCap = DesktopHdrCapability(
        supported: false,
        active: false,
        backend: 'd3d11',
        renderMode: 'wid',
      );

      // Active Windows HDR escalates untagged HDR10 (pq), HLG, and DV (P5/P8) even with autoWindowsHdr=false
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: false,
          desktopHdrProbe: () async => winActiveCap,
        ),
        isTrue,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'hlg',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: false,
          desktopHdrProbe: () async => winActiveCap,
        ),
        isTrue,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 8,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          autoWindowsHdr: false,
          desktopHdrProbe: () async => winActiveCap,
        ),
        isTrue,
      );

      // HDR supported but currently OFF -> escalates ONLY when autoWindowsHdr=true
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'smpte2084',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: false,
          desktopHdrProbe: () async => winSupportedOffCap,
        ),
        isFalse,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'smpte2084',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: true,
          desktopHdrProbe: () async => winSupportedOffCap,
        ),
        isTrue,
      );

      // Unsupported monitor, SDR stream, alreadyHandedOff, or non-auto mode -> NEVER escalate
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          autoWindowsHdr: true,
          desktopHdrProbe: () async => winUnsupportedCap,
        ),
        isFalse,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'bt.1886',
          colorMatrix: 'bt.709',
          autoWindowsHdr: true,
          desktopHdrProbe: () async => winActiveCap,
        ),
        isFalse,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.auto,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: true,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: true,
          desktopHdrProbe: () async => winActiveCap,
        ),
        isFalse,
      );
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateDesktopToNativeHdrAsync(
          mode: FiraPlaybackBackendMode.libmpv,
          isDesktop: true,
          isWindows: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020-ncl',
          autoWindowsHdr: true,
          desktopHdrProbe: () async => winActiveCap,
        ),
        isFalse,
      );
    });

    test('shouldAutoEscalateAndroidToMpvHdr10Async gates P5 on probed libdovi capability', () async {
      FiraPlaybackBackendResolver.resetCachedAndroidCapabilitiesForTest();
      MpvDoviCapabilityProbe.resetCacheForTest();
      String? manifestResponse;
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
          if (call.method == 'getMpvDoviCapabilityManifest') {
            return manifestResponse;
          }
          return null;
        },
      );

      // Without capability manifest -> DoVi P5 escalation MUST be blocked & marked experimental
      final blockedDecision =
          await FiraPlaybackBackendResolver.evaluateAndroidMpvHdr10EscalationAsync(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            alreadyHandedOff: false,
            dolbyVisionProfile: 5,
          );
      expect(blockedDecision.shouldEscalateToMpvHdr10, isFalse);
      expect(blockedDecision.isExperimentalCompatibilityAttempt, isTrue);
      expect(blockedDecision.blockedByMissingLibdoviCapability, isTrue);
      expect(
        await FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMpvHdr10Async(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
        ),
        isFalse,
      );

      // Once manifest reports build-time libdovi capability -> DoVi P5 escalation allowed
      manifestResponse = '''
      {
        "schema": "fira.dovi-capability.v2",
        "verification_scope": "build_time_only",
        "build_supports_dovi": true,
        "build_has_libdovi_symbols": true,
        "rpu_parser_available": true,
        "rpu_runtime_parsed": false,
        "rpu_applied": false,
        "reshaping_verified": false,
        "pixel_output_verified": false,
        "hdr_output_verified": false
      }
      ''';
      final allowedDecision =
          await FiraPlaybackBackendResolver.evaluateAndroidMpvHdr10EscalationAsync(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            alreadyHandedOff: false,
            dolbyVisionProfile: 5,
          );
      expect(allowedDecision.shouldEscalateToMpvHdr10, isTrue);
      expect(allowedDecision.isExperimentalCompatibilityAttempt, isFalse);
      expect(
        allowedDecision.doviP5Confidence,
        DoviP5OutputConfidence.buildTimeLibdoviUnverified,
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

      // DV P8 + ASS/optical on DV-capable HDR10 device escalates to Tier 2 when Media3 is blocked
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
    test('surfaces granular libdovi capability and excludes P7/P8 from P5 static shader', () async {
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
      const buildOnlyCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        verificationScope: 'build_time_only',
        manifestPresent: true,
        libplaceboDoviEnabled: true,
        libplaceboLibdoviEnabled: true,
        libdoviVersion: '3.5.0',
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: true,
      );

      // Profile 8 pre-open with null live profile must NOT attach P5 shader
      final p8Outcome = await DoviP5MpvApplier.applyFixDetailed(
        player,
        settings: const PlayerEngineSettings(enableDoviP5ShaderFallback: true),
        isAndroidOverride: false,
        preOpenDolbyVisionProfile: 8,
        buildCapabilityOverride: buildOnlyCap,
        getPropertyOverride: (k) async => props[k],
        setPropertyOverride: (k, v) async => writes.add('$k=$v'),
      );
      expect(p8Outcome.result, DoviP5FixResult.none);
      expect(p8Outcome.hasBuildTimeLibdoviPath, isTrue);
      expect(p8Outcome.hasRuntimeVerifiedDoviRpu, isFalse);
      expect(p8Outcome.hasVerifiedDoviP5Output, isFalse);
      expect(p8Outcome.hasVerifiedLibdoviRpu, isFalse);
      expect(writes, isEmpty);

      // Profile 7 pre-open must NOT attach P5 shader
      final p7Outcome = await DoviP5MpvApplier.applyFixDetailed(
        player,
        settings: const PlayerEngineSettings(enableDoviP5ShaderFallback: true),
        isAndroidOverride: false,
        preOpenDolbyVisionProfile: 7,
        buildCapabilityOverride: buildOnlyCap,
        getPropertyOverride: (k) async => props[k],
        setPropertyOverride: (k, v) async => writes.add('$k=$v'),
      );
      expect(p7Outcome.result, DoviP5FixResult.none);
      expect(writes, isEmpty);
    });

    test('resolveDolbyVisionBadgeInfo & resolveVideoOutputPathBadge honestly distinguish all DoVi P5 tiers', () {
      const buildTimeCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        manifestPresent: true,
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: true,
      );
      const runtimeOnlyCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        manifestPresent: true,
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: true,
        rpuRuntimeParsed: true,
        rpuApplied: true,
        reshapingVerified: true,
        pixelOutputVerified: true,
        hdrOutputVerified: false,
      );
      const fullyVerifiedCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        manifestPresent: true,
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: true,
        rpuRuntimeParsed: true,
        rpuApplied: true,
        reshapingVerified: true,
        pixelOutputVerified: true,
        hdrOutputVerified: true,
      );

      // 1. Platform native Dolby Vision (Media3 HW DV)
      final nativeBadge = resolveDolbyVisionBadgeInfo(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          playbackKernel: 'Media3',
          isNativeHdrOutput: true,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
      );
      expect(nativeBadge.detailedStatusLabel, 'Platform native Dolby Vision');
      expect(nativeBadge.mitigationTier, DoviP5MitigationTier.platformNativeDovi);
      expect(nativeBadge.isVerifiedOutput, isTrue);
      expect(nativeBadge.isExperimental, isFalse);

      // 2. Build includes libdovi / gpu-next active (unverified output)
      final buildLibdoviBadge = resolveDolbyVisionBadgeInfo(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu-next',
          playbackKernel: 'libmpv HDR10',
          isNativeHdrOutput: true,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviBuildCapability: buildTimeCap,
      );
      expect(
        buildLibdoviBadge.detailedStatusLabel,
        'Build includes libdovi / gpu-next active (unverified output)',
      );
      expect(
        buildLibdoviBadge.mitigationTier,
        DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );
      expect(
        buildLibdoviBadge.verificationLevel,
        MpvDoviVerificationLevel.buildTimeLibdoviAvailable,
      );
      expect(buildLibdoviBadge.isVerifiedOutput, isFalse);
      expect(buildLibdoviBadge.isExperimental, isFalse);

      // 3. Runtime RPU verified but HDR output still false -> must NOT report verified HDR output
      final runtimeBadge = resolveDolbyVisionBadgeInfo(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu-next',
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviBuildCapability: runtimeOnlyCap,
      );
      expect(runtimeBadge.isVerifiedOutput, isFalse);
      expect(
        runtimeBadge.verificationLevel,
        MpvDoviVerificationLevel.runtimeRpuVerified,
      );
      expect(
        runtimeBadge.detailedStatusLabel,
        isNot('Verified DoVi P5 HDR output'),
      );

      // 4. Verified DoVi P5 HDR output ONLY when runtime + pixel + HDR are ALL true
      final verifiedBadge = resolveDolbyVisionBadgeInfo(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu-next',
          isNativeHdrOutput: true,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviBuildCapability: fullyVerifiedCap,
      );
      expect(verifiedBadge.detailedStatusLabel, 'Verified DoVi P5 HDR output');
      expect(verifiedBadge.isVerifiedOutput, isTrue);
      expect(verifiedBadge.isExperimental, isFalse);

      // 5. Experimental static IPT-PQ-C2 shader (no dynamic RPU)
      final shaderBadge = resolveDolbyVisionBadgeInfo(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu',
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviP5FixOutcome: const DoviP5FixOutcome(
          result: DoviP5FixResult.portableGlslShader,
          resolvedProfile: 5,
          mitigationTier: DoviP5MitigationTier.experimentalStaticIptPqShader,
        ),
      );
      expect(
        shaderBadge.detailedStatusLabel,
        'Experimental static IPT-PQ-C2 shader (no dynamic RPU)',
      );
      expect(
        shaderBadge.mitigationTier,
        DoviP5MitigationTier.experimentalStaticIptPqShader,
      );
      expect(shaderBadge.isExperimental, isTrue);
      expect(shaderBadge.isVerifiedOutput, isFalse);
      expect(
        resolveVideoOutputPathBadge(
          telemetry: const FiraLivePlaybackTelemetry(
            dolbyVisionProfile: 5,
            voCurrent: 'gpu',
          ),
          videoParams: const VideoParams(),
          activeTrack: const Track(),
          doviP5MitigationTier:
              DoviP5MitigationTier.experimentalStaticIptPqShader,
        ),
        'Experimental static IPT-PQ-C2 shader (no dynamic RPU)',
      );

      // 6. Experimental compatibility attempt when libdovi gate blocks androidMpvHdr10
      final gatedBadge = resolveDolbyVisionBadgeInfo(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'libmpv',
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        routingDecision: const FiraPlaybackRoutingDecision(
          kernel: FiraActivePlaybackKernel.libmpvTexture,
          reason: 'blocked',
          doviP5Confidence:
              DoviP5OutputConfidence.experimentalCompatibilityAttempt,
          mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
          isExperimentalCompatibilityAttempt: true,
          blockedByMissingLibdoviCapability: true,
        ),
      );
      expect(gatedBadge.isExperimental, isTrue);
      expect(gatedBadge.isVerifiedOutput, isFalse);
      expect(
        gatedBadge.detailedStatusLabel,
        'Experimental compatibility attempt (unverified DoVi P5)',
      );
    });

    test('detectPlayerMediaFormatBadges surfaces DoVi P5 mitigation tiers and preserves P8.1 badges', () {
      const buildTimeCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        manifestPresent: true,
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: true,
      );
      const fullyVerifiedCap = MpvDoviBuildCapability(
        schema: 'fira.dovi-capability.v2',
        manifestPresent: true,
        buildSupportsDovi: true,
        buildHasLibdoviSymbols: true,
        rpuParserAvailable: true,
        rpuRuntimeParsed: true,
        rpuApplied: true,
        reshapingVerified: true,
        pixelOutputVerified: true,
        hdrOutputVerified: true,
      );

      final buildOnlyBadges = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu-next',
          playbackKernel: 'libmpv HDR10',
          isNativeHdrOutput: true,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviBuildCapability: buildTimeCap,
        doviP5MitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );
      expect(
        buildOnlyBadges.map((b) => b.label),
        contains(kDoviP5BadgeBuildLibdoviUnverified),
      );
      expect(
        buildOnlyBadges
            .firstWhere((b) => b.label == kDoviP5BadgeBuildLibdoviUnverified)
            .tone,
        FiraFormatBadgeTone.neutral,
      );

      final shaderBadges = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu',
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviP5FixOutcome: const DoviP5FixOutcome(
          result: DoviP5FixResult.portableGlslShader,
          resolvedProfile: 5,
          mitigationTier: DoviP5MitigationTier.experimentalStaticIptPqShader,
        ),
      );
      expect(
        shaderBadges.map((b) => b.label),
        contains(kDoviP5BadgeExperimentalStaticShader),
      );
      expect(
        shaderBadges
            .firstWhere((b) => b.label == kDoviP5BadgeExperimentalStaticShader)
            .tone,
        FiraFormatBadgeTone.neutral,
      );

      final verifiedBadges = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu-next',
          isNativeHdrOutput: true,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        doviBuildCapability: fullyVerifiedCap,
        doviP5MitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );
      expect(
        verifiedBadges.map((b) => b.label),
        contains(kDoviP5BadgeVerifiedHdrOutput),
      );
      expect(
        verifiedBadges
            .firstWhere((b) => b.label == kDoviP5BadgeVerifiedHdrOutput)
            .tone,
        FiraFormatBadgeTone.hdr,
      );

      // Non-P5 DV (P8.1) remains standard HDR10 even when DoVi capability is supplied
      final p8Badges = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 8,
          voCurrent: 'gpu-next',
          isNativeHdrOutput: true,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
        dolbyVisionCompatId: 1,
        doviBuildCapability: buildTimeCap,
      );
      expect(p8Badges.map((b) => b.label), containsAll(<String>['P8.1', 'HDR10']));
    });

    testWidgets('PlayerLiveSpecStrip & VideoPlayerStatsHud surface honest DoVi P5 mitigation badges', (
      tester,
    ) async {
      final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(
          dolbyVisionProfile: 5,
          voCurrent: 'gpu',
          videoCodec: 'hevc',
          videoWidth: 3840,
          videoHeight: 2160,
        ),
      );
      addTearDown(telemetryVN.dispose);
      const shaderOutcome = DoviP5FixOutcome(
        result: DoviP5FixResult.portableGlslShader,
        resolvedProfile: 5,
        mitigationTier: DoviP5MitigationTier.experimentalStaticIptPqShader,
        voCurrent: 'gpu',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PlayerLiveSpecStrip(
                  telemetryListenable: telemetryVN,
                  videoWidth: 3840,
                  videoHeight: 2160,
                  videoParams: const VideoParams(),
                  activeTrack: const Track(),
                  doviP5FixOutcome: shaderOutcome,
                  doviP5MitigationTier: shaderOutcome.mitigationTier,
                ),
                VideoPlayerStatsHud(
                  viaProxy: false,
                  container: 'mkv',
                  fileSizeBytes: 1024,
                  telemetry: telemetryVN.value,
                  doviP5FixOutcome: shaderOutcome,
                  doviP5MitigationTier: shaderOutcome.mitigationTier,
                  speed: 1.0,
                  volume: 100.0,
                  position: Duration.zero,
                  duration: const Duration(minutes: 10),
                  buffer: Duration.zero,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(kDoviP5BadgeExperimentalStaticShader),
        findsNWidgets(2),
      );
      expect(find.text(kDoviP5BadgeVerifiedHdrOutput), findsNothing);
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
