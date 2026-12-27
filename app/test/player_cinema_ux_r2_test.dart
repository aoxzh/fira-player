import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/bluray_menu_overlay.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/player_settings_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ThemeData? theme,
}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      theme: theme ?? firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(backgroundColor: Colors.black, body: child),
    ),
  );
}

const _sampleTarget = FiraPlaybackTarget(
  itemId: 42,
  itemUid: 'movie:blade-runner-2049',
  title: 'Blade Runner 2049',
  subtitle: '4K Remux · Dolby Vision',
  uri: 'http://127.0.0.1:8080/br2049.mkv',
  viaProxy: false,
  container: 'mkv',
  sizeBytes: 68_000_000_000,
  resumePositionMs: 0,
  durationMs: 6_130_000,
);

const _sampleChapters = [
  FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
  FiraPlayerChapter(
    index: 1,
    title: 'Sapper Morton Farm',
    start: Duration(minutes: 5),
  ),
  FiraPlayerChapter(
    index: 2,
    title: 'Baseline Test',
    start: Duration(minutes: 20),
  ),
  FiraPlayerChapter(
    index: 3,
    title: 'Sea Wall',
    start: Duration(hours: 1, minutes: 30),
  ),
];

const _nextEpisodeItem = FiraMediaItem(
  id: 102,
  uid: 'ep:s01e02',
  kind: 'episode',
  title: 'The Second Awakening',
  seasonNo: 1,
  episodeNo: 2,
  durationMs: 2_820_000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

void main() {
  group('1. Tap-to-Toggle Remaining Time & Active Chapter Pill', () {
    test('formatPlayerRemainingDuration computes classic negative countdown', () {
      expect(
        formatPlayerRemainingDuration(
          const Duration(minutes: 53, seconds: 55),
          const Duration(hours: 1, minutes: 42, seconds: 10),
        ),
        '-48:15',
      );
      expect(
        formatPlayerRemainingDuration(
          const Duration(minutes: 10),
          const Duration(hours: 1, minutes: 12, seconds: 5),
        ),
        '-1:02:05',
      );
      expect(
        formatPlayerRemainingDuration(
          const Duration(minutes: 90),
          const Duration(minutes: 80),
        ),
        '-00:00',
      );
    });

    testWidgets('tapping right-hand duration label toggles total and remaining time', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final posVN = ValueNotifier(const Duration(minutes: 53, seconds: 55));
      final durVN = ValueNotifier(
        const Duration(hours: 1, minutes: 42, seconds: 10),
      );
      final bufVN = ValueNotifier(const Duration(minutes: 60));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomCenter,
            child: VideoPlayerBottomBar(
              timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
              positionVN: posVN,
              durationVN: durVN,
              bufferVN: bufVN,
              playing: true,
              volume: 80,
              speed: 1.0,
              speedSteps: const [0.5, 1.0, 1.5, 2.0],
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
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1:42:10'), findsOneWidget);
      expect(find.text('-48:15'), findsNothing);

      await tester.tap(find.byKey(const Key('osd_duration_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.text('-48:15'), findsOneWidget);
      expect(find.text('1:42:10'), findsNothing);

      // Live position advance updates remaining countdown automatically.
      posVN.value = const Duration(minutes: 54, seconds: 10);
      await tester.pump();
      expect(find.text('-48:00'), findsOneWidget);

      // Second tap cycles to wall-clock finish time (Ends HH:MM) at current speed.
      await tester.tap(find.byKey(const Key('osd_duration_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ends '), findsOneWidget);

      // Third tap restores total duration.
      await tester.tap(find.byKey(const Key('osd_duration_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.text('1:42:10'), findsOneWidget);
    });

    testWidgets('active chapter pill updates with position and opens chapters on tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final posVN = ValueNotifier(const Duration(minutes: 7));
      final durVN = ValueNotifier(const Duration(hours: 2));
      final bufVN = ValueNotifier(const Duration(minutes: 15));
      final telemetryVN = ValueNotifier(
        const FiraLivePlaybackTelemetry(
          hwdecCurrent: 'd3d11va',
          videoCodec: 'hevc',
          videoWidth: 3840,
          videoHeight: 2160,
          actualFps: 23.976,
        ),
      );
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        telemetryVN.dispose();
      });

      var chaptersOpened = 0;

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomCenter,
            child: VideoPlayerBottomBar(
              timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
              positionVN: posVN,
              durationVN: durVN,
              bufferVN: bufVN,
              playing: true,
              volume: 85,
              speed: 1.0,
              speedSteps: const [0.5, 1.0, 2.0],
              chapters: _sampleChapters,
              liveSpecStrip: PlayerLiveSpecStrip(
                telemetryListenable: telemetryVN,
                videoWidth: 3840,
                videoHeight: 2160,
                videoParams: const VideoParams(),
                activeTrack: const Track(),
              ),
              onOpenChapters: () => chaptersOpened++,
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
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('osd_active_chapter_pill')), findsOneWidget);
      expect(find.text('2/4 · Sapper Morton Farm'), findsOneWidget);

      // Crossing into chapter 3 updates the pill reactively.
      posVN.value = const Duration(minutes: 25);
      await tester.pump();
      expect(find.text('3/4 · Baseline Test'), findsOneWidget);

      await tester.tap(find.byKey(const Key('osd_active_chapter_pill')));
      await tester.pump();
      expect(chaptersOpened, 1);
    });
  });

  group('2. Keyboard Shortcuts Cheat Sheet (? / F1 + Top Bar Overflow)', () {
    test('dispatchPlayerKeyShortcut handles ?, F1, and C without breaking disc menu F1', () {
      var shortcutsOpened = 0;
      var chaptersOpened = 0;
      BlurayDiscNavCommand? discCmd;

      KeyEventResult send(LogicalKeyboardKey key, {String? char, bool disc = false}) {
        return dispatchPlayerKeyShortcut(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.slash,
            logicalKey: key,
            character: char,
            timeStamp: Duration.zero,
          ),
          locked: false,
          discMenuInteractiveMode: disc,
          onDiscNavKey: (cmd) => discCmd = cmd,
          onToggleStatsHud: () {},
          onToggleLock: () {},
          onExit: () {},
          onRevealLockHint: () {},
          onPlayOrPause: () {},
          onSeekRelative: (_) {},
          onVolumeDelta: (_) {},
          onToggleMute: () {},
          onToggleDanmaku: () {},
          onSkipActiveSegment: () {},
          onNextEpisode: () {},
          onPreviousEpisode: () {},
          onCaptureScreenshot: () {},
          onStepSpeed: (_) {},
          onStepFrame: (_) {},
          onOpenShortcuts: () => shortcutsOpened++,
          onOpenChapters: () => chaptersOpened++,
        );
      }

      expect(send(LogicalKeyboardKey.question, char: '?'), KeyEventResult.handled);
      expect(shortcutsOpened, 1);

      expect(send(LogicalKeyboardKey.f1), KeyEventResult.handled);
      expect(shortcutsOpened, 2);

      // Inside interactive Blu-ray menu, F1 stays mapped to Red button.
      expect(send(LogicalKeyboardKey.f1, disc: true), KeyEventResult.handled);
      expect(discCmd, BlurayDiscNavCommand.red);
      expect(shortcutsOpened, 2);

      expect(send(LogicalKeyboardKey.keyC), KeyEventResult.handled);
      expect(chaptersOpened, 1);
    });

    testWidgets('pressing ? opens Keyboard Shortcuts Cheat Sheet and overflow menu triggers it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var overflowTriggered = 0;

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => Focus(
              autofocus: true,
              onKeyEvent: (_, event) => dispatchPlayerKeyShortcut(
                event,
                locked: false,
                onToggleStatsHud: () {},
                onToggleLock: () {},
                onExit: () {},
                onRevealLockHint: () {},
                onPlayOrPause: () {},
                onSeekRelative: (_) {},
                onVolumeDelta: (_) {},
                onToggleMute: () {},
                onToggleDanmaku: () {},
                onSkipActiveSegment: () {},
                onNextEpisode: () {},
                onPreviousEpisode: () {},
                onCaptureScreenshot: () {},
                onStepSpeed: (_) {},
                onStepFrame: (_) {},
                onOpenShortcuts: () => showPlayerShortcutsDialog(ctx),
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: VideoPlayerTopBar(
                  target: _sampleTarget,
                  hasChapters: true,
                  showStatsHud: false,
                  onBack: () {},
                  onOpenChapters: () {},
                  onOpenDanmaku: () {},
                  onCaptureScreenshot: () {},
                  onOpenEngineSettings: () {},
                  onOpenCast: () {},
                  onToggleStatsHud: () {},
                  onToggleLock: () {},
                  onOpenShortcuts: () => overflowTriggered++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger via `?` (`Shift+/`) chord.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player_shortcuts_sheet')), findsOneWidget);
      expect(find.text('Keyboard Shortcuts'), findsOneWidget);
      expect(find.text('Playback'), findsOneWidget);
      expect(find.text('Seeking & Chapters'), findsOneWidget);
      expect(find.text('Volume & Speed'), findsOneWidget);
      expect(find.text('Audio, Subtitles & Shaders'), findsOneWidget);
      expect(find.text('Window, HUD & Tools'), findsOneWidget);

      await tester.tap(find.byKey(const Key('shortcuts_sheet_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player_shortcuts_sheet')), findsNothing);

      // Also verify F1 opens the cheat sheet.
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player_shortcuts_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('shortcuts_sheet_close_btn')));
      await tester.pumpAndSettle();

      // Trigger via Top Bar More (•••) overflow menu.
      await tester.tap(find.byKey(const Key('osd_top_more_menu_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('osd_more_shortcuts_item')));
      await tester.pumpAndSettle();
      expect(overflowTriggered, 1);
    });
  });

  group('3. PlayerSettingsSheet Engine Status Strip & Max Quality Preset Restore', () {
    test('isMaxQualityEnginePreset and buildMaxQualityEnginePreset preserve custom prefs', () {
      const defaults = PlayerEngineSettings();
      // Fresh installs default to balanced (4K60-safe) with cinema opt-in via Max Quality Preset.
      expect(defaults.renderProfile, FiraRenderProfile.balanced);
      expect(isMaxQualityEnginePreset(defaults), isFalse);
      expect(
        isMaxQualityEnginePreset(
          defaults.copyWith(renderProfile: FiraRenderProfile.cinema),
        ),
        isTrue,
      );

      final lowered = defaults.copyWith(
        hwdecMode: FiraHwdecMode.software,
        renderProfile: FiraRenderProfile.smooth,
        hdrToneMapping: FiraHdrToneMapping.reinhard,
        bufferSizeMb: 64,
        deband: false,
        autoFrameRateMatching: false,
        customMpvConf: 'video-sync=display-resample',
      );
      expect(isMaxQualityEnginePreset(lowered), isFalse);

      final restored = buildMaxQualityEnginePreset(lowered);
      expect(isMaxQualityEnginePreset(restored), isTrue);
      expect(restored.hwdecMode, FiraHwdecMode.auto);
      expect(restored.renderProfile, FiraRenderProfile.cinema);
      expect(restored.hdrToneMapping, FiraHdrToneMapping.bt2446a);
      expect(restored.hdrBrightnessPreset, FiraHdrBrightnessPreset.bright);
      expect(restored.bufferSizeMb, 256);
      expect(restored.deband, isTrue);
      expect(restored.autoFrameRateMatching, isTrue);
      expect(restored.customMpvConf, 'video-sync=display-resample');
    });

    testWidgets('shows live quality pills and 1-tap Max Quality Preset restores lowered settings', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var current = const PlayerEngineSettings(
        hwdecMode: FiraHwdecMode.software,
        renderProfile: FiraRenderProfile.smooth,
        hdrToneMapping: FiraHdrToneMapping.reinhard,
        bufferSizeMb: 64,
        deband: false,
        autoFrameRateMatching: false,
      );

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) => PlayerSettingsSheet(
              settings: current,
              videoFit: FiraVideoFit.contain,
              audioDelaySec: 0,
              subDelaySec: 0,
              onSettingsChanged: (next) => setState(() => current = next),
              onVideoFitChanged: (_) {},
              onAudioDelayChanged: (_) {},
              onSubDelayChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_engine_status_strip')),
        findsOneWidget,
      );
      expect(find.text('SW CPU'), findsOneWidget);
      expect(find.text('Smooth'), findsOneWidget);
      expect(find.text('HDR Reinhard'), findsOneWidget);
      expect(find.text('64 MiB'), findsOneWidget);
      expect(find.text('AFR Off'), findsOneWidget);
      expect(
        find.byKey(const Key('settings_max_quality_restore_btn')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('settings_max_quality_restore_btn')),
      );
      await tester.pumpAndSettle();

      expect(isMaxQualityEnginePreset(current), isTrue);
      expect(find.text('HW Auto'), findsOneWidget);
      expect(find.text('Cinema'), findsOneWidget);
      expect(find.text('HDR BT.2446a'), findsOneWidget);
      expect(find.text('256 MiB'), findsOneWidget);
      expect(find.text('AFR'), findsOneWidget);
      expect(
        find.byKey(const Key('settings_max_quality_active_badge')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings_max_quality_restore_btn')),
        findsNothing,
      );
    });
  });

  group('4. Gesture Feedback Pill, Overlay Clearance & Responsive Zero-Overflow', () {
    test('computeOverlayBottomClearance clears floating bottom capsule cleanly', () {
      expect(
        computeOverlayBottomClearance(osdVisible: false, compact: false),
        32.0,
      );
      expect(
        computeOverlayBottomClearance(osdVisible: true, compact: false),
        greaterThanOrEqualTo(168.0),
      );
      expect(
        computeOverlayBottomClearance(
          osdVisible: true,
          compact: true,
          bottomSafePadding: 24.0,
        ),
        greaterThanOrEqualTo(180.0),
      );
      expect(
        computeOverlayBottomClearance(
          osdVisible: true,
          compact: false,
          isScrubbing: true,
        ),
        greaterThan(
          computeOverlayBottomClearance(osdVisible: true, compact: false),
        ),
      );
    });

    testWidgets('GestureOverlayPill renders volume, seek delta, and screenshot feedback', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              buildPlayerCenterFeedbackPill(
                dragMode: FiraDragGestureMode.volume,
                brightness: 0.8,
                volume: 65,
                seekOrigin: Duration.zero,
              )!,
              const SizedBox(height: 12),
              buildPlayerCenterFeedbackPill(
                dragMode: FiraDragGestureMode.seek,
                brightness: 0.8,
                volume: 65,
                seekOrigin: const Duration(minutes: 10),
                scrubPreviewPos: const Duration(minutes: 10, seconds: 25),
              )!,
              const SizedBox(height: 12),
              buildPlayerCenterFeedbackPill(
                dragMode: FiraDragGestureMode.none,
                brightness: 0.8,
                volume: 65,
                seekOrigin: Duration.zero,
                transientFeedback: const FiraTransientFeedback(
                  icon: Icons.photo_camera_rounded,
                  label: 'Screenshot Saved',
                  subtitle: 'br2049.png',
                  accentColor: FiraPalette.darkCinemaCyan,
                ),
              )!,
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('65%'), findsOneWidget);
      expect(find.text('10:25'), findsOneWidget);
      expect(find.text('+00:25'), findsOneWidget);
      expect(find.text('Screenshot Saved'), findsOneWidget);
      expect(find.text('br2049.png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final viewport in [
      (label: 'desktop 1280x800', size: const Size(1280, 800)),
      (label: 'compact mobile 390x844', size: const Size(390, 844)),
    ]) {
      testWidgets(
        'OSD + UpNextOverlay have zero overlap and zero overflow on ${viewport.label}',
        (tester) async {
          tester.view.physicalSize = viewport.size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final posVN = ValueNotifier(const Duration(minutes: 49, seconds: 45));
          final durVN = ValueNotifier(const Duration(minutes: 50));
          final bufVN = ValueNotifier(const Duration(minutes: 50));
          final bufferingVN = ValueNotifier(false);
          final osdVisVN = ValueNotifier(true);
          final playingVN = ValueNotifier(true);
          final volVN = ValueNotifier(85.0);
          final telemetryVN = ValueNotifier(
            const FiraLivePlaybackTelemetry(
              hwdecCurrent: 'd3d11va',
              videoCodec: 'hevc',
              videoWidth: 3840,
              videoHeight: 2160,
              actualFps: 23.976,
            ),
          );
          addTearDown(() {
            posVN.dispose();
            durVN.dispose();
            bufVN.dispose();
            bufferingVN.dispose();
            osdVisVN.dispose();
            playingVN.dispose();
            volVN.dispose();
            telemetryVN.dispose();
          });

          final timeline = Listenable.merge([posVN, durVN, bufVN]);
          const queue = FiraPlaybackQueue(
            items: [_nextEpisodeItem, _nextEpisodeItem],
            currentIndex: 0,
          );

          await tester.pumpWidget(
            _wrapApp(
              Stack(
                fit: StackFit.expand,
                children: [
                  Column(
                    children: [
                      VideoPlayerTopBar(
                        target: _sampleTarget,
                        hasChapters: true,
                        showStatsHud: false,
                        afrBadgeLabel: '23.98Hz',
                        hdrBadgeLabel: 'HDR10',
                        onBack: () {},
                        onOpenChapters: () {},
                        onOpenDanmaku: () {},
                        onCaptureScreenshot: () {},
                        onOpenEngineSettings: () {},
                        onOpenCast: () {},
                        onToggleStatsHud: () {},
                        onToggleLock: () {},
                        onOpenShortcuts: () {},
                      ),
                      const Spacer(),
                      VideoPlayerBottomBar(
                        timelineListenable: timeline,
                        positionVN: posVN,
                        durationVN: durVN,
                        bufferVN: bufVN,
                        osdVisibleListenable: osdVisVN,
                        playingListenable: playingVN,
                        volumeListenable: volVN,
                        playing: true,
                        volume: 85,
                        speed: 1.0,
                        speedSteps: const [0.5, 1.0, 1.5, 2.0],
                        chapters: _sampleChapters,
                        liveSpecStrip: PlayerLiveSpecStrip(
                          telemetryListenable: telemetryVN,
                          videoWidth: 3840,
                          videoHeight: 2160,
                          videoParams: const VideoParams(),
                          activeTrack: const Track(),
                        ),
                        onOpenChapters: () {},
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
                    ],
                  ),
                  VideoPlayerAuxOverlays(
                    topPad: 0,
                    target: _sampleTarget,
                    bufferingVN: bufferingVN,
                    positionVN: posVN,
                    durationVN: durVN,
                    bufferVN: bufVN,
                    timelineListenable: timeline,
                    telemetryVN: telemetryVN,
                    locked: false,
                    showLockHint: false,
                    showStatsHud: false,
                    speedBoostActive: false,
                    boostSpeed: 2.0,
                    speed: 1.0,
                    volume: 85,
                    brightness: 1.0,
                    videoWidth: 3840,
                    videoHeight: 2160,
                    videoParams: const VideoParams(),
                    activeTrack: const Track(),
                    skipSegments: const [],
                    queue: queue,
                    autoNextSecondsLeft: null,
                    dragMode: FiraDragGestureMode.none,
                    seekOrigin: Duration.zero,
                    osdVisibleListenable: osdVisVN,
                    showOsd: true,
                    playingListenable: playingVN,
                    onSkipTo: (_) {},
                    onPlayNextEpisode: () {},
                    onCancelAutoNext: () {},
                    onToggleStatsHud: () {},
                    onUnlockScreen: () {},
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          final bottomCapsuleRect = tester.getRect(
            find.byKey(const Key('osd_bottom_glass_capsule')),
          );
          final upNextRect = tester.getRect(
            find.byKey(const Key('up_next_overlay')),
          );

          // UpNextOverlay must sit strictly above the floating bottom capsule
          // and stay completely within viewport bounds.
          expect(upNextRect.bottom, lessThanOrEqualTo(bottomCapsuleRect.top));
          expect(upNextRect.left, greaterThanOrEqualTo(0));
          expect(upNextRect.right, lessThanOrEqualTo(viewport.size.width));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('Shortcuts sheet, Settings sheet, and Track drawers render cleanly on 390x844 in Dark & Light', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final theme in [firaDarkTheme(), firaLightTheme()]) {
        await tester.pumpWidget(
          _wrapApp(
            const Center(child: PlayerShortcutsSheet()),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('player_shortcuts_sheet')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          _wrapApp(
            PlayerSettingsSheet(
              settings: const PlayerEngineSettings(),
              videoFit: FiraVideoFit.contain,
              audioDelaySec: 0,
              subDelaySec: 0,
              onSettingsChanged: (_) {},
              onVideoFitChanged: (_) {},
              onAudioDelayChanged: (_) {},
              onSubDelayChanged: (_) {},
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_engine_status_strip')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }

      // Track modals with rich Dolby Atmos / Default / Forced / SDH badges on compact width.
      final tracks = Tracks(
        audio: [
          const AudioTrack(
            '1',
            'English Main (Default)',
            'eng',
            codec: 'truehd atmos',
            channels: '7.1',
          ),
          const AudioTrack(
            '2',
            'Japanese',
            'jpn',
            codec: 'dts-hd',
            channels: '5.1',
          ),
        ],
        subtitle: [
          const SubtitleTrack('1', 'Chinese (Default)', 'chi', codec: 'ass'),
          const SubtitleTrack('2', 'English SDH', 'eng', codec: 'subrip'),
          const SubtitleTrack('3', 'Signs & Songs (Forced)', 'eng', codec: 'ass'),
        ],
      );
      final activeTrack = Track(
        audio: tracks.audio.first,
        subtitle: tracks.subtitle.first,
      );

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => Column(
              children: [
                TextButton(
                  key: const Key('open_audio_btn'),
                  onPressed: () => showPlayerAudioTracksModal(
                    ctx,
                    tracks: tracks,
                    activeTrack: activeTrack,
                    onSelect: (_) {},
                  ),
                  child: const Text('Audio'),
                ),
                TextButton(
                  key: const Key('open_sub_btn'),
                  onPressed: () => showPlayerSubtitleTracksModal(
                    ctx,
                    tracks: tracks,
                    activeTrack: activeTrack,
                    externalSubtitles: const [],
                    onSelect: (_) {},
                    onOpenSubtitleStyleSheet: () {},
                    onSearchOnlineSubtitles: () {},
                    onAiTranslateBilingual: () {},
                  ),
                  child: const Text('Sub'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_audio_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Dolby Atmos'), findsOneWidget);
      expect(find.text('7.1'), findsOneWidget);
      expect(find.text('Default'), findsOneWidget);
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.text('Dolby Atmos'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_sub_btn')));
      await tester.pumpAndSettle();
      expect(find.text('ASS'), findsWidgets);
      expect(find.text('SDH'), findsOneWidget);
      expect(find.text('Forced'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
