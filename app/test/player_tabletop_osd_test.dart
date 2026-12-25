import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/player_tabletop_deck.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/frame_rate_bridge.dart';
import 'package:fira_player/src/platform/media_session_bridge.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapTestApp(
  Widget child, {
  Size size = const Size(1000, 800),
  List<DisplayFeature> displayFeatures = const [],
  Locale locale = const Locale('en'),
  TargetPlatform platform = TargetPlatform.windows,
}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: firaDarkTheme().copyWith(platform: platform),
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          displayFeatures: displayFeatures,
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

const _sampleTarget = FiraPlaybackTarget(
  itemId: 7,
  itemUid: 'local:7',
  title: 'Dune: Part Two',
  subtitle: 'S01E02 · Arrakis',
  uri: 'file:///dune.mkv',
  viaProxy: false,
  container: 'mkv',
  sizeBytes: 4294967296,
  resumePositionMs: 0,
  durationMs: 7200000,
  externalSubtitles: [
    FiraExternalSubtitle(
      title: 'English (Forced)',
      language: 'en',
      format: 'srt',
      uri: 'file:///dune.en.srt',
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Foldable Tabletop / Flex Mode Video Player', () {
    testWidgets(
      'splits video above horizontal hinge, preserves exact black hinge dead-zone, and operates inline deck tabs',
      (tester) async {
        const size = Size(800, 900);
        const hinge = DisplayFeature(
          bounds: Rect.fromLTWH(0, 420, 800, 28),
          type: DisplayFeatureType.hinge,
          state: DisplayFeatureState.postureHalfOpened,
        );

        final osdVN = ValueNotifier<bool>(false);
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 12));
        final durVN = ValueNotifier<Duration>(const Duration(hours: 2));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 25));
        final playingVN = ValueNotifier<bool>(true);
        final volVN = ValueNotifier<double>(80.0);
        final brightVN = ValueNotifier<double>(0.85);
        addTearDown(() {
          osdVN.dispose();
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
          playingVN.dispose();
          volVN.dispose();
          brightVN.dispose();
        });

        Duration? lastRelativeSeek;
        Duration? lastChapterSeek;
        var playToggled = 0;
        var fitToggled = 0;
        var selectedEpIndex = -1;
        AudioTrack? selectedAudio;
        SubtitleTrack? selectedSub;
        var eqState = const FiraVideoEqState(brightness: 15);

        final tracks = Tracks(
          audio: [
            AudioTrack('1', 'TrueHD Atmos', 'en'),
            AudioTrack('2', 'Chinese Dub', 'zh'),
          ],
          subtitle: [
            SubtitleTrack('1', 'Chinese ASS', 'zh'),
          ],
        );
        final chapters = const [
          FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
          FiraPlayerChapter(
            index: 1,
            title: 'Sandworm Ride',
            start: Duration(minutes: 10),
          ),
        ];
        final queue = const FiraPlaybackQueue(
          items: [
            FiraMediaItem(
              id: 1,
              uid: 'ep1',
              kind: 'episode',
              episodeNo: 1,
              title: 'Pilot',
              durationMs: 3600000,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
            FiraMediaItem(
              id: 2,
              uid: 'ep2',
              kind: 'episode',
              episodeNo: 2,
              title: 'Desert Power',
              durationMs: 3600000,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
          ],
          currentIndex: 0,
        );

        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            StatefulBuilder(
              builder: (context, setState) => PlayerTabletopLayout(
                videoViewport: const ColoredBox(
                  key: Key('mock_video_canvas'),
                  color: Colors.black,
                ),
                target: _sampleTarget,
                osdVisibleListenable: osdVN,
                timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                playingListenable: playingVN,
                volumeListenable: volVN,
                brightnessListenable: brightVN,
                speed: 1.0,
                speedSteps: const [0.5, 1.0, 1.5, 2.0],
                videoFit: FiraVideoFit.contain,
                tracks: tracks,
                activeTrack: Track(
                  audio: tracks.audio.first,
                  subtitle: tracks.subtitle.first,
                ),
                videoEq: eqState,
                chapters: chapters,
                queue: queue,
                afrBadgeLabel: 'AFR 47.95Hz',
                onTapTopViewport: () => osdVN.value = !osdVN.value,
                onBack: () {},
                onExitTabletopMode: () {},
                onPlayOrPause: () => playToggled++,
                onSeekRelative: (d) => lastRelativeSeek = d,
                onSliderStart: () {},
                onSliderChange: (_) {},
                onSliderEnd: (_) {},
                onSelectSpeed: (_) {},
                onToggleFitCrop: () => fitToggled++,
                onBrightnessChanged: (v) => brightVN.value = v,
                onVolumeChanged: (v) => volVN.value = v,
                onToggleMute: () => volVN.value = 0,
                onSelectAudioTrack: (t) => selectedAudio = t,
                onSelectSubtitleTrack: (t) => selectedSub = t,
                onSeekChapter: (d) => lastChapterSeek = d,
                onSelectEpisode: (i) => selectedEpIndex = i,
                onPreviousEpisode: () {},
                onNextEpisode: () {},
                onVideoEqChanged: (next) => setState(() => eqState = next),
              ),
            ),
            size: size,
            displayFeatures: const [hinge],
          ),
        );
        await tester.pumpAndSettle();

        // Verify exact geometry around physical hinge dead-zone
        final topRect = tester.getRect(
          find.byKey(const Key('player_tabletop_top_viewport')),
        );
        final hingeRect = tester.getRect(
          find.byKey(const Key('player_tabletop_hinge_spacer')),
        );
        final bottomRect = tester.getRect(
          find.byKey(const Key('player_tabletop_bottom_deck')),
        );
        expect(topRect.height, closeTo(420.0, 0.5));
        expect(hingeRect.top, closeTo(420.0, 0.5));
        expect(hingeRect.height, closeTo(28.0, 0.5));
        expect(bottomRect.top, closeTo(448.0, 0.5));
        expect(bottomRect.height, closeTo(452.0, 0.5));

        // Transport & sliders
        await tester.tap(find.byKey(const Key('tabletop_rewind_10_btn')));
        expect(lastRelativeSeek, const Duration(seconds: -10));
        await tester.tap(find.byKey(const Key('tabletop_forward_30_btn')));
        expect(lastRelativeSeek, const Duration(seconds: 30));
        await tester.tap(find.byKey(const Key('tabletop_play_pause_btn')));
        expect(playToggled, 1);
        await tester.tap(find.byKey(const Key('osd_fit_crop_btn')));
        expect(fitToggled, 1);
        expect(find.byKey(const Key('tabletop_brightness_slider')), findsOneWidget);
        expect(find.byKey(const Key('tabletop_volume_slider')), findsOneWidget);

        // Inline Audio tab (default)
        await tester.tap(find.text('Chinese Dub'));
        await tester.pump();
        expect(selectedAudio?.id, '2');

        // Switch to Subtitles tab
        await tester.tap(find.byKey(const Key('tabletop_tab_subtitles')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('English (Forced)'));
        await tester.pump();
        expect(selectedSub?.title, 'English (Forced)');

        // Switch to Chapters tab
        await tester.tap(find.byKey(const Key('tabletop_tab_chapters')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sandworm Ride'));
        await tester.pump();
        expect(lastChapterSeek, const Duration(minutes: 10));

        // Switch to Episodes tab
        await tester.tap(find.byKey(const Key('tabletop_tab_episodes')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Desert Power'));
        await tester.pump();
        expect(selectedEpIndex, 1);

        // Switch to Picture EQ tab & reset
        await tester.tap(find.byKey(const Key('tabletop_tab_eq')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('tabletop_eq_reset_btn')));
        await tester.tap(find.byKey(const Key('tabletop_eq_reset_btn')));
        await tester.pump();
        expect(eqState.isDefault, isTrue);

        // Zero RenderFlex overflows
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('2026 Liquid Glass Cinema OSD & Adaptive Drawers', () {
    testWidgets(
      'VideoPlayerTopBar groups into Left/Right Liquid Glass pills with max 4 right icons and overflow menu',
      (tester) async {
        var statsToggled = 0;
        var tabletopToggled = 0;
        const size = Size(1280, 720);
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            VideoPlayerTopBar(
              target: _sampleTarget,
              hasChapters: true,
              showStatsHud: false,
              afrBadgeLabel: 'AFR 24Hz',
              hdrBadgeLabel: 'HDR10',
              canToggleTabletop: true,
              onOpenQuickTracks: () {},
              onToggleTabletop: () => tabletopToggled++,
              onBack: () {},
              onOpenChapters: () {},
              onOpenDanmaku: () {},
              onCaptureScreenshot: () {},
              onOpenProControls: () {},
              onOpenSleepTimer: () {},
              onOpenSyncPlay: () {},
              onOpenEngineSettings: () {},
              onOpenCast: () {},
              onToggleStatsHud: () => statsToggled++,
              onToggleLock: () {},
            ),
            size: size,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('osd_top_left_pill')), findsOneWidget);
        expect(find.byKey(const Key('osd_top_right_pill')), findsOneWidget);
        expect(find.byKey(const Key('osd_top_afr_badge')), findsOneWidget);
        expect(find.text('AFR 24Hz'), findsOneWidget);
        expect(find.byKey(const Key('osd_top_hdr_badge')), findsOneWidget);

        // Right pill contains at most 4 primary controls (3 IconButtons + 1 PopupMenuButton)
        final rightPill = find.byKey(const Key('osd_top_right_pill'));
        final iconBtnsInRight = find.descendant(
          of: rightPill,
          matching: find.byType(IconButton),
        );
        // PopupMenuButton internally renders an IconButton as well, so total <= 4.
        expect(iconBtnsInRight.evaluate().length, lessThanOrEqualTo(4));
        expect(find.byKey(const Key('osd_top_more_menu_btn')), findsOneWidget);

        // Overflow menu reaches Stats HUD & Tabletop toggle
        await tester.tap(find.byKey(const Key('osd_top_more_menu_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tabletop Mode'));
        await tester.pumpAndSettle();
        expect(tabletopToggled, 1);

        await tester.tap(find.byKey(const Key('osd_top_more_menu_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Stats'));
        await tester.pumpAndSettle();
        expect(statsToggled, 1);
      },
    );

    testWidgets(
      'VideoPlayerBottomBar renders floating Liquid Glass capsule and preserves all test keys',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 5));
        final durVN = ValueNotifier<Duration>(const Duration(minutes: 60));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 10));
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
        });

        const size = Size(1280, 180);
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            VideoPlayerBottomBar(
              timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
              positionVN: posVN,
              durationVN: durVN,
              bufferVN: bufVN,
              playing: true,
              volume: 75,
              speed: 1.0,
              speedSteps: const [0.5, 1.0, 1.5, 2.0],
              showFullscreenButton: true,
              onVolumeChanged: (_) {},
              onToggleFitCrop: () {},
              onToggleFullscreen: () {},
              onSliderStart: () {},
              onSliderChange: (_) {},
              onSliderEnd: (_) {},
              onSeekRelative: (_) {},
              onPlayOrPause: () {},
              onToggleMute: () {},
              onSelectSpeed: (_) {},
              onOpenAudioTracks: () {},
              onOpenSubtitleTracks: () {},
            ),
            size: size,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('osd_bottom_glass_capsule')), findsOneWidget);
        expect(find.byKey(const Key('osd_play_pause_tactile')), findsOneWidget);
        expect(find.byKey(const Key('osd_desktop_volume_slider')), findsOneWidget);
        expect(find.byKey(const Key('osd_fit_crop_btn')), findsOneWidget);
        expect(find.byKey(const Key('osd_fullscreen_btn')), findsOneWidget);
      },
    );

    testWidgets(
      'Player drawers open as right-anchored Floating Glass Side Sheet on tablets & unfolded foldables',
      (tester) async {
        const tabletSize = Size(1024, 768);
        await tester.binding.setSurfaceSize(tabletSize);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showPlayerQualitySheet(
                  ctx,
                  current: PlayerQualityPreset.original,
                  onSelected: (_) {},
                ),
                child: const Text('Open Quality'),
              ),
            ),
            size: tabletSize,
          ),
        );
        await tester.tap(find.text('Open Quality'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('fira_adaptive_side_sheet')), findsOneWidget);
        expect(find.text('1080p · 8 Mbps'), findsOneWidget);
      },
    );
  });

  group('MediaSession / Windows SMTC & Android 24p AFR Wiring', () {
    test(
      'PlayerPlatformSessionController throttles updates, dispatches all MediaSession actions, and stops on dispose',
      () async {
        const channel = MethodChannel('test/player_media_session_w3');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return true;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        var now = DateTime(2026, 12, 25, 12, 0, 0);
        final mediaBridge = FiraMediaSessionBridge.forTesting(
          channel: channel,
          isSupportedOverride: true,
        );
        final afrBridge = FiraFrameRateBridge.forTesting(
          channel: const MethodChannel('test/player_afr_unused'),
          isAndroidOverride: false,
        );
        final controller = PlayerPlatformSessionController(
          mediaSessionBridge: mediaBridge,
          frameRateBridge: afrBridge,
          clock: () => now,
        );

        final events = <String>[];
        var currentVol = 80.0;

        final started = await controller.startMediaSession(
          target: _sampleTarget,
          backgroundAudioEnabled: true,
          isPlaying: true,
          position: const Duration(seconds: 10),
          duration: const Duration(minutes: 60),
          speed: 1.0,
          canSkipNext: true,
          canSkipPrev: false,
          onPlay: () => events.add('play'),
          onPause: () => events.add('pause'),
          onTogglePlayPause: () => events.add('toggle'),
          onSeekTo: (d) => events.add('seekTo:${d.inSeconds}'),
          onSeekRelative: (d) => events.add('seekRel:${d.inSeconds}'),
          onNext: () => events.add('next'),
          onPrevious: () => events.add('prev'),
          onStop: () => events.add('stop'),
          getCurrentVolume: () => currentVol,
          onSetVolume: (v) {
            currentVol = v;
            events.add('vol:${v.round()}');
          },
        );
        expect(started, isTrue);
        expect(calls.single.method, 'startSession');
        expect(
          (calls.single.arguments as Map)['backgroundAudioEnabled'],
          isTrue,
        );

        // Throttled: 200ms tick with normal playback advance should NOT spam channel
        now = now.add(const Duration(milliseconds: 200));
        final skipped = await controller.syncPlaybackState(
          isPlaying: true,
          position: const Duration(milliseconds: 10200),
          speed: 1.0,
          canSkipNext: true,
          canSkipPrev: false,
        );
        expect(skipped, isFalse);
        expect(calls.length, 1);

        // Play/pause state change pushes immediately
        final pushedPause = await controller.syncPlaybackState(
          isPlaying: false,
          position: const Duration(milliseconds: 10200),
          speed: 1.0,
          canSkipNext: true,
          canSkipPrev: false,
        );
        expect(pushedPause, isTrue);
        expect(calls.last.method, 'updatePlaybackState');

        // Dispatch native MediaSession actions
        Future<void> emit(Object payload) => mediaBridge.handleMethodCall(
          MethodCall(FiraMediaSessionBridge.onMediaActionMethod, payload),
        );

        await emit({'type': 'play'});
        await emit({'type': 'pause'});
        await emit({'type': 'togglePlayPause'});
        await emit({'type': 'seekTo', 'positionMs': 45000});
        await emit({'type': 'seekRelative', 'offsetMs': -10000});
        await emit({'type': 'next'});
        await emit({'type': 'previous'});
        await emit({'type': 'audioBecomingNoisy'});
        await emit({'type': 'duckVolume', 'volumeFactor': 0.25});
        await emit({'type': 'restoreVolume'});
        await emit({'type': 'stop'});
        await Future<void>.delayed(Duration.zero);

        expect(events, [
          'play',
          'pause',
          'toggle',
          'seekTo:45',
          'seekRel:-10',
          'next',
          'prev',
          'pause',
          'vol:20',
          'vol:80',
          'stop',
        ]);

        await controller.dispose();
        expect(calls.last.method, 'stopSession');
        mediaBridge.dispose();
      },
    );

    test(
      'PlayerPlatformSessionController triggers Android 24p AFR and always restores default Hz on dispose',
      () async {
        const afrChannel = MethodChannel('test/player_afr_w3');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(afrChannel, (call) async {
              calls.add(call);
              if (call.method == 'matchFrameRate') {
                return {
                  'matched': true,
                  'appliedHz': 47.952,
                  'modeId': 3,
                  'strategy': 'display_mode_seamless',
                };
              }
              return true;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(afrChannel, null);
        });

        final mediaBridge = FiraMediaSessionBridge.forTesting(
          channel: const MethodChannel('test/player_media_unused'),
          isSupportedOverride: false,
        );
        final afrBridge = FiraFrameRateBridge.forTesting(
          channel: afrChannel,
          isAndroidOverride: true,
        );
        final controller = PlayerPlatformSessionController(
          mediaSessionBridge: mediaBridge,
          frameRateBridge: afrBridge,
        );

        final status = await controller.maybeApplyAfr(
          videoFps: 23.976,
          enabled: true,
          allowNonSeamless: false,
        );
        expect(status.active, isTrue);
        expect(status.hudLabel, '23.976 fps → 47.95 Hz');
        expect(status.badgeLabel, 'AFR 47.95Hz');
        expect(calls.length, 1);
        expect(calls.first.method, 'matchFrameRate');

        // Identical fps does not re-trigger
        await controller.maybeApplyAfr(
          videoFps: 23.976,
          enabled: true,
          allowNonSeamless: false,
        );
        expect(calls.length, 1);

        // Dispose restores default high-refresh UI mode
        await controller.dispose();
        expect(calls.last.method, 'restoreDefaultFrameRate');
        mediaBridge.dispose();
      },
    );

    testWidgets('VideoPlayerStatsHud renders active AFR status row and badge', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapTestApp(
          const VideoPlayerStatsHud(
            viaProxy: false,
            container: 'mkv',
            fileSizeBytes: 2048,
            afrStatus: FiraAfrStatus(
              active: true,
              videoFps: 23.976,
              appliedHz: 47.952,
              strategy: 'display_mode_seamless',
            ),
            speed: 1.0,
            volume: 100,
            position: Duration(minutes: 1),
            duration: Duration(minutes: 120),
            buffer: Duration(minutes: 2),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AFR 47.95Hz'), findsOneWidget);
      expect(find.text('23.976 fps → 47.95 Hz'), findsOneWidget);
    });
  });

  group('Engine Settings & Direct Mode Writeback Hook', () {
    test('PlayerEngineSettings persists backgroundAudioPlayback & AFR toggles', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.backgroundAudioPlayback, isFalse);
      expect(defaults.autoFrameRateMatching, isTrue);
      expect(defaults.afrAllowNonSeamless, isFalse);

      final updated = defaults.copyWith(
        backgroundAudioPlayback: true,
        autoFrameRateMatching: false,
        afrAllowNonSeamless: true,
      );
      final restored = PlayerEngineSettings.fromJson(updated.toJson());
      expect(restored, updated);
      expect(restored.backgroundAudioPlayback, isTrue);
      expect(restored.autoFrameRateMatching, isFalse);
      expect(restored.afrAllowNonSeamless, isTrue);
    });

    testWidgets(
      'PlaybackEngineSettingsCard renders Background Audio and Android AFR switches',
      (tester) async {
        await tester.pumpWidget(
          _wrapTestApp(
            const SingleChildScrollView(child: PlaybackEngineSettingsCard()),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();

        final bgSwitch = find.byKey(const Key('settings_background_audio_switch'));
        final afrSwitch = find.byKey(const Key('settings_afr_switch'));
        expect(bgSwitch, findsOneWidget);
        expect(afrSwitch, findsOneWidget);
        // AFR is enabled by default for optimal 24p playback, so the non-seamless sub-toggle is visible.
        expect(
          find.byKey(const Key('settings_afr_non_seamless_switch')),
          findsOneWidget,
        );

        await tester.ensureVisible(afrSwitch);
        await tester.tap(afrSwitch);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_afr_non_seamless_switch')),
          findsNothing,
        );

        await tester.tap(afrSwitch);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_afr_non_seamless_switch')),
          findsOneWidget,
        );
      },
    );

    test(
      'Direct Mode playback target routes progress writeback to core.directReportProgress',
      () async {
        const directSession = FiraDirectPlaybackSession(
          sourceId: 42,
          remoteId: 'jf-item-99',
          itemUid: 'direct:jellyfin:42:jf-item-99',
          title: 'Interstellar',
          uri: 'http://127.0.0.1:49999/stream/token',
          durationMs: 10140000,
        );
        final parsed = parseDirectModeItemUid(directSession.itemUid);
        expect(
          parsed,
          const FiraDirectMediaRef(
            kind: 'jellyfin',
            sourceId: 42,
            remoteId: 'jf-item-99',
          ),
        );
        expect(parseDirectModeItemUid('local:7'), isNull);

        int? reportedSourceId;
        String? reportedRemoteId;
        int? reportedPos;
        int? reportedDur;
        bool? reportedPaused;
        bool? reportedStopped;

        final core = _FakeDirectCoreService(
          onReport: (sourceId, remoteId, pos, dur, paused, stopped) {
            reportedSourceId = sourceId;
            reportedRemoteId = remoteId;
            reportedPos = pos;
            reportedDur = dur;
            reportedPaused = paused;
            reportedStopped = stopped;
          },
        );

        final wasDirect = await reportPlaybackProgressToCore(
          core: core,
          target: directSession.toPlaybackTarget(),
          positionMs: 123456,
          durationMs: 10140000,
          isPaused: false,
          isStopped: true,
        );

        expect(wasDirect, isTrue);
        expect(reportedSourceId, 42);
        expect(reportedRemoteId, 'jf-item-99');
        expect(reportedPos, 123456);
        expect(reportedDur, 10140000);
        expect(reportedPaused, isFalse);
        expect(reportedStopped, isTrue);
      },
    );
  });
}

class _FakeDirectCoreService extends FiraCoreService with FiraLibraryBridgeHooks {
  _FakeDirectCoreService({required this.onReport});

  final void Function(
    int sourceId,
    String remoteId,
    int positionMs,
    int durationMs,
    bool isPaused,
    bool isStopped,
  ) onReport;

  @override
  Future<void>? onDirectReportProgress(
    int sourceId,
    String remoteId, {
    required int positionMs,
    required int durationMs,
    required bool isPaused,
    required bool isStopped,
  }) async {
    onReport(sourceId, remoteId, positionMs, durationMs, isPaused, isStopped);
  }
}
