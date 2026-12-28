import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_video_dsp.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/platform/file_drop.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P0: MpvStreamRecorder dispose safety & error handling', () {
    test('stop() followed synchronously by dispose() flushes stream-record="" without throwing', () async {
      final calls = <(String, String)>[];
      final stopGate = Completer<void>();
      final tmpDir = await Directory.systemTemp.createTemp('fira_rec_dispose_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final recorder = MpvStreamRecorder(
        documentsDirResolver: () async => tmpDir,
        setPropertyOverride: (key, value) async {
          calls.add((key, value));
          if (value.isEmpty) {
            await stopGate.future;
          }
        },
      );

      var listenerCalls = 0;
      recorder.addListener(() => listenerCalls++);

      final startRes = await recorder.toggle(null, title: 'Dune 4K', container: 'mkv');
      expect(startRes.started, isTrue);
      expect(startRes.path, isNotNull);
      expect(recorder.isRecording, isTrue);
      expect(listenerCalls, 1);

      // Simulate _disposeV042Session: unawaited(stop) then synchronous dispose()
      final stopFuture = recorder.stop(null);
      expect(recorder.isRecording, isFalse);
      recorder.dispose();
      expect(recorder.isDisposed, isTrue);

      // Complete the pending native flush after dispose: must not throw notifyListeners()!
      stopGate.complete();
      final savedPath = await stopFuture;
      expect(savedPath, startRes.path);
      expect(listenerCalls, 1);
      expect(calls.length, 2);
      expect(calls.last, ('stream-record', ''));

      // Starting after dispose safely returns null.
      expect(await recorder.start(null, title: 'After Dispose'), isNull);
    });

    test('start() interrupted by dispose() rolls back stream-record="" without notifying', () async {
      final calls = <(String, String)>[];
      final writeStarted = Completer<void>();
      final startGate = Completer<void>();
      final tmpDir = await Directory.systemTemp.createTemp('fira_rec_abort_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final recorder = MpvStreamRecorder(
        documentsDirResolver: () async => tmpDir,
        setPropertyOverride: (key, value) async {
          calls.add((key, value));
          if (value.isNotEmpty) {
            writeStarted.complete();
            await startGate.future;
          }
        },
      );

      final startFuture = recorder.start(null, title: 'InFlight', container: 'mp4');
      await writeStarted.future;
      recorder.dispose();
      startGate.complete();

      expect(await startFuture, isNull);
      expect(calls.last, ('stream-record', ''));
    });

    test('toggle() reports (started: false, path: null) when stream-record fails', () async {
      final tmpDir = await Directory.systemTemp.createTemp('fira_rec_err_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final recorder = MpvStreamRecorder(
        documentsDirResolver: () async => tmpDir,
        setPropertyOverride: (_, _) async {
          throw StateError('mpv property unavailable');
        },
      );
      addTearDown(recorder.dispose);

      final res = await recorder.toggle(null, title: 'Broken', container: 'mkv');
      expect(res.started, isFalse);
      expect(res.path, isNull);
      expect(recorder.isRecording, isFalse);
    });
  });

  group('P0: Android ACTION_VIEW & content:// FileDropListener support', () {
    test('classifyDroppedPaths routes extensionless content:// URIs cleanly', () {
      final payload = classifyDroppedPaths(
        const <String>[
          'content://com.android.providers.media.documents/document/video%3A9421',
          'content://com.example.files/subs/movie.zh.srt',
          'content://com.example.files/playlists/anime.m3u8',
          'content://com.example.files/audio/album.cue',
        ],
        isDirectory: (_) => false,
      );

      expect(payload.videoFiles, <String>[
        'content://com.android.providers.media.documents/document/video%3A9421',
      ]);
      expect(payload.subtitleFiles, <String>[
        'content://com.example.files/subs/movie.zh.srt',
      ]);
      expect(payload.playlistFiles, <String>[
        'content://com.example.files/playlists/anime.m3u8',
      ]);
    });

    test('FileDropListener attaches on Android and pulls initial ACTION_VIEW files', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('dev.fira.player/file_drop_android_test');
      var getInitialFilesCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == FileDropListener.getInitialFilesMethod) {
          getInitialFilesCalls++;
          return <String>[
            'content://media/external/video/media/77',
          ];
        }
        return null;
      });

      final listener = FileDropListener.forTesting(channel);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        await listener.dispose();
        debugDefaultTargetPlatformOverride = null;
      });

      final received = <FiraDroppedPayload>[];
      final sub = listener.listen(received.add);
      addTearDown(sub.cancel);

      // Allow async getInitialFiles microtask to complete.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(getInitialFilesCalls, 1);
      expect(received, hasLength(1));
      expect(
        received.first.videoFiles,
        <String>['content://media/external/video/media/77'],
      );

      // Simulate onNewIntent forwarding while app is already running.
      await listener.handleMethodCall(
        const MethodCall(
          FileDropListener.onFilesDroppedMethod,
          <String>['content://com.android.externalstorage.documents/document/primary%3AMovies%2Ffilm'],
        ),
      );
      expect(received, hasLength(2));
      expect(
        received.last.videoFiles.single,
        'content://com.android.externalstorage.documents/document/primary%3AMovies%2Ffilm',
      );
    });
  });

  group('C1: FiraProxyDiagnostics parsing & VideoPlayerStatsHud rendering', () {
    test('FiraProxyDiagnostics.tryFromJson parses full Rust snapshot and rejects malformed input', () {
      expect(FiraProxyDiagnostics.tryFromJson(null), isNull);
      expect(FiraProxyDiagnostics.tryFromJson(''), isNull);
      expect(FiraProxyDiagnostics.tryFromJson('not-json'), isNull);

      final raw = jsonEncode(<String, Object?>{
        'active_tokens': 2,
        'max_tokens': 64,
        'evicted_tokens': 1,
        'cache_hits': 19,
        'cache_misses': 1,
        'cache_hit_rate_pct': 95.0,
        'cache_weighted_bytes': 2 * 1024 * 1024,
        'cache_capacity_bytes': 32 * 1024 * 1024,
        'bytes_served': 64 * 1024 * 1024,
        'read_errors': 0,
        'failover_index': 1,
        'stream_backing': 'concat',
      });
      final diag = FiraProxyDiagnostics.tryFromJson(raw);
      expect(diag, isNotNull);
      expect(diag!.activeTokens, 2);
      expect(diag.maxTokens, 64);
      expect(diag.cacheHitRatePct, 95.0);
      expect(diag.failoverIndex, 1);
      expect(diag.streamBacking, 'concat');

      final en = diag.formatSummary(zh: false);
      expect(en, contains('CONCAT'));
      expect(en, contains('Hit 95.0%'));
      expect(en, contains('2/64 tok'));
      expect(en, contains('Node #2'));

      final zh = diag.formatSummary(zh: true);
      expect(zh, contains('命中 95.0%'));
      expect(zh, contains('节点 #2'));
    });

    testWidgets('VideoPlayerStatsHud displays compact Proxy Diagnostics row when provided', (
      tester,
    ) async {
      const diag = FiraProxyDiagnostics(
        activeTokens: 1,
        maxTokens: 64,
        evictedTokens: 0,
        cacheHits: 12,
        cacheMisses: 4,
        cacheHitRatePct: 75.0,
        cacheWeightedBytes: 4 * 1024 * 1024,
        cacheCapacityBytes: 32 * 1024 * 1024,
        bytesServed: 128 * 1024 * 1024,
        readErrors: 0,
        failoverIndex: 0,
        streamBacking: 'concat',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          locale: const Locale('en'),
          home: const Scaffold(
            body: VideoPlayerStatsHud(
              viaProxy: true,
              container: 'm2ts',
              fileSizeBytes: 25 * 1024 * 1024 * 1024,
              speed: 1.0,
              volume: 100.0,
              position: Duration(minutes: 10),
              duration: Duration(hours: 2),
              buffer: Duration(minutes: 10, seconds: 20),
              proxyDiagnostics: diag,
            ),
          ),
        ),
      );

      expect(find.text('Proxy'), findsOneWidget);
      expect(find.textContaining('CONCAT · Hit 75.0%'), findsOneWidget);
      expect(find.textContaining('1/64 tok'), findsOneWidget);
    });
  });

  group('P1/P2: Player audio channel & video pan parity', () {
    test('composeMpvAudioFilter preserves audio enhance filters alongside channelMode', () {
      const enhance = PlayerAudioEnhanceState(
        gainPercent: 130.0,
        nightModeDrc: true,
        voiceBoost: true,
      );
      final af = MpvProControls.composeMpvAudioFilter(
        enhance,
        includeLoudnorm: true,
        channelMode: FiraAudioChannelMode.reverseStereo,
      );
      expect(af, contains('loudnorm'));
      expect(af, contains('dynaudnorm'));
      expect(af, contains('acompressor'));
      expect(af, contains('pan=stereo|c0=c1|c1=c0'));

      final leftAf = MpvProControls.composeMpvAudioFilter(
        enhance,
        channelMode: FiraAudioChannelMode.leftOnly,
      );
      expect(leftAf, contains('pan=stereo|c0=c0|c1=c0'));
    });

    test('FiraVideoPanState resets cleanly to centered (0, 0) when zoom returns to 1.0', () {
      const panned = FiraVideoPanState(panX: 0.25, panY: -0.18);
      expect(panned.isCentered, isFalse);
      final reset = panned.clampedForZoom(1.0);
      expect(reset.isCentered, isTrue);
      expect(reset.panX, 0.0);
      expect(reset.panY, 0.0);
      expect(reset.toMpvProperties(), {'video-pan-x': '0', 'video-pan-y': '0'});
    });
  });
}
