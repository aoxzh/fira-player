// Regression tests for v0.5.7 review fixes:
// 1. LAN sync UDP fallback port warning propagation & UI rendering
// 2. Android dual-kernel (`libmpv` <-> `Media3`) track, subtitle-off, and pause handoff invariants
// 3. Post-switch audio & subtitle track matching

import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_media3_engine.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/features/settings/lan_sync_card.dart';
import 'package:fira_player/src/features/settings/lan_sync_controller.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _FakeLanSyncCore extends Fake implements FiraCoreService {
  _FakeLanSyncCore(this.statusJson);

  String statusJson;

  @override
  Future<String?> getSetting(String key) async {
    if (key == kLanSyncStatusQuery) return statusJson;
    return null;
  }
}

void main() {
  group('v0.5.7 LAN Sync UDP fallback warning UI', () {
    test('LanSyncStatus.fromJson parses warning and normalizes blanks to null', () {
      final withWarning = LanSyncStatus.fromJson({
        'enabled': true,
        'running': true,
        'peer_count': 0,
        'peers': const [],
        'warning': 'UDP discovery port 47657 busy; using fallback port 54123',
      });
      expect(
        withWarning.warning,
        'UDP discovery port 47657 busy; using fallback port 54123',
      );

      final blankWarning = LanSyncStatus.fromJson({
        'enabled': true,
        'running': true,
        'warning': '   ',
      });
      expect(blankWarning.warning, isNull);
    });

    testWidgets('LanSyncCard renders warning banner when fallback port warning is present', (
      tester,
    ) async {
      final fakeCore = _FakeLanSyncCore(
        jsonEncode({
          'enabled': true,
          'running': true,
          'peer_count': 0,
          'peers': const [],
          'warning':
              'UDP discovery port 47657 busy; using fallback port 54123',
        }),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            lanSyncPollIntervalProvider.overrideWithValue(
              const Duration(hours: 1),
            ),
          ],
          child: MaterialApp(
            theme: firaDarkTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: SingleChildScrollView(child: LanSyncCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('lan_sync_warning')), findsOneWidget);
      expect(
        find.textContaining('UDP discovery port 47657 busy'),
        findsOneWidget,
      );
    });

    testWidgets('LanSyncCard hides warning banner when warning is absent', (
      tester,
    ) async {
      final fakeCore = _FakeLanSyncCore(
        jsonEncode({
          'enabled': true,
          'running': true,
          'peer_count': 0,
          'peers': const [],
        }),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firaCoreProvider.overrideWithValue(fakeCore),
            lanSyncPollIntervalProvider.overrideWithValue(
              const Duration(hours: 1),
            ),
          ],
          child: MaterialApp(
            theme: firaDarkTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: SingleChildScrollView(child: LanSyncCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('lan_sync_warning')), findsNothing);
    });
  });

  group('v0.5.7 Android dual-kernel state handoff invariants', () {
    final audioTracks = [
      AudioTrack.auto(),
      AudioTrack.no(),
      const AudioTrack('1', 'English Atmos', 'eng', channelscount: 8),
      const AudioTrack('2', 'Japanese PCM', 'jpn', channelscount: 2),
    ];
    final subTracks = [
      SubtitleTrack.auto(),
      SubtitleTrack.no(),
      const SubtitleTrack('1', 'Chinese (SRT)', 'zh', codec: 'subrip'),
      const SubtitleTrack('2', 'Chinese Styled', 'zh', codec: 'ass'),
    ];
    final tracks = Tracks(audio: audioTracks, subtitle: subTracks);

    test('preserves explicit Subtitles Off across libmpv -> Media3 and prevents sidecar auto-mount', () {
      final plan = FiraKernelHandoffPlan.capture(
        isPlaying: true,
        isBuffering: false,
        desiredPlaying: true,
        activeTrack: Track(
          audio: audioTracks[3], // Japanese PCM (selectable index 1)
          subtitle: SubtitleTrack.no(),
        ),
        availableTracks: tracks,
        userChangedAudio: true,
        userChangedSubtitle: true,
      );

      expect(plan.shouldAutoPlay, isTrue);
      expect(plan.subtitleExplicitlyOff, isTrue);
      expect(plan.overridesAutoTrackPreferences, isTrue);
      expect(plan.preservedSubtitleTrack?.id, 'no');
      expect(plan.media3InitialSubtitleIndex, -1);
      expect(plan.media3ExternalSubUri, isNull);
      expect(plan.media3InitialAudioIndex, 1);

      // Verify selectAutoMountSubtitleCandidate honors initialSubtitleIndex == -1
      // and never re-enables sidecar subtitles.
      final autoMount = selectAutoMountSubtitleCandidate(
        downloadedSubtitles: const [],
        sidecarsAndTargetSubtitles: const [
          FiraExternalSubtitle(
            title: 'Movie.zh-Hans.srt',
            language: 'zh-Hans',
            format: 'srt',
            uri: '/movies/Movie.zh-Hans.srt',
          ),
        ],
        engineSettings: const PlayerEngineSettings(),
        initialSubtitleIndex: plan.media3InitialSubtitleIndex,
      );
      expect(autoMount?.id, 'no');

      // Verify Media3InitialTrackApplier applies SubtitleTrack.no() and Japanese audio.
      final applier = Media3InitialTrackApplier(
        initialAudioIndex: plan.media3InitialAudioIndex,
        initialSubtitleIndex: plan.media3InitialSubtitleIndex,
      );
      final media3Tracks = Tracks(
        audio: [
          AudioTrack.auto(),
          const AudioTrack('a_0', 'English Atmos', 'eng'),
          const AudioTrack('a_1', 'Japanese PCM', 'jpn'),
        ],
        subtitle: [
          SubtitleTrack.no(),
          const SubtitleTrack('s_0', 'Chinese (SRT)', 'zh'),
        ],
      );
      final pending = applier.resolvePendingForTracks(media3Tracks);
      expect(pending.audio?.id, 'a_1');
      expect(pending.subtitle?.id, 'no');
    });

    test('preserves paused state when switching kernels while paused or buffering while paused', () {
      final pausedPlan = FiraKernelHandoffPlan.capture(
        isPlaying: false,
        isBuffering: false,
        desiredPlaying: false,
        activeTrack: const Track(),
        availableTracks: tracks,
        userChangedAudio: false,
        userChangedSubtitle: false,
      );
      expect(pausedPlan.shouldAutoPlay, isFalse);

      final bufferingWhilePaused = FiraKernelHandoffPlan.capture(
        isPlaying: false,
        isBuffering: true,
        desiredPlaying: false,
        activeTrack: const Track(),
        availableTracks: tracks,
        userChangedAudio: false,
        userChangedSubtitle: false,
      );
      expect(bufferingWhilePaused.shouldAutoPlay, isFalse);

      final bufferingWhilePlaying = FiraKernelHandoffPlan.capture(
        isPlaying: false,
        isBuffering: true,
        desiredPlaying: true,
        activeTrack: const Track(),
        availableTracks: tracks,
        userChangedAudio: false,
        userChangedSubtitle: false,
      );
      expect(bufferingWhilePlaying.shouldAutoPlay, isTrue);
    });

    test('preserves external URI subtitle and explicit ASS fallback across Media3 <-> libmpv', () {
      final extTrack = SubtitleTrack.uri(
        'http://127.0.0.1:42000/sub/movie.zh-Hans.ass',
        title: 'movie.zh-Hans.ass',
        language: 'zh-Hans',
      );
      final toMedia3 = FiraKernelHandoffPlan.capture(
        isPlaying: true,
        isBuffering: false,
        desiredPlaying: true,
        activeTrack: Track(audio: audioTracks[2], subtitle: extTrack),
        availableTracks: tracks,
        userChangedAudio: false,
        userChangedSubtitle: true,
      );
      expect(toMedia3.subtitleExplicitlyOff, isFalse);
      expect(toMedia3.media3ExternalSubUri, extTrack.id);
      expect(toMedia3.media3InitialAudioIndex, 0);

      // Media3 -> libmpv fallback triggered by selecting an embedded ASS subtitle.
      final assRequested = const SubtitleTrack(
        's_1',
        'Chinese Styled',
        'zh',
        codec: 'ass',
      );
      final toLibmpv = FiraKernelHandoffPlan.capture(
        isPlaying: true,
        isBuffering: false,
        desiredPlaying: true,
        activeTrack: Track(
          audio: const AudioTrack('a_1', 'Japanese PCM', 'jpn', channelscount: 2),
          subtitle: SubtitleTrack.no(),
        ),
        availableTracks: tracks,
        userChangedAudio: true,
        userChangedSubtitle: true,
        explicitPendingSubtitle: assRequested,
      );
      expect(toLibmpv.subtitleExplicitlyOff, isFalse);
      expect(toLibmpv.preservedSubtitleTrack, assRequested);
      expect(toLibmpv.preservedAudioTrack?.id, 'a_1');

      final matchedSub = matchSubtitleTrackAfterKernelSwitch(
        subTracks,
        toLibmpv.preservedSubtitleTrack!,
      );
      expect(matchedSub?.id, '2');

      final matchedAudio = matchAudioTrackAfterKernelSwitch(
        audioTracks,
        toLibmpv.preservedAudioTrack!,
      );
      expect(matchedAudio?.id, '2');

      // Explicit SubtitleTrack.no() matches back to SubtitleTrack.no().
      expect(
        matchSubtitleTrackAfterKernelSwitch(subTracks, SubtitleTrack.no())?.id,
        'no',
      );
    });

    test('auto-escalation to Media3 respects SDR display, ASS subtitles, and handoff guard', () {
      const sdrOnly = FiraAndroidDisplayCapabilities.sdrOnly();
      const hdr10Only = FiraAndroidDisplayCapabilities(
        probed: true,
        sdkInt: 34,
        displaySupportsHdr10: true,
        hasHevc10BitDecoder: true,
      );

      // SDR display must NOT escalate HDR10 or DV P5.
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

      // HDR10-only panel: DV P5 must stay on libmpv, DV P8 can escalate to Media3.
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
        isTrue,
      );

      // Active ASS subtitle or prior handoff blocks oscillation back to Media3.
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: false,
          dolbyVisionProfile: 8,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: true,
          androidCapabilities: hdr10Only,
        ),
        isFalse,
      );
      expect(
        FiraPlaybackBackendResolver.shouldAutoEscalateAndroidToMedia3(
          mode: FiraPlaybackBackendMode.auto,
          isAndroid: true,
          isOpticalDisc: false,
          alreadyHandedOff: true,
          dolbyVisionProfile: 8,
          videoGamma: 'pq',
          colorMatrix: 'dolbyvision',
          activeSubtitleIsAss: false,
          androidCapabilities: hdr10Only,
        ),
        isFalse,
      );
    });
  });
}
