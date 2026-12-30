import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_engine_types.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    FiraPlaybackBackendResolver.resetCachedAndroidCapabilitiesForTest();
  });

  group('FiraAndroidDisplayCapabilities & Hardware Probing', () {
    test('fromMap parses HDR, MediaCodec 10-bit decoders, and digital audio passthrough', () {
      final caps = FiraAndroidDisplayCapabilities.fromMap({
        'probed': true,
        'sdkInt': 35,
        'displaySupportsDolbyVision': true,
        'displaySupportsHdr10': true,
        'displaySupportsHlg': true,
        'displaySupportsHdr10Plus': true,
        'maxLuminanceNits': 1600.0,
        'hasDolbyVisionDecoder': true,
        'hasHardwareDolbyVisionDecoder': true,
        'hasHevc10BitDecoder': true,
        'hasAv110BitDecoder': true,
        'hasVp910BitDecoder': false,
        'dolbyVisionDecoders': ['c2.qti.dv.decoder'],
        'passthroughEncodings': ['ac3', 'eac3', 'eac3_joc', 'dts', 'dts_hd', 'truehd', 'ac4', 'dts_x'],
        'hasHdmiOrDigitalOutput': true,
        'maxPassthroughChannels': 8,
      });

      expect(caps.probed, isTrue);
      expect(caps.sdkInt, 35);
      expect(caps.displaySupportsHdr, isTrue);
      expect(caps.supportsNativeDolbyVision, isTrue);
      expect(caps.supportsNativeDolbyVisionProfile(5), isFalse);
      expect(caps.supportsNativeHdr10, isTrue);
      expect(caps.supportsNativeHlg, isTrue);
      expect(caps.supportsAnyNativeHdr, isTrue);
      expect(caps.dolbyVisionDecoders, ['c2.qti.dv.decoder']);
      expect(caps.supportsAc3, isTrue);
      expect(caps.supportsEac3, isTrue);
      expect(caps.supportsDts, isTrue);
      expect(caps.supportsDtsHd, isTrue);
      expect(caps.supportsTrueHd, isTrue);
      expect(caps.supportsAc4, isTrue);
      expect(caps.supportsDtsX, isTrue);
      expect(caps.supportsAnyPassthrough, isTrue);
      expect(caps.hasHdmiOrDigitalOutput, isTrue);
      expect(caps.maxPassthroughChannels, 8);
    });

    test('probeAndroidCapabilities returns safe unknown fallback on non-Android and MissingPluginException', () async {
      final nonAndroid = await FiraPlaybackBackendResolver.probeAndroidCapabilities(
        isAndroidOverride: false,
      );
      expect(nonAndroid.probed, isFalse);
      expect(nonAndroid.supportsAnyNativeHdr, isFalse);

      const missingChannel = MethodChannel('dev.fira.player/test_missing_caps');
      final missing = await FiraPlaybackBackendResolver.probeAndroidCapabilities(
        channel: missingChannel,
        forceRefresh: true,
        isAndroidOverride: true,
      );
      expect(missing.probed, isFalse);
      expect(FiraPlaybackBackendResolver.cachedAndroidCapabilities, isNull);
    });

    test('probeAndroidCapabilities queries MethodChannel and caches probed result', () async {
      const testChannel = MethodChannel('dev.fira.player/test_display_caps');
      var callCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
            if (call.method == 'probeCapabilities') {
              callCount++;
              return <String, Object?>{
                'probed': true,
                'sdkInt': 34,
                'displaySupportsDolbyVision': false,
                'displaySupportsHdr10': true,
                'displaySupportsHlg': true,
                'displaySupportsHdr10Plus': false,
                'maxLuminanceNits': 800.0,
                'hasDolbyVisionDecoder': false,
                'hasHardwareDolbyVisionDecoder': false,
                'hasHevc10BitDecoder': true,
                'hasAv110BitDecoder': false,
                'passthroughEncodings': ['ac3', 'eac3', 'truehd'],
                'hasHdmiOrDigitalOutput': true,
                'maxPassthroughChannels': 8,
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final first = await FiraPlaybackBackendResolver.probeAndroidCapabilities(
        channel: testChannel,
        isAndroidOverride: true,
      );
      final second = await FiraPlaybackBackendResolver.probeAndroidCapabilities(
        channel: testChannel,
        isAndroidOverride: true,
      );

      expect(callCount, 1);
      expect(first.probed, isTrue);
      expect(first.supportsNativeDolbyVision, isFalse);
      expect(first.supportsNativeHdr10OrHlg, isTrue);
      expect(second.supportsTrueHd, isTrue);
    });

    test('Android Auto respects real display + codec capabilities and falls back to libmpv on SDR-only devices', () {
      const sdrOnly = FiraAndroidDisplayCapabilities.sdrOnly(
        hasHevc10BitDecoder: true,
      );
      const hdr10Only = FiraAndroidDisplayCapabilities(
        probed: true,
        displaySupportsDolbyVision: false,
        displaySupportsHdr10: true,
        displaySupportsHlg: true,
        hasDolbyVisionDecoder: false,
        hasHevc10BitDecoder: true,
      );
      const hdrDisplayNo10BitCodec = FiraAndroidDisplayCapabilities(
        probed: true,
        displaySupportsDolbyVision: true,
        displaySupportsHdr10: true,
        hasDolbyVisionDecoder: false,
        hasHevc10BitDecoder: false,
        hasAv110BitDecoder: false,
      );
      const fullDvAndHdr = FiraAndroidDisplayCapabilities(
        probed: true,
        displaySupportsDolbyVision: true,
        displaySupportsHdr10: true,
        displaySupportsHlg: true,
        hasDolbyVisionDecoder: true,
        hasHardwareDolbyVisionDecoder: true,
        hardwareDolbyVisionProfiles: <int>{5},
        hasHevc10BitDecoder: true,
      );

      // SDR-only device must NOT force Media3 for DV or HDR10; libmpv tone-maps cleanly.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Dune.Part.Two.2160p.DV.HDR10.mkv',
          uri: 'http://127.0.0.1:9999/1',
          androidCapabilities: sdrOnly,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
          androidCapabilities: sdrOnly,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: null,
          videoGamma: 'pq',
          colorMatrix: 'bt.2020',
          activeSubtitleIsAss: false,
          androidCapabilities: sdrOnly,
        ),
        isFalse,
      );

      // HDR10-only device: unverified Dolby Vision profiles stay on libmpv.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Pachinko.2160p.DV.mp4',
          uri: 'http://127.0.0.1:9999/2',
          androidCapabilities: hdr10Only,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
          androidCapabilities: hdr10Only,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 8,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
          androidCapabilities: hdr10Only,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Planet.Earth.2160p.HDR10.mkv',
          uri: 'http://127.0.0.1:9999/3',
          androidCapabilities: hdr10Only,
        ),
        FiraActivePlaybackKernel.androidMedia3,
      );

      // Unprobed devices must never auto-escalate HDR10/PQ or HLG to Media3.
      for (final unprobed in <FiraAndroidDisplayCapabilities?>[
        null,
        const FiraAndroidDisplayCapabilities.unknown(),
      ]) {
        expect(
          FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isOpticalDisc: false,
            alreadyHandedOff: false,
            dolbyVisionProfile: null,
            videoGamma: 'pq',
            colorMatrix: 'bt.2020',
            activeSubtitleIsAss: false,
            androidCapabilities: unprobed,
          ),
          isFalse,
        );
        expect(
          FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
            mode: FiraPlaybackBackendMode.auto,
            isAndroid: true,
            isOpticalDisc: false,
            alreadyHandedOff: false,
            dolbyVisionProfile: null,
            videoGamma: 'hlg',
            colorMatrix: 'bt.2020',
            activeSubtitleIsAss: false,
            androidCapabilities: unprobed,
          ),
          isFalse,
        );
      }

      // HDR panel without 10-bit/DV decoders must stay on libmpv.
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
          androidCapabilities: hdrDisplayNo10BitCodec,
        ),
        isFalse,
      );

      // Profile 5 routes to Media3 only when the platform probe explicitly
      // reports the exact hardware profile.
      expect(
        FiraPlaybackBackendResolver.resolveInitialKernel(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isDesktop: false,
          title: 'Pachinko.2160p.DV.mp4',
          uri: 'http://127.0.0.1:9999/4',
          androidCapabilities: fullDvAndHdr,
        ),
        FiraActivePlaybackKernel.libmpvTexture,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 5,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
          androidCapabilities: fullDvAndHdr,
        ),
        isTrue,
      );
    });
  });

  group('AndroidMedia3Engine Feature Parity MethodChannel Contracts', () {
    late MethodChannel methodChannel;
    late EventChannel eventChannel;
    late List<MethodCall> recordedCalls;

    setUp(() {
      recordedCalls = <MethodCall>[];
      methodChannel = const MethodChannel('dev.fira.player/media3_test_method');
      eventChannel = const EventChannel('dev.fira.player/media3_test_events');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            recordedCalls.add(call);
            switch (call.method) {
              case 'initialize':
              case 'open':
              case 'setExternalSubtitle':
                return true;
              default:
                return null;
            }
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_test_events'),
            (call) async => null,
          );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_test_events'),
            null,
          );
    });

    test('open() passes explicit disk cache options and falls back to persisted playback.cache_* settings', () async {
      final settingsMap = <String, String?>{
        'playback.cache_enabled': 'true',
        'playback.cache_max_gb': '5',
      };
      final engine = AndroidMedia3Engine(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
        settingReader: (key) async => settingsMap[key],
      );
      expect(await engine.initialize(), isTrue);

      // 1. Persisted settings fallback when cacheEnabled/cacheMaxBytes are omitted.
      expect(
        await engine.open(uri: 'http://127.0.0.1:8080/movie.mkv'),
        isTrue,
      );
      final open1 = recordedCalls.last;
      expect(open1.method, 'open');
      final args1 = open1.arguments as Map;
      expect(args1['cacheEnabled'], isTrue);
      expect(args1['cacheMaxBytes'], 5 * 1024 * 1024 * 1024);

      // 2. Explicit override disables cache even when persisted setting is true.
      expect(
        await engine.open(
          uri: 'http://127.0.0.1:8080/movie.mkv',
          cacheEnabled: false,
        ),
        isTrue,
      );
      final args2 = recordedCalls.last.arguments as Map;
      expect(args2['cacheEnabled'], isFalse);
      expect(args2['cacheMaxBytes'], 0);

      // 3. Explicit custom cacheMaxBytes overrides persisted quota, and externalSubtitles includes format.
      expect(
        await engine.open(
          uri: 'http://127.0.0.1:8080/movie.mkv',
          cacheEnabled: true,
          cacheMaxBytes: 512 * 1024 * 1024,
          externalSubtitles: const [
            FiraExternalSubtitle(
              uri: 'http://127.0.0.1:8080/subtitles/stream_42',
              title: 'Chinese',
              language: 'zh',
              format: 'vtt',
            ),
          ],
        ),
        isTrue,
      );
      final args3 = recordedCalls.last.arguments as Map;
      expect(args3['cacheEnabled'], isTrue);
      expect(args3['cacheMaxBytes'], 512 * 1024 * 1024);
      final subs3 = args3['externalSubtitles'] as List;
      expect(subs3.single['format'], 'vtt');

      // 4. False-like persisted values ('0', 'no', 'off', 'false') all disable disk cache.
      for (final falseVal in const ['false', '0', 'no', 'off', ' OFF ']) {
        settingsMap['playback.cache_enabled'] = falseVal;
        expect(
          await engine.open(uri: 'http://127.0.0.1:8080/movie.mkv'),
          isTrue,
        );
        final args = recordedCalls.last.arguments as Map;
        expect(args['cacheEnabled'], isFalse, reason: 'Failed for "$falseVal"');
        expect(args['cacheMaxBytes'], 0);
      }

      await engine.dispose();
    });

    test('applySubtitleStyle maps full SubtitleStyleConfig + HDR brightness dimming', () async {
      final engine = AndroidMedia3Engine(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
      );
      await engine.initialize();

      const customStyle = SubtitleStyleConfig(
        fontFamily: 'Noto Sans CJK SC',
        fontSize: 44.0,
        subScale: 1.25,
        bold: true,
        colorPreset: SubtitleColorPreset.warmYellow,
        outlineWidth: 0.0,
        shadowOffset: 3.0,
        bgOpacity: 0.5,
        verticalPos: 85,
        assOverride: SubtitleAssOverrideMode.force,
      );

      await engine.applySubtitleStyle(customStyle, hdrBrightness: 0.6);
      final call = recordedCalls.last;
      expect(call.method, 'setSubtitleStyle');
      final args = call.arguments as Map;
      expect(args['bold'], isTrue);
      expect(args['fontFamily'], 'Noto Sans CJK SC');
      expect(args['fontScale'], 1.25);
      expect(args['fontSizeSp'], closeTo(44.0 * 1.25 * 0.55, 0.01));
      expect(args['edgeType'], 'dropShadow');
      expect(args['bottomPaddingFraction'], closeTo(0.15, 0.001));
      expect(args['hdrBrightness'], closeTo(0.6, 0.001));
      expect(args['applyEmbeddedStyles'], isFalse);

      // Background alpha should reflect ~50% black (0x80000000).
      final bg = args['backgroundColor'] as int;
      expect((bg >> 24) & 0xFF, inInclusiveRange(127, 128));
      expect(bg & 0x00FFFFFF, 0);

      // Foreground color should be dimmed relative to undimmed warmYellow.
      final undimmed = AndroidMedia3Engine.buildSubtitleStylePayload(
        customStyle,
        hdrBrightness: 1.0,
      )['foregroundColor'] as int;
      final dimmed = args['foregroundColor'] as int;
      expect((dimmed >> 24) & 0xFF, 0xFF);
      expect((dimmed >> 16) & 0xFF, lessThan((undimmed >> 16) & 0xFF));

      await engine.dispose();
    });

    test('setVolume (>100%), setAspectRatio presets, and runtime external subtitle sideloading', () async {
      final engine = AndroidMedia3Engine(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
      );
      await engine.initialize();

      await engine.setVolume(175.0);
      expect(recordedCalls.last.method, 'setVolume');
      expect((recordedCalls.last.arguments as Map)['volume'], closeTo(1.75, 0.001));

      await engine.setAspectRatio(FiraAspectRatioPreset.r235x1);
      expect(recordedCalls.last.method, 'setAspectRatio');
      expect((recordedCalls.last.arguments as Map)['preset'], '2.35:1');
      expect((recordedCalls.last.arguments as Map)['ratio'], closeTo(2.35, 0.001));

      await engine.setAspectRatioOverride(preset: '21:9');
      expect(recordedCalls.last.method, 'setAspectRatio');
      expect((recordedCalls.last.arguments as Map)['preset'], '21:9');

      final mounted = await engine.setExternalSubtitle(
        uri: '/storage/emulated/0/Download/movie.zh.srt',
        title: 'Chinese (Online)',
        language: 'zh',
      );
      expect(mounted, isTrue);
      expect(recordedCalls.last.method, 'setExternalSubtitle');
      expect(
        (recordedCalls.last.arguments as Map)['uri'],
        '/storage/emulated/0/Download/movie.zh.srt',
      );

      await engine.selectSubtitleTrack(
        SubtitleTrack.uri(
          '/tmp/external.vtt',
          title: 'External VTT',
          language: 'en',
        ),
      );
      expect(recordedCalls.last.method, 'selectSubtitleTrack');
      expect((recordedCalls.last.arguments as Map)['uri'], '/tmp/external.vtt');

      await engine.dispose();
    });

    test('Android native Kotlin files wire capability probing, LoudnessEnhancer, SubtitleConfiguration, SimpleCache & AudioFocus fix', () {
      const base = 'android/app/src/main/kotlin/dev/fira/fira_player';
      final probeKt = File('$base/FiraDisplayCapabilityProbe.kt').readAsStringSync();
      expect(probeKt, contains('dev.fira.player/display_capabilities'));
      expect(probeKt, contains('supportedHdrTypes'));
      expect(probeKt, contains('hdrCapabilities'));
      expect(probeKt, contains('MediaCodecList'));
      expect(probeKt, contains('video/dolby-vision'));
      expect(probeKt, contains('GET_DEVICES_OUTPUTS'));

      final mainAct = File('$base/MainActivity.kt').readAsStringSync();
      final channelsKt = File('$base/FiraMainActivityChannels.kt').readAsStringSync();
      expect(mainAct, contains('FiraMainActivityChannels'));
      expect(channelsKt, contains('FiraDisplayCapabilityProbe'));

      final media3Kt = File('$base/FiraMedia3Controller.kt').readAsStringSync();
      final audioEffectsKt = File('$base/FiraMedia3AudioEffects.kt').readAsStringSync();
      final audioPipelineKt = File('$base/FiraMedia3AudioPipeline.kt').readAsStringSync();
      final cacheSourceKt = File('$base/FiraMedia3CacheAndSource.kt').readAsStringSync();
      final methodRouterKt = File('$base/FiraMedia3MethodRouter.kt').readAsStringSync();
      expect(audioEffectsKt, contains('LoudnessEnhancer'));
      expect(cacheSourceKt, contains('MediaItem.SubtitleConfiguration.Builder'));
      expect(cacheSourceKt, contains('setSubtitleConfigurations(subConfigs)'));
      expect(cacheSourceKt, contains('SimpleCache'));
      expect(cacheSourceKt, contains('CacheDataSource'));
      expect(cacheSourceKt, contains('fira_media3_cache'));
      expect(audioPipelineKt, contains('handleAudioFocus = */ false'));
      expect(methodRouterKt, contains('"setAspectRatio"'));
      expect(methodRouterKt, contains('"setExternalSubtitle"'));
      expect(media3Kt, contains('exo.stop()'));
      expect(media3Kt, contains('exo.clearMediaItems()'));
      expect(cacheSourceKt, contains('cache != null && refCount == 0'));
    });
  });
}
