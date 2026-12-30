import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_video_dsp.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _FakeSettingsCore extends FiraCoreService {
  final Map<String, String> store = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => store[key];

  @override
  Future<void> setSetting(String key, String value) async {
    store[key] = value;
  }
}

class _DummyPlayer extends Fake implements Player {
  _DummyPlayer();

  @override
  PlayerState get state => const PlayerState();

  @override
  PlatformPlayer? get platform => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WS-1: Native libmpv Transform, Pan, Crop, Sharpen & Deinterlace', () {
    test('buildMpvTransformProperties emits native video-rotate and LGPL hflip/vflip', () {
      const base = PlayerVideoTransform();
      expect(buildMpvTransformProperties(base), {'video-rotate': '0', 'vf': ''});

      final rot90H = base.rotateNext().toggleMirrorHorizontal();
      expect(buildMpvTransformProperties(rot90H), {
        'video-rotate': '90',
        'vf': 'hflip',
      });

      final rot180V = base.rotateNext().rotateNext().toggleMirrorVertical();
      expect(buildMpvTransformProperties(rot180V), {
        'video-rotate': '180',
        'vf': 'vflip',
      });

      final rot270Both = rot180V.rotateNext().toggleMirrorHorizontal();
      expect(buildMpvTransformProperties(rot270Both), {
        'video-rotate': '270',
        'vf': 'hflip,vflip',
      });
    });

    test('FiraVideoCropPreset computes centered even-aligned pixel geometry', () {
      expect(
        FiraVideoCropPreset.none.buildMpvVideoCropGeometry(
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '',
      );
      expect(
        FiraVideoCropPreset.ratio16x9.buildMpvVideoCropGeometry(
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '',
      );
      expect(
        FiraVideoCropPreset.ratio235.buildMpvVideoCropGeometry(
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '1920x816+0+132',
      );
      expect(
        FiraVideoCropPreset.ratio239.buildMpvVideoCropGeometry(
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '1920x802+0+139',
      );
      expect(
        FiraVideoCropPreset.ratio21x9.buildMpvVideoCropGeometry(
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '1920x822+0+129',
      );
      expect(
        FiraVideoCropPreset.ratio4x3.buildMpvVideoCropGeometry(
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '1440x1080+240+0',
      );
      expect(
        FiraVideoCropPreset.ratio16x9.buildMpvVideoCropGeometry(
          videoWidth: 1440,
          videoHeight: 1080,
        ),
        '1440x810+0+135',
      );
      expect(
        FiraVideoCropPreset.ratio235.buildMpvVideoCropGeometry(
          videoWidth: null,
          videoHeight: 1080,
        ),
        isNull,
      );
      expect(FiraVideoCropPreset.ratio4x3.next(), FiraVideoCropPreset.none);
    });

    test('FiraVideoPanState clamps, steps (Alt+Arrow/Alt+0), and checks zoom drag threshold', () {
      expect(FiraVideoPanState.canPanAtZoom(1.0), isFalse);
      expect(FiraVideoPanState.canPanAtZoom(1.01), isFalse);
      expect(FiraVideoPanState.canPanAtZoom(1.02), isTrue);
      expect(FiraVideoPanState.canPanAtZoom(double.nan), isFalse);

      const initial = FiraVideoPanState();
      expect(initial.isCentered, isTrue);
      expect(initial.toMpvProperties(), {'video-pan-x': '0', 'video-pan-y': '0'});

      final nudged = initial.panRight().panDown(step: 0.12);
      expect(nudged.panX, closeTo(0.08, 0.0001));
      expect(nudged.panY, closeTo(0.12, 0.0001));
      expect(nudged.panLeft().panUp(step: 0.12).isCentered, isTrue);
      expect(nudged.reset().isCentered, isTrue);

      // Drag is ignored at 1.0x zoom and active + clamped to (zoom - 1)/2 above 1.01x.
      final ignored = initial.applyViewportDrag(
        delta: const Offset(200, 100),
        viewportSize: const Size(1000, 500),
        zoom: 1.0,
      );
      expect(ignored.isCentered, isTrue);

      final panned = initial.applyViewportDrag(
        delta: const Offset(400, -300),
        viewportSize: const Size(1000, 500),
        zoom: 1.5,
      );
      // Max normalized pan at 1.5x is (1.5 - 1.0) / 2 = 0.25.
      expect(panned.panX, closeTo(0.25, 0.0001));
      expect(panned.panY, closeTo(-0.25, 0.0001));

      final media3Frac = const FiraVideoPanState(panX: 0.9, panY: -0.8)
          .toMedia3TranslationFraction(1.8);
      expect(media3Frac.tx, closeTo(0.4, 0.0001));
      expect(media3Frac.ty, closeTo(-0.4, 0.0001));
    });

    test('MpvEngineConfigurator applies transform, pan, crop, sharpen, deinterlace, and snapshot', () async {
      final props = <String, String>{};
      Future<void> mockSet(String k, String v) async => props[k] = v;
      Future<String?> mockGet(String k) async => switch (k) {
        'video-params/w' => '3840',
        'video-params/h' => '2160',
        _ => null,
      };
      final dummyPlayer = _DummyPlayer();

      await MpvEngineConfigurator.applyVideoDspSnapshot(
        dummyPlayer,
        transform: const PlayerVideoTransform(
          rotationQuarterTurns: 1,
          mirrorHorizontal: true,
        ),
        zoom: 1.5,
        pan: const FiraVideoPanState(panX: 0.15, panY: -0.1),
        cropPreset: FiraVideoCropPreset.ratio239,
        videoEq: FiraVideoEqPreset.cinema.eqState,
        sharpen: 0.65,
        deinterlaceMode: FiraDeinterlaceMode.yes,
        setPropertyOverride: mockSet,
        getPropertyOverride: mockGet,
      );

      expect(props['video-rotate'], '90');
      expect(props['vf'], 'hflip');
      expect(props['video-pan-x'], '0.1500');
      expect(props['video-pan-y'], '-0.1000');
      expect(props['video-crop'], '3840x1606+0+277');
      expect(props['brightness'], '-2');
      expect(props['contrast'], '8');
      expect(props['saturation'], '4');
      expect(props['gamma'], '-4');
      expect(props['hue'], '0');
      expect(props['sharpen'], '0.650');
      expect(props['deinterlace'], 'yes');

      // Clearing crop & sharpening resets cleanly without -0.000.
      await MpvEngineConfigurator.setVideoCrop(
        dummyPlayer,
        FiraVideoCropPreset.none,
        setPropertyOverride: mockSet,
      );
      await MpvEngineConfigurator.setVideoSharpen(
        dummyPlayer,
        -0.00001,
        setPropertyOverride: mockSet,
      );
      expect(props['video-crop'], '');
      expect(props['sharpen'], '0');
    });
  });

  group('WS-1: Color EQ Presets & Persistence (player.video_eq)', () {
    test('all 6 presets round-trip and persist via FiraCoreService', () async {
      for (final preset in FiraVideoEqPreset.values) {
        expect(matchVideoEqPreset(preset.eqState), preset);
      }
      expect(
        matchVideoEqPreset(const FiraVideoEqState(brightness: 17)),
        isNull,
      );

      final core = _FakeSettingsCore();
      final saved = FiraPersistedVideoEq(
        eq: FiraVideoEqPreset.vivid.eqState,
        sharpen: 0.75,
      );
      await saved.save(core);
      expect(core.store.containsKey(kPlayerVideoEqSettingKey), isTrue);

      final loaded = await FiraPersistedVideoEq.load(core);
      expect(loaded, saved);
      expect(loaded.matchedPreset, FiraVideoEqPreset.vivid);
      expect(loaded.sharpen, closeTo(0.75, 0.001));

      // Out-of-range sharpen and malformed JSON degrade safely.
      final clamped = FiraPersistedVideoEq.decodeJsonString(
        '{"brightness":250,"sharpen":9.5}',
      );
      expect(clamped.eq.brightness, 100);
      expect(clamped.sharpen, kVideoSharpenMax);
      expect(FiraPersistedVideoEq.decodeJsonString('not-json').isDefault, isTrue);
    });
  });

  group('WS-1: Zero-Reencode Clip Capture (MpvStreamRecorder)', () {
    test('start, duplicate guard, stop, and toggle write libmpv stream-record in FiraClips/', () async {
      final tempDir = await Directory.systemTemp.createTemp('fira_clips_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });

      final recordedProps = <(String, String)>[];
      final recorder = MpvStreamRecorder(
        documentsDirResolver: () async => tempDir,
        setPropertyOverride: (k, v) async => recordedProps.add((k, v)),
      );
      final fixedNow = DateTime(2026, 12, 28, 10, 30, 45);
      final dummyPlayer = _DummyPlayer();

      final startedPath = await recorder.start(
        dummyPlayer,
        title: 'Dune: Part Two <4K>',
        container: 'mp4',
        now: fixedNow,
      );
      expect(startedPath, isNotNull);
      expect(startedPath!, contains('FiraClips'));
      expect(startedPath, endsWith('Dune_ Part Two _4K__2026-12-28T10-30-45.mp4'));
      expect(recorder.isRecording, isTrue);
      expect(recordedProps.single, ('stream-record', startedPath));

      // Duplicate start is a no-op returning the active path.
      final dup = await recorder.start(dummyPlayer, title: 'Other', now: fixedNow);
      expect(dup, startedPath);
      expect(recordedProps.length, 1);

      // Stop clears stream-record property.
      final stoppedPath = await recorder.stop(dummyPlayer);
      expect(stoppedPath, startedPath);
      expect(recorder.isRecording, isFalse);
      expect(recordedProps.last, ('stream-record', ''));

      // Toggle starts then stops cleanly (defaulting unknown container to .mkv).
      final t1 = await recorder.toggle(dummyPlayer, title: '', now: fixedNow);
      expect(t1.started, isTrue);
      expect(t1.path, endsWith('fira_clip_2026-12-28T10-30-45.mkv'));
      final t2 = await recorder.toggle(dummyPlayer, title: '', now: fixedNow);
      expect(t2.started, isFalse);
      expect(t2.path, t1.path);
    });
  });

  group('WS-1: Android Media3 Mirror, Pan, Capabilities & PixelCopy Screenshot', () {
    late MethodChannel methodChannel;
    late EventChannel eventChannel;
    late List<MethodCall> calls;
    Object? screenshotReply;

    setUp(() {
      calls = <MethodCall>[];
      screenshotReply = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
      methodChannel = const MethodChannel('dev.fira.player/media3_dsp_test');
      eventChannel = const EventChannel('dev.fira.player/media3_dsp_test_events');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'initialize':
                return true;
              case 'getCapabilities':
                return <String, bool>{
                  'supportsMirror': true,
                  'supportsPan': true,
                  'supportsZoom': true,
                  'supportsRotate180': true,
                  'supportsRotate90Or270': false,
                  'supportsVideoEq': false,
                  'supportsSharpen': false,
                  'supportsCropPreset': false,
                  'supportsScreenshot': true,
                };
              case 'captureScreenshot':
                if (screenshotReply is PlatformException) {
                  throw screenshotReply as PlatformException;
                }
                return screenshotReply;
              default:
                return null;
            }
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_dsp_test_events'),
            (call) async => null,
          );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_dsp_test_events'),
            null,
          );
    });

    test('setVideoMirror, setVideoPan, queryCapabilities, and captureScreenshot MethodChannel contracts', () async {
      final engine = AndroidMedia3Engine(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
      );

      // Uninitialized screenshot returns clean error without throwing.
      final uninit = await engine.captureScreenshotResult();
      expect(uninit.isSuccess, isFalse);
      expect(uninit.errorCode, 'NOT_INITIALIZED');

      await engine.initialize();

      await engine.setVideoMirror(horizontal: true, vertical: false);
      expect(calls.last.method, 'setVideoMirror');
      expect(calls.last.arguments, {'horizontal': true, 'vertical': false});

      await engine.setVideoPan(panX: 0.42, panY: -2.5);
      expect(calls.last.method, 'setVideoPan');
      expect(calls.last.arguments, {'panX': 0.42, 'panY': -1.0});

      final caps = await engine.queryCapabilities();
      expect(caps.supportsMirror, isTrue);
      expect(caps.supportsPan, isTrue);
      expect(caps.supportsRotate180, isTrue);
      expect(caps.supportsRotate90Or270, isFalse);
      expect(caps.supportsVideoEq, isFalse);
      expect(caps.supportsScreenshot, isTrue);

      // PixelCopy PNG bytes success.
      final png = await engine.captureScreenshot();
      expect(png, isNotNull);
      expect(png!.take(4).toList(), [0x89, 0x50, 0x4E, 0x47]);

      // DRM-protected surface returns structured error cleanly.
      screenshotReply = PlatformException(
        code: 'DRM_PROTECTED',
        message: 'Widevine L1 secure surface',
      );
      final drmRes = await engine.captureScreenshotResult();
      expect(drmRes.isSuccess, isFalse);
      expect(drmRes.isDrmProtected, isTrue);
      expect(await engine.captureScreenshot(), isNull);

      // Surface-not-ready returns structured error cleanly.
      screenshotReply = PlatformException(
        code: 'SURFACE_NOT_READY',
        message: 'No video frame available yet',
      );
      final notReady = await engine.captureScreenshotResult();
      expect(notReady.isSurfaceNotReady, isTrue);

      await engine.dispose();
    });

    test('Media3 DSP capability policy routes auto->fallback and nativeHdr->notice accurately', () {
      // Mirror & 180° rotate work natively on Media3.
      expect(
        resolveMedia3EffectiveMirror(
          const PlayerVideoTransform(rotationQuarterTurns: 2),
        ),
        (horizontal: true, vertical: true),
      );
      expect(
        resolveMedia3EffectiveMirror(
          const PlayerVideoTransform(
            rotationQuarterTurns: 2,
            mirrorHorizontal: true,
          ),
        ),
        (horizontal: false, vertical: true),
      );

      final nativeOk = evaluateMedia3VideoDspPolicy(
        backendMode: FiraPlaybackBackendMode.auto,
        transform: const PlayerVideoTransform(
          rotationQuarterTurns: 2,
          mirrorVertical: true,
        ),
      );
      expect(nativeOk.canApplyNatively, isTrue);

      // 90° rotate falls back to libmpv in auto mode, shows HDR notice in nativeHdr mode.
      final autoRot90 = evaluateMedia3VideoDspPolicy(
        backendMode: FiraPlaybackBackendMode.auto,
        transform: const PlayerVideoTransform(rotationQuarterTurns: 1),
      );
      expect(autoRot90.requiresFallback, isTrue);
      expect(autoRot90.reason, contains('90°/270°'));

      final hdrEq = evaluateMedia3VideoDspPolicy(
        backendMode: FiraPlaybackBackendMode.nativeHdr,
        videoEq: FiraVideoEqPreset.cinema.eqState,
      );
      expect(hdrEq.shouldShowHdrNotice, isTrue);
      expect(hdrEq.localizedNotice(const Locale('en')), contains('Video EQ'));
      expect(hdrEq.localizedNotice(const Locale('zh')), contains('libmpv'));
    });

    test('Kotlin FiraMedia3Controller modules wire PixelCopy, mirror, pan clamping, capabilities, and zero GPL filters', () {
      const base = 'android/app/src/main/kotlin/dev/fira/fira_player';
      final routerKt = File('$base/FiraMedia3MethodRouter.kt').readAsStringSync();
      final videoPresKt = File('$base/FiraMedia3VideoPresentation.kt').readAsStringSync();
      expect(routerKt, contains('"setVideoMirror"'));
      expect(routerKt, contains('"setVideoPan"'));
      expect(routerKt, contains('"getCapabilities"'));
      expect(routerKt, contains('"captureScreenshot"'));
      expect(videoPresKt, contains('PixelCopy.request'));
      expect(videoPresKt, contains('((safeZoom - 1f) / 2f).coerceAtLeast(0f)'));
      expect(videoPresKt, contains('DRM_PROTECTED'));
      expect(videoPresKt, contains('SURFACE_NOT_READY'));

      // LGPL compliance guard across all WS-1 files (zero GPL-only filters).
      for (final path in [
        'lib/src/features/player/player_video_dsp.dart',
        'lib/src/features/player/player_engine_mpv.dart',
        'lib/src/features/player/android_media3_engine.dart',
      ]) {
        final content = File(path).readAsStringSync();
        expect(content, isNot(contains('yadif=')));
        expect(content, isNot(contains('cropdetect=')));
        expect(content, isNot(contains('hqdn3d=')));
      }
    });
  });

  group('WS-1: VideoDspQuickControlsSection Widget', () {
    testWidgets('renders EQ presets, sharpen, crop, rotate/flip, pan reset, deinterlace, and HDR notice', (tester) async {
      FiraVideoEqState eq = const FiraVideoEqState();
      double sharpen = 0.0;
      FiraVideoCropPreset crop = FiraVideoCropPreset.none;
      PlayerVideoTransform transform = const PlayerVideoTransform();
      FiraDeinterlaceMode deinterlace = FiraDeinterlaceMode.auto;
      var panResetCalls = 0;
      var switchLibmpvCalls = 0;

      const hdrNotice = FiraMedia3DspPolicyResult(
        action: FiraMedia3DspAction.showHdrPassthroughNotice,
        reason: 'Video EQ → libmpv',
        unsupportedFeatures: ['Video EQ'],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: VideoDspQuickControlsSection(
                videoEq: eq,
                onVideoEqChanged: (v) => eq = v,
                sharpen: sharpen,
                onSharpenChanged: (v) => sharpen = v,
                cropPreset: crop,
                onCropPresetChanged: (v) => crop = v,
                transform: transform,
                onTransformChanged: (v) => transform = v,
                pan: const FiraVideoPanState(panX: 0.2, panY: -0.1),
                videoZoom: 1.6,
                onResetPan: () => panResetCalls++,
                deinterlaceMode: deinterlace,
                onDeinterlaceModeChanged: (v) => deinterlace = v,
                media3Notice: hdrNotice,
                onSwitchToLibmpv: () => switchLibmpvCalls++,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('dsp_media3_hdr_notice')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dsp_media3_switch_libmpv_btn')));
      expect(switchLibmpvCalls, 1);

      await tester.tap(find.byKey(const Key('dsp_eq_preset_cinema')));
      expect(eq, FiraVideoEqPreset.cinema.eqState);

      await tester.ensureVisible(find.byKey(const Key('dsp_crop_ratio239')));
      await tester.tap(find.byKey(const Key('dsp_crop_ratio239')));
      expect(crop, FiraVideoCropPreset.ratio239);

      await tester.ensureVisible(find.byKey(const Key('dsp_rotate_btn')));
      await tester.tap(find.byKey(const Key('dsp_rotate_btn')));
      expect(transform.rotationDegrees, 90);

      await tester.tap(find.byKey(const Key('dsp_flip_h_btn')));
      expect(transform.mirrorHorizontal, isTrue);

      await tester.tap(find.byKey(const Key('dsp_pan_reset_btn')));
      expect(panResetCalls, 1);

      await tester.ensureVisible(find.byKey(const Key('dsp_deinterlace_yes')));
      await tester.tap(find.byKey(const Key('dsp_deinterlace_yes')));
      expect(deinterlace, FiraDeinterlaceMode.yes);
    });
  });
}
