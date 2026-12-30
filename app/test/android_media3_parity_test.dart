import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/player_engine_types.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _FakeMedia3CoreService extends FiraCoreService
    with FiraLibraryBridgeHooks {
  _FakeMedia3CoreService(this._sources, {this.directDetail});

  final List<FiraSource> _sources;
  final FiraDirectItemDetail? directDetail;

  @override
  Future<List<FiraSource>> listSources() async => _sources;

  @override
  Future<FiraDirectItemDetail>? onDirectGetItemDetail(
    int sourceId,
    String remoteId,
  ) => directDetail == null ? null : Future.value(directDetail);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AndroidMedia3Engine P0-3 & P0-4 MethodChannel Contracts', () {
    late MethodChannel methodChannel;
    late EventChannel eventChannel;
    late List<MethodCall> calls;

    setUp(() {
      calls = <MethodCall>[];
      methodChannel = const MethodChannel('dev.fira.player/media3_parity_test');
      eventChannel = const EventChannel(
        'dev.fira.player/media3_parity_test_events',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'initialize':
              case 'open':
                return true;
              default:
                return null;
            }
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_parity_test_events'),
            (call) async => null,
          );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_parity_test_events'),
            null,
          );
    });

    test(
      'initialize, open, and setAudioPassthroughMode pass passthrough mode & allowInsecureTls',
      () async {
        final engine = AndroidMedia3Engine(
          methodChannel: methodChannel,
          eventChannel: eventChannel,
        );

        expect(
          await engine.initialize(
            audioPassthroughMode: FiraAudioPassthroughMode.dolbyOnly,
          ),
          isTrue,
        );
        expect(calls.last.method, 'initialize');
        expect(
          (calls.last.arguments as Map)['audioPassthroughMode'],
          'dolbyOnly',
        );

        expect(
          await engine.open(
            uri: 'https://nas.local:8920/stream/movie.mkv',
            allowInsecureTls: true,
            audioPassthroughMode: FiraAudioPassthroughMode.all,
            selectedExternalSubUri: '/storage/emulated/0/Movies/movie.zh.srt',
            cacheEnabled: false,
          ),
          isTrue,
        );
        final openArgs = calls.last.arguments as Map;
        expect(openArgs['allowInsecureTls'], isTrue);
        expect(openArgs['audioPassthroughMode'], 'all');
        expect(
          openArgs['selectedExternalSubUri'],
          '/storage/emulated/0/Movies/movie.zh.srt',
        );

        for (final entry in <FiraAudioPassthroughMode, String>{
          FiraAudioPassthroughMode.off: 'off',
          FiraAudioPassthroughMode.all: 'all',
          FiraAudioPassthroughMode.dolbyOnly: 'dolbyOnly',
          FiraAudioPassthroughMode.dtsOnly: 'dtsOnly',
        }.entries) {
          await engine.setAudioPassthroughMode(entry.key);
          expect(calls.last.method, 'setAudioPassthroughMode');
          expect((calls.last.arguments as Map)['mode'], entry.value);
        }

        await engine.dispose();
      },
    );

    test(
      'setAudioEnhance, setAudioDelayMs, setSubtitleDelayMs, and stepFrame wire cleanly',
      () async {
        final engine = AndroidMedia3Engine(
          methodChannel: methodChannel,
          eventChannel: eventChannel,
        );
        await engine.initialize();

        // Default setAudioEnhance updates DRC / Voice Boost WITHOUT clobbering volume/mute.
        await engine.setVolume(0.0);
        expect(calls.last.method, 'setVolume');
        expect((calls.last.arguments as Map)['volume'], closeTo(0.0, 0.001));

        await engine.setAudioEnhance(
          const PlayerAudioEnhanceState(
            gainPercent: 145.0,
            nightModeDrc: true,
            voiceBoost: true,
          ),
        );
        expect(calls.last.method, 'setAudioEnhance');
        final enhanceArgs = calls.last.arguments as Map;
        expect(enhanceArgs['nightModeDrc'], isTrue);
        expect(enhanceArgs['voiceBoost'], isTrue);
        expect(enhanceArgs.containsKey('gainPercent'), isFalse);
        expect(engine.lastAudioEnhance.nightModeDrc, isTrue);
        expect(engine.lastAudioEnhance.voiceBoost, isTrue);

        // Explicit applyGain: true forwards gainPercent when requested.
        await engine.setAudioEnhance(
          const PlayerAudioEnhanceState(
            gainPercent: 145.0,
            nightModeDrc: true,
            voiceBoost: false,
          ),
          applyGain: true,
        );
        final enhanceGainArgs = calls.last.arguments as Map;
        expect(enhanceGainArgs['nightModeDrc'], isTrue);
        expect(enhanceGainArgs['voiceBoost'], isFalse);
        expect(enhanceGainArgs['gainPercent'], closeTo(145.0, 0.01));

        await engine.setAudioDelayMs(250);
        expect(calls.last.method, 'setAudioDelayMs');
        expect((calls.last.arguments as Map)['delayMs'], 250);

        await engine.setAudioDelayMs(-99999);
        expect((calls.last.arguments as Map)['delayMs'], -5000);

        await engine.setSubtitleDelayMs(-750);
        expect(calls.last.method, 'setSubtitleDelayMs');
        expect((calls.last.arguments as Map)['delayMs'], -750);

        await engine.setSubtitleDelayMs(99999);
        expect((calls.last.arguments as Map)['delayMs'], 10000);

        await engine.stepFrame(forward: true);
        expect(calls.last.method, 'stepFrame');
        expect((calls.last.arguments as Map)['forward'], isTrue);

        await engine.stepFrame(forward: false);
        expect(calls.last.method, 'stepFrame');
        expect((calls.last.arguments as Map)['forward'], isFalse);

        await engine.dispose();
      },
    );

    test(
      'EventChannel parses live Stats HUD telemetry (bitrate, cacheSpeedBps, cacheDurationSec, droppedFrames) and chapters',
      () async {
        final engine = AndroidMedia3Engine(
          methodChannel: methodChannel,
          eventChannel: eventChannel,
        );
        await engine.initialize();

        final telemetryEvents = <FiraLivePlaybackTelemetry>[];
        final chapterEvents = <List<FiraPlayerChapter>>[];
        final subTel = engine.telemetryStream.listen(telemetryEvents.add);
        final subChap = engine.chaptersStream.listen(chapterEvents.add);

        engine.handleEventForTest({
          'type': 'telemetry',
          'decoderName': 'c2.qti.dv.decoder',
          'videoCodec': 'dvhe.08.06',
          'videoCodecDesc': 'video/dolby-vision',
          'audioCodec': 'audio/true-hd',
          'audioCodecDesc': 'truehd',
          'audioChannels': 8,
          'width': 3840,
          'height': 2160,
          'fps': 23.976,
          'droppedFrames': 2,
          'videoBitrateBps': 68500000.0,
          'cacheSpeedBps': 14200000.0,
          'cacheDurationSec': 18.5,
          'isDolbyVision': true,
          'dolbyVisionProfile': 8,
          'isHdr': true,
          'transfer': 'pq',
          'primaries': 'bt.2020',
          'colorMatrix': 'dolbyvision',
        });

        // Partial periodic update preserves prior bitrate/codec fields.
        engine.handleEventForTest({
          'type': 'telemetry',
          'decoderName': 'c2.qti.dv.decoder',
          'droppedFrames': 3,
          'cacheSpeedBps': 16800000.0,
          'cacheDurationSec': 21.0,
          'isDolbyVision': true,
          'isHdr': true,
        });

        // Out-of-order chapters get sorted and re-indexed cleanly.
        engine.handleEventForTest({
          'type': 'chapters',
          'chapters': [
            {'index': 2, 'title': 'Opening', 'startMs': 90000},
            {'index': 0, 'title': 'Prologue', 'startMs': 0},
            {'index': 1, 'title': 'Credits', 'startMs': 1320000},
            {'index': 3, 'title': 'Invalid', 'startMs': -5},
          ],
        });

        await Future<void>.delayed(Duration.zero);

        expect(telemetryEvents.length, 2);
        final first = telemetryEvents.first;
        expect(first.hwdecCurrent, 'c2.qti.dv.decoder');
        expect(first.videoCodecDesc, 'video/dolby-vision');
        expect(first.videoBitrateBps, closeTo(68500000.0, 1.0));
        expect(first.cacheSpeedBps, closeTo(14200000.0, 1.0));
        expect(first.cacheDurationSec, closeTo(18.5, 0.01));
        expect(first.droppedFrames, 2);
        expect(first.dolbyVisionProfile, 8);

        final second = telemetryEvents.last;
        expect(second.droppedFrames, 3);
        expect(second.videoBitrateBps, closeTo(68500000.0, 1.0));
        expect(second.cacheSpeedBps, closeTo(16800000.0, 1.0));
        expect(second.cacheDurationSec, closeTo(21.0, 0.01));
        expect(second.videoWidth, 3840);
        expect(second.actualFps, closeTo(23.976, 0.001));

        expect(chapterEvents.length, 1);
        final chapters = chapterEvents.single;
        expect(chapters.length, 3);
        expect(chapters[0].title, 'Prologue');
        expect(chapters[0].start, Duration.zero);
        expect(chapters[1].title, 'Opening');
        expect(chapters[1].start, const Duration(seconds: 90));
        expect(chapters[2].title, 'Credits');
        expect(chapters[2].start, const Duration(seconds: 1320));
        expect(engine.chapters.length, 3);

        await subTel.cancel();
        await subChap.cancel();
        await engine.dispose();
      },
    );

    test(
      'libmpvFallbackReasonForSubtitle detects ASS/SSA URIs and PGS/VobSub bitmap tracks',
      () {
        expect(
          AndroidMedia3Engine.libmpvFallbackReasonForSubtitle(
            SubtitleTrack.uri('/storage/Movies/anime.zh.ass?v=1'),
          ),
          'ASS/SSA → libmpv',
        );
        expect(
          AndroidMedia3Engine.libmpvFallbackReasonForSubtitle(
            SubtitleTrack.uri('http://127.0.0.1:8080/sub/track.SSA'),
          ),
          'ASS/SSA → libmpv',
        );
        expect(
          AndroidMedia3Engine.libmpvFallbackReasonForSubtitle(
            const SubtitleTrack('s_1', 'English', 'en', codec: 'hdmv_pgs_subtitle'),
          ),
          'PGS/VobSub → libmpv',
        );
        expect(
          AndroidMedia3Engine.libmpvFallbackReasonForSubtitle(
            const SubtitleTrack('s_2', 'Chinese', 'zh', codec: 'dvd_subtitle'),
          ),
          'PGS/VobSub → libmpv',
        );
        expect(
          AndroidMedia3Engine.libmpvFallbackReasonForSubtitle(
            SubtitleTrack.uri('/storage/Movies/movie.zh.srt'),
          ),
          isNull,
        );
      },
    );

    test(
      'resolveAllowInsecureTls and loadDirectChaptersAndSegments integrate cleanly with FiraCoreService',
      () async {
        final core = _FakeMedia3CoreService(
          const [
            FiraSource(
              id: 7,
              name: 'Home Jellyfin',
              kind: 'jellyfin',
              addresses: ['https://nas.internal:8920'],
              rootPath: '/',
              enabled: true,
              allowInsecureTls: true,
            ),
            FiraSource(
              id: 8,
              name: 'Strict Server',
              kind: 'emby',
              addresses: ['https://strict.example.com'],
              rootPath: '/',
              enabled: true,
              allowInsecureTls: false,
            ),
          ],
          directDetail: const FiraDirectItemDetail(
            sourceId: 7,
            remoteId: 'ep-42',
            kind: 'episode',
            title: 'Episode 1',
            chapters: [
              FiraDirectChapter(title: 'Intro', startMs: 30000),
              FiraDirectChapter(title: 'Cold Open', startMs: 0),
            ],
            segments: [
              FiraDirectIntroSegment(
                kind: 'intro',
                startMs: 30000,
                endMs: 120000,
                source: 'jellyfin',
              ),
              FiraDirectIntroSegment(
                kind: 'outro',
                startMs: 2400000,
                endMs: 2520000,
                source: 'jellyfin',
              ),
            ],
          ),
        );

        expect(
          await AndroidMedia3Engine.resolveAllowInsecureTls(
            core: core,
            uri: 'http://127.0.0.1:45678/stream/1',
          ),
          isFalse,
        );
        expect(
          await AndroidMedia3Engine.resolveAllowInsecureTls(
            core: core,
            uri: 'https://nas.internal:8920/Videos/42/stream',
            directSourceId: 7,
          ),
          isTrue,
        );
        expect(
          await AndroidMedia3Engine.resolveAllowInsecureTls(
            core: core,
            uri: 'https://strict.example.com/Videos/42/stream',
            directSourceId: 8,
          ),
          isFalse,
        );

        final loaded = await AndroidMedia3Engine.loadDirectChaptersAndSegments(
          core: core,
          sourceId: 7,
          remoteId: 'ep-42',
        );
        expect(loaded.chapters.length, 2);
        expect(loaded.chapters.first.title, 'Cold Open');
        expect(loaded.chapters.last.title, 'Intro');
        expect(loaded.chapters.last.start, const Duration(seconds: 30));
        expect(loaded.segments.length, 2);
        expect(loaded.segments.first.kind, 'intro');
        expect(loaded.segments.last.kind, 'outro');
      },
    );
  });

  group('Android Native Media3 Gradle & Kotlin Parity Contracts', () {
    test(
      'build.gradle.kts and proguard-rules.pro configure media3-datasource-okhttp',
      () {
        final gradle = File('android/app/build.gradle.kts').readAsStringSync();
        expect(
          gradle,
          contains(r'androidx.media3:media3-datasource-okhttp:$media3Version'),
        );

        final proguard = File('android/app/proguard-rules.pro').readAsStringSync();
        expect(proguard, contains('androidx.media3.datasource.okhttp.**'));
      },
    );

    test(
      'Kotlin Media3 implementation wires OkHttp HTTP/2, HDMI passthrough, DynamicsProcessing, BaseAudioProcessor delay, subtitle delay, frame-step, bandwidth telemetry, and chapters',
      () {
        const base = 'android/app/src/main/kotlin/dev/fira/fira_player';
        final controllerKt = File('$base/FiraMedia3Controller.kt').readAsStringSync();
        final audioPipelineKt = File('$base/FiraMedia3AudioPipeline.kt').readAsStringSync();
        final cacheSourceKt = File('$base/FiraMedia3CacheAndSource.kt').readAsStringSync();
        final methodRouterKt = File('$base/FiraMedia3MethodRouter.kt').readAsStringSync();
        final telemetryKt = File('$base/FiraMedia3TelemetryCollector.kt').readAsStringSync();
        final trackMgrKt = File('$base/FiraMedia3TrackManager.kt').readAsStringSync();
        final videoPresKt = File('$base/FiraMedia3VideoPresentation.kt').readAsStringSync();
        final httpKt = File('$base/FiraMedia3HttpClientFactory.kt').readAsStringSync();
        final delayKt = File('$base/FiraAudioDelayProcessor.kt').readAsStringSync();
        final fxKt = File('$base/FiraMedia3AudioEffects.kt').readAsStringSync();
        final subSyncKt = File('$base/FiraMedia3SubtitleSync.kt').readAsStringSync();
        final chapKt = File('$base/FiraMedia3ChapterExtractor.kt').readAsStringSync();

        // P0-3: OkHttp HTTP/2 DataSource + allowInsecureTls
        expect(httpKt, contains('OkHttpDataSource.Factory'));
        expect(httpKt, contains('Protocol.HTTP_2'));
        expect(httpKt, contains('ConnectionPool'));
        expect(httpKt, contains('allowInsecureTls'));
        expect(controllerKt, isNot(contains('DefaultHttpDataSource')));
        expect(cacheSourceKt, isNot(contains('DefaultHttpDataSource')));
        expect(cacheSourceKt, contains('FiraMedia3HttpClientHolder.createDataSourceFactory'));

        // P0-3: EXTENSION_RENDERER_MODE_ON + DefaultAudioSink + AudioCapabilities + AudioOffloadPreferences
        expect(audioPipelineKt, contains('EXTENSION_RENDERER_MODE_ON'));
        expect(audioPipelineKt, contains('override fun buildAudioSink'));
        expect(audioPipelineKt, contains('DefaultAudioSink.Builder'));
        expect(fxKt, contains('AudioCapabilities.getCapabilities'));
        expect(fxKt, contains('AudioOffloadPreferences'));

        // P0-4: DynamicsProcessing (API 28+ Night Mode DRC + 2.5 kHz Dialogue Boost)
        expect(fxKt, contains('DynamicsProcessing'));
        expect(fxKt, contains('Build.VERSION_CODES.P'));
        expect(fxKt, contains('2500f'));
        expect(methodRouterKt, contains('"setAudioEnhance"'));

        // P0-4: BaseAudioProcessor ring-buffer audio sync delay
        expect(delayKt, contains('BaseAudioProcessor'));
        expect(delayKt, contains('ringBuffer'));
        expect(delayKt, contains('override fun onFlush()'));
        expect(methodRouterKt, contains('"setAudioDelayMs"'));

        // P0-4: Subtitle delay + Frame-step
        expect(subSyncKt, contains('SubtitleParser.Factory'));
        expect(subSyncKt, contains('CuesWithTiming'));
        expect(methodRouterKt, contains('"setSubtitleDelayMs"'));
        expect(methodRouterKt, contains('"stepFrame"'));
        expect(controllerKt, contains('SeekParameters.EXACT'));

        // P0-4: DefaultBandwidthMeter + AnalyticsListener live telemetry
        expect(audioPipelineKt, contains('DefaultBandwidthMeter'));
        expect(telemetryKt, contains('onBandwidthEstimate'));
        expect(telemetryKt, contains('onDroppedVideoFrames'));
        expect(telemetryKt, contains('onVideoInputFormatChanged'));
        expect(telemetryKt, contains('onAudioInputFormatChanged'));
        expect(videoPresKt, contains('"cacheSpeedBps"'));
        expect(videoPresKt, contains('"cacheDurationSec"'));

        // Slice C & Slice B #4 (#231): loopback SimpleCache exclusion, MediaItem.SubtitleConfiguration,
        // zero-reload external sub switch, safe HDR/DV Surface recovery, and Android wid guard
        expect(cacheSourceKt, contains('host == "127.0.0.1"'));
        expect(cacheSourceKt, contains('setSubtitleConfigurations(subConfigs)'));
        expect(trackMgrKt, contains('selectLoadedExternalSubtitleWithoutReload'));
        expect(methodRouterKt, contains('selectedExternalSubUri'));
        expect(controllerKt, contains('exo.setVideoSurfaceView(sv)'));
        final nativeBackendDart = File(
          'lib/src/features/player/video_player_page_native_backend.dart',
        ).readAsStringSync();
        expect(nativeBackendDart, contains('selectAutoMountSubtitleCandidate'));
        expect(nativeBackendDart, contains('libmpvFallbackReasonForSubtitle'));
        expect(nativeBackendDart, contains('await ctrl.platform.future'));

        // P0-4: Chapter extraction + malformed/unknown-size EBML VINT & HTTP 206 guards
        expect(chapKt, contains('ChapterFrame'));
        expect(chapKt, contains('ID_CHAPTERS'));
        expect(chapKt, contains('if (fEnd <= seekPos) break'));
        expect(chapKt, contains('if (dataEnd <= pos) break'));
        expect(chapKt, contains('val allOnes = (1L shl (7 * length)) - 1L'));
        expect(chapKt, contains('if (offset > 0L && resp.code != 206) return null'));
        expect(telemetryKt, contains('"chapters"'));
      },
    );
  });
}
