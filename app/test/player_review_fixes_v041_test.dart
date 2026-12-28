import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/player_cinema_drawers.dart';
import 'package:fira_player/src/features/player/player_engine_types.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlaybackQueryCore extends FiraCoreService {
  _FakePlaybackQueryCore({this.onGetSetting});

  final Future<String?> Function(String key)? onGetSetting;
  final List<String> queriedKeys = <String>[];

  @override
  Future<String?> getSetting(String key) async {
    queriedKeys.add(key);
    final handler = onGetSetting;
    if (handler != null) return handler(key);
    return null;
  }
}

Widget _wrapTestApp(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue #19 — Backend switch preserves playback intent', () {
    test('resolveBackendSwitchAutoPlay preserves paused, playing, and buffering states', () {
      // Manually paused must stay paused regardless of widget.autoPlay=true.
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: false,
          isBuffering: false,
          desiredPlaying: false,
        ),
        isFalse,
      );
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: false,
          isBuffering: false,
          desiredPlaying: true,
        ),
        isFalse,
      );

      // Actively playing resumes playing.
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: true,
          isBuffering: false,
          desiredPlaying: true,
        ),
        isTrue,
      );

      // Buffering while actively playing (ExoPlayer STATE_BUFFERING with playWhenReady=true) resumes.
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: false,
          isBuffering: true,
          desiredPlaying: true,
        ),
        isTrue,
      );

      // Buffering without explicit intent defaults to resume.
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: false,
          isBuffering: true,
        ),
        isTrue,
      );

      // Buffering while manually paused (e.g. seeking while paused) stays paused.
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: false,
          isBuffering: true,
          desiredPlaying: false,
        ),
        isFalse,
      );
    });

    test('AndroidMedia3Engine tracks playWhenReady across open, pause, play, and buffering events', () async {
      const methodChannel = MethodChannel('dev.fira.player/media3_issue19_test');
      const eventChannel = EventChannel('dev.fira.player/media3_issue19_events');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            calls.add(call);
            if (call.method == 'initialize' || call.method == 'open') return true;
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_issue19_events'),
            (call) async => null,
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('dev.fira.player/media3_issue19_events'),
              null,
            );
      });

      final engine = AndroidMedia3Engine(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
      );
      addTearDown(engine.dispose);
      await engine.initialize();

      final pwrEvents = <bool>[];
      final sub = engine.playWhenReadyStream.listen(pwrEvents.add);
      addTearDown(sub.cancel);

      // Opening paused sets playWhenReady=false and forwards autoPlay=false.
      expect(
        await engine.open(
          uri: 'http://127.0.0.1:9999/stream/movie.mkv',
          autoPlay: false,
          cacheEnabled: false,
        ),
        isTrue,
      );
      expect((calls.last.arguments as Map)['autoPlay'], isFalse);
      expect(engine.playWhenReady, isFalse);

      // Native buffering event while paused preserves playWhenReady=false.
      engine.handleEventForTest({
        'type': 'state',
        'playing': false,
        'playWhenReady': false,
        'buffering': true,
        'completed': false,
      });
      expect(engine.playing, isFalse);
      expect(engine.playWhenReady, isFalse);

      // Playing -> buffering preserves playWhenReady=true.
      engine.handleEventForTest({
        'type': 'state',
        'playing': true,
        'playWhenReady': true,
        'buffering': false,
        'completed': false,
      });
      expect(engine.playing, isTrue);
      expect(engine.playWhenReady, isTrue);

      engine.handleEventForTest({
        'type': 'state',
        'playing': false,
        'playWhenReady': true,
        'buffering': true,
        'completed': false,
      });
      expect(engine.playing, isFalse);
      expect(engine.playWhenReady, isTrue);

      // Fallback switch captured during buffering while playWhenReady=true resumes.
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: engine.playing,
          isBuffering: true,
          desiredPlaying: engine.playWhenReady,
        ),
        isTrue,
      );

      // Explicit pause transitions playWhenReady=false.
      await engine.pause();
      expect(engine.playWhenReady, isFalse);
      expect(
        resolveBackendSwitchAutoPlay(
          isPlaying: false,
          isBuffering: false,
          desiredPlaying: engine.playWhenReady,
        ),
        isFalse,
      );
    });

    test('switch-failure fallback preserves captured paused/playing intent (no widget.autoPlay override)', () {
      // Simulate libmpv -> Media3 switch failure while manually paused:
      // even though widget.autoPlay == true and _player.pause() runs before Media3 open,
      // both Media3 attempt and libmpv fallback receive shouldResume == false.
      bool simulateFallbackAutoPlay({
        required bool isPlayingBeforeSwitch,
        required bool isBufferingBeforeSwitch,
        required bool desiredPlayingBeforeSwitch,
        required bool media3InitSucceeds,
      }) {
        final shouldResume = resolveBackendSwitchAutoPlay(
          isPlaying: isPlayingBeforeSwitch,
          isBuffering: isBufferingBeforeSwitch,
          desiredPlaying: desiredPlayingBeforeSwitch,
        );
        if (media3InitSucceeds) return shouldResume;
        // Fallback path re-opens libmpv with the exact same captured intent.
        return shouldResume;
      }

      expect(
        simulateFallbackAutoPlay(
          isPlayingBeforeSwitch: false,
          isBufferingBeforeSwitch: false,
          desiredPlayingBeforeSwitch: false,
          media3InitSucceeds: false,
        ),
        isFalse,
      );
      expect(
        simulateFallbackAutoPlay(
          isPlayingBeforeSwitch: true,
          isBufferingBeforeSwitch: false,
          desiredPlayingBeforeSwitch: true,
          media3InitSucceeds: false,
        ),
        isTrue,
      );
      expect(
        simulateFallbackAutoPlay(
          isPlayingBeforeSwitch: false,
          isBufferingBeforeSwitch: true,
          desiredPlayingBeforeSwitch: true,
          media3InitSucceeds: false,
        ),
        isTrue,
      );

      // Guard against regression in native backend switch file.
      final backendSrc = File(
        'lib/src/features/player/video_player_page_native_backend.dart',
      ).readAsStringSync();
      expect(backendSrc, isNot(contains('wasPlaying || widget.autoPlay')));
      expect(backendSrc, contains('resolveBackendSwitchAutoPlay'));
    });
  });

  group('Issue #20 — Media3 applies pre-selected embedded tracks once and preserves user edits', () {
    final validTracks = Tracks(
      video: [VideoTrack.auto(), VideoTrack.no(), const VideoTrack('v_1', 'HEVC', null)],
      audio: [
        AudioTrack.auto(),
        AudioTrack.no(),
        const AudioTrack('a_1', 'English 5.1', 'eng', codec: 'ac3'),
        const AudioTrack('a_2', 'Japanese Stereo', 'jpn', codec: 'aac'),
      ],
      subtitle: [
        SubtitleTrack.auto(),
        SubtitleTrack.no(),
        const SubtitleTrack('s_1', 'English SRT', 'eng', codec: 'subrip'),
        const SubtitleTrack('s_2', 'Chinese SRT', 'chi', codec: 'subrip'),
      ],
    );

    test('applies pre-selected audio #2 (index 1) exactly once on first valid tracks event', () {
      final applier = Media3InitialTrackApplier(initialAudioIndex: 1);

      // Empty/synthetic-only tracks event does not consume the pending selection.
      final emptyRes = applier.resolvePendingForTracks(
        Tracks(audio: [AudioTrack.auto(), AudioTrack.no()]),
      );
      expect(emptyRes.audio, isNull);
      expect(applier.isAudioPending, isTrue);

      // First valid tracks event selects audio #2 (a_2).
      final first = applier.resolvePendingForTracks(validTracks);
      expect(first.audio?.id, 'a_2');
      expect(first.subtitle, isNull);
      expect(applier.isAudioPending, isFalse);

      // Subsequent track refresh event must NOT re-apply or override.
      final refresh = applier.resolvePendingForTracks(validTracks);
      expect(refresh.audio, isNull);
      expect(refresh.subtitle, isNull);
    });

    test('applies pre-selected embedded subtitle exactly once on first valid tracks event', () {
      final applier = Media3InitialTrackApplier(initialSubtitleIndex: 1);

      final first = applier.resolvePendingForTracks(validTracks);
      expect(first.audio, isNull);
      expect(first.subtitle?.id, 's_2');
      expect(applier.isSubtitlePending, isFalse);

      final refresh = applier.resolvePendingForTracks(validTracks);
      expect(refresh.subtitle, isNull);
    });

    test('applies explicit subtitle-off (-1) once even when Media3 auto-selected a subtitle', () {
      final applier = Media3InitialTrackApplier(initialSubtitleIndex: -1);

      final first = applier.resolvePendingForTracks(validTracks);
      expect(first.subtitle, isNotNull);
      expect(first.subtitle!.id, 'no');
      expect(applier.isSubtitlePending, isFalse);

      // Even if user later enables a subtitle and Media3 emits a refresh, off is NOT re-applied.
      final refresh = applier.resolvePendingForTracks(validTracks);
      expect(refresh.subtitle, isNull);
    });

    test('user changing tracks mid-playback is preserved across subsequent track refresh events', () {
      final applier = Media3InitialTrackApplier(
        initialAudioIndex: 1,
        initialSubtitleIndex: 1,
      );

      // Initial open applies audio #2 and subtitle #2.
      final initial = applier.resolvePendingForTracks(validTracks);
      expect(initial.audio?.id, 'a_2');
      expect(initial.subtitle?.id, 's_2');

      // User manually changes audio to a_1 and turns subtitles off mid-playback.
      applier.markUserAudioChanged();
      applier.markUserSubtitleChanged();

      // Media3 emits another track snapshot after seek / adaptive switch.
      final afterUserChange = applier.resolvePendingForTracks(validTracks);
      expect(afterUserChange.audio, isNull);
      expect(afterUserChange.subtitle, isNull);

      // If user changes tracks before a delayed subtitle event arrives, initial is suppressed.
      final delayedApplier = Media3InitialTrackApplier(
        initialAudioIndex: 1,
        initialSubtitleIndex: 0,
      );
      delayedApplier.markUserAudioChanged();
      delayedApplier.markUserSubtitleChanged();
      final suppressed = delayedApplier.resolvePendingForTracks(validTracks);
      expect(suppressed.audio, isNull);
      expect(suppressed.subtitle, isNull);
    });

    test('AndroidMedia3Engine.open forwards initialAudioIndex and initialSubtitleIndex over MethodChannel', () async {
      const methodChannel = MethodChannel('dev.fira.player/media3_issue20_test');
      const eventChannel = EventChannel('dev.fira.player/media3_issue20_events');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (call) async {
            calls.add(call);
            if (call.method == 'initialize' || call.method == 'open') return true;
            return null;
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('dev.fira.player/media3_issue20_events'),
            (call) async => null,
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('dev.fira.player/media3_issue20_events'),
              null,
            );
      });

      final engine = AndroidMedia3Engine(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
      );
      addTearDown(engine.dispose);
      await engine.initialize();

      await engine.open(
        uri: 'http://127.0.0.1:9999/stream/movie.mkv',
        cacheEnabled: false,
        initialAudioIndex: 1,
        initialSubtitleIndex: -1,
      );
      final openArgs = calls.last.arguments as Map;
      expect(openArgs['initialAudioIndex'], 1);
      expect(openArgs['initialSubtitleIndex'], -1);

      // Verify Kotlin controller handles initialAudioIndex, initialSubtitleIndex, and playWhenReady.
      final ktSrc = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/FiraMedia3Controller.kt',
      ).readAsStringSync();
      expect(ktSrc, contains('initialAudioIndex'));
      expect(ktSrc, contains('initialSubtitleIndex'));
      expect(ktSrc, contains('applyPendingInitialTrackSelection'));
      expect(ktSrc, contains('onPlayWhenReadyChanged'));
      expect(ktSrc, contains('"playWhenReady"'));
    });
  });

  group('Issue #9 (Flutter) — Quality re-negotiation, rollback, local hiding & playback stats', () {
    const initialInfo = FiraPlaybackStreamInfo(
      uri: 'http://127.0.0.1:12345/stream/tok1/video.mkv',
      transcodable: true,
      deliveryMode: 'direct_play',
      sourceKind: 'jellyfin',
      container: 'mkv',
      versionLabel: 'Movie.2024.4K.Remux.mkv',
      sourceBitrateBps: 24000000,
      actualBitrateBps: 24000000,
    );

    const transcoded720Info = FiraPlaybackStreamInfo(
      uri: 'http://127.0.0.1:12345/stream/tok2/master.m3u8',
      transcodable: true,
      deliveryMode: 'hls_transcode',
      sourceKind: 'jellyfin',
      container: 'm3u8',
      versionLabel: 'Movie.2024.4K.Remux.mkv',
      sourceBitrateBps: 24000000,
      requestedBitrateBps: 4000000,
      actualBitrateBps: 3800000,
      requestedMaxHeight: 720,
    );

    test('queryPlaybackStreamInfo & renegotiatePlaybackQuality honor Rust __fira_query__ contract', () async {
      final core = _FakePlaybackQueryCore(
        onGetSetting: (key) async {
          if (key.startsWith(kPlaybackInfoQueryPrefix)) {
            return jsonEncode({
              'uri': initialInfo.uri,
              'transcodable': true,
              'delivery_mode': 'direct_play',
              'source_kind': 'jellyfin',
              'container': 'mkv',
              'version_label': 'Movie.2024.4K.Remux.mkv',
              'source_bitrate_bps': 24000000,
              'requested_bitrate_bps': null,
              'actual_bitrate_bps': 24000000,
              'requested_max_height': null,
            });
          }
          if (key.startsWith(kPlaybackRenegotiateQueryPrefix)) {
            final req = jsonDecode(
              key.substring(kPlaybackRenegotiateQueryPrefix.length),
            ) as Map<String, dynamic>;
            expect(req['uri'], initialInfo.uri);
            expect(req['max_bitrate_bps'], 4000000);
            expect(req['max_height'], 720);
            return jsonEncode({
              'uri': transcoded720Info.uri,
              'transcodable': true,
              'delivery_mode': 'hls_transcode',
              'source_kind': 'jellyfin',
              'container': 'm3u8',
              'version_label': 'Movie.2024.4K.Remux.mkv',
              'source_bitrate_bps': 24000000,
              'requested_bitrate_bps': 4000000,
              'actual_bitrate_bps': 3800000,
              'requested_max_height': 720,
            });
          }
          return null;
        },
      );

      final info = await queryPlaybackStreamInfo(core: core, uri: initialInfo.uri);
      expect(info, isNotNull);
      expect(info!.transcodable, isTrue);
      expect(info.deliveryMode, 'direct_play');
      expect(info.versionLabel, 'Movie.2024.4K.Remux.mkv');

      final switched = await renegotiatePlaybackQuality(
        core: core,
        uri: initialInfo.uri,
        preset: PlayerQualityPreset.p720,
      );
      expect(switched, isNotNull);
      expect(switched!.uri, transcoded720Info.uri);
      expect(switched.isTranscoding, isTrue);
      expect(switched.requestedBitrateBps, 4000000);
      expect(switched.actualBitrateBps, 3800000);
    });

    test('executePlayerQualitySwitch re-negotiates URL and preserves pause state & exact position', () async {
      String? openedUri;
      Duration? openedStart;
      bool? openedAutoPlay;

      final pausedSwitch = await executePlayerQualitySwitch(
        currentPreset: PlayerQualityPreset.original,
        requestedPreset: PlayerQualityPreset.p720,
        currentUri: initialInfo.uri,
        currentStreamInfo: initialInfo,
        resumePosition: const Duration(minutes: 5, seconds: 12),
        shouldResumePlayback: false,
        renegotiate: (uri, preset) async {
          expect(uri, initialInfo.uri);
          expect(preset, PlayerQualityPreset.p720);
          return transcoded720Info;
        },
        openStream: ({required uri, required startPosition, required autoPlay}) async {
          openedUri = uri;
          openedStart = startPosition;
          openedAutoPlay = autoPlay;
          return true;
        },
      );

      expect(pausedSwitch.succeeded, isTrue);
      expect(pausedSwitch.activePreset, PlayerQualityPreset.p720);
      expect(pausedSwitch.activeUri, transcoded720Info.uri);
      expect(pausedSwitch.streamInfo?.isTranscoding, isTrue);
      expect(openedUri, transcoded720Info.uri);
      expect(openedStart, const Duration(minutes: 5, seconds: 12));
      expect(openedAutoPlay, isFalse);
    });

    test('executePlayerQualitySwitch rolls back active preset & URI on renegotiate or open failure', () async {
      var openCalls = 0;
      final renegotiateFailed = await executePlayerQualitySwitch(
        currentPreset: PlayerQualityPreset.original,
        requestedPreset: PlayerQualityPreset.p720,
        currentUri: initialInfo.uri,
        currentStreamInfo: initialInfo,
        resumePosition: const Duration(minutes: 3),
        shouldResumePlayback: true,
        renegotiate: (_, _) async => throw StateError('upstream 502'),
        openStream: ({required uri, required startPosition, required autoPlay}) async {
          openCalls++;
          return true;
        },
      );
      expect(renegotiateFailed.succeeded, isFalse);
      expect(renegotiateFailed.activePreset, PlayerQualityPreset.original);
      expect(renegotiateFailed.activeUri, initialInfo.uri);
      expect(openCalls, 0);

      final openFailed = await executePlayerQualitySwitch(
        currentPreset: PlayerQualityPreset.original,
        requestedPreset: PlayerQualityPreset.p720,
        currentUri: initialInfo.uri,
        currentStreamInfo: initialInfo,
        resumePosition: const Duration(minutes: 3),
        shouldResumePlayback: true,
        renegotiate: (_, _) async => transcoded720Info,
        openStream: ({required uri, required startPosition, required autoPlay}) async {
          return false;
        },
      );
      expect(openFailed.succeeded, isFalse);
      expect(openFailed.activePreset, PlayerQualityPreset.original);
      expect(openFailed.activeUri, initialInfo.uri);
      expect(openFailed.streamInfo, initialInfo);
    });

    testWidgets('showPlayerQualitySheet hides unavailable transcode presets on local fixed-bitrate files', (tester) async {
      const localInfo = FiraPlaybackStreamInfo(
        uri: '/storage/Movies/Local.4K.mkv',
        transcodable: false,
        deliveryMode: 'local_file',
        container: 'mkv',
        versionLabel: 'Local.4K.mkv',
        sourceBitrateBps: 32000000,
      );

      expect(
        availableQualityPresetsForSource(canTranscode: false),
        const [PlayerQualityPreset.original],
      );
      expect(
        availableQualityPresetsForSource(canTranscode: true),
        PlayerQualityPreset.values,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showPlayerQualitySheet(
                ctx,
                current: PlayerQualityPreset.original,
                canTranscode: false,
                streamInfo: localInfo,
                onSelected: (_) {},
              ),
              child: const Text('Open Local Quality'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Local Quality'));
      await tester.pumpAndSettle();

      expect(find.text('Original'), findsWidgets);
      expect(find.text('Local.4K.mkv'), findsOneWidget);
      expect(find.text('1080p · 8 Mbps'), findsNothing);
      expect(find.text('720p · 4 Mbps'), findsNothing);
      expect(find.text('480p · 1.5 Mbps'), findsNothing);
    });

    testWidgets('VideoPlayerStatsHud displays version, direct-play vs transcode method, and requested vs actual bitrate', (tester) async {
      await tester.pumpWidget(
        _wrapTestApp(
          const VideoPlayerStatsHud(
            viaProxy: true,
            container: 'm3u8',
            fileSizeBytes: 0,
            telemetry: FiraLivePlaybackTelemetry(
              hwdecCurrent: 'mediacodec',
              videoCodec: 'h264',
              videoBitrateBps: 3800000,
            ),
            streamInfo: transcoded720Info,
            qualityPreset: PlayerQualityPreset.p720,
            speed: 1.0,
            volume: 100.0,
            position: Duration(minutes: 5),
            duration: Duration(minutes: 45),
            buffer: Duration(minutes: 6),
          ),
        ),
      );

      expect(find.text('Movie.2024.4K.Remux.mkv'), findsOneWidget);
      expect(find.text('HLS Transcode'), findsOneWidget);
      expect(find.text('HLS TRANSCODE'), findsOneWidget);
      expect(find.text('Req 4.0 Mbps · Actual 3.8 Mbps'), findsOneWidget);
    });
  });
}
