import 'dart:async';

import 'package:fira_player/src/features/player/mpv_error_resilience.dart';
import 'package:fira_player/src/features/player/player_cinema_drawers.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/features/player/stream_resilience_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  group('MpvErrorClassifier', () {
    test('filters non-fatal AVHWDeviceContext and hardware decoder probes even on cold start', () {
      const nonFatalSamples = [
        '[ffmpeg] AVHWDeviceContext: Failed to create Direct3D device',
        'Cannot load libcuda.so.1',
        'Failed to open VAAPI device /dev/dri/renderD128',
        'hwdec: mediacodec-copy failed to init, falling back to software',
        'Hardware decoding failed, using software decoding',
        'Error setting option gpu-dumb-mode to yes',
        'Option target-peak was not found',
        'Property current-tracks/video/dolby-vision-profile not found',
      ];

      for (final msg in nonFatalSamples) {
        final classified = MpvErrorClassifier.classify(msg);
        expect(
          classified.severity,
          MpvErrorSeverity.ignoredNonFatal,
          reason: 'Expected non-fatal for: $msg',
        );
        expect(MpvErrorClassifier.isNonFatalHardwareProbe(msg), isTrue);
        expect(
          MpvErrorClassifier.shouldSurfaceOverlay(
            rawMessage: msg,
            activelyRendering: false,
          ),
          isFalse,
        );
      }
    });

    test('preserves fatal HTTP, I/O, network, and demux errors', () {
      const fatalSamples = [
        'HTTP error 403 Forbidden',
        'Server returned 401 Unauthorized',
        'HTTP error 410 Gone',
        'Server returned 503 Service Unavailable',
        'Failed to open https://nas.local/movie.mkv',
        'Connection timed out',
        'Could not resolve host: media.example.com',
        'No such file or directory',
        'Failed to recognize file format.',
        'Invalid data found when processing input',
        'moov atom not found',
        'TLS handshake failed',
        'Protocol not on whitelist',
      ];

      for (final msg in fatalSamples) {
        final classified = MpvErrorClassifier.classify(msg);
        expect(
          classified.severity,
          MpvErrorSeverity.fatal,
          reason: 'Expected fatal for: $msg',
        );
        expect(MpvErrorClassifier.isFatalError(msg), isTrue);
        expect(
          MpvErrorClassifier.shouldSurfaceOverlay(
            rawMessage: msg,
            activelyRendering: true,
          ),
          isTrue,
        );
      }

      expect(
        MpvErrorClassifier.classify('HTTP error 403 Forbidden').httpStatusCode,
        403,
      );
      expect(
        MpvErrorClassifier.classify('Server returned 410 Gone').httpStatusCode,
        410,
      );
    });

    test('fatal errors take precedence even if message also mentions hwdec', () {
      const mixed = 'hwdec: failed to open stream (HTTP error 403 Forbidden)';
      final classified = MpvErrorClassifier.classify(mixed);
      expect(classified.isFatal, isTrue);
      expect(classified.httpStatusCode, 403);
    });

    test('transient errors surface only when not actively rendering', () {
      const transient = 'Audio/Video desynchronisation detected';
      expect(
        MpvErrorClassifier.classify(transient).severity,
        MpvErrorSeverity.transient,
      );
      expect(
        MpvErrorClassifier.shouldSurfaceOverlay(
          rawMessage: transient,
          activelyRendering: false,
        ),
        isTrue,
      );
      expect(
        MpvErrorClassifier.shouldSurfaceOverlay(
          rawMessage: transient,
          activelyRendering: true,
        ),
        isFalse,
      );
    });
  });

  group('MpvStreamErrorSelfHealState', () {
    test('auto-clears transient error after >=600ms across >=2 natural playback ticks', () {
      final state = MpvStreamErrorSelfHealState();
      expect(
        state.onError('Temporary audio buffer underrun', activelyRendering: false),
        isNotNull,
      );
      expect(state.hasActiveError, isTrue);

      // First tick establishes baseline.
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 1000),
          isPlaying: true,
        ),
        isFalse,
      );
      // 1st advance tick: +350ms (< 600ms and only 1 tick).
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 1350),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(state.consecutiveNaturalTicks, 1);
      expect(state.hasActiveError, isTrue);

      // 2nd advance tick: +350ms -> total 700ms across 2 ticks -> self-heals!
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 1700),
          isPlaying: true,
        ),
        isTrue,
      );
      expect(state.hasActiveError, isFalse);
      expect(state.activeError, isNull);
    });

    test('does not self-heal on a single tick even when delta >= 600ms', () {
      final state = MpvStreamErrorSelfHealState();
      state.onError('Transient decode glitch', activelyRendering: false);

      state.onPositionTick(
        position: const Duration(milliseconds: 1000),
        isPlaying: true,
      );
      // Single 800ms tick is only 1 tick (< 2 required).
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 1800),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(state.hasActiveError, isTrue);
      expect(state.consecutiveNaturalTicks, 1);

      // Second tick completes >=2 ticks and >=600ms -> clears.
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 2100),
          isPlaying: true,
        ),
        isTrue,
      );
      expect(state.hasActiveError, isFalse);
    });

    test('immune to explicit seek, implicit seek jump, backward jump, and buffering', () {
      final state = MpvStreamErrorSelfHealState();
      state.onError('Transient decode glitch', activelyRendering: false);

      state.onPositionTick(
        position: const Duration(seconds: 10),
        isPlaying: true,
      );
      state.onPositionTick(
        position: const Duration(milliseconds: 10400),
        isPlaying: true,
      );
      expect(state.consecutiveNaturalTicks, 1);

      // Explicit seek resets progress window.
      state.notifySeekStarted();
      expect(state.consecutiveNaturalTicks, 0);
      expect(
        state.onPositionTick(
          position: const Duration(seconds: 90),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(state.hasActiveError, isTrue);

      // Implicit large jump (> 1500ms) also resets progress window.
      expect(
        state.onPositionTick(
          position: const Duration(seconds: 95),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(state.consecutiveNaturalTicks, 0);
      expect(state.hasActiveError, isTrue);

      // Buffering spike resets progress window.
      state.onPositionTick(
        position: const Duration(milliseconds: 95400),
        isPlaying: true,
      );
      expect(state.consecutiveNaturalTicks, 1);
      state.notifyBufferingChanged(true);
      state.onPositionTick(
        position: const Duration(milliseconds: 96000),
        isPlaying: true,
      );
      expect(state.hasActiveError, isTrue);
      state.notifyBufferingChanged(false);
      expect(state.consecutiveNaturalTicks, 0);

      // Backward jump resets progress window.
      state.onPositionTick(
        position: const Duration(seconds: 50),
        isPlaying: true,
      );
      expect(
        state.onPositionTick(
          position: const Duration(seconds: 48),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(state.consecutiveNaturalTicks, 0);

      // Finally, 2 clean natural ticks clear the transient error.
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 48350),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 48700),
          isPlaying: true,
        ),
        isTrue,
      );
      expect(state.hasActiveError, isFalse);
    });

    test('keeps fatal errors sticky and ignores AVHWDeviceContext probes', () {
      final state = MpvStreamErrorSelfHealState();

      // Non-fatal probe never sets activeError.
      expect(
        state.onError(
          'AVHWDeviceContext: Failed to create D3D11 device',
          activelyRendering: false,
        ),
        isNull,
      );
      expect(state.hasActiveError, isFalse);

      // Fatal HTTP 404 stays sticky across natural ticks unless explicitly cleared.
      expect(
        state.onError('HTTP error 404 Not Found', activelyRendering: true),
        'HTTP error 404 Not Found',
      );
      state.onPositionTick(
        position: const Duration(milliseconds: 1000),
        isPlaying: true,
      );
      state.onPositionTick(
        position: const Duration(milliseconds: 1400),
        isPlaying: true,
      );
      expect(
        state.onPositionTick(
          position: const Duration(milliseconds: 1800),
          isPlaying: true,
        ),
        isFalse,
      );
      expect(state.hasActiveError, isTrue);

      // Resetting state (on retry / SW-decode reopen / kernel switch) prevents
      // benign non-fatal hwdec/option logs from resurrecting the old fatal error.
      state.reset();
      expect(state.hasActiveError, isFalse);
      expect(
        state.onError(
          'AVHWDeviceContext: Failed to create Direct3D device',
          activelyRendering: false,
        ),
        isNull,
      );
      expect(
        state.onError(
          'Option target-peak was not found',
          activelyRendering: false,
        ),
        isNull,
      );
      expect(state.hasActiveError, isFalse);
    });
  });

  group('DirectLinkExpiryRefreshGuard', () {
    test('detects HTTP 401/403/410 and enforces strict 1-shot silent refresh', () async {
      final guard = DirectLinkExpiryRefreshGuard();
      var calls = 0;

      // Non-expiry error (404) is ignored.
      final notApplicable = await guard.tryRefresh(
        mediaKey: 'item-1',
        errorMessage: 'HTTP error 404 Not Found',
        refreshLink: () async {
          calls++;
          return 'https://cdn.example/fresh.mkv';
        },
      );
      expect(notApplicable.status, DirectLinkRefreshStatus.notApplicable);
      expect(calls, 0);

      // First 403 triggers exactly one refresh.
      final first = await guard.tryRefresh(
        mediaKey: 'item-1',
        errorMessage: 'Server returned 403 Forbidden',
        refreshLink: () async {
          calls++;
          return 'https://cdn.example/fresh-token.mkv';
        },
      );
      expect(first.status, DirectLinkRefreshStatus.refreshed);
      expect(first.didRefresh, isTrue);
      expect(first.refreshedUrl, 'https://cdn.example/fresh-token.mkv');
      expect(first.statusCode, 403);
      expect(calls, 1);

      // Second 401/410 for the same mediaKey is blocked (1-shot).
      final second = await guard.tryRefresh(
        mediaKey: 'item-1',
        statusCode: 410,
        refreshLink: () async {
          calls++;
          return 'https://cdn.example/another.mkv';
        },
      );
      expect(second.status, DirectLinkRefreshStatus.alreadyAttempted);
      expect(second.didRefresh, isFalse);
      expect(calls, 1);

      // Different mediaKey has its own 1-shot budget.
      final other = await guard.tryRefresh(
        mediaKey: 'item-2',
        statusCode: 401,
        refreshLink: () async {
          calls++;
          return 'https://cdn.example/item2-fresh.mkv';
        },
      );
      expect(other.status, DirectLinkRefreshStatus.refreshed);
      expect(calls, 2);

      // Explicit reset restores budget for item-1.
      guard.reset('item-1');
      expect(guard.isExhausted('item-1'), isFalse);
    });

    test('enforces single-flight while refresh is in progress', () async {
      final guard = DirectLinkExpiryRefreshGuard();
      final completer = Completer<String?>();
      var calls = 0;

      final f1 = guard.tryRefresh(
        mediaKey: 'movie-a',
        statusCode: 403,
        refreshLink: () {
          calls++;
          return completer.future;
        },
      );
      final f2 = guard.tryRefresh(
        mediaKey: 'movie-a',
        statusCode: 403,
        refreshLink: () async {
          calls++;
          return 'should-not-run';
        },
      );

      final r2 = await f2;
      expect(r2.status, DirectLinkRefreshStatus.inFlight);

      completer.complete('https://cdn.example/new.mkv');
      final r1 = await f1;
      expect(r1.status, DirectLinkRefreshStatus.refreshed);
      expect(calls, 1);
    });
  });

  group('StreamStallDowngradeGuard', () {
    test('triggers downgrade when stalls hit threshold inside sliding window and prunes old stalls', () {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final guard = StreamStallDowngradeGuard(
        window: const Duration(seconds: 60),
        stallThreshold: 3,
        minStallDuration: const Duration(seconds: 3),
        seekGracePeriod: const Duration(seconds: 5),
        cooldown: const Duration(seconds: 45),
        clock: () => now,
      );

      // Stall 1 at t=0s
      var d = guard.recordStall(
        stallDuration: const Duration(seconds: 4),
        currentBitrateKbps: 20000,
      );
      expect(d.shouldDowngrade, isFalse);
      expect(d.stallsInWindow, 1);

      // Stall 2 at t=20s
      now = now.add(const Duration(seconds: 20));
      d = guard.recordStall(
        stallDuration: const Duration(seconds: 4),
        currentBitrateKbps: 20000,
      );
      expect(d.shouldDowngrade, isFalse);
      expect(d.stallsInWindow, 2);

      // Advance past 60s from stall 1 (t=65s) -> stall 1 pruned, stall 2 remains.
      now = now.add(const Duration(seconds: 45));
      d = guard.recordStall(
        stallDuration: const Duration(seconds: 4),
        currentBitrateKbps: 20000,
      );
      expect(d.shouldDowngrade, isFalse);
      expect(d.stallsInWindow, 2);

      // Stall 3 within window (t=75s) -> triggers downgrade to 12000 kbps.
      now = now.add(const Duration(seconds: 10));
      d = guard.recordStall(
        stallDuration: const Duration(seconds: 5),
        currentBitrateKbps: 20000,
      );
      expect(d.shouldDowngrade, isTrue);
      expect(d.stallsInWindow, 3);
      expect(d.suggestedBitrateKbps, 12000);

      // Handling downgrade clears window and starts cooldown.
      guard.markDowngradeHandled();
      expect(guard.stallsInWindow(), 0);
      now = now.add(const Duration(seconds: 10));
      d = guard.recordStall(stallDuration: const Duration(seconds: 4));
      expect(d.shouldDowngrade, isFalse);
      expect(d.suppressedByCooldown, isTrue);
    });

    test('ignores seek-induced rebuffering and short blips under minStallDuration', () {
      var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
      final guard = StreamStallDowngradeGuard(
        stallThreshold: 2,
        minStallDuration: const Duration(seconds: 3),
        seekGracePeriod: const Duration(seconds: 5),
        clock: () => now,
      );

      guard.notifySeek();
      now = now.add(const Duration(seconds: 2));
      final seekStall = guard.recordStall(
        stallDuration: const Duration(seconds: 4),
      );
      expect(seekStall.suppressedBySeekGrace, isTrue);
      expect(seekStall.stallsInWindow, 0);

      // Outside seek grace, test live buffering transitions:
      now = now.add(const Duration(seconds: 10));
      // 1-second blip -> ignored.
      guard.onBufferingChanged(buffering: true, isPlaying: true);
      now = now.add(const Duration(seconds: 1));
      final blip = guard.onBufferingChanged(buffering: false, isPlaying: true);
      expect(blip.stallsInWindow, 0);

      // Real 4-second stall #1
      guard.onBufferingChanged(buffering: true, isPlaying: true);
      now = now.add(const Duration(seconds: 4));
      final s1 = guard.onBufferingChanged(buffering: false, isPlaying: true);
      expect(s1.stallsInWindow, 1);
      expect(s1.shouldDowngrade, isFalse);

      // Real ongoing 4-second stall #2 detected via checkActiveStall
      now = now.add(const Duration(seconds: 5));
      guard.onBufferingChanged(buffering: true, isPlaying: true);
      now = now.add(const Duration(seconds: 4));
      final s2 = guard.checkActiveStall(currentBitrateKbps: 8000);
      expect(s2.shouldDowngrade, isTrue);
      expect(s2.suggestedBitrateKbps, 4000);
      expect(
        suggestLowerQualityPreset(
          PlayerQualityPreset.original,
          suggestedBitrateKbps: s2.suggestedBitrateKbps,
        ),
        PlayerQualityPreset.p720,
      );
      expect(
        suggestLowerQualityPreset(PlayerQualityPreset.p1080),
        PlayerQualityPreset.p720,
      );
      expect(
        suggestLowerQualityPreset(PlayerQualityPreset.p720),
        PlayerQualityPreset.p480,
      );
      expect(suggestLowerQualityPreset(PlayerQualityPreset.p480), isNull);
    });
  });

  group('mountSubtitleTrackOnPlayer PGS & mutual-exclusion wiring', () {
    test('disables unsupported PGS track instead of silently showing blank subtitles', () async {
      final fakePlayer = _FakeSubtitlePlayer();
      final props = <String, String>{};
      final pgsTrack = SubtitleTrack(
        '3',
        'English PGS',
        'en',
        codec: 'hdmv_pgs_subtitle',
      );

      final mounted = await mountSubtitleTrackOnPlayer(
        player: fakePlayer,
        track: pgsTrack,
        pgsDecoderAvailable: false,
        propertySetterOverride: (k, v) async => props[k] = v,
      );

      expect(mounted.id, 'no');
      expect(fakePlayer.selectedSubtitle?.id, 'no');
      expect(props['sid'], 'no');
      expect(props['sub-visibility'], 'no');
    });

    test('mounts supported PGS track with native mpv bitmap visibility and enforces text mutual exclusion', () async {
      final fakePlayer = _FakeSubtitlePlayer();
      final props = <String, String>{};
      final pgsTrack = SubtitleTrack(
        '4',
        'Blu-ray PGS',
        'en',
        codec: 'hdmv_pgs_subtitle',
      );

      final mountedPgs = await mountSubtitleTrackOnPlayer(
        player: fakePlayer,
        track: pgsTrack,
        pgsDecoderAvailable: true,
        preferFlutterTextOverlay: true,
        propertySetterOverride: (k, v) async => props[k] = v,
      );
      expect(mountedPgs.id, '4');
      expect(props['sub-visibility'], 'yes');

      props.clear();
      final srtTrack = SubtitleTrack('5', 'English SRT', 'en', codec: 'subrip');
      final mountedSrt = await mountSubtitleTrackOnPlayer(
        player: fakePlayer,
        track: srtTrack,
        preferFlutterTextOverlay: true,
        propertySetterOverride: (k, v) async => props[k] = v,
      );
      expect(mountedSrt.id, '5');
      expect(props['sub-visibility'], 'no');
    });
  });
}

class _FakeSubtitlePlayer implements Player {
  SubtitleTrack? selectedSubtitle;

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selectedSubtitle = track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
