import 'dart:async';
import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/dovi_p5_fallback_shader.dart';
import 'package:fira_player/src/features/player/dovi_p5_mpv_applier.dart';
import 'package:fira_player/src/features/player/external_subtitle_registry.dart';
import 'package:fira_player/src/features/player/mpv_dovi_build_capability.dart';
import 'package:fira_player/src/features/player/playback_backend.dart';
import 'package:fira_player/src/features/player/playback_backend_types.dart';
import 'package:fira_player/src/features/player/playback_recovery_controller.dart';
import 'package:fira_player/src/features/player/playback_session.dart';
import 'package:fira_player/src/features/player/playback_session_controller.dart';
import 'package:fira_player/src/features/player/playback_track_controller.dart';
import 'package:fira_player/src/features/player/player_cinema_drawers.dart';
import 'package:fira_player/src/features/player/player_dual_subtitle_helper.dart';
import 'package:fira_player/src/features/player/player_engine_types.dart';
import 'package:fira_player/src/features/player/subtitle_pgs_probe.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/track_identity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayerToken {
  _FakePlayerToken(this.label);
  final String label;
}

class _FakeLibmpvDriver implements LibmpvBackendDriver {
  _FakeLibmpvDriver({
    Object? token,
    int? id,
    this.tracks = const Tracks(),
  }) : _token = token ?? _FakePlayerToken('p1'),
       _id = id ?? 1001;

  Object _token;
  int _id;
  Tracks tracks;
  Track activeTrack = const Track();
  bool openReturns = true;
  bool throwOnSelectAudio = false;
  bool throwOnMountSub = false;
  final List<String> calls = <String>[];
  PlaybackVideoTransformPolicy? lastVideoTransform;
  PlaybackAudioPolicy? lastAudioPolicy;
  double? lastRate;
  double? lastVolume;
  Duration? lastSeek;
  FiraLivePlaybackTelemetry telemetry = const FiraLivePlaybackTelemetry(
    videoCodec: 'hevc',
    hwdecCurrent: 'mediacodec-copy',
    voCurrent: 'gpu-next',
  );

  void replacePlayer(Object nextToken, int nextId) {
    _token = nextToken;
    _id = nextId;
  }

  @override
  Object get playerToken => _token;

  @override
  int get playerId => _id;

  @override
  Tracks get currentTracks => tracks;

  @override
  Track get currentActiveTrack => activeTrack;

  @override
  Future<bool> openTarget(PlaybackOpenRequest request) async {
    calls.add('open:${request.uri}');
    return openReturns;
  }

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    calls.add('seek:${position.inMilliseconds}');
  }

  @override
  Future<void> setRate(double rate) async {
    lastRate = rate;
    calls.add('rate:$rate');
  }

  @override
  Future<void> setVolume(double volume) async {
    lastVolume = volume;
    calls.add('volume:$volume');
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    calls.add('setAudio:${track.id}');
    if (throwOnSelectAudio) {
      throw StateError('mpv rejected audio track ${track.id}');
    }
    activeTrack = activeTrack.copyWith(audio: track);
  }

  @override
  Future<SubtitleTrack> mountSubtitleTrack(
    SubtitleTrack track, {
    SubtitleStyleConfig? subtitleStyle,
    FiraSubtitleRenderDecision? renderDecision,
  }) async {
    calls.add('mountSub:${track.id}');
    if (throwOnMountSub) {
      throw StateError('mpv rejected subtitle ${track.id}');
    }
    activeTrack = activeTrack.copyWith(subtitle: track);
    return track;
  }

  @override
  Future<void> applyVideoTransform(PlaybackVideoTransformPolicy policy) async {
    lastVideoTransform = policy;
    calls.add('videoTransform');
  }

  @override
  Future<void> applyAudioPolicy(PlaybackAudioPolicy policy) async {
    lastAudioPolicy = policy;
    calls.add('audioPolicy');
  }

  @override
  Future<void> setSubtitleDelay(double delaySec) async =>
      calls.add('subDelay:$delaySec');

  @override
  Future<void> applySubtitleStyle(SubtitleStyleConfig style) async =>
      calls.add('subStyle');

  @override
  Future<void> stepFrame({bool forward = true}) async =>
      calls.add('stepFrame:$forward');

  @override
  Future<FiraLivePlaybackTelemetry> queryTelemetry() async => telemetry;

  @override
  Future<void> dispose() async => calls.add('dispose');
}

class _RecordingCoreService extends FiraCoreService {
  _RecordingCoreService({this.settings = const {}});

  final Map<String, String?> settings;
  final List<String> queriedKeys = <String>[];

  @override
  Future<String?> getSetting(String key) async {
    queriedKeys.add(key);
    for (final entry in settings.entries) {
      if (key == entry.key || key.startsWith(entry.key)) {
        return entry.value;
      }
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. ExternalSubtitleRegistry lifecycle binding (Review #1)', () {
    test(
      'deduplicates on same Player and re-adds ALL external subs after Player recreation & kernel switch',
      () async {
        final playerA = _FakePlayerToken('libmpv-A');
        final playerB = _FakePlayerToken('libmpv-B');
        final registry = ExternalSubtitleRegistry(
          initialPlayer: playerA,
          initialPlayerId: 101,
        );

        const subs = <FiraExternalSubtitle>[
          FiraExternalSubtitle(
            uri: 'https://nas.local/subs/movie.zh.ass',
            title: 'Chinese ASS',
            language: 'zh',
            format: 'ass',
          ),
          FiraExternalSubtitle(
            uri: 'https://nas.local/subs/movie.en.srt',
            title: 'English SRT',
            language: 'en',
            format: 'srt',
          ),
        ];

        final commands = <List<String>>[];
        final addedA1 = await registry.syncExternalSubtitles(
          playerToken: playerA,
          playerId: 101,
          externalSubtitles: subs,
          commandRunnerOverride: (args) async => commands.add(args),
        );
        expect(addedA1, 2);
        expect(commands.length, 2);
        expect(commands[0][0], 'sub-add');
        expect(commands[1][0], 'sub-add');

        // Repeated sync on the SAME player skips duplicates.
        final addedA2 = await registry.syncExternalSubtitles(
          playerToken: playerA,
          playerId: 101,
          externalSubtitles: subs,
          commandRunnerOverride: (args) async => commands.add(args),
        );
        expect(addedA2, 0);
        expect(commands.length, 2);

        // Recreate Player B (e.g. libmpvTexture <-> androidMpvHdr10 switch):
        // registry MUST reset and re-register every external sub + dual-sub secondary track!
        final props = <String, String>{};
        final addedB = await registry.rebindAndResync(
          playerToken: playerB,
          playerId: 202,
          externalSubtitles: subs,
          secondarySubtitleId: 'https://nas.local/subs/movie.en.srt',
          secondarySubPos: 12,
          secondarySubDelaySec: -0.5,
          secondaryAssOverride: FiraSecondarySubAssOverride.force,
          commandRunnerOverride: (args) async => commands.add(args),
          propertySetterOverride: (k, v) async => props[k] = v,
        );

        expect(addedB, 2);
        expect(commands.length, 4);
        expect(registry.boundPlayerId, 202);
        expect(
          registry.isRegistered('https://nas.local/subs/movie.zh.ass', playerId: 101),
          isFalse,
        );
        expect(
          registry.isRegistered('https://nas.local/subs/movie.zh.ass', playerId: 202),
          isTrue,
        );
        expect(props['secondary-sid'], 'https://nas.local/subs/movie.en.srt');
        expect(props['secondary-sub-visibility'], 'yes');
        expect(props['secondary-sub-pos'], '12');
        expect(props['secondary-sub-delay'], '-0.500');
        expect(props['secondary-sub-ass-override'], 'force');

        // Force reset even if GC reuses same integer playerId: must still re-add!
        final epochBefore = registry.bindingEpoch;
        registry.resetForNewPlayer(player: playerB, nextPlayerId: 202);
        expect(registry.bindingEpoch, greaterThan(epochBefore));
        final addedAfterForceReset = await registry.syncExternalSubtitles(
          playerToken: playerB,
          playerId: 202,
          externalSubtitles: subs,
          commandRunnerOverride: (args) async => commands.add(args),
        );
        expect(addedAfterForceReset, 2);

        // Media reopen on same player (direct-link refresh / quality switch) clears keys.
        registry.clearForMediaReopen();
        expect(registry.registeredKeys, isEmpty);
        final addedAfterReopen = await registry.syncExternalSubtitles(
          playerToken: playerB,
          playerId: 202,
          externalSubtitles: subs,
          commandRunnerOverride: (args) async => commands.add(args),
        );
        expect(addedAfterReopen, 2);

        // Unregister removes individual deleted track.
        registry.unregister('https://nas.local/subs/movie.en.srt');
        expect(
          registry.isRegistered('https://nas.local/subs/movie.en.srt'),
          isFalse,
        );
        expect(
          registry.isRegistered('https://nas.local/subs/movie.zh.ass'),
          isTrue,
        );
      },
    );
  });

  group('2. PlaybackSessionController generation guards (Stage 1)', () {
    FiraPlaybackTarget sampleTarget() => const FiraPlaybackTarget(
      itemId: 42,
      itemUid: 'item:42',
      title: 'Dune 2160p',
      uri: 'http://127.0.0.1:9000/stream/tok-1',
      viaProxy: true,
      container: 'mkv',
      sizeBytes: 1024,
      resumePositionMs: 12000,
      durationMs: 7200000,
    );

    test(
      'advances monotonic generation and drops stale callbacks across open/reopen/handoff/quality/episode/direct-link/recovery',
      () async {
        final controller = PlaybackSessionController.forTarget(
          target: sampleTarget(),
        );
        final initialGen = controller.generation;
        expect(initialGen, 1);

        final openGen = controller.beginOpen(reason: 'initial_open');
        expect(openGen, 2);
        expect(controller.isCurrentGeneration(initialGen), isFalse);
        expect(controller.isCurrentGeneration(openGen), isTrue);

        // Stale async open callback drops silently when kernel switch supersedes it.
        final completer = Completer<String>();
        var committed = false;
        final inFlight = controller.runGuardedAsync<String>(
          openGen,
          () => completer.future,
          onCommit: (_) => committed = true,
        );

        final switchGen = controller.beginKernelSwitch(
          targetKernel: FiraActivePlaybackKernel.androidMedia3,
          reason: 'hdr_handoff',
        );
        expect(switchGen, 3);
        expect(controller.session.backend.switchingKernel, isTrue);

        completer.complete('stale-chapters');
        expect(await inFlight, isNull);
        expect(committed, isFalse);

        // Stale streamInfo / lifecycle writes from openGen are rejected.
        expect(
          controller.updateStreamInfo(
            openGen,
            const FiraPlaybackStreamInfo(
              uri: 'stale',
              transcodable: false,
              deliveryMode: 'proxy_stream',
            ),
          ),
          isFalse,
        );
        expect(
          controller.updateLifecycle(
            openGen,
            PlaybackBackendLifecycleState.firstFrame,
          ),
          isFalse,
        );

        // Complete kernel switch on current gen.
        expect(
          controller.completeKernelSwitch(
            switchGen,
            activeKernel: FiraActivePlaybackKernel.androidMedia3,
          ),
          isTrue,
        );
        expect(controller.session.backend.switchingKernel, isFalse);
        expect(
          controller.session.backend.activeKernel,
          FiraActivePlaybackKernel.androidMedia3,
        );

        // Quality switch -> episode switch supersedes quality switch.
        final qualityGen = controller.beginQualitySwitch(
          requestedPreset: PlayerQualityPreset.p1080,
        );
        expect(qualityGen, 4);
        final episodeGen = controller.beginEpisodeSwitch(reason: 'next_ep');
        expect(episodeGen, 5);

        expect(
          controller.commitQualitySwitch(
            qualityGen,
            preset: PlayerQualityPreset.p1080,
            activeUri: 'http://127.0.0.1:9000/stream/1080p',
          ),
          isFalse,
        );
        expect(
          controller.session.intent.qualityPreset,
          PlayerQualityPreset.original,
        );

        // Direct-link refresh -> error recovery supersedes it.
        final refreshGen = controller.beginDirectLinkRefresh();
        expect(refreshGen, 6);
        final recoveryGen = controller.beginErrorRecovery(reason: 'retry');
        expect(recoveryGen, 7);
        expect(
          controller.commitDirectLinkRefresh(
            refreshGen,
            refreshedUri: 'http://expired.invalid/stale',
          ),
          isFalse,
        );
        expect(
          controller.session.intent.activeUri,
          'http://127.0.0.1:9000/stream/tok-1',
        );

        // RecoveryController also drops in-flight refresh when generation advances.
        final recovery = PlaybackRecoveryController(
          sessionController: controller,
        );
        final refreshCompleter = Completer<String?>();
        final refreshFuture = recovery.tryRefreshDirectLink(
          sessionGeneration: recoveryGen,
          mediaKey: 'item:42',
          errorMessage: 'HTTP 403 Forbidden',
          refreshLink: () => refreshCompleter.future,
        );
        controller.markHandingOffToReplacement();
        refreshCompleter.complete('https://cdn.example/fresh.mp4');
        final guarded = await refreshFuture;
        expect(guarded.stale, isTrue);
        expect(guarded.didRefresh, isFalse);

        // markDisposing invalidates every generation immediately.
        final lastGen = controller.generation;
        controller.markDisposing();
        expect(controller.isCurrentGeneration(lastGen), isFalse);
        expect(
          controller.session.backend.lifecycleState,
          PlaybackBackendLifecycleState.disposing,
        );

        recovery.dispose();
        controller.dispose();
      },
    );

    test(
      'PlaybackSessionController tracks DoVi routing decision & fix outcome with generation guards and clears stale outcomes on kernel/episode switch',
      () {
        final controller = PlaybackSessionController.forTarget(
          target: sampleTarget(),
        );
        final gen1 = controller.generation;
        const buildCap = MpvDoviBuildCapability(
          schema: 'fira.dovi-capability.v2',
          manifestPresent: true,
          buildSupportsDovi: true,
          buildHasLibdoviSymbols: true,
          rpuParserAvailable: true,
        );
        const gatedDecision = FiraPlaybackRoutingDecision(
          kernel: FiraActivePlaybackKernel.libmpvTexture,
          reason: 'missing libdovi',
          doviP5Confidence:
              DoviP5OutputConfidence.experimentalCompatibilityAttempt,
          mitigationTier: DoviP5MitigationTier.unmitigatedFallback,
          isExperimentalCompatibilityAttempt: true,
          blockedByMissingLibdoviCapability: true,
        );
        expect(controller.recordRoutingDecision(gen1, gatedDecision), isTrue);
        expect(
          controller.session.backend.isExperimentalCompatibilityAttempt,
          isTrue,
        );
        expect(
          controller.session.backend.blockedByMissingLibdoviCapability,
          isTrue,
        );
        expect(
          controller.session.backend.activeDoviP5MitigationTier,
          DoviP5MitigationTier.unmitigatedFallback,
        );

        const shaderOutcome = DoviP5FixOutcome(
          result: DoviP5FixResult.portableGlslShader,
          buildCapability: buildCap,
          resolvedProfile: 5,
          mitigationTier: DoviP5MitigationTier.experimentalStaticIptPqShader,
        );
        expect(controller.recordDoviP5FixOutcome(gen1, shaderOutcome), isTrue);
        expect(
          controller.session.backend.activeDoviP5MitigationTier,
          DoviP5MitigationTier.experimentalStaticIptPqShader,
        );
        expect(controller.session.backend.doviBuildCapability, buildCap);

        // Switching kernel clears stale fix outcome and adopts new routing decision
        const hdr10Decision = FiraPlaybackRoutingDecision(
          kernel: FiraActivePlaybackKernel.androidMpvHdr10,
          reason: 'libdovi build path available',
          doviP5Confidence: DoviP5OutputConfidence.buildTimeLibdoviUnverified,
          mitigationTier: DoviP5MitigationTier.libplaceboLibdoviReshaping,
          isExperimentalCompatibilityAttempt: false,
          doviBuildCapability: buildCap,
        );
        final switchGen = controller.beginKernelSwitch(
          targetKernel: FiraActivePlaybackKernel.androidMpvHdr10,
          routingDecision: hdr10Decision,
        );
        expect(controller.session.backend.doviP5FixOutcome, isNull);
        expect(
          controller.session.backend.isExperimentalCompatibilityAttempt,
          isFalse,
        );
        expect(
          controller.session.backend.activeDoviP5MitigationTier,
          DoviP5MitigationTier.libplaceboLibdoviReshaping,
        );
        // Stale gen1 writes are rejected
        expect(controller.recordRoutingDecision(gen1, gatedDecision), isFalse);
        expect(controller.recordDoviP5FixOutcome(gen1, shaderOutcome), isFalse);

        // Episode switch clears both routing decision and fix outcome
        expect(controller.recordDoviP5FixOutcome(switchGen, shaderOutcome), isTrue);
        controller.beginEpisodeSwitch(reason: 'next_ep');
        expect(controller.session.backend.routingDecision, isNull);
        expect(controller.session.backend.doviP5FixOutcome, isNull);
        expect(controller.session.backend.activeDoviP5MitigationTier, isNull);

        controller.dispose();
      },
    );
  });

  group(
    '3. PlaybackBackend contract, Media3 SelectionResult & Lifecycle (Stage 2, Reviews #2/#5)',
    () {
      late MethodChannel methodChannel;
      late EventChannel eventChannel;
      late List<MethodCall> calls;
      late Map<String, dynamic Function(MethodCall)> handlers;

      setUp(() {
        calls = <MethodCall>[];
        handlers = <String, dynamic Function(MethodCall)>{};
        methodChannel = const MethodChannel('dev.fira.player/arch_contract_m3');
        eventChannel = const EventChannel(
          'dev.fira.player/arch_contract_m3_events',
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, (call) async {
              calls.add(call);
              final fn = handlers[call.method];
              if (fn != null) return fn(call);
              if (call.method == 'initialize') return true;
              return null;
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('dev.fira.player/arch_contract_m3_events'),
              (call) async => null,
            );
      });

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('dev.fira.player/arch_contract_m3_events'),
              null,
            );
      });

      test(
        'Media3PlaybackBackend enforces explicit opening -> prepared -> firstFrame -> playing/failed lifecycle and drops stale generation events',
        () async {
          handlers['open'] = (_) => <String, Object?>{
            'accepted': true,
            'ok': true,
            'state': 'opening',
            'generation': 2,
          };
          final engine = AndroidMedia3Engine(
            methodChannel: methodChannel,
            eventChannel: eventChannel,
          );
          expect(await engine.initialize(), isTrue);

          final sessionController = PlaybackSessionController.forTarget(
            target: FiraPlaybackTarget.directFile('/movies/dv.mkv'),
          );
          final firstFrames = <PlaybackLifecycleEvent>[];
          final failures = <PlaybackLifecycleEvent>[];
          final coordinator = PlaybackBackendCoordinator(
            sessionController: sessionController,
            onBackendFirstFrame: firstFrames.add,
            onBackendFailed: failures.add,
          );
          final backend = Media3PlaybackBackend(
            engine: engine,
            ownsEngineLifecycle: false,
          );
          final openSessionGen = sessionController.beginOpen(
            reason: 'media3_open',
          );
          coordinator.attachBackend(
            backend,
            sessionGeneration: openSessionGen,
          );

          final openRes = await coordinator.open(
            PlaybackOpenRequest(
              uri: 'http://127.0.0.1:9000/stream/dv',
              autoPlay: true,
              generation: openSessionGen,
            ),
          );
          expect(openRes.accepted, isTrue);
          expect(openRes.lifecycleState, PlaybackBackendLifecycleState.opening);
          expect(openRes.generation, 2);
          // Critical Review #5 assertion: open() returning does NOT mean ready!
          expect(backend.isFirstFrameRendered, isFalse);
          expect(backend.isUsable, isFalse);
          expect(coordinator.isBackendUsable, isFalse);

          // Stale generation=1 first_frame event MUST be ignored!
          engine.handleEventForTest({
            'type': 'lifecycleState',
            'state': 'first_frame',
            'generation': 1,
            'videoWidth': 1920,
            'videoHeight': 1080,
          });
          await Future<void>.delayed(Duration.zero);
          expect(backend.isFirstFrameRendered, isFalse);
          expect(firstFrames, isEmpty);

          // Generation=2 progresses: prepared -> first_frame -> playing.
          engine.handleEventForTest({
            'type': 'lifecycleState',
            'state': 'prepared',
            'previousState': 'opening',
            'generation': 2,
          });
          await Future<void>.delayed(Duration.zero);
          expect(backend.lifecycleState, PlaybackBackendLifecycleState.prepared);
          expect(backend.isUsable, isFalse);

          engine.handleEventForTest({
            'type': 'lifecycleState',
            'state': 'first_frame',
            'previousState': 'prepared',
            'generation': 2,
            'videoWidth': 3840,
            'videoHeight': 2160,
          });
          await Future<void>.delayed(Duration.zero);
          expect(
            backend.lifecycleState,
            PlaybackBackendLifecycleState.firstFrame,
          );
          expect(backend.isFirstFrameRendered, isTrue);
          expect(backend.isUsable, isTrue);
          expect(firstFrames.length, 1);
          expect(firstFrames.single.videoWidth, 3840);

          engine.handleEventForTest({
            'type': 'lifecycleState',
            'state': 'playing',
            'previousState': 'first_frame',
            'generation': 2,
          });
          await Future<void>.delayed(Duration.zero);
          expect(backend.lifecycleState, PlaybackBackendLifecycleState.playing);

          // Fatal failure with current generation triggers coordinator failure callback.
          engine.handleEventForTest({
            'type': 'lifecycleState',
            'state': 'failed',
            'previousState': 'playing',
            'generation': 2,
            'errorCode': 'DECODER_INIT_FAILED',
            'errorMessage': 'MediaCodec DV decoder failed',
          });
          await Future<void>.delayed(Duration.zero);
          expect(backend.lifecycleState, PlaybackBackendLifecycleState.failed);
          expect(failures.length, 1);
          expect(failures.single.errorCode, 'DECODER_INIT_FAILED');

          await coordinator.dispose();
          await engine.dispose();
          sessionController.dispose();
        },
      );

      test(
        'Media3 fallback error event parses both raw["errorCode"] and Kotlin raw["code"]',
        () async {
          handlers['open'] = (_) => <String, Object?>{
            'accepted': true,
            'ok': true,
            'state': 'opening',
            'generation': 4,
          };

          // 1. Kotlin FiraMedia3Controller.kt fallback error payload uses "code"
          final engine1 = AndroidMedia3Engine(
            methodChannel: methodChannel,
            eventChannel: eventChannel,
          );
          await engine1.initialize();
          await engine1.openWithResult(
            uri: 'http://127.0.0.1:9000/stream/err1',
            cacheEnabled: false,
          );
          final events1 = <Media3LifecycleEvent>[];
          final sub1 = engine1.lifecycleStateStream.listen(events1.add);
          engine1.handleEventForTest({
            'type': 'error',
            'code': 2001,
            'message': 'MediaCodec decoder init failed',
            'generation': 4,
          });
          await Future<void>.delayed(Duration.zero);
          expect(events1.last.state, PlaybackBackendLifecycleState.failed);
          expect(events1.last.errorCode, '2001');
          expect(events1.last.errorMessage, 'MediaCodec decoder init failed');
          await sub1.cancel();
          await engine1.dispose();

          // 2. Explicit non-empty "errorCode" wins over "code", empty "errorCode" falls back to "code"
          final engine2 = AndroidMedia3Engine(
            methodChannel: methodChannel,
            eventChannel: eventChannel,
          );
          await engine2.initialize();
          await engine2.openWithResult(
            uri: 'http://127.0.0.1:9000/stream/err2',
            cacheEnabled: false,
          );
          final events2 = <Media3LifecycleEvent>[];
          final sub2 = engine2.lifecycleStateStream.listen(events2.add);
          engine2.handleEventForTest({
            'type': 'error',
            'errorCode': '   ',
            'code': 'EXO_CODEC_ERR',
            'message': 'Codec unsupported',
            'generation': 4,
          });
          await Future<void>.delayed(Duration.zero);
          expect(events2.last.errorCode, 'EXO_CODEC_ERR');
          await sub2.cancel();
          await engine2.dispose();
        },
      );

      test(
        'Media3 SelectionResult handles selected/track_not_found/unsupported/backend_rejected/exceptions and PlaybackTrackController only commits on confirmed selection',
        () async {
          handlers['open'] = (_) => <String, Object?>{
            'accepted': true,
            'ok': true,
            'state': 'opening',
            'generation': 3,
          };
          final engine = AndroidMedia3Engine(
            methodChannel: methodChannel,
            eventChannel: eventChannel,
          );
          await engine.initialize();
          await engine.openWithResult(
            uri: 'http://127.0.0.1:9000/stream/movie',
            cacheEnabled: false,
          );

          // Emit rich native tracks metadata per android-native #9 schema.
          engine.handleEventForTest({
            'type': 'tracks',
            'generation': 3,
            'audio': [
              {
                'id': 'a_0',
                'title': 'Japanese TrueHD',
                'label': 'Japanese TrueHD',
                'formatId': '2',
                'language': 'jpn',
                'codec': 'truehd',
                'mimeType': 'audio/true-hd',
                'channelCount': 8,
                'channels': 8,
                'sampleRate': 48000,
                'isDefault': true,
                'isForced': false,
                'supported': true,
                'groupIndex': 0,
                'trackIndex': 0,
                'selected': true,
              },
              {
                'id': 'a_1',
                'title': 'English EAC3',
                'label': 'English EAC3',
                'formatId': '3',
                'language': 'eng',
                'codec': 'eac3',
                'mimeType': 'audio/eac3',
                'channelCount': 6,
                'channels': 6,
                'sampleRate': 48000,
                'isDefault': false,
                'isForced': false,
                'supported': true,
                'groupIndex': 1,
                'trackIndex': 0,
                'selected': false,
              },
            ],
            'subtitle': [
              {
                'id': 's_0',
                'title': 'Chinese Simplified',
                'language': 'chi',
                'codec': 'srt',
                'mimeType': 'application/x-subrip',
                'isDefault': true,
                'isForced': false,
                'supported': true,
                'selected': true,
              },
            ],
          });

          final backend = Media3PlaybackBackend(engine: engine);
          final snap = await backend.readTracks();
          expect(snap.identitiesById['a_0']?.channelLayout, '7.1');
          expect(snap.identitiesById['a_0']?.mimeType, 'audio/true-hd');
          expect(snap.identitiesById['a_0']?.isDefault, isTrue);

          final sessionController = PlaybackSessionController.forTarget(
            target: FiraPlaybackTarget.directFile('/movies/m.mkv'),
          );
          final trackCtrl = PlaybackTrackController(
            sessionController: sessionController,
            subtitleRegistry: ExternalSubtitleRegistry(),
          );

          final initialAudio = AudioTrack('a_0', 'Japanese TrueHD', 'jpn');
          final targetAudio = AudioTrack('a_1', 'English EAC3', 'eng');
          var activeTrack = Track(audio: initialAudio);
          var persistCount = 0;
          final failedResults = <TrackSelectionResult>[];

          // 1. track_not_found -> MUST NOT update activeTrack or persist preference!
          handlers['selectAudioTrack'] = (_) => <String, Object?>{
            'ok': false,
            'status': 'track_not_found',
            'trackId': 'a_99',
            'reason': 'No audio track with id a_99',
            'generation': 3,
          };
          final notFoundRes = await trackCtrl.selectAudioTrack(
            track: AudioTrack('a_99', 'Ghost', 'fr'),
            backend: backend,
            sessionGeneration: sessionController.generation,
            readActiveTrack: () => activeTrack,
            commitActiveTrack: (next) => activeTrack = next,
            onPersistPreference: () => persistCount++,
            onSelectionFailed: failedResults.add,
          );
          expect(notFoundRes.isSelected, isFalse);
          expect(notFoundRes.status, TrackSelectionStatus.trackNotFound);
          expect(activeTrack.audio.id, 'a_0');
          expect(persistCount, 0);
          expect(failedResults.length, 1);

          // 2. unsupported -> MUST NOT update activeTrack or persist!
          handlers['selectSubtitleTrack'] = (_) => <String, Object?>{
            'ok': false,
            'status': 'unsupported',
            'trackId': 's_pgs',
            'reason': 'PGS bitmap subtitle not supported',
            'generation': 3,
          };
          final unsupRes = await trackCtrl.selectSubtitleTrack(
            track: SubtitleTrack('s_pgs', 'PGS', 'en', codec: 'pgs'),
            backend: backend,
            sessionGeneration: sessionController.generation,
            readActiveTrack: () => activeTrack,
            commitActiveTrack: (next) => activeTrack = next,
            onPersistPreference: () => persistCount++,
            onSelectionFailed: failedResults.add,
          );
          expect(unsupRes.isSelected, isFalse);
          expect(unsupRes.status, TrackSelectionStatus.unsupported);
          expect(persistCount, 0);

          // 3. PlatformException -> NEVER swallowed as success!
          handlers['selectAudioTrack'] = (_) =>
              throw PlatformException(code: 'EXO_ERR', message: 'player busy');
          final errRes = await trackCtrl.selectAudioTrack(
            track: targetAudio,
            backend: backend,
            sessionGeneration: sessionController.generation,
            readActiveTrack: () => activeTrack,
            commitActiveTrack: (next) => activeTrack = next,
            onPersistPreference: () => persistCount++,
            onSelectionFailed: failedResults.add,
          );
          expect(errRes.isSelected, isFalse);
          expect(errRes.status, TrackSelectionStatus.backendRejected);
          expect(errRes.reason, contains('player busy'));
          expect(activeTrack.audio.id, 'a_0');
          expect(persistCount, 0);

          // 4. Confirmed selected -> updates activeTrack AND persists preference!
          handlers['selectAudioTrack'] = (_) => <String, Object?>{
            'ok': true,
            'status': 'selected',
            'trackId': 'a_1',
            'generation': 3,
          };
          final okRes = await trackCtrl.selectAudioTrack(
            track: targetAudio,
            backend: backend,
            sessionGeneration: sessionController.generation,
            readActiveTrack: () => activeTrack,
            commitActiveTrack: (next) => activeTrack = next,
            onPersistPreference: () => persistCount++,
            onSelectionFailed: failedResults.add,
          );
          expect(okRes.isSelected, isTrue);
          expect(okRes.status, TrackSelectionStatus.selected);
          expect(activeTrack.audio.id, 'a_1');
          expect(persistCount, 1);

          // Verify stable identity hints were forwarded on MethodChannel!
          final selectCallArgs = calls.last.arguments as Map;
          expect(selectCallArgs['id'], 'a_1');
          expect(selectCallArgs['mimeType'], 'audio/eac3');
          expect(selectCallArgs['channelCount'], 6);

          // Verify EventChannel trackSelectionConfirmed stream parses cleanly.
          final confirmed = <TrackSelectionResult>[];
          final sub = backend.trackSelectionConfirmations.listen(confirmed.add);
          engine.handleEventForTest({
            'type': 'trackSelectionConfirmed',
            'trackType': 'audio',
            'ok': true,
            'status': 'selected',
            'trackId': 'a_1',
            'requestedTrackId': 'a_1',
            'generation': 3,
          });
          await Future<void>.delayed(Duration.zero);
          expect(confirmed.length, 1);
          expect(confirmed.single.isSelected, isTrue);
          expect(confirmed.single.trackId, 'a_1');

          await sub.cancel();
          await backend.dispose();
          await engine.dispose();
          trackCtrl.dispose();
          sessionController.dispose();
        },
      );

      test(
        'LibmpvPlaybackBackend exercises full contract (lifecycle, selection errors, external sub mount, DSP/audio policy)',
        () async {
          final driver = _FakeLibmpvDriver(
            tracks: Tracks(
              audio: [
                AudioTrack.auto(),
                AudioTrack('1', 'Japanese', 'jpn', codec: 'flac'),
                AudioTrack('2', 'English', 'eng', codec: 'aac'),
              ],
              subtitle: [
                SubtitleTrack.auto(),
                SubtitleTrack.no(),
                SubtitleTrack('1', 'Chinese ASS', 'chi', codec: 'ass'),
              ],
            ),
          );
          final registry = ExternalSubtitleRegistry();
          final backend = LibmpvPlaybackBackend(
            driver: driver,
            subtitleRegistry: registry,
          );
          final events = <PlaybackLifecycleEvent>[];
          final sub = backend.lifecycleStates.listen(events.add);

          final openRes = await backend.open(
            const PlaybackOpenRequest(uri: '/movies/anime.mkv', generation: 1),
          );
          expect(openRes.accepted, isTrue);
          expect(backend.lifecycleState, PlaybackBackendLifecycleState.opening);

          backend.notifyPrepared();
          backend.notifyFirstFrame(width: 1920, height: 1080);
          backend.notifyPlaying(true);
          await Future<void>.delayed(Duration.zero);
          expect(
            events.map((e) => e.state).toList(),
            [
              PlaybackBackendLifecycleState.opening,
              PlaybackBackendLifecycleState.prepared,
              PlaybackBackendLifecycleState.firstFrame,
              PlaybackBackendLifecycleState.playing,
            ],
          );

          // Selecting missing audio track returns track_not_found.
          final missing = await backend.selectAudio(
            AudioTrack('99', 'Missing', 'de'),
          );
          expect(missing.status, TrackSelectionStatus.trackNotFound);
          expect(missing.isSelected, isFalse);

          // Selecting existing audio track returns selected.
          final found = await backend.selectAudio(
            AudioTrack('2', 'English', 'eng'),
          );
          expect(found.isSelected, isTrue);

          // Driver throw returns backend_rejected instead of swallowing!
          driver.throwOnSelectAudio = true;
          final rejected = await backend.selectAudio(
            AudioTrack('1', 'Japanese', 'jpn'),
          );
          expect(rejected.status, TrackSelectionStatus.backendRejected);
          expect(rejected.isSelected, isFalse);
          driver.throwOnSelectAudio = false;

          // Unsupported PGS decision returns unsupported.
          final pgsRes = await backend.selectSubtitle(
            SubtitleTrack('5', 'PGS', 'en', codec: 'hdmv_pgs_subtitle'),
            renderDecision: const FiraSubtitleRenderDecision(
              pipeline: FiraSubtitleRenderPipeline.none,
              enableMpvSubVisibility: false,
              enableFlutterTextOverlay: false,
              pgsUnsupportedWarning: true,
            ),
          );
          expect(pgsRes.status, TrackSelectionStatus.unsupported);

          // Mounting external subtitle marks ExternalSubtitleRegistry.
          final extRes = await backend.mountExternalSubtitle(
            uri: 'https://nas.local/subs/anime.zh.ass',
            title: 'Fansub ASS',
            language: 'zh',
          );
          expect(extRes.isSelected, isTrue);
          expect(
            registry.isRegistered('https://nas.local/subs/anime.zh.ass'),
            isTrue,
          );

          await backend.setVideoTransform(
            const PlaybackVideoTransformPolicy(zoom: 1.25),
          );
          await backend.setAudioPolicy(
            const PlaybackAudioPolicy(audioDelaySec: 0.15, subDelaySec: -0.25),
          );
          await backend.seek(const Duration(seconds: 42));
          await backend.setRate(1.5);
          await backend.setVolume(80);
          expect(driver.lastSeek, const Duration(seconds: 42));
          expect(driver.lastRate, 1.5);
          expect(driver.lastVolume, 80);
          expect(driver.lastVideoTransform?.zoom, 1.25);
          expect(driver.lastAudioPolicy?.audioDelaySec, 0.15);

          final tel = await backend.readTelemetry();
          expect(tel.videoCodec, 'hevc');

          await backend.dispose();
          await sub.cancel();
          expect(
            backend.lifecycleState,
            PlaybackBackendLifecycleState.disposing,
          );
        },
      );
    },
  );

  group('4. StableTrackIdentity cross-backend matching (Review #6 & Stage 3)', () {
    test(
      'audio semantic identity (language + codec + channels + title) beats shifted fallbackIndex',
      () {
        const target = StableTrackIdentity(
          kind: TrackMediaKind.audio,
          backendTrackId: 'a_0',
          language: 'jpn',
          codec: 'audio/true-hd',
          title: 'Japanese Atmos',
          channelLayout: '7.1',
          channelCount: 8,
          fallbackIndex: 0,
        );

        // On libmpv, indices shifted: English AAC is now index 0, Japanese TrueHD 7.1 is index 2!
        final libmpvCandidates = <AudioTrack>[
          AudioTrack.auto(),
          AudioTrack('1', 'English Stereo', 'eng', codec: 'aac', channelscount: 2),
          AudioTrack('2', 'Chinese Dub', 'chi', codec: 'ac3', channelscount: 6),
          AudioTrack('3', 'Japanese Atmos', 'ja', codec: 'truehd', channelscount: 8),
        ];

        final match = matchStableAudioTrackResult(libmpvCandidates, target);
        expect(match, isNotNull);
        expect(match!.track.id, '3');
        expect(match.usedFallbackIndex, isFalse);
        expect(match.score, greaterThan(150));
      },
    );

    test(
      'subtitle semantic identity distinguishes Forced vs Full dialogue and prioritizes externalUri',
      () {
        const forcedTarget = StableTrackIdentity(
          kind: TrackMediaKind.subtitle,
          language: 'en',
          codec: 'ass',
          title: 'English Signs & Songs (Forced)',
          isForced: true,
          fallbackIndex: 0,
        );
        final subCandidates = <SubtitleTrack>[
          SubtitleTrack.no(),
          SubtitleTrack('1', 'English Full Dialogue', 'eng', codec: 'srt'),
          SubtitleTrack('2', 'English Signs & Songs (Forced)', 'eng', codec: 'ass'),
          SubtitleTrack('3', 'Simplified Chinese', 'zh-CN', codec: 'ass'),
        ];

        final forcedMatch = matchStableSubtitleTrackResult(
          subCandidates,
          forcedTarget,
        );
        expect(forcedMatch, isNotNull);
        expect(forcedMatch!.track.id, '2');
        expect(forcedMatch.usedFallbackIndex, isFalse);

        // External URI exact/basename match beats shifted index.
        const extTarget = StableTrackIdentity(
          kind: TrackMediaKind.subtitle,
          language: 'zh-Hans',
          externalUri: 'https://nas.local/subs/ep01.chs.ass',
          fallbackIndex: 0,
        );
        final extCandidates = <SubtitleTrack>[
          SubtitleTrack('1', 'English', 'en', codec: 'srt'),
          SubtitleTrack('2', 'ep01.chs.ass', 'zh', codec: 'ass'),
        ];
        final extMatch = matchStableSubtitleTrackResult(
          extCandidates,
          extTarget,
        );
        expect(extMatch, isNotNull);
        expect(extMatch!.track.id, '2');
        expect(extMatch.usedFallbackIndex, isFalse);
      },
    );

    test('fallbackIndex is ONLY used as last resort when tracks lack distinguishing metadata', () {
      const bareTarget = StableTrackIdentity(
        kind: TrackMediaKind.audio,
        fallbackIndex: 1,
      );
      final untaggedCandidates = <AudioTrack>[
        AudioTrack('1', null, null),
        AudioTrack('2', null, null),
      ];
      final match = matchStableAudioTrackResult(untaggedCandidates, bareTarget);
      expect(match, isNotNull);
      expect(match!.track.id, '2');
      expect(match.usedFallbackIndex, isTrue);
    });

    test(
      'PlaybackTrackController preserves active tracks across reversed kernel-switch track lists',
      () {
        final sessionCtrl = PlaybackSessionController.forTarget(
          target: FiraPlaybackTarget.directFile('/movies/test.mkv'),
        );
        final trackCtrl = PlaybackTrackController(
          sessionController: sessionCtrl,
          subtitleRegistry: ExternalSubtitleRegistry(),
        );

        final media3Tracks = Tracks(
          video: [VideoTrack('v_0', 'HEVC', null)],
          audio: [
            AudioTrack('a_0', 'English', 'eng', codec: 'eac3', channelscount: 6),
            AudioTrack('a_1', 'Japanese', 'jpn', codec: 'truehd', channelscount: 8),
          ],
          subtitle: [
            SubtitleTrack('s_0', 'English', 'eng', codec: 'srt'),
            SubtitleTrack('s_1', 'Chinese Fansub', 'chi', codec: 'ass'),
          ],
        );
        final active = Track(
          audio: media3Tracks.audio[1],
          subtitle: media3Tracks.subtitle[1],
        );

        final handoff = trackCtrl.captureHandoffIdentities(
          activeTrack: active,
          availableTracks: media3Tracks,
        );
        trackCtrl.setPendingPostSwitchIdentities(
          audio: handoff.audioIdentity,
          subtitle: handoff.subtitleIdentity,
          suppressAutoPreferenceRestore: true,
        );

        // Reversed order on libmpv with numeric IDs!
        final libmpvTracks = Tracks(
          video: [VideoTrack('1', 'HEVC', null)],
          audio: [
            AudioTrack('1', 'Japanese', 'ja', codec: 'truehd', channelscount: 8),
            AudioTrack('2', 'English', 'en', codec: 'eac3', channelscount: 6),
          ],
          subtitle: [
            SubtitleTrack('1', 'Chinese Fansub', 'zh-cn', codec: 'ass'),
            SubtitleTrack('2', 'English', 'en', codec: 'srt'),
          ],
        );
        final matched = trackCtrl.consumePostSwitchMatches(libmpvTracks);
        expect(matched.audio?.id, '1');
        expect(matched.subtitle?.id, '1');

        trackCtrl.dispose();
        sessionCtrl.dispose();
      },
    );
  });

  group('5. Direct Mode PlaybackDeliveryContext preservation (Reviews #4 & #8)', () {
    test(
      'FiraDirectPlaybackSession.toPlaybackTarget() preserves deliveryMode, playSessionId, mediaSourceId, sourceKind, canTranscode & proxyCredentialToken',
      () {
        const directSession = FiraDirectPlaybackSession(
          sourceId: 7,
          remoteId: 'item-abc-123',
          itemUid: 'direct:jellyfin:7:item-abc-123',
          title: 'Blade Runner 2049',
          uri: 'http://127.0.0.1:41234/stream/cred-token-99?token=cred-token-99',
          viaProxy: true,
          container: 'mkv',
          sizeBytes: 50000000000,
          resumePositionMs: 60000,
          durationMs: 9800000,
          deliveryMode: 'hls_transcode',
          playSessionId: 'ps-8842',
          mediaSourceId: 'ms-4410',
        );

        final target = directSession.toPlaybackTarget();
        final ctx = target.deliveryContext;
        expect(ctx, isNotNull);
        expect(ctx!.isExplicit, isTrue);
        expect(ctx.isLegacyUriInferred, isFalse);
        expect(ctx.deliveryMode, 'hls_transcode');
        expect(ctx.sourceKind, 'jellyfin');
        expect(ctx.playSessionId, 'ps-8842');
        expect(ctx.mediaSourceId, 'ms-4410');
        expect(ctx.sourceId, 7);
        expect(ctx.remoteId, 'item-abc-123');
        expect(ctx.canTranscode, isTrue);
        expect(ctx.viaProxy, isTrue);
        expect(ctx.proxyCredentialToken, 'cred-token-99');
        expect(ctx.releasableProxyUri, directSession.uri);

        // PlaybackSession.initial hydrates deliveryContext and streamInfo directly.
        final session = PlaybackSession.initial(target: target);
        expect(session.deliveryContext, ctx);
        expect(session.streamInfo, isNotNull);
        expect(session.streamInfo!.deliveryMode, 'hls_transcode');
        expect(session.streamInfo!.playSessionId, 'ps-8842');
        expect(session.streamInfo!.mediaSourceId, 'ms-4410');
        expect(session.streamInfo!.transcodable, isTrue);
        expect(session.streamInfo!.isLegacyUriInferred, isFalse);
      },
    );

    test(
      'resolvePlaybackStreamInfo uses explicit PlaybackDeliveryContext WITHOUT Rust URI lookup and falls back ONLY on legacy targets',
      () async {
        final core = _RecordingCoreService(
          settings: {
            kPlaybackInfoQueryPrefix: jsonEncode({
              'uri': 'http://127.0.0.1:41234/stream/legacy-tok',
              'transcodable': true,
              'delivery_mode': 'direct_play',
              'source_kind': 'emby',
              'play_session_id': 'legacy-ps-1',
            }),
          },
        );

        // Case A: Explicit Direct Mode target -> ZERO Rust URI inference queries!
        const directSession = FiraDirectPlaybackSession(
          sourceId: 3,
          remoteId: 'rem-9',
          itemUid: 'direct:jellyfin:3:rem-9',
          title: 'Interstellar',
          uri: 'http://127.0.0.1:41234/stream/direct-tok',
          viaProxy: true,
          deliveryMode: 'direct_play',
          playSessionId: 'ps-direct-9',
          mediaSourceId: 'ms-direct-9',
        );
        final explicitTarget = directSession.toPlaybackTarget();
        final explicitInfo = await resolvePlaybackStreamInfo(
          core: core,
          target: explicitTarget,
        );
        expect(core.queriedKeys, isEmpty);
        expect(explicitInfo.deliveryMode, 'direct_play');
        expect(explicitInfo.sourceKind, 'jellyfin');
        expect(explicitInfo.playSessionId, 'ps-direct-9');
        expect(explicitInfo.mediaSourceId, 'ms-direct-9');
        expect(explicitInfo.transcodable, isTrue);
        expect(explicitInfo.isLegacyUriInferred, isFalse);

        // Case B: Legacy target without deliveryContext -> falls back to Rust URI query.
        const legacyTarget = FiraPlaybackTarget(
          itemId: 10,
          itemUid: 'item:10',
          title: 'Legacy Stream',
          uri: 'http://127.0.0.1:41234/stream/legacy-tok',
          viaProxy: true,
          container: 'mkv',
          sizeBytes: 100,
          resumePositionMs: 0,
          durationMs: 1000,
        );
        final legacyInfo = await resolvePlaybackStreamInfo(
          core: core,
          target: legacyTarget,
        );
        expect(core.queriedKeys.length, 1);
        expect(core.queriedKeys.single, startsWith(kPlaybackInfoQueryPrefix));
        expect(legacyInfo.playSessionId, 'legacy-ps-1');
        expect(legacyInfo.sourceKind, 'emby');
      },
    );

    test(
      'renegotiatePlaybackQuality & executePlayerQualitySwitch forward and preserve PlaybackDeliveryContext with atomic rollback',
      () async {
        final core = _RecordingCoreService(
          settings: {
            kPlaybackRenegotiateQueryPrefix: jsonEncode({
              'uri': 'http://127.0.0.1:41234/hls/1080p/index.m3u8',
              'transcodable': true,
              'delivery_mode': 'hls_transcode',
              'requested_max_height': 1080,
            }),
          },
        );
        const delivery = PlaybackDeliveryContext(
          deliveryMode: 'direct_play',
          sourceKind: 'jellyfin',
          playSessionId: 'ps-qual-1',
          mediaSourceId: 'ms-qual-1',
          sourceId: 5,
          remoteId: 'rem-5',
          canTranscode: true,
          viaProxy: true,
          proxyCredentialToken: 'tok-abc',
          proxyStreamUri: 'http://127.0.0.1:41234/stream/tok-abc',
        );

        final negotiated = await renegotiatePlaybackQuality(
          core: core,
          uri: delivery.proxyStreamUri!,
          preset: PlayerQualityPreset.p1080,
          deliveryContext: delivery,
        );
        expect(negotiated, isNotNull);
        expect(negotiated!.playSessionId, 'ps-qual-1');
        expect(negotiated.mediaSourceId, 'ms-qual-1');
        expect(negotiated.sourceKind, 'jellyfin');
        expect(negotiated.proxyCredentialToken, 'tok-abc');
        expect(negotiated.isLegacyUriInferred, isFalse);

        // Verify query payload carried explicit deliveryContext fields.
        final rawPayload = core.queriedKeys.single
            .substring(kPlaybackRenegotiateQueryPrefix.length);
        final decoded = jsonDecode(rawPayload) as Map<String, dynamic>;
        expect(decoded['play_session_id'], 'ps-qual-1');
        expect(decoded['media_source_id'], 'ms-qual-1');
        expect(decoded['source_kind'], 'jellyfin');
        expect(decoded['proxy_credential_token'], 'tok-abc');

        // Atomic rollback on reopen failure keeps original context & preset.
        final rollbackRes = await executePlayerQualitySwitch(
          currentPreset: PlayerQualityPreset.original,
          requestedPreset: PlayerQualityPreset.p1080,
          currentUri: delivery.proxyStreamUri!,
          currentStreamInfo: null,
          currentDeliveryContext: delivery,
          resumePosition: const Duration(seconds: 30),
          shouldResumePlayback: true,
          renegotiate: (_, _) async => negotiated,
          openStream: ({required uri, required startPosition, required autoPlay}) async =>
              false,
        );
        expect(rollbackRes.succeeded, isFalse);
        expect(rollbackRes.activePreset, PlayerQualityPreset.original);
        expect(rollbackRes.deliveryContext, delivery);

        // Success commits updated deliveryContext while preserving session IDs.
        final successRes = await executePlayerQualitySwitch(
          currentPreset: PlayerQualityPreset.original,
          requestedPreset: PlayerQualityPreset.p1080,
          currentUri: delivery.proxyStreamUri!,
          currentStreamInfo: null,
          currentDeliveryContext: delivery,
          resumePosition: const Duration(seconds: 30),
          shouldResumePlayback: true,
          renegotiate: (_, _) async => negotiated,
          openStream: ({required uri, required startPosition, required autoPlay}) async =>
              true,
        );
        expect(successRes.succeeded, isTrue);
        expect(successRes.activePreset, PlayerQualityPreset.p1080);
        expect(successRes.deliveryContext?.deliveryMode, 'hls_transcode');
        expect(successRes.deliveryContext?.playSessionId, 'ps-qual-1');
        expect(successRes.deliveryContext?.mediaSourceId, 'ms-qual-1');
        expect(successRes.deliveryContext?.sourceId, 5);
        expect(successRes.deliveryContext?.remoteId, 'rem-5');
      },
    );
  });
}
